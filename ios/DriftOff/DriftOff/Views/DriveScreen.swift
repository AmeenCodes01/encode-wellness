import SwiftUI
import UIKit

struct DriveScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(DriveSession.self) private var drive

    var body: some View {
        Group {
            if let summary = drive.summary {
                DriveSummaryView(summary: summary, onDone: { drive.dismissSummary() }) {
                    DriveCharts(history: drive.history, currentId: drive.currentRecordId, answers: drive.answers)
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DG.bg.ignoresSafeArea())
            } else {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    DriveView(
                        state: drive.displayState,
                        elapsedText: drive.elapsedText(at: context.date),
                        spokenLine: drive.spokenLine,
                        micOn: drive.micOn,
                        onTakeMeThere: { drive.takeMeThere() },
                        onEndDrive: { Task { await drive.end(api: app.api) } },
                        breakMap: drive.restStop.map { AnyView(RestStopMap(stop: $0)) },
                        onDemoBreak: { drive.demoBreak() }
                    )
                }
            }
        }
        .fullScreenCover(item: Binding(get: { drive.navigatingTo }, set: { drive.navigatingTo = $0 })) { stop in
            InAppNavigationView(
                stop: stop,
                onStepChanged: { drive.announceNavigation($0) },
                onOpenAppleMaps: { drive.openInAppleMaps() },
                onArrived: { drive.arrivedAtStop() }
            )
            .buttonStyle(.plain)
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
