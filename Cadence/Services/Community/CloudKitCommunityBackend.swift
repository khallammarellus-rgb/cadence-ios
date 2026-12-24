import CloudKit
import Foundation

/// CloudKit community transport.
///
/// ## Whose data is this?
/// - **Container** `iCloud.com.semperrun.app` is Cadence’s CloudKit app container (matches App ID; like an app-specific bucket name).
/// - **Contents of the private database** are **the signed-in user’s data**, stored against **their** Apple ID / iCloud quota.
/// - Analogy: not “Cadence corporate iCloud,” and not Files-app Drive folders — structured records the user can delete.
/// - **Profile** and **run summaries** are both user data. Local full workouts (including GPS maps) stay on-device only.
///
/// ## Hard rules
/// - Never write GPS polylines / coordinate arrays to CloudKit.
/// - Delete is best-effort and must not crash or leave the app unusable (local empty → sign-in).
@MainActor
final class CloudKitCommunityBackend: CommunityBackend {
    static let shared = CloudKitCommunityBackend()

    /// Must match App ID reverse-DNS (`com.semperrun.app`). Cadence brand is independent of this string.
    static let containerIdentifier = "iCloud.com.semperrun.app"

    /// Record types (Development schema is created on first save).
    enum RecordType {
        static let profile = "CDProfile"
        static let runSummary = "CDRunSummary"
    }

    let transportName = "cloudkit"

    private let container: CKContainer
    private var privateDB: CKDatabase { container.privateCloudDatabase }

    private(set) var accountStatus: CKAccountStatus = .couldNotDetermine
    private(set) var isAvailable: Bool = false
    private(set) var lastAvailabilityMessage: String?

    private init() {
        container = CKContainer(identifier: Self.containerIdentifier)
    }

    func refreshAvailability() async {
        guard CommunityPreferences.preferICloudSync else {
            isAvailable = false
            lastAvailabilityMessage = "iCloud sync is turned off in Cadence."
            return
        }
        do {
            let status = try await container.accountStatus()
            accountStatus = status
            switch status {
            case .available:
                isAvailable = true
                lastAvailabilityMessage = nil
            case .noAccount:
                isAvailable = false
                lastAvailabilityMessage = "Sign in to iCloud in Settings to sync community data."
            case .restricted:
                isAvailable = false
                lastAvailabilityMessage = "iCloud is restricted on this device."
            case .couldNotDetermine:
                isAvailable = false
                lastAvailabilityMessage = "Could not determine iCloud status."
            case .temporarilyUnavailable:
                isAvailable = false
                lastAvailabilityMessage = "iCloud is temporarily unavailable."
            @unknown default:
                isAvailable = false
                lastAvailabilityMessage = "iCloud is unavailable."
            }
        } catch {
            isAvailable = false
            accountStatus = .couldNotDetermine
            lastAvailabilityMessage = error.localizedDescription
        }
    }

    // MARK: - Profile

    func upsertProfile(
        appleUserId: String,
        username: String,
        displayName: String,
        userType: String,
        serviceBranch: String?,
        discoverable: Bool
    ) async throws {
        try requireAvailable()
        let recordID = CKRecord.ID(recordName: "profile-\(sanitizeRecordName(appleUserId))")
        let record = try await fetchOrCreate(recordID: recordID, type: RecordType.profile)
        record["appleUserId"] = appleUserId as CKRecordValue
        record["username"] = username as CKRecordValue
        record["displayName"] = displayName as CKRecordValue
        record["userType"] = userType as CKRecordValue
        if let serviceBranch, !serviceBranch.isEmpty {
            record["serviceBranch"] = serviceBranch as CKRecordValue
        }
        record["discoverable"] = discoverable as CKRecordValue
        record["shareAllSummariesWithFriends"] = CommunityPreferences.shareAllSummariesWithFriends as CKRecordValue
        record["updatedAt"] = Date() as CKRecordValue
        _ = try await privateDB.save(record)
    }

    /// Fetch this Apple user's private Cadence profile card, if one was ever saved.
    /// Used to distinguish **returning** users (skip questionnaire) from **new** Apple IDs (full onboarding).
    func fetchProfile(appleUserId: String) async -> CloudKitStoredProfile? {
        await refreshAvailability()
        guard isAvailable else { return nil }
        let recordID = CKRecord.ID(recordName: "profile-\(sanitizeRecordName(appleUserId))")
        do {
            let record = try await privateDB.record(for: recordID)
            let username = record["username"] as? String ?? ""
            let displayName = record["displayName"] as? String ?? ""
            guard !username.isEmpty || !displayName.isEmpty else { return nil }
            return CloudKitStoredProfile(
                username: username,
                displayName: displayName.isEmpty ? username : displayName,
                userTypeRaw: record["userType"] as? String,
                serviceBranchRaw: record["serviceBranch"] as? String,
                discoverable: (record["discoverable"] as? Bool) ?? true
            )
        } catch {
            return nil
        }
    }

    // MARK: - Run summary (no GPS)

    func uploadRunSummary(_ summary: CommunityRunSummary) async throws {
        try requireAvailable()
        // Record name is stable per local run id so re-uploads overwrite.
        let recordID = CKRecord.ID(recordName: "run-\(summary.localRunId.uuidString)")
        let record = try await fetchOrCreate(recordID: recordID, type: RecordType.runSummary)

        record["localRunId"] = summary.localRunId.uuidString as CKRecordValue
        record["distanceMeters"] = summary.distanceMeters as CKRecordValue
        record["durationSeconds"] = summary.durationSeconds as CKRecordValue
        if let pace = summary.paceSecondsPerMile {
            record["paceSecondsPerMile"] = pace as CKRecordValue
        }
        record["runMode"] = summary.runMode as CKRecordValue
        record["startedAt"] = summary.startedAt as CKRecordValue
        if let v = summary.exertionScore { record["exertionScore"] = v as CKRecordValue }
        if let v = summary.costIndex { record["costIndex"] = v as CKRecordValue }
        if let v = summary.outputIndex { record["outputIndex"] = v as CKRecordValue }
        if let v = summary.heatMultiplier { record["heatMultiplier"] = v as CKRecordValue }
        if let v = summary.objectiveBaseline { record["objectiveBaseline"] = v as CKRecordValue }
        if let v = summary.strainTier { record["strainTier"] = v as CKRecordValue }
        if let v = summary.isRecovery { record["isRecovery"] = v as CKRecordValue }
        if let v = summary.countsTowardHistory { record["countsTowardHistory"] = v as CKRecordValue }
        if let v = summary.strainPlainLanguage { record["strainPlainLanguage"] = v as CKRecordValue }
        if let v = summary.costResidual { record["costResidual"] = v as CKRecordValue }
        record["shareWithFriends"] = CommunityPreferences.shareAllSummariesWithFriends as CKRecordValue
        // Explicit: never attach coordinates / route blobs.
        record["routeIncluded"] = false as CKRecordValue

        _ = try await privateDB.save(record)
    }

    // MARK: - Delete (safe)

    /// Deletes this user’s private community records. Failures are collected; the caller offers a retry.
    /// Org activity posted into organizers' zones must be deleted before this runs
    /// (`CloudKitShareService.deleteMyOrgActivity(orgIds:purgeOwnedOrgs: true)`, from Profile's
    /// Delete Account, which also clears members' runs from orgs we organize): `stopAllShares`
    /// leaves those zones, and the org list comes from SwiftData, which this type can't see.
    func deleteUserCommunityData() async -> CommunityDeleteResult {
        var deleted = 0
        var errors: [String] = []

        // The account itself, not `isAvailable`, which is also false when the user turned sync off.
        guard (try? await container.accountStatus()) == .available else {
            return CommunityDeleteResult(deletedPrivateRecords: 0, errors: ["iCloud account unavailable"])
        }

        for type in [RecordType.profile, RecordType.runSummary] {
            do {
                let n = try await deleteAll(ofType: type)
                deleted += n
            } catch {
                errors.append("\(type): \(error.localizedDescription)")
            }
        }
        let shareErrors = await CloudKitShareService.shared.stopAllShares()
        errors.append(contentsOf: shareErrors)
        return CommunityDeleteResult(deletedPrivateRecords: deleted, errors: errors)
    }

    // MARK: - Internals

    private func requireAvailable() throws {
        guard isAvailable else {
            throw CommunityBackendError.unavailable(lastAvailabilityMessage ?? "iCloud community sync unavailable")
        }
    }

    private func fetchOrCreate(recordID: CKRecord.ID, type: String) async throws -> CKRecord {
        do {
            return try await privateDB.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return CKRecord(recordType: type, recordID: recordID)
        }
    }

    private func deleteAll(ofType type: String) async throws -> Int {
        let query = CKQuery(recordType: type, predicate: NSPredicate(value: true))
        var deleted = 0
        var cursor: CKQueryOperation.Cursor?

        // First page
        let (records, next) = try await privateDB.records(matching: query, desiredKeys: [])
        for (_, result) in records {
            if case .success(let record) = result {
                try await privateDB.deleteRecord(withID: record.recordID)
                deleted += 1
            }
        }
        cursor = next

        while let c = cursor {
            let (more, nextCursor) = try await privateDB.records(continuingMatchFrom: c)
            for (_, result) in more {
                if case .success(let record) = result {
                    try await privateDB.deleteRecord(withID: record.recordID)
                    deleted += 1
                }
            }
            cursor = nextCursor
        }
        return deleted
    }

    /// CloudKit record names must be clean; Apple user ids can include punctuation.
    private func sanitizeRecordName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let scaled = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let s = String(scaled)
        return String(s.prefix(200))
    }
}

enum CommunityBackendError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): message
        }
    }
}

/// Snapshot of a private CloudKit `CDProfile` used for local restore.
struct CloudKitStoredProfile: Equatable, Sendable {
    let username: String
    let displayName: String
    let userTypeRaw: String?
    let serviceBranchRaw: String?
    let discoverable: Bool
}
