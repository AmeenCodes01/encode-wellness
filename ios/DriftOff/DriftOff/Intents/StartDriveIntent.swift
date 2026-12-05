import AppIntents

struct StartDriveIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Drive"
    static let description = IntentDescription("Start a DriftOff drive with the voice quiz.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !CONTROL_EXTENSION
        DriveLauncher.shared.pendingStart = true
        #endif
        return .result()
    }
}
