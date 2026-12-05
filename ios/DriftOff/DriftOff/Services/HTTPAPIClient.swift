import Foundation

struct HTTPAPIClient: DriftOffAPI {
    let baseURL: URL
    let token: @Sendable () -> String?

    func register(name: String, phone: String, topics: [String]) async throws -> RegisterResponse {
        try await send("POST", "users", RegisterRequest(name: name, phone: phone, topics: topics), auth: false)
    }

    func setAvailable(_ available: Bool) async throws {
        let _: OKResponse = try await send("PUT", "me/status", StatusRequest(available: available))
    }

    func setFriends(phones: [String]) async throws -> FriendsUpdateResponse {
        try await send("PUT", "me/friends", FriendsRequest(phones: phones))
    }

    func updateSettings(notifyFriends: Bool, topics: [String]) async throws {
        let _: OKResponse = try await send("PUT", "me/settings", SettingsRequest(notifyFriends: notifyFriends, topics: topics))
    }

    func friends() async throws -> [Friend] {
        let response: FriendsResponse = try await send("GET", "friends", EmptyBody?.none)
        return response.friends
    }

    func inbox(since: Date?) async throws -> [InboxEvent] {
        var path = "inbox"
        if let since {
            let value = ISO8601DateFormatter().string(from: since)
            path += "?since=" + (value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["+"])) ?? value)
        }
        let response: InboxResponse = try await send("GET", path, EmptyBody?.none)
        return response.events
    }

    func startDrive(baseline: Signals) async throws -> StartDriveResponse {
        try await send("POST", "drives", StartDriveRequest(baseline: baseline))
    }

    func realtimeToken(driveId: String) async throws -> Realtime {
        let response: RealtimeTokenResponse = try await send("POST", "drives/\(driveId)/realtime-token", EmptyBody())
        return response.realtime
    }

    func turn(driveId: String, userText: String, responseMs: Int, signals: Signals) async throws -> TurnResponse {
        try await send("POST", "drives/\(driveId)/turn", TurnRequest(userText: userText, responseMs: responseMs, signals: signals))
    }

    func signals(driveId: String, signals: Signals) async throws -> TurnResponse {
        try await send("POST", "drives/\(driveId)/signals", SignalsRequest(signals: signals))
    }

    func endDrive(driveId: String) async throws {
        let _: OKResponse = try await send("POST", "drives/\(driveId)/end", EmptyBody())
    }

    private func send<Body: Encodable, Response: Decodable>(_ method: String, _ path: String, _ body: Body?, auth: Bool = true) async throws -> Response {
        do {
            return try await perform(method, path, body, auth: auth)
        } catch let error as APIError where error.status == 401 && auth {
            guard let reauthenticate = APIConfig.reauthenticate else { throw error }
            await reauthenticate()
            return try await perform(method, path, body, auth: auth)
        }
    }

    private func perform<Body: Encodable, Response: Decodable>(_ method: String, _ path: String, _ body: Body?, auth: Bool) async throws -> Response {
        let base = baseURL.absoluteString.hasSuffix("/") ? String(baseURL.absoluteString.dropLast()) : baseURL.absoluteString
        guard let url = URL(string: base + "/" + path) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("true", forHTTPHeaderField: "ngrok-skip-browser-warning")
        if auth, let token = token() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError(status: status, body: String(data: data, encoding: .utf8) ?? "")
        }
        return try Self.decoder.decode(Response.self, from: data)
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = fractional.date(from: value) ?? plain.date(from: value) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(value)"))
        }
        return decoder
    }()
}
