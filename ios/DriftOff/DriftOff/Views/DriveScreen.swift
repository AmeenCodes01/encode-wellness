import SwiftUI
import UIKit

struct DriveScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(DriveSession.self) private var drive

    var body: some View {
        Group {
            if let summary = drive.summary {
                DriveSummaryView(summary: summary) { drive.dismissSummary() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DG.bg.ignoresSafeArea())
            } else {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    DriveView(
                        state: drive.displayState,
                        elapsedText: drive.elapsedText(at: context.date),
                        spokenLine: drive.spokenLine,
                        micOn: drive.micOn,
                        notice: drive.notice,
                        onPassenger: { Task { await drive.passenger(api: app.api) } },
                        onTakeMeThere: { drive.takeMeThere() },
                        onEndDrive: { Task { await drive.end(api: app.api) } }
                    )
                }
            }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
