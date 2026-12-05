import Foundation

protocol DriftOffAPI: Sendable {
    func register(name: String, phone: String, topics: [String]) async throws -> RegisterResponse
    func setAvailable(_ available: Bool) async throws
    func setFriends(phones: [String]) async throws -> FriendsUpdateResponse
    func updateSettings(notifyFriends: Bool, topics: [String]) async throws
    func friends() async throws -> [Friend]
    func inbox(since: Date?) async throws -> [InboxEvent]
    func startDrive(baseline: Signals) async throws -> StartDriveResponse
    func realtimeToken(driveId: String) async throws -> Realtime
    func turn(driveId: String, userText: String, responseMs: Int, signals: Signals) async throws -> TurnResponse
    func signals(driveId: String, signals: Signals) async throws -> TurnResponse
    func endDrive(driveId: String) async throws
}

enum APIConfig {
    static let baseURLKey = "apiBaseURL"
    nonisolated(unsafe) static var reauthenticate: (@Sendable () async -> Void)?

    static var baseURL: URL? {
        let stored = UserDefaults.standard.string(forKey: baseURLKey) ?? ""
        let bundled = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String ?? ""
        let value = (stored.isEmpty ? bundled : stored).trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        return URL(string: value)
    }

    static func makeClient(token: @escaping @Sendable () -> String?) -> DriftOffAPI {
        if let baseURL { return HTTPAPIClient(baseURL: baseURL, token: token) }
        return MockAPIClient.shared
    }
}

struct APIError: LocalizedError {
    let status: Int
    let body: String
    var errorDescription: String? { "Server returned \(status): \(body)" }
}
