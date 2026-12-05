import Foundation

actor MockAPIClient: DriftOffAPI {
    static let shared = MockAPIClient()

    private var topics: [String] = ["Football", "Music"]
    private var friendList: [Friend] = [
        Friend(userId: "u2", name: "Ameen", phone: "+41790000002", available: true, driving: false),
        Friend(userId: "u3", name: "Lena", phone: "+41790000003", available: false, driving: true)
    ]
    private var alertness = 0.8
    private var turns = 0
    private let startedAt = Date()

    func register(name: String, phone: String, topics: [String]) async throws -> RegisterResponse {
        self.topics = topics.isEmpty ? self.topics : topics
        return RegisterResponse(userId: "u1", token: "mock-token")
    }

    func setAvailable(_ available: Bool) async throws {}

    func setFriends(phones: [String]) async throws -> FriendsUpdateResponse {
        FriendsUpdateResponse(friends: friendList, notOnApp: phones)
    }

    func updateSettings(notifyFriends: Bool, topics: [String]) async throws {
        if !topics.isEmpty { self.topics = topics }
    }

    func friends() async throws -> [Friend] { friendList }

    func inbox(since: Date?) async throws -> [InboxEvent] {
        let event = InboxEvent(id: "e1", type: .driveStarted, fromName: "Lena", at: startedAt)
        if let since, since >= event.at { return [] }
        return [event]
    }

    func startDrive(baseline: Signals) async throws -> StartDriveResponse {
        alertness = (baseline.sleepHours ?? 7) < 6 ? 0.6 : 0.8
        turns = 0
        return StartDriveResponse(driveId: "d1", firstQuestion: question(), realtime: nil)
    }

    func realtimeToken(driveId: String) async throws -> Realtime {
        throw APIError(status: 503, body: "mock has no realtime")
    }

    func turn(driveId: String, userText: String, responseMs: Int, signals: Signals) async throws -> TurnResponse {
        turns += 1
        let delta = userText.isEmpty ? -0.2 : (responseMs > 4000 ? -0.1 : 0.03)
        alertness = min(1, max(0, alertness + delta))
        let feedback = userText.isEmpty ? "Still with me? " : "Nice. "
        return TurnResponse(reply: feedback + question(), alertness: alertness, suggestRest: alertness < 0.4)
    }

    func signals(driveId: String, signals: Signals) async throws -> TurnResponse {
        if let perclos = signals.perclos { alertness = min(1, max(0, 0.6 * alertness + 0.4 * (1 - perclos / 0.3))) }
        return TurnResponse(reply: "", alertness: alertness, suggestRest: (signals.perclos ?? 0) >= 0.25)
    }

    func endDrive(driveId: String) async throws {}

    private func question() -> String {
        let topic = topics[turns % topics.count]
        return "Quick one about \(topic.lowercased()): what's your favourite thing about it, and why?"
    }
}
