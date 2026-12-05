import Observation

@MainActor
@Observable
final class DriveLauncher {
    static let shared = DriveLauncher()
    var pendingStart = false
}
