import SwiftUI

struct RootView: View {
    @State private var app = AppModel()
    @State private var drive = DriveSession()
    @State private var launcher = DriveLauncher.shared
    @State private var onboarded = false
    @AppStorage("textSizeIndex") private var textSizeIndex = 0
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if onboarded {
                HomeScreen(onStartDrive: startDrive, onSignedOut: { onboarded = false })
                    .dynamicTypeSize(DG.textSizes[min(textSizeIndex, DG.textSizes.count - 1)].1)
            } else {
                OnboardingFlow { onboarded = app.isOnboarded }
            }
        }
        .background(DG.bg.ignoresSafeArea())
        .buttonStyle(.plain)
        .environment(app)
        .environment(drive)
        .fullScreenCover(isPresented: Binding(get: { drive.isPresented }, set: { _ in })) {
            DriveScreen()
                .buttonStyle(.plain)
                .environment(app)
                .environment(drive)
        }
        .onAppear {
            onboarded = app.isOnboarded
            handlePendingStart()
            handlePendingCheckIn()
        }
        .onChange(of: launcher.pendingStart) { handlePendingStart() }
        .onChange(of: launcher.pendingCheckIn) { handlePendingCheckIn() }
        .onChange(of: onboarded) { if onboarded { app.startPolling() } }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                app.startPolling()
                handlePendingStart()
                handlePendingCheckIn()
            } else if scenePhase == .background {
                app.stopPolling()
            }
        }
    }

    private func startDrive() {
        Task {
            await app.prepareDrive()
            drive.start(api: app.api)
        }
    }

    private func handlePendingStart() {
        guard launcher.pendingStart, app.isOnboarded else { return }
        launcher.pendingStart = false
        startDrive()
    }

    /// From the "Driving Check-in" automation: ask first, start only on yes.
    private func handlePendingCheckIn() {
        guard launcher.pendingCheckIn, app.isOnboarded else { return }
        launcher.pendingCheckIn = false
        Task {
            guard await drive.askCheckIn() else { return }
            await app.prepareDrive()
            drive.start(api: app.api, autoStarted: true)
        }
    }
}
