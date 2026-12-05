import Foundation
import Observation

@MainActor
@Observable
final class DriveLauncher {
    static let shared = DriveLauncher()
    var pendingStart = false
    var pendingCheckIn = false

    private static let snoozeKey = "checkInSnoozedUntil"

    /// After "no" (or "shut up", "I'm on a train"), automatic check-ins stay quiet for a while.
    static func snooze(hours: Double) {
        UserDefaults.standard.set(Date().addingTimeInterval(hours * 3600), forKey: snoozeKey)
    }

    static var isSnoozed: Bool {
        guard let until = UserDefaults.standard.object(forKey: snoozeKey) as? Date else { return false }
        return until > Date()
    }
}
