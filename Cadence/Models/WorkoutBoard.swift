import Foundation

/// The workouts organizers have sent to a unit, newest first. One CloudKit record
/// per unit holds it as compact JSON (`OrgWorkoutBoardService`). Each entry carries the same packed workout as a
/// `cadence://workout/…` link. Pure Foundation.
struct WorkoutBoard: Equatable {
    /// A unit keeps this many; the oldest drop off.
    static let limit = 20
    /// Larger stored boards aren't read (each entry's workout is 8 KB at most when packed).
    static let maxJSONBytes = 512 * 1024

    struct Entry: Equatable, Identifiable {
        /// The sender's saved workout; sending it again replaces this entry.
        var id: UUID
        var title: String
        /// `WorkoutShare.payload(for:)`.
        var payload: String
        var senderName: String
        /// The sender's iCloud user record name, so Delete Account can take their entries down.
        var senderID: String
        var sentAt: Date

        /// The workout, validated and clamped like an opened link.
        var spec: WorkoutSpec? { WorkoutShare.spec(fromPayload: payload) }
    }

    private(set) var entries: [Entry] = []

    init(entries: [Entry] = []) {
        self.entries = Array(entries.prefix(Self.limit))
    }

    /// Adds `entry` on top, replacing an earlier send of the same workout.
    func posting(_ entry: Entry) -> WorkoutBoard {
        WorkoutBoard(entries: [entry] + entries.filter { $0.id != entry.id })
    }

    func removing(id: UUID) -> WorkoutBoard {
        WorkoutBoard(entries: entries.filter { $0.id != id })
    }

    /// Delete Account: everything one sender posted.
    func removing(senderID: String) -> WorkoutBoard {
        WorkoutBoard(entries: entries.filter { $0.senderID != senderID })
    }

    var encodedJSON: String? {
        WorkoutCoding.string(entries)
    }

    /// An empty board for a missing, oversized or unreadable record.
    static func decode(from json: String?) -> WorkoutBoard {
        guard let json, json.utf8.count <= maxJSONBytes,
              let entries = WorkoutCoding.value([Entry].self, from: json) else { return WorkoutBoard() }
        return WorkoutBoard(entries: entries)
    }
}

extension WorkoutBoard.Entry: Codable {
    /// i = id; t = title; p = payload; n = sender name; s = sender id; d = sent at.
    private enum Keys: String, CodingKey { case i, t, p, n, s, d }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .i)
        title = WorkoutLimits.text(try c.decode(String.self, forKey: .t))
        payload = try c.decode(String.self, forKey: .p)
        senderName = WorkoutLimits.text(try c.decode(String.self, forKey: .n))
        senderID = try c.decode(String.self, forKey: .s)
        sentAt = try c.decode(Date.self, forKey: .d)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .i)
        try c.encode(title, forKey: .t)
        try c.encode(payload, forKey: .p)
        try c.encode(senderName, forKey: .n)
        try c.encode(senderID, forKey: .s)
        try c.encode(sentAt, forKey: .d)
    }
}
