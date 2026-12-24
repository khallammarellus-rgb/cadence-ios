import CloudKit
import CryptoKit
import Foundation
import OSLog
import SwiftData

// MARK: - Organizer heat alerts
//
// Members who turn on "Share heat alerts with my organizers" (off by default) send each logged
// run's heat level to the organizer of every org they belong to, sealed so only the organizer can
// read it (OrgHeatSeal). Flow:
//   • Organizer's phone: keeps a key pair in the Keychain (iCloud Keychain carries it to their
//     other phones) and publishes the public key in a `CDOrgHeatKey` record in the org's zone.
//     Up to three keys are kept, one per organizer phone without iCloud Keychain.
//   • Member's phone: after an Exertion log, reads that record, checks the org's owner wrote it
//     (server-set creator and last modifier), and saves a sealed `CDOrgHeat` record per run.
//   • Organizer's phone: on each org sync, opens the alerts from the last 7 days in memory only
//     and prunes alerts older than 14 days from its zone.
// Every logged run is sent (Clear too), so a record's existence says nothing about the level.
// Organizers see their own runs on-device and never publish to themselves.

struct OrgHeatAlert: Identifiable, Equatable {
    var id: String              // record name
    var senderID: String        // CloudKit creator: stable per member
    var name: String
    var level: HeatHorizonLevel
    var occurredAt: Date

    /// Strain or High in the last 72 hours.
    var isAcute: Bool { level >= .strain && Date().timeIntervalSince(occurredAt) < 72 * 3600 }

    fileprivate var rank: (Int, Int, Date) { (isAcute ? 1 : 0, level.rawValue, occurredAt) }
}

@MainActor
final class OrgHeatAlertService: ObservableObject {
    static let shared = OrgHeatAlertService()

    enum RecordType {
        /// A member's sealed alert, child of the org root ("org-heat-<org>-<run>"). Production
        /// schema needs QUERYABLE `orgId`, QUERYABLE + SORTABLE `occurredAt` and QUERYABLE
        /// `recordName` indexes.
        static let alert = "CDOrgHeat"
        /// The org owner's public keys ("org-heat-key-<org>"), written by the owner only.
        static let keys = "CDOrgHeatKey"
    }

    /// Per org this user organizes: each member's most relevant alert in the last 7 days
    /// (acute first). Decrypted on this phone, held in memory only.
    @Published private(set) var alertsByOrg: [UUID: [OrgHeatAlert]] = [:]

    private static let log = Logger(subsystem: "com.cadence.app", category: "OrgHeat")
    private static let alertWindow: TimeInterval = 7 * 86_400
    private static let serverRetention: TimeInterval = 14 * 86_400
    private static let pruneInterval: TimeInterval = 86_400
    private static let publishedKey = OrgHeatDefaults.published
    private static let prunedAtPrefix = OrgHeatDefaults.prunedAtPrefix
    private static let alertPrefix = "org-heat-"
    private static let keyRecordPrefix = "org-heat-key-"

    private var shares: CloudKitShareService { CloudKitShareService.shared }

    private init() {}

    func alerts(for orgId: UUID) -> [OrgHeatAlert] {
        alertsByOrg[orgId] ?? []
    }

    // MARK: Member

    /// After an Exertion log is saved (RunSummaryUploader.upload).
    func publish(for session: RunSession) async {
        await publish(sessions: [session])
    }

    /// On each org sync: share recent logged runs not yet shared (sharing just turned on, or the
    /// organizer's key arrived later), or take everything down when sharing is off. `runs` is read
    /// only while sharing is on, so the default (off) costs no fetch.
    func syncAsMember(runs: @autoclosure () -> [RunSession], orgIds: [UUID]) async {
        #if !CADENCE_DELTA
        guard CommunityPreferences.shareHeatAlertsWithOrganizers else {
            // Off (the default): sweep once per install, then only after something was posted.
            guard !UserDefaults.standard.bool(forKey: OrgHeatDefaults.clean) else { return }
            if await withdrawAll(orgIds: orgIds) {
                UserDefaults.standard.set(true, forKey: OrgHeatDefaults.clean)
            }
            return
        }
        UserDefaults.standard.set(false, forKey: OrgHeatDefaults.clean)
        let cutoff = Date().addingTimeInterval(-Self.alertWindow)
        let published = Set(publishedNames())
        let fresh = runs().filter { run in
            (run.endedAt ?? run.startedAt) >= cutoff && !Self.isShared(run.id, to: orgIds, published: published)
        }
        await publish(sessions: fresh)
        #endif
    }

    private func publish(sessions: [RunSession]) async {
        #if !CADENCE_DELTA
        guard CommunityPreferences.shareHeatAlertsWithOrganizers,
              let context = sessions.first?.modelContext else { return }
        // Copy values up front: the loop awaits, and a run may be deleted meanwhile.
        let posts = sessions.compactMap(HeatPost.init(session:))
        guard !posts.isEmpty else { return }
        let actorName = RunSummaryUploader.shared.orgActorName(context: context)
        for orgId in OrganizationRepository.shared.myOrganizationIDs(in: context) {
            guard let zone = await shares.orgZone(orgId: orgId), !zone.isOwned,
                  let keys = await ownerKeys(orgId: orgId, in: zone) else { continue }
            let records = sealedRecords(posts, orgId: orgId, actorName: actorName, keys: keys, zone: zone)
            // Sharing can be turned off while this loop awaits.
            guard CommunityPreferences.shareHeatAlertsWithOrganizers else { return }
            await save(records, in: zone.database)
        }
        #endif
    }

    private func sealedRecords(
        _ posts: [HeatPost],
        orgId: UUID,
        actorName: String,
        keys: [OrgHeatRecipientKey],
        zone: CloudKitShareService.OrgZone
    ) -> [CKRecord] {
        posts.compactMap { sealedRecord($0, orgId: orgId, actorName: actorName, keys: keys, zone: zone) }
    }

    private func sealedRecord(
        _ post: HeatPost,
        orgId: UUID,
        actorName: String,
        keys: [OrgHeatRecipientKey],
        zone: CloudKitShareService.OrgZone
    ) -> CKRecord? {
        let payload = OrgHeatAlertPayload(
            orgId: orgId, runId: post.runId, actorName: actorName,
            occurredAt: post.endedAt, level: post.level
        )
        guard let sealed = try? OrgHeatSeal.seal(payload, to: keys) else { return nil }
        let id = CKRecord.ID(recordName: Self.alertName(orgId: orgId, runId: post.runId), zoneID: zone.zoneID)
        let record = CKRecord(recordType: RecordType.alert, recordID: id)
        // The parent reference alone puts the record on the org share.
        record.parent = CKRecord.Reference(recordID: zone.rootID, action: .none)
        record["orgId"] = orgId.uuidString as CKRecordValue
        record["occurredAt"] = post.endedAt as CKRecordValue
        record["sealed"] = sealed as CKRecordValue
        return record
    }

    /// The organizer keys, only when the org's owner wrote the record (creator and last modifier
    /// are set by the server). Anything else, including a record another member edited: none.
    private func ownerKeys(orgId: UUID, in zone: CloudKitShareService.OrgZone) async -> [OrgHeatRecipientKey]? {
        let id = CKRecord.ID(recordName: Self.keyRecordPrefix + orgId.uuidString, zoneID: zone.zoneID)
        let owner = zone.zoneID.ownerName
        guard let record = try? await zone.database.record(for: id),
              record.recordType == RecordType.keys,
              record.creatorUserRecordID?.recordName == owner,
              record.lastModifiedUserRecordID?.recordName == owner else { return nil }
        let keys = OrgHeatSeal.decodeKeys(record["keys"] as? String)
        return keys.isEmpty ? nil : keys
    }

    private func save(_ records: [CKRecord], in database: CKDatabase) async {
        guard !records.isEmpty else { return }
        do {
            let results = try await database.modifyRecords(saving: records, deleting: [], savePolicy: .allKeys, atomically: false)
            var saved: [String] = []
            for (id, result) in results.saveResults {
                if case .success = result { saved.append(id.recordName) }
            }
            rememberPublished(saved)
            if !saved.isEmpty { UserDefaults.standard.set(false, forKey: OrgHeatDefaults.clean) }
        } catch {
            Self.log.notice("heat alert save failed — \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Organizer

    /// On each org sync, for orgs this user owns: publish this phone's key, prune, read alerts.
    func syncAsOrganizer(orgId: UUID) async {
        #if !CADENCE_DELTA
        guard let zone = await shares.orgZone(orgId: orgId), zone.isOwned,
              let key = OrgHeatKeychain.loadOrCreate() else { return }
        await publishKey(key.publicKey.rawRepresentation, orgId: orgId, in: zone)
        await prune(orgId: orgId, in: zone)
        await refresh(orgId: orgId, in: zone, key: key)
        #endif
    }

    /// Members can write anywhere in the org share, so only a list this account wrote is kept:
    /// a record another member last edited starts over with this phone's key alone, and one another
    /// member created is deleted and recreated (members trust only owner-created records).
    private func publishKey(_ publicKey: Data, orgId: UUID, in zone: CloudKitShareService.OrgZone) async {
        // Our own records read as `__defaultOwner__` here or as our real user record name; without
        // that name a record can't be told apart from another member's, so leave it for next sync.
        guard let me = await shares.userRecordNameForOrgs() else { return }
        let isMe = { (user: CKRecord.ID?) in user.map { [CKCurrentUserDefaultName, me].contains($0.recordName) } }
        let id = CKRecord.ID(recordName: Self.keyRecordPrefix + orgId.uuidString, zoneID: zone.zoneID)
        var record: CKRecord
        do {
            record = try await zone.database.record(for: id)
            if isMe(record.creatorUserRecordID) != true {
                await delete([id], in: zone.database)
                record = CKRecord(recordType: RecordType.keys, recordID: id)
            }
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: RecordType.keys, recordID: id)
        } catch {
            return
        }
        let ownerWrote = isMe(record.lastModifiedUserRecordID) ?? true
        let current = ownerWrote ? OrgHeatSeal.decodeKeys(record["keys"] as? String) : []
        let mine = OrgHeatSeal.keyID(publicKey)
        guard !ownerWrote || !current.contains(where: { $0.keyID == mine }) else { return }
        record.parent = CKRecord.Reference(recordID: zone.rootID, action: .none)
        record["orgId"] = orgId.uuidString as CKRecordValue
        record["keys"] = OrgHeatSeal.encodeKeys(current + [OrgHeatRecipientKey(publicKey: publicKey, addedAt: Date())]) as CKRecordValue
        do {
            _ = try await zone.database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys, atomically: true)
        } catch {
            Self.log.notice("heat key publish failed — \(error.localizedDescription, privacy: .public)")
        }
    }

    private func refresh(orgId: UUID, in zone: CloudKitShareService.OrgZone, key: Curve25519.KeyAgreement.PrivateKey) async {
        let since = Date().addingTimeInterval(-Self.alertWindow)
        guard let records = await shares.orgRecords(type: RecordType.alert, orgId: orgId, in: zone, from: since, before: nil) else {
            return   // unreachable: keep what we have
        }
        var bestBySender: [String: OrgHeatAlert] = [:]
        for record in records {
            guard let alert = Self.open(record, orgId: orgId, key: key), alert.level >= .headsUp else { continue }
            if let current = bestBySender[alert.senderID], current.rank >= alert.rank { continue }
            bestBySender[alert.senderID] = alert
        }
        alertsByOrg[orgId] = bestBySender.values.sorted { $0.rank > $1.rank }
    }

    private static func open(_ record: CKRecord, orgId: UUID, key: Curve25519.KeyAgreement.PrivateKey) -> OrgHeatAlert? {
        let name = record.recordID.recordName
        let prefix = alertPrefix + orgId.uuidString + "-"
        guard name.hasPrefix(prefix), let runId = UUID(uuidString: String(name.dropFirst(prefix.count))),
              let sealed = record["sealed"] as? String,
              let payload = try? OrgHeatSeal.open(sealed, with: key, orgId: orgId, runId: runId),
              let level = payload.heatLevel else { return nil }
        // A member's clock can be wrong; a run can't have ended after its record was saved.
        let occurredAt = min(payload.occurredAt, record.creationDate ?? Date())
        let display = String(CommunityIdentity.humanDisplayName(payload.actorName).prefix(60))
        return OrgHeatAlert(
            id: name,
            senderID: record.creatorUserRecordID?.recordName ?? name,
            name: display == "Friend" ? "Member" : display,
            level: level,
            occurredAt: occurredAt
        )
    }

    /// At most daily per org: delete alerts older than 14 days from our zone (members' too; the
    /// zone owner may).
    private func prune(orgId: UUID, in zone: CloudKitShareService.OrgZone) async {
        let key = Self.prunedAtPrefix + orgId.uuidString
        if let last = UserDefaults.standard.object(forKey: key) as? Date,
           Date().timeIntervalSince(last) < Self.pruneInterval { return }
        UserDefaults.standard.set(Date(), forKey: key)
        let cutoff = Date().addingTimeInterval(-Self.serverRetention)
        guard let old = await shares.orgRecords(type: RecordType.alert, orgId: orgId, in: zone, from: nil, before: cutoff) else { return }
        await delete(Self.ids(of: old), in: zone.database)
    }

    // MARK: Withdraw

    /// Sharing turned off: delete what this phone posted, then anything else this account posted
    /// to current orgs (from before a reinstall). False when an org couldn't be checked.
    @discardableResult
    func withdrawAll(orgIds: [UUID]) async -> Bool {
        #if CADENCE_DELTA
        return true
        #else
        await withdraw(names: publishedNames())
        let me = await shares.userRecordNameForOrgs()
        var complete = true
        for orgId in orgIds {
            guard let zone = await shares.orgZone(orgId: orgId) else { complete = false; continue }
            guard !zone.isOwned else { continue }
            guard let records = await shares.orgRecords(type: RecordType.alert, orgId: orgId, in: zone, from: nil, before: nil) else {
                complete = false
                continue
            }
            await delete(myRecordIDs(records, myUserRecordName: me), in: zone.database)
        }
        return complete && publishedNames().isEmpty
        #endif
    }

    /// Runs deleted on this phone: delete their alerts.
    func withdraw(runIDs: [UUID]) async {
        #if !CADENCE_DELTA
        let runs = Set(runIDs.map(\.uuidString))
        await withdraw(names: publishedNames().filter { runs.contains(String($0.suffix(36))) })
        #endif
    }

    /// Delete Account: our alerts everywhere; for orgs we organize, every member's alerts and our
    /// key record too (they live in our zone, and nobody else can remove them once the share goes).
    func deleteForAccountWipe(orgIds: [UUID]) async {
        #if !CADENCE_DELTA
        // First, so a sync already running stops before re-posting.
        CommunityPreferences.shareHeatAlertsWithOrganizers = false
        await withdrawAll(orgIds: orgIds)
        for orgId in orgIds {
            guard let zone = await shares.orgZone(orgId: orgId), zone.isOwned else { continue }
            let alerts = await shares.orgRecords(type: RecordType.alert, orgId: orgId, in: zone, from: nil, before: nil) ?? []
            let keyRecord = CKRecord.ID(recordName: Self.keyRecordPrefix + orgId.uuidString, zoneID: zone.zoneID)
            await delete(Self.ids(of: alerts) + [keyRecord], in: zone.database)
        }
        alertsByOrg = [:]
        #endif
    }

    /// Delete Account (local wipe): forget what was posted and delete the organizer key.
    nonisolated static func clearLocalState() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: OrgHeatDefaults.published)
        defaults.removeObject(forKey: OrgHeatDefaults.clean)
        defaults.removeObject(forKey: CommunityPreferences.shareHeatAlertsWithOrganizersKey)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(OrgHeatDefaults.prunedAtPrefix) {
            defaults.removeObject(forKey: key)
        }
        OrgHeatKeychain.delete()
    }

    private func withdraw(names: [String]) async {
        var byOrg: [UUID: [String]] = [:]
        for name in names {
            let ids = name.dropFirst(Self.alertPrefix.count)
            guard name.hasPrefix(Self.alertPrefix), let orgId = UUID(uuidString: String(ids.prefix(36))) else { continue }
            byOrg[orgId, default: []].append(name)
        }
        for (orgId, names) in byOrg {
            guard let zone = await shares.orgZone(orgId: orgId) else {
                continue   // gone or unreachable: kept for the next try
            }
            await delete(Self.ids(named: names, in: zone.zoneID), in: zone.database)
        }
    }

    private func delete(_ ids: [CKRecord.ID], in database: CKDatabase) async {
        guard !ids.isEmpty else { return }
        var confirmed: [String] = []
        do {
            let results = try await database.modifyRecords(saving: [], deleting: ids, savePolicy: .allKeys, atomically: false)
            for (id, result) in results.deleteResults {
                switch result {
                case .success: confirmed.append(id.recordName)
                case .failure(let error):
                    if (error as? CKError)?.code == .unknownItem { confirmed.append(id.recordName) }
                }
            }
        } catch {
            Self.log.notice("heat alert delete failed — \(error.localizedDescription, privacy: .public)")
        }
        forgetPublished(confirmed)
    }

    // MARK: Local bookkeeping

    static func alertName(orgId: UUID, runId: UUID) -> String {
        alertPrefix + orgId.uuidString + "-" + runId.uuidString
    }

    private static func isShared(_ runId: UUID, to orgIds: [UUID], published: Set<String>) -> Bool {
        orgIds.allSatisfy { published.contains(alertName(orgId: $0, runId: runId)) }
    }

    private func myRecordIDs(_ records: [CKRecord], myUserRecordName: String?) -> [CKRecord.ID] {
        records.filter { shares.isMyRecord($0, myUserRecordName: myUserRecordName) }.map(\.recordID)
    }

    private static func ids(of records: [CKRecord]) -> [CKRecord.ID] {
        records.map(\.recordID)
    }

    private static func ids(named names: [String], in zoneID: CKRecordZone.ID) -> [CKRecord.ID] {
        names.map { CKRecord.ID(recordName: $0, zoneID: zoneID) }
    }

    private func publishedNames() -> [String] {
        UserDefaults.standard.stringArray(forKey: Self.publishedKey) ?? []
    }

    private func rememberPublished(_ names: [String]) {
        guard !names.isEmpty else { return }
        let merged = Array(Set(publishedNames()).union(names)).sorted()
        UserDefaults.standard.set(Array(merged.suffix(2000)), forKey: Self.publishedKey)
    }

    private func forgetPublished(_ names: [String]) {
        guard !names.isEmpty else { return }
        let gone = Set(names)
        UserDefaults.standard.set(publishedNames().filter { !gone.contains($0) }, forKey: Self.publishedKey)
    }
}

private enum OrgHeatDefaults {
    static let published = "orgHeat.published.v1"
    static let prunedAtPrefix = "orgHeat.prunedAt."
    /// Sharing is off and CloudKit was swept: nothing of this account's should be out there.
    static let clean = "orgHeat.clean.v1"
}

/// What one logged run shares.
private struct HeatPost {
    let runId: UUID
    let endedAt: Date
    let level: HeatHorizonLevel

    init?(session: RunSession) {
        guard !session.restoredFromBackup, let log = session.effortRating, log.countsTowardExertionHistory,
              let raw = log.heatHorizonLevel, let level = HeatHorizonLevel(rawValue: raw) else { return nil }
        runId = session.id
        endedAt = session.endedAt ?? session.startedAt
        self.level = level
    }
}

/// The organizer's private key. Synchronizable, so iCloud Keychain carries it to the organizer's
/// other phones; without iCloud Keychain each phone makes its own (the owner keeps up to three).
enum OrgHeatKeychain {
    private static let service = "com.cadence.orgHeatKey"
    private static let account = "v1"

    static func loadOrCreate() -> Curve25519.KeyAgreement.PrivateKey? {
        if let data = load(), let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data) {
            return key
        }
        let key = Curve25519.KeyAgreement.PrivateKey()
        return store(key.rawRepresentation) ? key : nil
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func load() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private static func store(_ data: Data) -> Bool {
        delete()
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: data,
        ]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
