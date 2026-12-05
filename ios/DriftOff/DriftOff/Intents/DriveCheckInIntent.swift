import AppIntents

/// For a Shortcuts automation (e.g. "When Driving Focus turns on" or "When CarPlay connects"):
/// opens the app, which asks "Hey, are you driving and feeling sleepy?" and only starts a drive on yes.
struct DriveCheckInIntent: AppIntent {
    static let title: LocalizedStringResource = "Driving Check-in"
    static let description = IntentDescription("Ask if you're driving and sleepy. Starts a drive only if you say yes.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DriveLauncher.shared.pendingCheckIn = true
        return .result()
    }
}
