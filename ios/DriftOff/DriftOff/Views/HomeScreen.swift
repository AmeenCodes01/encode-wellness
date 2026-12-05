import SwiftUI
import UIKit

struct HomeScreen: View {
    @Environment(AppModel.self) private var app
    var onStartDrive: () -> Void
    var onSignedOut: () -> Void

    @AppStorage("alertFriendIds") private var alertIdsRaw = ""
    @State private var picker: PickerTarget?
    @State private var showingSettings = false
    @State private var invite: InviteMessage?

    var body: some View {
        HomeView(
            friends: app.friendRows,
            friendsState: app.friendsState,
            available: Binding(get: { app.profile.available }, set: { value in Task { await app.setAvailable(value) } }),
            alertFriendIds: alertIds,
            banner: app.latestAlert,
            onDismissBanner: { app.latestAlert = nil },
            onStartDrive: onStartDrive,
            onCall: call,
            onAddFriends: { picker = .friends },
            onRetryFriends: { Task { await app.poll() } },
            onSettings: { showingSettings = true },
            onRemove: { friend in Task { await app.removeFriend(phone: friend.phone) } }
        )
        .background(DG.bg.ignoresSafeArea())
        .buttonStyle(.plain)
        .refreshable { await app.poll() }
        .sheet(item: $picker) { target in
            ContactPicker { contacts in
                switch target {
                case .friends:
                    Task {
                        let added = await app.addFriends(contacts)
                        if !added.isEmpty, MessageComposer.canSend {
                            try? await Task.sleep(for: .milliseconds(600))
                            invite = InviteMessage(recipients: added)
                        }
                    }
                case .emergency:
                    app.profile.emergencyName = contacts.first?.name
                    app.profile.emergencyPhone = contacts.first?.phoneNumber
                }
            }
        }
        .sheet(item: $invite) { message in
            MessageComposer(recipients: message.recipients, body: message.body(from: app.profile.name)) { _ in
                invite = nil
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showingSettings) {
            SettingsScreen(
                onPeople: { picker = .friends },
                onEmergency: { picker = .emergency },
                onSignedOut: {
                    showingSettings = false
                    onSignedOut()
                }
            )
        }
    }

    private var alertIds: Binding<Set<String>> {
        Binding(
            get: { Set(alertIdsRaw.split(separator: ",").map(String.init)) },
            set: { alertIdsRaw = $0.sorted().joined(separator: ",") }
        )
    }

    private func call(_ friend: Friend) {
        let digits = friend.phone.filter { $0.isNumber || $0 == "+" }
        if let url = URL(string: "tel:\(digits)") { UIApplication.shared.open(url) }
    }
}
