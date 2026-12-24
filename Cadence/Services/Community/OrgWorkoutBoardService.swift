import CloudKit
import Foundation
import OSLog

/// Sends saved workouts to a unit and lists what its organizers sent.
///
/// Each org has one `CDWorkoutBoard` record, a child of the org root so the org share carries it, holding
/// `WorkoutBoard` (the newest 20) as JSON. Everyone reads it by record ID, so production needs the record type but no
/// indexes. Organizers and co-organizers send; Saved Workouts offers it only to them. Best-effort like the rest of the
/// community code: failures land in `lastError`. Cadence Delta doesn't touch CloudKit.
@MainActor
final class OrgWorkoutBoardService: ObservableObject {
    static let shared = OrgWorkoutBoardService()

    /// A workout an organizer sent to one of the user's units, already validated like an opened link.
    struct Incoming: Identifiable, Equatable {
        let entry: WorkoutBoard.Entry
        let spec: WorkoutSpec
        let unitName: String
        var id: UUID { entry.id }
    }

    @Published private(set) var incoming: [Incoming] = []
    /// Workouts this user has on each unit's board (org id → saved workout ids), so Saved Workouts can offer Take Back.
    @Published private(set) var mySends: [UUID: Set<UUID>] = [:]
    @Published private(set) var lastError: String?

    private static let log = Logger(subsystem: "com.cadence.app", category: "OrgWorkoutBoard")
    private var share: CloudKitShareService { .shared }

    private init() {}

    /// Puts `workout` on the unit's board, on top again if it was sent before. True once it's saved.
    func send(_ workout: SavedWorkout, to orgId: UUID, senderName: String) async -> Bool {
        #if CADENCE_DELTA
        lastError = "The demo build doesn't send to units."
        return false
        #else
        guard let spec = workout.shareSpec, let payload = WorkoutShare.payload(for: spec) else {
            lastError = "This workout can't be sent."
            return false
        }
        guard let senderID = await share.myUserRecordName() else {
            lastError = "Sign in to iCloud to send workouts to your unit."
            return false
        }
        let entry = WorkoutBoard.Entry(
            id: workout.id,
            title: WorkoutLimits.text(workout.title),
            payload: payload,
            senderName: WorkoutLimits.text(senderName),
            senderID: senderID,
            sentAt: Date()
        )
        guard await updateBoard(orgId: orgId, change: { $0.posting(entry) }) else { return false }
        mySends[orgId, default: []].insert(workout.id)
        return true
        #endif
    }

    /// Takes a workout off the unit's board.
    func withdraw(workoutID: UUID, from orgId: UUID) async -> Bool {
        #if CADENCE_DELTA
        return false
        #else
        guard await updateBoard(orgId: orgId, change: { $0.removing(id: workoutID) }) else { return false }
        mySends[orgId]?.remove(workoutID)
        return true
        #endif
    }

    /// Reloads what was sent to `units` (org id → name): others' sends newest first, and the user's own.
    func refresh(units: [UUID: String]) async {
        #if !CADENCE_DELTA
        let me = await share.myUserRecordName()
        var found: [Incoming] = []
        var sends: [UUID: Set<UUID>] = [:]
        for (orgId, name) in units {
            guard let board = await fetchBoard(orgId: orgId)?.board else { continue }
            found += Self.incoming(on: board, unitName: name, excluding: me)
            sends[orgId] = Self.ids(on: board, sentBy: me)
        }
        incoming = Self.newestFirst(found)
        mySends = sends
        #endif
    }

    /// One row per workout, even when it was sent to two of the user's units.
    private static func newestFirst(_ items: [Incoming]) -> [Incoming] {
        var seen = Set<UUID>()
        return items.sorted { $0.entry.sentAt > $1.entry.sentAt }.filter { seen.insert($0.id).inserted }
    }

    /// A stale message from another workout shouldn't greet this one.
    func clearError() {
        lastError = nil
    }

    private static func incoming(on board: WorkoutBoard, unitName: String, excluding me: String?) -> [Incoming] {
        board.entries.filter { $0.senderID != me }.compactMap { entry -> Incoming? in
            guard let spec = entry.spec else { return nil }
            return Incoming(entry: entry, spec: spec, unitName: unitName)
        }
    }

    private static func ids(on board: WorkoutBoard, sentBy me: String?) -> Set<UUID> {
        Set(board.entries.filter { $0.senderID == me }.map(\.id))
    }

    /// Delete Account: this user's sends come off each unit's board. A unit they own loses its board, as its members'
    /// runs are purged: once the share stops, nobody else could remove it.
    func removeMyPosts(orgIds: [UUID]) async {
        #if !CADENCE_DELTA
        incoming = []
        mySends = [:]
        guard let me = await share.myUserRecordName() else { return }
        for orgId in Set(orgIds) {
            guard let fetched = await fetchBoard(orgId: orgId) else { continue }
            if fetched.database.databaseScope == .private {
                _ = try? await fetched.database.deleteRecord(withID: fetched.record.recordID)
            } else {
                _ = await updateBoard(orgId: orgId) { $0.removing(senderID: me) }
            }
        }
        #endif
    }

    // MARK: - Record

    private struct FetchedBoard {
        let record: CKRecord
        let board: WorkoutBoard
        let database: CKDatabase
    }

    private static func recordName(_ orgId: UUID) -> String {
        "workout-board-\(orgId.uuidString)"
    }

    /// The org's board, or a new unsaved record when it has none yet; nil when the org can't be reached.
    private func fetchBoard(orgId: UUID) async -> FetchedBoard? {
        guard let location = await share.orgRecordLocation(orgId: orgId) else { return nil }
        let recordID = CKRecord.ID(recordName: Self.recordName(orgId), zoneID: location.rootID.zoneID)
        do {
            let record = try await location.database.record(for: recordID)
            let board = WorkoutBoard.decode(from: record["entries"] as? String)
            return FetchedBoard(record: record, board: board, database: location.database)
        } catch let error as CKError where error.code == .unknownItem {
            let record = CKRecord(recordType: CloudKitShareService.RecordType.workoutBoard, recordID: recordID)
            // The parent reference alone puts the record on the org share.
            record.parent = CKRecord.Reference(recordID: location.rootID, action: .none)
            record["orgId"] = orgId.uuidString as CKRecordValue
            return FetchedBoard(record: record, board: WorkoutBoard(), database: location.database)
        } catch {
            Self.log.notice("Workout board fetch failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Fetch, change, save — and once more on a conflict, since another organizer may have sent one meanwhile.
    private func updateBoard(orgId: UUID, change: (WorkoutBoard) -> WorkoutBoard) async -> Bool {
        for attempt in 0..<2 {
            guard let fetched = await fetchBoard(orgId: orgId) else {
                lastError = "Couldn't reach this unit. Check your connection and iCloud."
                return false
            }
            let updated = change(fetched.board)
            guard updated != fetched.board else { return true }
            fetched.record["entries"] = updated.encodedJSON as CKRecordValue?
            fetched.record["updatedAt"] = Date() as CKRecordValue
            do {
                _ = try await fetched.database.save(fetched.record)
                lastError = nil
                return true
            } catch let error as CKError where error.code == .serverRecordChanged && attempt == 0 {
                continue
            } catch {
                lastError = "Couldn't update the unit's workouts: \(error.localizedDescription)"
                return false
            }
        }
        return false
    }
}
