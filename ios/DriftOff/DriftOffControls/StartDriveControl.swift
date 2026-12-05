import AppIntents
import SwiftUI
import WidgetKit

@main
struct DriftOffControlsBundle: WidgetBundle {
    var body: some Widget {
        StartDriveControl()
    }
}

struct StartDriveControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ch.driftoff.app.startdrive") {
            ControlWidgetButton(action: StartDriveIntent()) {
                Label("Start Drive", systemImage: "car.fill")
            }
        }
        .displayName("Start Drive")
        .description("Start a DriftOff drive.")
    }
}
