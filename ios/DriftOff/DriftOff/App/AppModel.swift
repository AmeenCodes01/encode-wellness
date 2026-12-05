import Foundation
import Observation

struct Profile: Codable {
    var name = ""
    var phone = ""
    var topics: [String] = []
    var friendPhones: [String] = []
    var notifyFriends = true
    var available = true
    var userId: String?
    var friendNames: [String: String]?
    var emergencyName: String?
    var emergencyPhone: String?
}

@MainActor
@Observable
final class AppModel {
    private static let profileKey = "profile"
    nonisolated private static let tokenKey = "token"
    private static let inboxKey = "lastInboxCheck"

    var profile: Profile {
        didSet { save() }
    }
    var friends: [Friend] = []
    var notOnApp: [String] = []
    var events: [InboxEvent] = []
    var latestAlert: InboxEvent?
    var errorMessage: String?
    var friendsLoaded = false

    private var syncedThisLaunch = false

    var friendsState: LoadState {
        if friendsLoaded || !profile.friendPhones.isEmpty { return .loaded }
        if let errorMessage { return .failed(message: errorMessage) }
        return .loading
    }

    var friendRows: [Friend] {
        let onApp = friends.map {
            Friend(userId: $0.userId, name: displayName(for: $0.phone, fallback: $0.name), phone: $0.phone, available: $0.available, driving: $0.driving)
        }
        let invited = notOnApp.map {
            Friend(userId: "invite:" + $0, name: displayName(for: $0), phone: $0, available: false, driving: false)
        }
        let known = Set((friends.map(\.phone) + notOnApp).map(Self.matchKey))
        let saved = profile.friendPhones.filter { !known.contains(Self.matchKey($0)) }.map {
            Friend(userId: "saved:" + $0, name: displayName(for: $0), phone: $0, available: false, driving: false)
        }
        return onApp + invited + saved
    }

    private var pollTask: Task<Void, Never>?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.profileKey),
           let stored = try? JSONDecoder().decode(Profile.self, from: data) {
            profile = stored
        } else {
            profile = Profile()
        }
        APIConfig.reauthenticate = { [weak self] in await self?.reRegister() }
    }

    var isOnboarded: Bool { UserDefaults.standard.string(forKey: Self.tokenKey) != nil }

    var api: DriftOffAPI {
        APIConfig.makeClient { UserDefaults.standard.string(forKey: AppModel.tokenKey) }
    }

    func completeOnboarding() async {
        do {
            let response = try await api.register(name: profile.name, phone: PhoneNumber.clean(profile.phone), topics: profile.topics)
            UserDefaults.standard.set(response.token, forKey: Self.tokenKey)
            profile.userId = response.userId
            try await api.updateSettings(notifyFriends: profile.notifyFriends, topics: profile.topics)
            try await api.setAvailable(profile.available)
            await syncFriends()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func prepareDrive() async {
        await run { _ = try await self.api.friends() }
    }

    private var reRegisterTask: Task<Void, Never>?

    func reRegister() async {
        if let reRegisterTask { return await reRegisterTask.value }
        let task = Task { await performReRegister() }
        reRegisterTask = task
        await task.value
        reRegisterTask = nil
    }

    private func performReRegister() async {
        guard !profile.name.isEmpty, !profile.phone.isEmpty else { return }
        do {
            let response = try await api.register(name: profile.name, phone: PhoneNumber.clean(profile.phone), topics: profile.topics)
            UserDefaults.standard.set(response.token, forKey: Self.tokenKey)
            profile.userId = response.userId
            try await api.updateSettings(notifyFriends: profile.notifyFriends, topics: profile.topics)
            try await api.setAvailable(profile.available)
            let friendsResponse = try await api.setFriends(phones: profile.friendPhones)
            friends = friendsResponse.friends
            notOnApp = friendsResponse.notOnApp
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: Self.tokenKey)
        UserDefaults.standard.removeObject(forKey: Self.inboxKey)
        UserDefaults.standard.removeObject(forKey: "alertFriendIds")
        DriveHistory.clear()
        stopPolling()
        friends = []
        notOnApp = []
        events = []
        latestAlert = nil
        friendsLoaded = false
        syncedThisLaunch = false
        profile = Profile()
    }

    @discardableResult
    func addFriends(_ picked: [PickedContact]) async -> [String] {
        rememberNames(picked)
        let existing = Set(profile.friendPhones.map(Self.matchKey))
        let added = picked.map(\.phoneNumber).filter { !existing.contains(Self.matchKey($0)) }
        let phones = Set(profile.friendPhones).union(picked.map(\.phoneNumber))
        profile.friendPhones = Array(phones).sorted()
        await syncFriends()
        return Array(Set(added)).sorted()
    }

    func removeFriend(phone: String) async {
        let key = Self.matchKey(phone)
        profile.friendPhones.removeAll { Self.matchKey($0) == key }
        profile.friendNames?[key] = nil
        friends.removeAll { Self.matchKey($0.phone) == key }
        notOnApp.removeAll { Self.matchKey($0) == key }
        await syncFriends()
    }

    func rememberNames(_ picked: [PickedContact]) {
        var names = profile.friendNames ?? [:]
        for contact in picked { names[Self.matchKey(contact.phoneNumber)] = contact.name }
        profile.friendNames = names
    }

    func displayName(for phone: String, fallback: String? = nil) -> String {
        profile.friendNames?[Self.matchKey(phone)] ?? fallback ?? phone
    }

    nonisolated static func matchKey(_ phone: String) -> String {
        String(phone.filter(\.isNumber).suffix(9))
    }

    func syncFriends() async {
        await run {
            let response = try await self.api.setFriends(phones: self.profile.friendPhones)
            self.friends = response.friends
            self.notOnApp = response.notOnApp
            self.friendsLoaded = true
        }
    }

    func setAvailable(_ available: Bool) async {
        profile.available = available
        await run { try await self.api.setAvailable(available) }
    }

    func updateSettings() async {
        await run { try await self.api.updateSettings(notifyFriends: self.profile.notifyFriends, topics: self.profile.topics) }
    }

    func startPolling() {
        guard isOnboarded, pollTask == nil else { return }
        pollTask = Task {
            if !syncedThisLaunch {
                await syncFriends()
                syncedThisLaunch = friendsLoaded
            }
            while !Task.isCancelled {
                await poll()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func poll() async {
        let since = UserDefaults.standard.object(forKey: Self.inboxKey) as? Date
        let checkedAt = Date()
        await run {
            self.friends = try await self.api.friends()
            self.friendsLoaded = true
            let fresh = try await self.api.inbox(since: since)
            UserDefaults.standard.set(checkedAt, forKey: Self.inboxKey)
            guard !fresh.isEmpty else { return }
            let known = Set(self.events.map(\.id))
            let newEvents = fresh.filter { !known.contains($0.id) }
            self.events = (newEvents + self.events).sorted { $0.at > $1.at }
            if let newest = newEvents.max(by: { $0.at < $1.at }) { self.latestAlert = newest }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) async {
        do {
            try await work()
            errorMessage = nil
        } catch let error as APIError where error.status == 401 {
            await reRegister()
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: Self.profileKey)
        }
    }
}
