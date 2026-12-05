import Foundation

struct AnswerSample: Identifiable, Codable, Hashable {
    var id: Int { index }
    let index: Int
    let minute: Double
    let seconds: Double
    let alertness: Double
}

struct DriveRecord: Identifiable, Codable, Hashable {
    let id: UUID
    let endedAt: Date
    let minutes: Double
}

enum DriveHistory {
    private static let key = "driveHistory"

    static func load() -> [DriveRecord] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let records = try? JSONDecoder().decode([DriveRecord].self, from: data) else { return [] }
        return records
    }

    @discardableResult
    static func append(_ record: DriveRecord) -> [DriveRecord] {
        let records = Array((load() + [record]).suffix(20))
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return records
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
