import AppIntents

struct DriftOffShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDriveIntent(),
            phrases: ["Start a drive with \(.applicationName)", "Start \(.applicationName)"],
            shortTitle: "Start Drive",
            systemImageName: "car.fill"
        )
        AppShortcut(
            intent: DriveCheckInIntent(),
            phrases: ["Driving check-in with \(.applicationName)", "Check in with \(.applicationName)"],
            shortTitle: "Driving Check-in",
            systemImageName: "moon.fill"
        )
    }
}
