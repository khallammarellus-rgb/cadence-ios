import CryptoKit
import Foundation

/// The history backup's archive (`CadenceBackupService`): lite runs, fitness tests and saved workouts, how this
/// iPhone's rows merge with the stored ones, and the coders. Sealing and storage stay in CadenceBackupService.swift.

struct BackupArchive: Codable {
    /// 2 adds saved workouts and each run's workout plan and results. Builds that only know 1 refuse to read a 2
    /// (`BackupError.newerVersion`), so they can't overwrite it and drop what they don't know.
    static let currentVersion = 2
    static let empty = BackupArchive(savedAt: .distantPast, runs: [], fitnessTests: [])

    var version = BackupArchive.currentVersion
    var savedAt: Date
    var runs: [Run]
    var fitnessTests: [Test]
    /// Version 2+.
    var savedWorkouts: [Workout]?

    struct Run: Codable {
        var id: UUID
        var startedAt: Date
        var endedAt: Date
        var distanceMeters: Double
        var durationSeconds: Double
        var paceSecondsPerMile: Double?
        var mode: String
        var treadmill: Bool
        var quickRun: Bool
        var hiitRounds: Int?
        /// Cadence's own ratings, scores and strain indices; heart rate removed except the run's peak.
        var exertion: EffortRatingInputs?
        /// Version 2+: the planned workout (HIIT template or format v2) and what was done (`WorkoutResult`).
        var workout: String?
        var result: String?

        init(_ s: RunSession) {
            id = s.id
            startedAt = s.startedAt
            endedAt = s.endedAt ?? s.startedAt.addingTimeInterval(s.durationSeconds)
            distanceMeters = s.distanceMeters
            durationSeconds = s.durationSeconds
            paceSecondsPerMile = s.averagePaceSecondsPerMile
            mode = s.runModeRaw
            treadmill = s.treadmillMode
            quickRun = s.isQuickRunSession
            hiitRounds = s.hiitRoundsCompleted
            exertion = s.effortRating?.withoutHeartRate
            workout = quickRun ? nil : s.workoutConfigJSON
            result = s.workoutResultJSON
        }

        func makeSession(owner: UUID?) -> RunSession {
            let session = RunSession(
                id: id,
                startedAt: startedAt,
                endedAt: endedAt,
                distanceMeters: distanceMeters,
                durationSeconds: durationSeconds,
                averagePaceSecondsPerMile: paceSecondsPerMile,
                runMode: RunMode(rawValue: mode) ?? .distance,
                gpsEnabled: false,
                treadmillMode: treadmill,
                hiitRoundsCompleted: hiitRounds,
                workoutConfigJSON: quickRun ? #"{"kind":"quickRun"}"# : workout,
                effortRating: exertion,
                ownerUserID: owner,
                workoutResultJSON: result
            )
            session.restoredFromBackup = true
            return session
        }
    }

    /// A saved or imported workout (`SavedWorkout`). The config is its JSON as stored: format v2 or the original
    /// HIIT template.
    struct Workout: Codable {
        var id: UUID
        var title: String
        var createdAt: Date
        var author: String
        var sourceRun: UUID?
        var mode: String
        var config: String
        var sharedFrom: String?

        init(_ w: SavedWorkout) {
            id = w.id
            title = w.title
            createdAt = w.createdAt
            author = w.authorDisplayName
            sourceRun = w.sourceSessionID
            mode = w.modeRaw
            config = w.configJSON
            sharedFrom = w.sharedFromUser
        }

        func makeSavedWorkout() -> SavedWorkout {
            SavedWorkout(
                id: id,
                title: title,
                createdAt: createdAt,
                authorDisplayName: author,
                sourceSessionID: sourceRun,
                mode: RunMode(rawValue: mode) ?? .hiit,
                configJSON: config,
                sharedFromUser: sharedFrom
            )
        }
    }

    struct Test: Codable {
        var id: UUID
        var type: String
        var testedAt: Date
        var editedAt: Date?
        var totalScore: Int
        var rating: String
        var notes: String
        var pullUps: Int?
        var plankSeconds: Double?
        var threeMileRunSeconds: Double?
        var movementToContactSeconds: Double?
        var ammoCanLifts: Int?
        var maneuverUnderFireSeconds: Double?
        var events: [String: Double]

        init(_ t: FitnessTestLog) {
            id = t.id
            type = t.testTypeRaw
            testedAt = t.testedAt
            editedAt = t.editedAt
            totalScore = t.totalScore
            rating = t.classificationRaw
            notes = t.notes
            pullUps = t.pullUps
            plankSeconds = t.plankSeconds
            threeMileRunSeconds = t.threeMileRunSeconds
            movementToContactSeconds = t.movementToContactSeconds
            ammoCanLifts = t.ammoCanLifts
            maneuverUnderFireSeconds = t.maneuverUnderFireSeconds
            events = t.eventValues
        }

        func makeLog() -> FitnessTestLog {
            let log = FitnessTestLog(
                id: id,
                testType: FitnessTestType(rawValue: type) ?? .pft,
                testedAt: testedAt,
                editedAt: editedAt,
                totalScore: totalScore,
                classification: .unqualified,
                notes: notes,
                pullUps: pullUps,
                plankSeconds: plankSeconds,
                threeMileRunSeconds: threeMileRunSeconds,
                movementToContactSeconds: movementToContactSeconds,
                ammoCanLifts: ammoCanLifts,
                maneuverUnderFireSeconds: maneuverUnderFireSeconds,
                eventValues: events
            )
            log.testTypeRaw = type
            log.classificationRaw = rating
            return log
        }
    }

    var isEmpty: Bool {
        runs.isEmpty && fitnessTests.isEmpty && (savedWorkouts ?? []).isEmpty
    }

    /// Stable hash of the rows (not `savedAt`), to tell whether anything changed since the last save.
    var digest: String {
        var rows = self
        rows.savedAt = .distantPast
        let data = (try? BackupCoding.sortedEncoder.encode(rows)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// This iPhone's rows plus the stored rows it never had (`BackupMerge`), oldest first.
    func merged(with stored: BackupArchive, written: BackupWrittenIDs) -> BackupArchive {
        var copy = self
        copy.runs = BackupMerge.rows(local: runs, stored: stored.runs, written: written.runs, id: \.id)
            .sorted { $0.startedAt < $1.startedAt }
        copy.fitnessTests = BackupMerge.rows(local: fitnessTests, stored: stored.fitnessTests, written: written.tests, id: \.id)
            .sorted { $0.testedAt < $1.testedAt }
        copy.savedWorkouts = BackupMerge.rows(
            local: savedWorkouts ?? [], stored: stored.savedWorkouts ?? [], written: written.workouts, id: \.id
        ).sorted { $0.createdAt < $1.createdAt }
        return copy
    }
}

/// Row IDs this iPhone has written to the backup. A written row that's gone locally was deleted here, so the next
/// write drops it instead of bringing it back.
struct BackupWrittenIDs {
    var runs: Set<UUID>
    var tests: Set<UUID>
    var workouts: Set<UUID>

    var isEmpty: Bool { runs.isEmpty && tests.isEmpty && workouts.isEmpty }

    func adding(_ archive: BackupArchive) -> BackupWrittenIDs {
        BackupWrittenIDs(
            runs: runs.union(archive.runs.map(\.id)),
            tests: tests.union(archive.fitnessTests.map(\.id)),
            workouts: workouts.union((archive.savedWorkouts ?? []).map(\.id))
        )
    }
}

extension EffortRatingInputs {
    /// Average heart rate (and the HR intensity derived from it), HRV and sleep stay on this iPhone.
    /// The run's peak heart rate stays in (author decision 2026-12-10).
    var withoutHeartRate: EffortRatingInputs {
        var copy = self
        copy.averageHeartRateBPM = nil
        copy.hrIntensityFraction = nil
        copy.recoveryHRVLow = nil
        copy.recoverySleepShort = nil
        return copy
    }
}

/// Coders built once (the archive is encoded on every save and decoded on every restore).
enum BackupCoding {
    static let encoder = JSONEncoder()
    static let decoder = JSONDecoder()
    static let sortedEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()
}
