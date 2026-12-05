import AppIntents

struct DriftOffShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDriveIntent(),
            phrases: ["Start a drive with \(.applicationName)", "Start \(.applicationName)"],
            shortTitle: "Start Drive",
            systemImageName: "car.fill"
        )
    }
}
