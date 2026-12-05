import Foundation

struct Friend: Codable, Identifiable, Hashable {
    let userId: String
    let name: String
    let phone: String
    let available: Bool
    let driving: Bool

    var id: String { userId }
}

struct InboxEvent: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case driveStarted = "drive_started"
        case driveEnded = "drive_ended"
    }

    let id: String
    let type: Kind
    let fromName: String
    let at: Date
}

struct Signals: Codable, Hashable {
    var sleepHours: Double?
    var heartRate: Double?
    var restingHeartRate: Double?
    var perclos: Double?      // front camera, last 60 s; nil when the camera is off
    var longBlinks: Int?
    var yawns: Int?

    enum CodingKeys: String, CodingKey {
        case sleepHours, heartRate, restingHeartRate, perclos, longBlinks, yawns
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sleepHours, forKey: .sleepHours)
        try container.encode(heartRate, forKey: .heartRate)
        try container.encode(restingHeartRate, forKey: .restingHeartRate)
        try container.encode(perclos, forKey: .perclos)
        try container.encode(longBlinks, forKey: .longBlinks)
        try container.encode(yawns, forKey: .yawns)
    }
}

struct SignalsRequest: Encodable { let signals: Signals }

struct RegisterRequest: Encodable { let name: String; let phone: String; let topics: [String] }
struct RegisterResponse: Decodable { let userId: String; let token: String }
struct StatusRequest: Encodable { let available: Bool }
struct FriendsRequest: Encodable { let phones: [String] }
struct FriendsUpdateResponse: Decodable { let friends: [Friend]; let notOnApp: [String] }
struct SettingsRequest: Encodable { let notifyFriends: Bool; let topics: [String] }
struct FriendsResponse: Decodable { let friends: [Friend] }
struct InboxResponse: Decodable { let events: [InboxEvent] }
struct StartDriveRequest: Encodable { let baseline: Signals }
struct Realtime: Decodable { let clientSecret: String; let expiresAt: Int; let model: String }
struct StartDriveResponse: Decodable {
    let driveId: String
    let firstQuestion: String
    let realtime: Realtime?

    init(driveId: String, firstQuestion: String, realtime: Realtime?) {
        self.driveId = driveId
        self.firstQuestion = firstQuestion
        self.realtime = realtime
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        driveId = try container.decode(String.self, forKey: .driveId)
        firstQuestion = try container.decodeIfPresent(String.self, forKey: .firstQuestion) ?? ""
        realtime = try container.decodeIfPresent(Realtime.self, forKey: .realtime)
    }

    enum CodingKeys: String, CodingKey { case driveId, firstQuestion, realtime }
}
struct RealtimeTokenResponse: Decodable { let realtime: Realtime }
struct TurnRequest: Encodable { let userText: String; let responseMs: Int; let signals: Signals }
struct TurnResponse: Decodable { let reply: String; let alertness: Double; let suggestRest: Bool }
struct OKResponse: Decodable { let ok: Bool }
struct EmptyBody: Encodable {}
