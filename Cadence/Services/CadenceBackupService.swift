import CloudKit
import CryptoKit
import Foundation
import OSLog
import SwiftData

/// Lite history backup, kept in Cadence's private iCloud storage (CloudKit private database — not
/// iCloud Drive, so it never shows up as an editable file). One sealed archive per Apple ID:
/// runs (no GPS, splits or HR samples) with their exertion numbers and workout plan and results,
/// fitness tests, and saved workouts.
///
/// - **Health data stays on this iPhone** (heart-rate samples, average heart rate, HRV, sleep, VO2 max,
///   body mass, energy), except each run's peak heart rate, which backs up with its exertion log
///   (author decision 2026-12-10: personal data stays on the phone or in the user's own iCloud).
///   Scores, ratings and strain indices back up.
///
/// - **Sealed**: compressed JSON + HMAC-SHA256 bound to the iCloud account. Any edit, or a copy
///   from someone else's account, fails the check and is ignored.
/// - **Always restores**: every launch adds whatever the backup has that this iPhone doesn't.
/// - **Never shrinks by accident**: writes merge with the stored archive; a run leaves the backup
///   only when it was deleted on an iPhone that had it.
/// - Restored runs are flagged and never uploaded or posted to friends or units again.
/// - The spreadsheet is export-only (read by people, never by the app).
@MainActor
final class CadenceBackupService: ObservableObject {
    static let shared = CadenceBackupService()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Backup")
    private static let lastBackupKey = "cadenceBackup.lastWrittenAt"
    /// Digest of this iPhone's own rows at its last save. Unchanged → no iCloud traffic at all.
    private static let localDigestKey = "cadenceBackup.localDigest"
    /// Change tag of the iCloud record this iPhone last saved or restored. Unchanged → nothing to download.
    private static let seenTagKey = "cadenceBackup.seenChangeTag"
    private static let writtenRunIDsKey = "cadenceBackup.writtenRunIDs"
    private static let writtenTestIDsKey = "cadenceBackup.writtenTestIDs"
    private static let writtenWorkoutIDsKey = "cadenceBackup.writtenWorkoutIDs"

    @Published private(set) var lastBackupAt: Date? = UserDefaults.standard.object(forKey: lastBackupKey) as? Date
    @Published private(set) var isWorking = false

    private let store = BackupStore()
    /// On during Delete Account, so a background save can't put the backup back.
    private var writesPaused = false

    struct RestoreSummary: Equatable {
        var runs = 0
        var fitnessTests = 0
        var savedWorkouts = 0
        var isEmpty: Bool { runs == 0 && fitnessTests == 0 && savedWorkouts == 0 }
    }

    enum BackupError: LocalizedError {
        case unavailable, noBackup, sealBroken, newerVersion
        var errorDescription: String? {
            switch self {
            case .unavailable: "iCloud isn't available. Sign in to iCloud in Settings."
            case .noBackup: "No Cadence backup found in iCloud."
            case .sealBroken: "The backup in iCloud couldn't be verified, so it wasn't restored."
            case .newerVersion: "This backup was made by a newer version of Cadence. Update Cadence to restore it."
            }
        }
    }

    // MARK: - Public flow

    /// Launch: add anything in the backup this iPhone doesn't have. Silent. One small request when
    /// the record is the one this iPhone last saved or restored.
    func restoreOnLaunch(context: ModelContext) async {
        guard owner(in: context) != nil else { return }
        do {
            if let seen = UserDefaults.standard.string(forKey: Self.seenTagKey),
               try await store.currentChangeTag() == seen {
                return
            }
            let summary = try await restore(context: context)
            if !summary.isEmpty {
                Self.log.info("restored \(summary.runs) runs, \(summary.fitnessTests) tests, \(summary.savedWorkouts) workouts")
            }
        } catch {
            Self.log.notice("launch restore skipped: \(String(describing: error), privacy: .public)")
        }
    }

    /// Adds runs and tests from the backup that aren't on this iPhone. Never overwrites or removes.
    @discardableResult
    func restore(context: ModelContext) async throws -> RestoreSummary {
        isWorking = true
        defer { isWorking = false }
        guard let loaded = try await loadArchive() else { throw BackupError.noBackup }
        let summary = apply(loaded.archive, context: context)
        UserDefaults.standard.set(loaded.changeTag, forKey: Self.seenTagKey)
        return summary
    }

    /// Background / Back Up Now. Does nothing (no network) when this iPhone's rows haven't changed
    /// since its last save; otherwise merges with the stored archive and saves.
    @discardableResult
    func writeBackup(context: ModelContext, force: Bool = false) async -> Bool {
        guard !writesPaused, let me = owner(in: context) else { return false }
        let defaults = UserDefaults.standard
        let written = Self.writtenIDs(defaults)
        let local = BackupArchive(
            savedAt: .distantPast,
            runs: Self.ownRuns(of: me.id, in: context).map(BackupArchive.Run.init),
            fitnessTests: Self.allTests(in: context).map(BackupArchive.Test.init),
            savedWorkouts: Self.allWorkouts(in: context).map(BackupArchive.Workout.init)
        )
        // Nothing here and nothing this iPhone ever saved: leave iCloud alone.
        guard !local.isEmpty || !written.isEmpty else {
            return false
        }
        let localDigest = local.digest
        if !force, localDigest == defaults.string(forKey: Self.localDigestKey) {
            return true
        }

        isWorking = true
        defer { isWorking = false }

        let existing: BackupArchive?
        do {
            existing = try await loadArchive()?.archive
        } catch BackupError.sealBroken {
            existing = nil   // Edited outside Cadence: this iPhone's verified history replaces it.
        } catch {
            // Offline, iCloud off, or a newer app's archive: writing now could lose rows.
            Self.log.notice("backup write skipped: \(String(describing: error), privacy: .public)")
            return false
        }

        // Keep rows this iPhone never had; drop only the ones it had and has since deleted.
        var merged = local.merged(with: existing ?? .empty, written: written)
        merged.savedAt = .now

        do {
            let binding = try await store.accountBinding()
            let sealed = try BackupSeal.seal(merged, binding: binding)
            // Delete Account may have started during the awaits above.
            guard !writesPaused else { return false }
            let tag = try await store.save(sealed)
            Self.saveWrittenIDs(written.adding(local), defaults)
            defaults.set(localDigest, forKey: Self.localDigestKey)
            defaults.set(tag, forKey: Self.seenTagKey)
            let now = Date()
            defaults.set(now, forKey: Self.lastBackupKey)
            lastBackupAt = now
            return true
        } catch {
            Self.log.error("backup save failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Delete Account. Permanent. False when iCloud couldn't confirm it.
    func deleteBackup() async -> Bool {
        do {
            try await store.delete()
        } catch {
            Self.log.error("backup delete failed: \(String(describing: error), privacy: .public)")
            return false
        }
        forgetThisDevice()
        return true
    }

    func pauseWrites() { writesPaused = true }
    func resumeWrites() { writesPaused = false }

    /// After the backup is deleted or this iPhone is wiped: it no longer "had" those runs, so the next
    /// write must not treat them as deleted here, nor skip because nothing changed.
    func forgetThisDevice() {
        let defaults = UserDefaults.standard
        for key in [
            Self.writtenRunIDsKey, Self.writtenTestIDsKey, Self.writtenWorkoutIDsKey,
            Self.localDigestKey, Self.seenTagKey, Self.lastBackupKey
        ] {
            defaults.removeObject(forKey: key)
        }
        lastBackupAt = nil
    }

    // MARK: - Spreadsheet (export only)

    func exportSpreadsheet(context: ModelContext) -> URL? {
        guard let me = owner(in: context) else { return nil }
        let runs = Self.ownRuns(of: me.id, in: context, summaryOnly: false)
        let tests = Self.allTests(in: context)
        guard !runs.isEmpty || !tests.isEmpty else { return nil }
        let data = BackupSpreadsheet.workbook(runs: runs, tests: tests)
        let stamp = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Cadence History \(stamp).xlsx")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - Internals

    private func loadArchive() async throws -> (archive: BackupArchive, changeTag: String?)? {
        guard let stored = try await store.load() else { return nil }
        let binding = try await store.accountBinding()
        do {
            return (try BackupSeal.open(stored.sealed, binding: binding), stored.changeTag)
        } catch BackupSeal.SealError.unsupportedVersion {
            throw BackupError.newerVersion
        } catch BackupSeal.SealError.malformed, BackupSeal.SealError.badSignature {
            Self.log.error("backup seal check failed")
            throw BackupError.sealBroken
        }
        // Anything else (signed but undecodable) propagates: never treated as replaceable.
    }

    private func owner(in context: ModelContext) -> UserProfile? {
        let profiles = (try? context.fetch(FetchDescriptor<UserProfile>())) ?? []
        return profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
    }

    /// The owner's finished runs, oldest first (legacy runs with no owner included). `summaryOnly`
    /// skips the route, splits, heart-rate samples and interval events, which the backup doesn't
    /// carry and which are most of a run's size; anything that reads them still loads them on access.
    private static func ownRuns(of ownerID: UUID, in context: ModelContext, summaryOnly: Bool = true) -> [RunSession] {
        let owner: UUID? = ownerID
        let mine = #Predicate<RunSession> { run in
            run.endedAt != nil && (run.ownerUserID == nil || run.ownerUserID == owner)
        }
        var descriptor = FetchDescriptor<RunSession>(predicate: mine, sortBy: [SortDescriptor(\.startedAt)])
        if summaryOnly {
            descriptor.propertiesToFetch = RunSession.summaryProperties
        }
        return (try? context.fetch(descriptor)) ?? []
    }

    private static func allTests(in context: ModelContext) -> [FitnessTestLog] {
        (try? context.fetch(FetchDescriptor<FitnessTestLog>(sortBy: [SortDescriptor(\.testedAt)]))) ?? []
    }

    /// Saved and imported workouts (a few hundred bytes each; the cap only bounds the fetch).
    private static func allWorkouts(in context: ModelContext) -> [SavedWorkout] {
        var descriptor = FetchDescriptor<SavedWorkout>(sortBy: [SortDescriptor(\.createdAt)])
        descriptor.fetchLimit = 5_000
        return (try? context.fetch(descriptor)) ?? []
    }

    private static func uuidSet(_ strings: [String]?) -> Set<UUID> {
        Set((strings ?? []).compactMap(UUID.init(uuidString:)))
    }

    private static func writtenIDs(_ defaults: UserDefaults) -> BackupWrittenIDs {
        BackupWrittenIDs(
            runs: uuidSet(defaults.stringArray(forKey: writtenRunIDsKey)),
            tests: uuidSet(defaults.stringArray(forKey: writtenTestIDsKey)),
            workouts: uuidSet(defaults.stringArray(forKey: writtenWorkoutIDsKey))
        )
    }

    private static func saveWrittenIDs(_ ids: BackupWrittenIDs, _ defaults: UserDefaults) {
        defaults.set(ids.runs.map(\.uuidString), forKey: writtenRunIDsKey)
        defaults.set(ids.tests.map(\.uuidString), forKey: writtenTestIDsKey)
        defaults.set(ids.workouts.map(\.uuidString), forKey: writtenWorkoutIDsKey)
    }

    private func apply(_ archive: BackupArchive, context: ModelContext) -> RestoreSummary {
        let profile = owner(in: context)
        let haveRuns = Set(((try? context.fetch(RunSession.idsOnly)) ?? []).map(\.id))
        let haveTests = Set(Self.allTests(in: context).map(\.id))
        let newRuns = Set(archive.runs.map(\.id)).subtracting(haveRuns)
        let newTests = Set(archive.fitnessTests.map(\.id)).subtracting(haveTests)
        let haveWorkouts = Set(Self.allWorkouts(in: context).map(\.id))

        var summary = RestoreSummary()
        for run in archive.runs where newRuns.contains(run.id) {
            context.insert(run.makeSession(owner: profile?.id))
            summary.runs += 1
        }
        for test in archive.fitnessTests where newTests.contains(test.id) {
            context.insert(test.makeLog())
            summary.fitnessTests += 1
        }
        for workout in archive.savedWorkouts ?? [] where !haveWorkouts.contains(workout.id) {
            context.insert(workout.makeSavedWorkout())
            summary.savedWorkouts += 1
        }
        guard !summary.isEmpty else { return summary }
        try? context.save()
        if summary.runs > 0 {
            if let profile { Self.replayStrainModel(context: context, profile: profile) }
            WidgetSnapshotPublisher.publishRunStats(context: context)
        }
        return summary
    }

    /// Rebuilds the strain model by replaying every logged run oldest → newest through the same
    /// pipeline the Exertion log uses (ExertionPipeline), then saves the organizer snapshot.
    static func replayStrainModel(context: ModelContext, profile: UserProfile) {
        // Light fetch: older logs without a saved average fault their samples in on demand.
        let runs = ownRuns(of: profile.id, in: context)
        let records = ExertionHistory.records(from: runs, excluding: nil, ownerID: profile.id)
        guard records.contains(where: \.isRated) else { return }
        let memory = ExertionPipeline.replay(records, profile: ExertionHistory.profile(profile))
        CompoundingStrainEngine.saveModel(ExertionPipeline.driftSnapshot(memory), userKey: profile.id.uuidString)
    }
}

// MARK: - Seal

/// `CADENCE1.<base64url zlib JSON>.<base64url HMAC-SHA256>`. The MAC key is derived from an app key
/// and the iCloud account, so an edited archive — or one copied from another Apple ID — won't open.
/// A determined attacker who extracts the app key could still forge one; restored runs are never
/// shared, so the most a forgery can change is that person's own private history.
enum BackupSeal {
    enum SealError: Error { case malformed, badSignature, unsupportedVersion }

    private static let prefix = "CADENCE1"

    // The app's signing key is left out of the public source.
    #error("Add your own 32-byte values to keyA and keyB, then delete this line.")
    private static let keyA: [UInt8] = []
    private static let keyB: [UInt8] = []

    private static func key(binding: String) -> SymmetricKey {
        let master = SymmetricKey(data: zip(keyA, keyB).map { $0 ^ $1 })
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: master,
            salt: Data("cadence.history.v1".utf8),
            info: Data(binding.utf8),
            outputByteCount: 32
        )
    }

    /// Read first, so an archive from a newer app version is recognized even if it no longer decodes.
    private struct Header: Decodable { var version: Int }

    static func seal(_ archive: BackupArchive, binding: String) throws -> String {
        let json = try BackupCoding.encoder.encode(archive)
        let packed = try (json as NSData).compressed(using: .zlib) as Data
        let body = Base64URL.encode(packed)
        let mac = HMAC<SHA256>.authenticationCode(for: Data((prefix + "." + body).utf8), using: key(binding: binding))
        return prefix + "." + body + "." + Base64URL.encode(Data(mac))
    }

    static func open(_ sealed: String, binding: String) throws -> BackupArchive {
        let parts = sealed.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == prefix,
              let packed = Base64URL.decode(String(parts[1])),
              let mac = Base64URL.decode(String(parts[2])) else { throw SealError.malformed }
        let signed = Data((prefix + "." + parts[1]).utf8)
        guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: signed, using: key(binding: binding)) else {
            throw SealError.badSignature
        }
        let json = try (packed as NSData).decompressed(using: .zlib) as Data
        let version = try BackupCoding.decoder.decode(Header.self, from: json).version
        guard (1...BackupArchive.currentVersion).contains(version) else {
            throw SealError.unsupportedVersion
        }
        return try BackupCoding.decoder.decode(BackupArchive.self, from: json)
    }
}

// MARK: - Storage

/// CloudKit private database in release builds. Delta keeps the archive on the iPhone so demo
/// data can never reach a real account.
@MainActor
private final class BackupStore {
    struct Stored {
        var sealed: String
        var changeTag: String?
    }

    #if CADENCE_DELTA
    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cadence Backup.cadence")
    }

    func accountBinding() async throws -> String { "delta-local" }

    /// No change tags for the local file: launch always reads it (it's small and on disk).
    func currentChangeTag() async throws -> String? { nil }

    func load() async throws -> Stored? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return Stored(sealed: String(decoding: data, as: UTF8.self), changeTag: nil)
    }

    func save(_ sealed: String) async throws -> String? {
        try Data(sealed.utf8).write(to: fileURL, options: .atomic)
        return nil
    }

    func delete() async throws {
        try? FileManager.default.removeItem(at: fileURL)
    }
    #else
    private static let recordType = "CDHistoryBackup"
    private static let recordName = "history-backup"
    private static let archiveField = "archive"
    private static let savedAtField = "savedAt"

    private let container = CKContainer(identifier: CloudKitCommunityBackend.containerIdentifier)
    private var database: CKDatabase { container.privateCloudDatabase }
    private var recordID: CKRecord.ID { CKRecord.ID(recordName: Self.recordName) }
    private var cachedBinding: String?
    /// Last full record fetched or saved, so a save right after a load needs no second fetch.
    private var lastRecord: CKRecord?

    private func requireAccount() async throws {
        guard try await container.accountStatus() == .available else {
            throw CadenceBackupService.BackupError.unavailable
        }
    }

    /// Stable per Apple ID within this container.
    func accountBinding() async throws -> String {
        if let cachedBinding { return cachedBinding }
        try await requireAccount()
        let name = try await container.userRecordID().recordName
        cachedBinding = name
        return name
    }

    /// The record's change tag without downloading the archive. Nil when there is no backup.
    func currentChangeTag() async throws -> String? {
        try await requireAccount()
        let results = try await database.records(for: [recordID], desiredKeys: [Self.savedAtField])
        switch results[recordID] {
        case .success(let record):
            return record.recordChangeTag
        case .failure(let error as CKError) where error.code == .unknownItem:
            return nil
        case .failure(let error):
            throw error
        case nil:
            return nil
        }
    }

    func load() async throws -> Stored? {
        try await requireAccount()
        let record: CKRecord
        do {
            record = try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            lastRecord = nil
            return nil
        }
        lastRecord = record
        guard let asset = record[Self.archiveField] as? CKAsset, let url = asset.fileURL,
              let data = try? Data(contentsOf: url) else { return nil }
        return Stored(sealed: String(decoding: data, as: UTF8.self), changeTag: record.recordChangeTag)
    }

    /// Saves over the record from the last `load()` (or a new one). Returns the new change tag.
    func save(_ sealed: String) async throws -> String? {
        try await requireAccount()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString).cadence")
        try Data(sealed.utf8).write(to: file, options: .atomic)
        defer { try? FileManager.default.removeItem(at: file) }
        let record = lastRecord ?? CKRecord(recordType: Self.recordType, recordID: recordID)
        record[Self.archiveField] = CKAsset(fileURL: file)
        record[Self.savedAtField] = Date() as NSDate
        do {
            let saved = try await database.save(record)
            lastRecord = saved
            return saved.recordChangeTag
        } catch {
            // Changed elsewhere since the load: the caller merges again on the next save.
            lastRecord = nil
            throw error
        }
    }

    func delete() async throws {
        try await requireAccount()
        lastRecord = nil
        do {
            _ = try await database.deleteRecord(withID: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return
        }
    }
    #endif
}

// MARK: - Spreadsheet export

/// Three sheets for people to read, styled like the Cadence evidence log. Never read back.
enum BackupSpreadsheet {
    private typealias C = XLSXWorkbook.Cell
    private static let mileMeters = 1609.34

    static func workbook(runs: [RunSession], tests: [FitnessTestLog]) -> Data {
        let runSheet = XLSXWorkbook.Sheet(
            name: "Runs",
            headers: ["Date", "Type", "Distance (mi)", "Time", "Pace (/mi)", "Feels Like (°F)",
                      "Humidity (%)", "Exertion Rating", "Run ID"],
            columnWidths: [24, 24, 15, 12, 12, 17, 15, 16, 40],
            rows: runs.map(runRow)
        )
        let exertionSheet = XLSXWorkbook.Sheet(
            name: "Exertion",
            headers: ["Date", "Run ID", "Effort (1-5)", "Breathing (1-5)", "Muscle Fatigue (1-5)", "Avg HR",
                      "HR Intensity", "Resting HR", "Max HR", "Active Energy (kcal)", "Body Mass (kg)", "VO2 Max",
                      "Cost Index", "Output Index", "Heat Multiplier", "Standard Baseline", "Personal Baseline",
                      "Cost Residual", "Objective Residual", "Strain Tier", "Recovery", "Counts Toward History",
                      "Heat Level", "Heat Factors", "Pre-run Heat", "Check-in", "Symptoms"],
            columnWidths: [24, 40] + Array(repeating: 16, count: 20) + [12, 40, 12, 16, 40],
            rows: runs.compactMap(exertionRow)
        )
        let fitnessSheet = XLSXWorkbook.Sheet(
            name: "Fitness Tests",
            headers: ["Date", "Test", "Score", "Rating", "Pull-ups", "Plank", "3-Mile Run",
                      "Movement to Contact", "Ammo Can Lifts", "Maneuver Under Fire", "Other Events", "Notes", "Test ID"],
            columnWidths: [14, 14, 10, 16, 12, 12, 13, 22, 17, 22, 40, 32, 40],
            rows: tests.map(fitnessRow)
        )
        return XLSXWorkbook.data(sheets: [runSheet, exertionSheet, fitnessSheet])
    }

    private static func num(_ v: Double?, _ style: XLSXWorkbook.CellStyle = .plain) -> C {
        guard let v, v.isFinite else { return .empty }
        return .number(v, style)
    }

    private static func dateCell(_ d: Date, _ style: XLSXWorkbook.CellStyle = .dateTime) -> C {
        .number(XLSXWorkbook.serial(from: d), style)
    }

    private static func dayFraction(_ seconds: TimeInterval?, _ style: XLSXWorkbook.CellStyle = .duration) -> C {
        guard let seconds, seconds.isFinite, seconds > 0 else { return .empty }
        return .number(seconds / 86_400, style)
    }

    static func typeLabel(for run: RunSession) -> String {
        let base = run.isQuickRunSession ? "Quick Run" : run.runMode.displayName
        return run.treadmillMode ? base + " · Treadmill" : base
    }

    private static func runRow(_ run: RunSession) -> [C] {
        let e = run.effortRating
        let miles = run.distanceMeters / mileMeters
        let pace = run.averagePaceSecondsPerMile ?? (miles > 0.01 ? run.durationSeconds / miles : nil)
        return [
            dateCell(run.startedAt),
            .text(typeLabel(for: run)),
            .number(miles, .twoDecimals),
            dayFraction(run.durationSeconds),
            dayFraction(pace, .pace),
            num(e?.feelsLikeF.map { $0.rounded() }, .integer),
            num(e?.humidity.map(Double.init), .integer),
            num(e?.computedScore.map(ExertionScoreCalculator.normalizeScore)),
            .text(run.id.uuidString)
        ]
    }

    private static func exertionRow(_ run: RunSession) -> [C]? {
        let e = run.effortRating
        let hk = run.healthKitMetrics
        guard e != nil || hk != nil else { return nil }
        let avgHR = e?.averageHeartRateBPM.map(Double.init) ?? hk?.averageHeartRateBPM ?? run.averageHeartRateBPM.map(Double.init)
        return [
            dateCell(run.startedAt),
            .text(run.id.uuidString),
            num(e.map { Double($0.effortGiven) }, .integer),
            num(e.map { Double($0.shortnessOfBreath) }, .integer),
            num(e.map { Double($0.muscleFatigue) }, .integer),
            num(avgHR.map { $0.rounded() }, .integer),
            num(e?.hrIntensityFraction),
            num(hk?.restingHeartRateBPM),
            num(hk?.maxHeartRateBPM),
            num(hk?.activeEnergyKcal),
            num(hk?.bodyMassKg),
            num(hk?.vo2Max),
            num(e?.costIndex),
            num(e?.outputIndex),
            num(e?.heatMultiplier),
            num(e?.objectiveBaseline),
            num(e?.personalBaseline),
            num(e?.costResidual),
            num(e?.objectiveResidual),
            e?.strainTierRaw.map { .text($0) } ?? .empty,
            e.map { .text($0.isRecoverySession ? "Yes" : "No") } ?? .empty,
            e.map { .text($0.countsTowardExertionHistory ? "Yes" : "No") } ?? .empty,
            heatText(e?.heatHorizonLevel),
            joinedText(e?.heatHorizonFactors?.compactMap { HeatHorizonFactor(rawValue: $0)?.label }),
            heatText(e?.preRunHeatLevel),
            e?.checkInReason.map { .text($0 == CheckInReason.sharpChange.rawValue ? "Sharp change" : "Steady rise") } ?? .empty,
            symptomsText(e?.symptoms)
        ]
    }

    /// nil = not asked or skipped; empty = asked, none applied.
    private static func symptomsText(_ raw: [String]?) -> C {
        guard let raw else { return .empty }
        return raw.isEmpty ? .text("None") : .text(CheckInSymptom.line(CheckInSymptom.decode(raw), separator: "; "))
    }

    private static func heatText(_ raw: Int?) -> C {
        raw.flatMap(HeatHorizonLevel.init(rawValue:)).map { .text($0.label) } ?? .empty
    }

    private static func joinedText(_ items: [String]?) -> C {
        guard let items, !items.isEmpty else { return .empty }
        return .text(items.joined(separator: "; "))
    }

    private static func fitnessRow(_ log: FitnessTestLog) -> [C] {
        let events = log.eventValues
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value == $0.value.rounded() ? String(Int($0.value)) : String($0.value))" }
            .joined(separator: "; ")
        return [
            dateCell(log.testedAt, .date),
            .text(log.testType.displayName),
            .number(Double(log.totalScore), .integer),
            .text(log.classificationRaw),
            num(log.pullUps.map(Double.init), .integer),
            dayFraction(log.plankSeconds),
            dayFraction(log.threeMileRunSeconds),
            dayFraction(log.movementToContactSeconds),
            num(log.ammoCanLifts.map(Double.init), .integer),
            dayFraction(log.maneuverUnderFireSeconds),
            events.isEmpty ? .empty : .text(events),
            log.notes.isEmpty ? .empty : .text(log.notes),
            .text(log.id.uuidString)
        ]
    }
}
