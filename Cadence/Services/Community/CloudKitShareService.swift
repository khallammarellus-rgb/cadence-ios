import CloudKit
import Foundation

/// Live CloudKit sharing for friends and organizations.
/// Summaries only. No GPS. Cadence Delta does not call this.
final class CloudKitShareService {
    static let shared = CloudKitShareService()

    static let communityZoneName = "CadenceCommunity"
    static let friendRootName = "friend-root"
    /// Same id as `CloudKitCommunityBackend`. Copied here so init is not MainActor-isolated.
    static let containerIdentifier = "iCloud.com.semperrun.app"

    enum RecordType {
        static let friendRoot = "CDFriendRoot"
        static let sharedSummary = "CDSharedSummary"
        static let organization = "CDOrganization"
        static let friendInvite = "CDFriendInvite"
        static let orgInvite = "CDOrgInvite"
        static let friendCard = "CDFriendCard"
        static let friendReciprocal = "CDFriendReciprocal"
        /// A member's run posted to an org: child of the org root, so the org share carries it.
        /// Production schema needs QUERYABLE `orgId`, QUERYABLE + SORTABLE `occurredAt` and
        /// QUERYABLE `recordName` indexes.
        static let orgActivity = "CDOrgActivity"
        /// Workouts organizers sent to an org (`OrgWorkoutBoardService`): one per org, child of the org root, read by
        /// record ID (no indexes). Fields: `orgId` String, `entries` String (JSON), `updatedAt` Date.
        static let workoutBoard = "CDWorkoutBoard"
    }

    private let container: CKContainer
    private var privateDB: CKDatabase { container.privateCloudDatabase }
    private var sharedDB: CKDatabase { container.sharedCloudDatabase }
    private var publicDB: CKDatabase { container.publicCloudDatabase }

    private let friendCodeKey = "community.friendInviteCode"
    private let acceptedFriendsKey = "community.acceptedFriends.v1"
    /// Codes this device joined with. They name our `CDFriendReciprocal` records, so Delete Account can find them.
    static let joinedFriendCodesKey = "community.joinedFriendCodes"

    private init() {
        container = CKContainer(identifier: Self.containerIdentifier)
    }

    // MARK: - Friend share (owner)

    func ensureFriendShare(
        username: String,
        displayName: String,
        userType: String,
        serviceBranch: String?
    ) async throws -> (CKShare, CKContainer, String) {
        #if CADENCE_DELTA
        throw CommunityBackendError.unavailable("Cadence Delta does not share.")
        #else
        try await ensureCommunityZone()
        let zoneID = communityZoneID
        let rootID = CKRecord.ID(recordName: Self.friendRootName, zoneID: zoneID)
        var root = try await fetchOrCreate(recordID: rootID, type: RecordType.friendRoot, database: privateDB)
        root["username"] = username as CKRecordValue
        root["displayName"] = displayName as CKRecordValue
        root["userType"] = userType as CKRecordValue
        if let serviceBranch, !serviceBranch.isEmpty {
            root["serviceBranch"] = serviceBranch as CKRecordValue
        }
        let code = existingOrNewFriendCode()
        root["inviteCode"] = code as CKRecordValue

        var share: CKShare
        if let shareRef = root.share,
           let existing = try? await privateDB.record(for: shareRef.recordID),
           let existingShare = existing as? CKShare {
            share = existingShare
            share.publicPermission = .readOnly
            let saved = try await saveRootAndShare(root: root, share: share)
            root = saved.root
            share = saved.share
        } else {
            share = CKShare(rootRecord: root)
            share.publicPermission = .readOnly
            share[CKShare.SystemFieldKey.title] = "Cadence" as CKRecordValue
            let saved = try await saveRootAndShare(root: root, share: share)
            root = saved.root
            share = saved.share
        }

        let url = try await resolveShareURL(share)
        try await savePublicInvite(
            recordName: "friend-invite-\(code)",
            type: RecordType.friendInvite,
            code: code,
            shareURL: url.absoluteString,
            title: displayName
        )
        try? await publishFriendCard(username: username, displayName: displayName, userType: userType)
        await backfillSharedSummariesFromPrivateRuns()
        return (share, container, code)
        #endif
    }

    func makeFriendInvite(
        username: String,
        displayName: String,
        userType: String,
        serviceBranch: String?
    ) async throws -> (code: String, body: String) {
        let (_, _, code) = try await ensureFriendShare(
            username: username,
            displayName: displayName,
            userType: userType,
            serviceBranch: serviceBranch
        )
        let body = "Join me on Cadence. Code: \(code)"
        return (code, body)
    }

    func smsInviteBody(
        username: String,
        displayName: String,
        userType: String,
        serviceBranch: String?
    ) async throws -> String {
        try await makeFriendInvite(
            username: username,
            displayName: displayName,
            userType: userType,
            serviceBranch: serviceBranch
        ).body
    }

    func listFriends() async -> [RemoteFriend] {
        #if CADENCE_DELTA
        return []
        #else
        await acceptPendingReciprocals()
        var byKey: [String: RemoteFriend] = [:]

        for cached in loadCachedFriends() {
            byKey[cached.key] = remoteFriend(from: cached)
        }

        if let mine = try? await loadOwnedFriendShare() {
            for participant in mine.share.participants where participant.role != .owner {
                guard participant.acceptanceStatus == .accepted else { continue }
                let labeled = await labeledFriend(from: participant)
                let key = participant.userIdentity.userRecordID?.recordName ?? labeled.displayName
                byKey[key] = RemoteFriend(
                    userId: stableUUID(key),
                    username: labeled.username,
                    displayName: labeled.displayName,
                    avatarUrl: nil,
                    userType: labeled.userType,
                    friendshipId: stableUUID("friend-\(key)"),
                    status: "accepted",
                    since: ""
                )
                rememberAcceptedFriend(
                    key: key,
                    username: labeled.username,
                    displayName: labeled.displayName,
                    userType: labeled.userType
                )
            }
        }

        if let zones = try? await sharedDB.allRecordZones() {
            for zone in zones {
                guard let record = await fetchFriendRoot(in: zone.zoneID) else { continue }
                let packed = packSharedFriend(record)
                byKey[packed.key] = packed.friend
                rememberAcceptedFriend(
                    key: packed.key,
                    username: packed.friend.username,
                    displayName: packed.friend.displayName,
                    userType: packed.friend.userType
                )
            }
        }
        return Array(byKey.values).sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        #endif
    }

    func friendsLeaderboard(youName: String, youUsername: String, scope: String = "week") async -> [RemoteLeaderboardEntry] {
        #if CADENCE_DELTA
        return []
        #else
        // Without this, a friend's reciprocal share can sit unaccepted on this device even
        // after `listFriends()` has shown them as a friend elsewhere in the app — their zone
        // never lands in `sharedDB`, so their runs silently never appear here.
        await acceptPendingReciprocals()
        var entries: [RemoteLeaderboardEntry] = []
        let yours = await privateSharedSummaries(scope: scope)
        entries.append(
            RemoteLeaderboardEntry(
                userId: stableUUID("you"),
                username: youUsername,
                displayName: youName,
                avatarUrl: nil,
                distanceMeters: yours.distance,
                durationSeconds: yours.duration,
                averagePaceSecondsPerMile: yours.pace,
                runCount: yours.count,
                isYou: true
            )
        )
        if let zones = try? await sharedDB.allRecordZones() {
            for zone in zones {
                guard let root = await fetchFriendRoot(in: zone.zoneID) else { continue }
                let display = CommunityIdentity.humanDisplayName(
                    (root["displayName"] as? String)?.nilIfEmpty
                        ?? (root["username"] as? String)?.nilIfEmpty
                )
                let username = CommunityIdentity.humanUsername(
                    (root["username"] as? String)?.nilIfEmpty,
                    displayName: display
                )
                let totals = await sharedSummaries(in: zone.zoneID, scope: scope)
                let key = zone.zoneID.ownerName
                entries.append(
                    RemoteLeaderboardEntry(
                        userId: stableUUID("lb-\(key)"),
                        username: username,
                        displayName: display,
                        avatarUrl: nil,
                        distanceMeters: totals.distance,
                        durationSeconds: totals.duration,
                        averagePaceSecondsPerMile: totals.pace,
                        runCount: totals.count,
                        isYou: false
                    )
                )
            }
        }
        return entries
        #endif
    }

    func publishSharedSummary(_ summary: CommunityRunSummary) async {
        #if CADENCE_DELTA
        return
        #else
        guard CommunityPreferences.shareAllSummariesWithFriends else {
            await unpublishSharedSummary(localRunId: summary.localRunId)
            return
        }
        guard let owned = try? await loadOwnedFriendShare() else { return }
        let recordID = sharedSummaryRecordID(summary.localRunId)
        let record = (try? await privateDB.record(for: recordID)) ?? CKRecord(recordType: RecordType.sharedSummary, recordID: recordID)
        fillSharedSummary(record, from: summary, root: owned.root)
        _ = try? await privateDB.save(record)
        #endif
    }

    /// `publishSharedSummary` for many runs (the launch republish): the share is loaded once and the
    /// records are fetched and saved in batches, about 4 requests in all instead of ~5 per run.
    /// Same fetch-then-save semantics and best-effort failures as the single-run path.
    func publishSharedSummaries(_ summaries: [CommunityRunSummary]) async {
        #if CADENCE_DELTA
        return
        #else
        guard !summaries.isEmpty else { return }
        guard CommunityPreferences.shareAllSummariesWithFriends else {
            for summary in summaries {
                await unpublishSharedSummary(localRunId: summary.localRunId)
            }
            return
        }
        guard let owned = try? await loadOwnedFriendShare() else { return }
        for start in stride(from: 0, to: summaries.count, by: Self.summaryBatchSize) {
            let end = min(start + Self.summaryBatchSize, summaries.count)
            await publishSummaryBatch(Array(summaries[start..<end]), root: owned.root)
        }
        #endif
    }

    /// Well under CloudKit's 400-records-per-request limit; each summary record is a few hundred bytes.
    private static let summaryBatchSize = 200

    private func publishSummaryBatch(_ batch: [CommunityRunSummary], root: CKRecord) async {
        let ids = batch.map { sharedSummaryRecordID($0.localRunId) }
        let existing = (try? await privateDB.records(for: ids)) ?? [:]
        let records = batch.map { summary -> CKRecord in
            let id = sharedSummaryRecordID(summary.localRunId)
            let record = (try? existing[id]?.get()) ?? CKRecord(recordType: RecordType.sharedSummary, recordID: id)
            fillSharedSummary(record, from: summary, root: root)
            return record
        }
        _ = try? await privateDB.modifyRecords(saving: records, deleting: [], atomically: false)
    }

    private func sharedSummaryRecordID(_ localRunId: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: "share-run-\(localRunId.uuidString)", zoneID: communityZoneID)
    }

    private func fillSharedSummary(_ record: CKRecord, from summary: CommunityRunSummary, root: CKRecord) {
        record.parent = CKRecord.Reference(record: root, action: .none)
        record["localRunId"] = summary.localRunId.uuidString as CKRecordValue
        record["distanceMeters"] = summary.distanceMeters as CKRecordValue
        record["durationSeconds"] = summary.durationSeconds as CKRecordValue
        if let pace = summary.paceSecondsPerMile {
            record["paceSecondsPerMile"] = pace as CKRecordValue
        }
        record["runMode"] = summary.runMode as CKRecordValue
        record["startedAt"] = summary.startedAt as CKRecordValue
        if let v = summary.exertionScore { record["exertionScore"] = v as CKRecordValue }
        record["shareWithFriends"] = true as CKRecordValue
        record["routeIncluded"] = false as CKRecordValue
    }

    func unpublishSharedSummary(localRunId: UUID) async {
        let recordID = sharedSummaryRecordID(localRunId)
        do {
            try await privateDB.deleteRecord(withID: recordID)
        } catch {
            // Best-effort unpublish.
        }
    }

    func acceptShare(metadata: CKShare.Metadata) async throws {
        _ = try await container.accept(metadata)
    }

    func acceptFriendInvite(
        code: String,
        username: String? = nil,
        displayName: String? = nil,
        userType: String? = nil
    ) async throws {
        do {
            let normalized = CommunityIdentity.normalizedInviteCode(code)
            guard normalized.count >= 4 else {
                throw CommunityBackendError.unavailable("That code is too short.")
            }
            let inviteRecord = try await publicDB.record(for: CKRecord.ID(recordName: "friend-invite-\(normalized)"))
            guard let urlString = inviteRecord["shareURL"] as? String, let url = URL(string: urlString) else {
                throw CommunityBackendError.unavailable("Invite is missing a share URL.")
            }
            let inviteTitle = CommunityIdentity.humanDisplayName(inviteRecord["title"] as? String)

            let metadata = try await container.shareMetadata(for: url)
            try await acceptShare(metadata: metadata)

            var theirDisplay = inviteTitle
            var theirUsername = CommunityIdentity.humanUsername(nil, displayName: theirDisplay)
            var theirType = "civilian"
            let rootID = metadata.hierarchicalRootRecordID
            if let rootID, let root = await fetchRecordWithRetry(id: rootID, database: sharedDB) {
                theirDisplay = CommunityIdentity.humanDisplayName(
                    (root["displayName"] as? String)?.nilIfEmpty ?? theirDisplay
                )
                theirUsername = CommunityIdentity.humanUsername(
                    (root["username"] as? String)?.nilIfEmpty,
                    displayName: theirDisplay
                )
                theirType = (root["userType"] as? String) ?? theirType
            }
            let ownerKey = (rootID ?? metadata.share.recordID).zoneID.ownerName
            rememberAcceptedFriend(
                key: ownerKey,
                username: theirUsername,
                displayName: theirDisplay,
                userType: theirType
            )

            let defaults = UserDefaults.standard
            let myUsername = username?.nilIfEmpty
                ?? defaults.string(forKey: "lastCommunityUsername")
                ?? "runner"
            let myDisplay = displayName?.nilIfEmpty
                ?? defaults.string(forKey: "lastCommunityDisplayName")
                ?? myUsername
            let myType = userType?.nilIfEmpty ?? "civilian"

            try? await publishFriendCard(
                username: myUsername,
                displayName: myDisplay,
                userType: myType
            )

            let (share, _, _) = try await ensureFriendShare(
                username: myUsername,
                displayName: myDisplay,
                userType: myType,
                serviceBranch: nil
            )
            if let shareURL = try? await resolveShareURL(share) {
                try? await saveReciprocal(
                    ownerInviteCode: normalized,
                    shareURL: shareURL,
                    displayName: myDisplay,
                    username: myUsername,
                    userType: myType
                )
            }
        } catch let error as CommunityBackendError {
            throw error
        } catch {
            throw Self.mappedShareAcceptError(error)
        }
    }

    func publishFriendCard(username: String?, displayName: String?, userType: String?) async throws {
        let userID = try await container.userRecordID()
        let recordID = CKRecord.ID(recordName: "friend-card-\(userID.recordName)")
        let record = try await fetchOrCreate(recordID: recordID, type: RecordType.friendCard, database: publicDB)
        let name = CommunityIdentity.humanDisplayName(displayName?.nilIfEmpty ?? username)
        record["displayName"] = name as CKRecordValue
        let handle = CommunityIdentity.humanUsername(username, displayName: name)
        if handle != "accepted" {
            record["username"] = handle as CKRecordValue
        }
        if let userType = userType?.nilIfEmpty {
            record["userType"] = userType as CKRecordValue
        }
        _ = try await publicDB.save(record)
    }

    func acceptShareURL(_ url: URL) async throws {
        do {
            let metadata = try await container.shareMetadata(for: url)
            try await acceptShare(metadata: metadata)
        } catch {
            throw Self.mappedShareAcceptError(error)
        }
    }

    /// Owner side: people who entered our code publish a reciprocal share URL. Accept those
    /// so friendship and mileage are two-way after a single code entry.
    func acceptPendingReciprocals() async {
        #if CADENCE_DELTA
        return
        #else
        guard let mine = try? await loadOwnedFriendShare() else { return }
        let myCode = ((mine.root["inviteCode"] as? String) ?? UserDefaults.standard.string(forKey: friendCodeKey))?
            .uppercased()
        guard let myCode, myCode.count >= 4 else { return }

        var reciprocalRecords: [CKRecord] = []
        for participant in mine.share.participants where participant.role != .owner {
            guard participant.acceptanceStatus == .accepted else { continue }
            guard let userName = participant.userIdentity.userRecordID?.recordName else { continue }
            let recordName = "friend-reciprocal-\(myCode)-\(sanitizeRecordName(userName))"
            if let rec = try? await publicDB.record(for: CKRecord.ID(recordName: recordName)) {
                reciprocalRecords.append(rec)
            }
        }
        let query = CKQuery(
            recordType: RecordType.friendReciprocal,
            predicate: NSPredicate(format: "ownerInviteCode == %@", myCode)
        )
        if let (matches, _) = try? await publicDB.records(
            matching: query,
            desiredKeys: ["shareURL", "displayName", "username", "userType", "ownerInviteCode"]
        ) {
            for (_, result) in matches {
                if case .success(let record) = result {
                    reciprocalRecords.append(record)
                }
            }
        }

        var seenURLs = Set<String>()
        for rec in reciprocalRecords {
            let labeledName = CommunityIdentity.humanDisplayName(rec["displayName"] as? String)
            rememberAcceptedFriend(
                key: (rec["joinerUserRecordName"] as? String) ?? rec.recordID.recordName,
                username: CommunityIdentity.humanUsername(rec["username"] as? String, displayName: labeledName),
                displayName: labeledName,
                userType: (rec["userType"] as? String) ?? "civilian"
            )
            guard let urlStr = rec["shareURL"] as? String, seenURLs.insert(urlStr).inserted, let url = URL(string: urlStr) else { continue }
            try? await acceptShareURL(url)
        }
        #endif
    }

    // MARK: - Organizations

    func publishOrganization(
        id: UUID,
        name: String,
        inviteCode: String,
        serviceBranch: String?
    ) async throws {
        #if CADENCE_DELTA
        return
        #else
        try await ensureCommunityZone()
        let recordID = CKRecord.ID(recordName: "org-\(id.uuidString)", zoneID: communityZoneID)
        let root = try await fetchOrCreate(recordID: recordID, type: RecordType.organization, database: privateDB)
        root["orgId"] = id.uuidString as CKRecordValue
        root["name"] = name as CKRecordValue
        root["inviteCode"] = inviteCode as CKRecordValue
        if let serviceBranch, !serviceBranch.isEmpty {
            root["serviceBranch"] = serviceBranch as CKRecordValue
        }

        // Read-write (unlike friend shares): members add `CDOrgActivity` child records under the
        // org root from their shared database. Already-accepted members stay on the share.
        var share: CKShare
        if let shareRef = root.share,
           let existing = try? await privateDB.record(for: shareRef.recordID),
           let existingShare = existing as? CKShare {
            share = existingShare
            share.publicPermission = .readWrite
            let saved = try await saveRootAndShare(root: root, share: share)
            share = saved.share
        } else {
            share = CKShare(rootRecord: root)
            share.publicPermission = .readWrite
            share[CKShare.SystemFieldKey.title] = name as CKRecordValue
            let saved = try await saveRootAndShare(root: root, share: share)
            share = saved.share
        }
        let url = try await resolveShareURL(share)
        try await savePublicInvite(
            recordName: "org-invite-\(inviteCode.uppercased())",
            type: RecordType.orgInvite,
            code: inviteCode.uppercased(),
            shareURL: url.absoluteString,
            title: name
        )
        var codes = UserDefaults.standard.stringArray(forKey: "community.orgInviteCodes") ?? []
        let code = inviteCode.uppercased()
        if !codes.contains(code) {
            codes.append(code)
            UserDefaults.standard.set(codes, forKey: "community.orgInviteCodes")
        }
        #endif
    }

    struct AcceptedOrganization: Sendable {
        let id: UUID
        let name: String
        let inviteCode: String
        let serviceBranch: String?
        let role: OrganizationRole
        let memberNames: [(name: String, role: OrganizationRole)]
    }

    func acceptOrgInvite(code: String) async throws -> AcceptedOrganization {
        do {
            let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let url = try await fetchPublicShareURL(recordName: "org-invite-\(normalized)")
            let metadata = try await container.shareMetadata(for: url)
            try await acceptShare(metadata: metadata)
            return try await loadAcceptedOrganization(code: normalized)
        } catch let error as OrganizationRepositoryError {
            throw error
        } catch {
            throw Self.mappedShareAcceptError(error)
        }
    }

    func loadAcceptedOrganization(code: String) async throws -> AcceptedOrganization {
        let zones = try await sharedDB.allRecordZones()
        for zone in zones {
            let query = CKQuery(recordType: RecordType.organization, predicate: NSPredicate(value: true))
            let (matches, _) = try await sharedDB.records(
                matching: query,
                inZoneWith: zone.zoneID,
                desiredKeys: ["orgId", "name", "inviteCode", "serviceBranch"]
            )
            for (_, result) in matches {
                guard case .success(let record) = result else { continue }
                let recordCode = (record["inviteCode"] as? String)?.uppercased()
                guard recordCode == code.uppercased() else { continue }
                return try await packOrganization(record: record, database: sharedDB)
            }
        }
        throw OrganizationRepositoryError.inviteNotFoundLocally
    }

    func fetchOwnedOrganizationShare(orgId: UUID) async -> CKShare? {
        let recordID = CKRecord.ID(recordName: "org-\(orgId.uuidString)", zoneID: communityZoneID)
        guard let root = try? await privateDB.record(for: recordID), let shareRef = root.share else { return nil }
        return (try? await privateDB.record(for: shareRef.recordID)) as? CKShare
    }

    func rosterFromShare(orgId: UUID) async -> [(name: String, role: OrganizationRole)] {
        if let share = await fetchOwnedOrganizationShare(orgId: orgId) {
            var rows: [(name: String, role: OrganizationRole)] = []
            for participant in share.participants {
                let labeled = await labeledFriend(from: participant)
                let role: OrganizationRole = participant.role == .owner ? .organizer : .member
                rows.append((labeled.displayName, role))
            }
            return rows
        }
        return []
    }

    // MARK: - Organization activity

    /// One run posted to an organization's share. Summary only; never GPS.
    struct CloudOrgActivity: Sendable, Equatable {
        let recordName: String
        let localRunId: UUID?
        let actorName: String
        let distanceMeters: Double
        let durationSeconds: Double
        let runModeRaw: String
        let occurredAt: Date
        /// Posted by this iCloud account.
        let isMine: Bool
    }

    struct OrgActivityFetch: Sendable {
        /// Newest first.
        let activity: [CloudOrgActivity]
        /// False when a busy org returned only its newest records.
        let isComplete: Bool
    }

    /// Where an org's records live for this user: the organizer's own private zone, or the
    /// shared-database zone a member sees for the organizer's share.
    private struct OrgLocation {
        let database: CKDatabase
        let rootID: CKRecord.ID
        var zoneID: CKRecordZone.ID { rootID.zoneID }
    }

    /// Whether the org root could be reached. Deletes only give up on `gone`.
    private enum OrgResolution {
        case found(OrgLocation)
        /// Org deleted, or we were removed: nothing there we could change.
        case gone
        /// Offline, throttled or cancelled: try again later.
        case unreachable
    }

    private static let orgZoneOwnerKeyPrefix = "community.orgZoneOwner."
    private static let orgShareWritableKeyPrefix = "community.orgShareWritable."
    private static let orgPublishBackoffKeyPrefix = "community.orgActivityBackoffAt."
    private static let orgPrunedAtKeyPrefix = "community.orgActivityPrunedAt."
    private static let publishedOrgActivityKey = "community.publishedOrgActivity.v1"
    /// Activity record names to delete; kept until CloudKit confirms, retried on every sync.
    private static let pendingOrgActivityDeletesKey = "community.pendingOrgActivityDeletes.v1"
    private static let userRecordNameKey = "community.userRecordName"
    private static let orgActivityRecordPrefix = "org-activity-"
    /// Most recent record names kept for "already published" checks (backfill covers 14 days).
    private static let maxTrackedOrgActivity = 400
    private static let maxPendingOrgActivityDeletes = 1000
    /// After a refused write or an unreachable org, wait this long before writing to it again.
    private static let publishBackoffInterval: TimeInterval = 60 * 60
    /// Organizer's server-side cleanup of old org activity runs at most this often per org.
    private static let pruneInterval: TimeInterval = 24 * 60 * 60
    private static let orgActivityDeleteBatch = 200
    private static let orgActivityPageSize = 200
    private static let orgActivityFetchPages = 5

    /// Guards read-modify-write of the published/pending name lists (sync, toggle and run-delete
    /// tasks overlap) and `orgActivityPublishingSuspended`. Only taken in synchronous helpers.
    private let orgActivityStateLock = NSLock()
    /// Set by Delete Account; in memory, so it lasts until the app relaunches.
    private var orgActivityPublishingSuspended = false
    /// Runs deleted this launch. A delete that lands before a queued or in-flight publish reads as
    /// confirmed (`.unknownItem`) and leaves the pending list, so publishes check this too.
    private var withdrawnOrgActivityRunIDs = Set<UUID>()

    /// Deterministic per org + run, so retries and re-uploads land on the same record.
    static func orgActivityRecordName(orgId: UUID, runId: UUID) -> String {
        "\(orgActivityRecordPrefix)\(orgId.uuidString)-\(runId.uuidString)"
    }

    /// Organizer only. Org shares made before activity sync were read-only, which refuses
    /// members' activity writes. Already-accepted members keep their place on the share.
    /// Best-effort; silent on failure.
    func ensureOrgShareWritable(orgId: UUID) async {
        #if CADENCE_DELTA
        return
        #else
        let writableKey = Self.orgShareWritableKeyPrefix + orgId.uuidString
        guard !UserDefaults.standard.bool(forKey: writableKey) else { return }
        guard let share = await fetchOwnedOrganizationShare(orgId: orgId) else { return }
        if share.publicPermission != .readWrite {
            share.publicPermission = .readWrite
            do {
                _ = try await privateDB.save(share)
            } catch {
                #if DEBUG
                print("CloudKitShareService: org share upgrade failed — \(error.localizedDescription)")
                #endif
                return
            }
        }
        UserDefaults.standard.set(true, forKey: writableKey)
        #endif
    }

    /// Posts one completed run to an org: name, distance, time and run type (never GPS).
    /// Best-effort. A member's write is refused until the organizer's app has made the org share
    /// read-write (`ensureOrgShareWritable`); that org, like one that can't be found, is then
    /// skipped for `publishBackoffInterval` and the sync backfill tries again.
    func publishOrgActivity(
        orgId: UUID,
        runId: UUID,
        actorName: String,
        distanceMeters: Double,
        durationSeconds: Double,
        runModeRaw: String,
        occurredAt: Date
    ) async {
        #if CADENCE_DELTA
        return
        #else
        guard !isOrgActivityPublishingSuspended() else { return }
        let recordName = Self.orgActivityRecordName(orgId: orgId, runId: runId)
        // Being withdrawn (run deleted, or sharing was turned off): don't put it back.
        guard !pendingOrgActivityDeletes().contains(recordName), !isOrgActivityRunWithdrawn(runId) else { return }
        let defaults = UserDefaults.standard
        let backoffKey = Self.orgPublishBackoffKeyPrefix + orgId.uuidString
        if let backoffAt = defaults.object(forKey: backoffKey) as? Date,
           Date().timeIntervalSince(backoffAt) < Self.publishBackoffInterval {
            return
        }
        guard let location = await resolveOrgLocation(orgId: orgId) else {
            // Offline, never published, or we were removed: don't rediscover for every run.
            defaults.set(Date(), forKey: backoffKey)
            return
        }

        let recordID = CKRecord.ID(recordName: recordName, zoneID: location.zoneID)
        let record = CKRecord(recordType: RecordType.orgActivity, recordID: recordID)
        // The parent reference alone puts the record on the org share (no CKShare of its own).
        record.parent = CKRecord.Reference(recordID: location.rootID, action: .none)
        record["orgId"] = orgId.uuidString as CKRecordValue
        record["localRunId"] = runId.uuidString as CKRecordValue
        record["actorName"] = actorName as CKRecordValue
        record["distanceMeters"] = distanceMeters as CKRecordValue
        record["durationSeconds"] = durationSeconds as CKRecordValue
        record["runMode"] = runModeRaw as CKRecordValue
        record["occurredAt"] = occurredAt as CKRecordValue

        do {
            let results = try await location.database.modifyRecords(
                saving: [record],
                deleting: [],
                savePolicy: .ifServerRecordUnchanged,
                atomically: false
            )
            if case .failure(let error) = results.saveResults[recordID] {
                throw error
            }
            defaults.removeObject(forKey: backoffKey)
            if isOrgActivityRunWithdrawn(runId) {
                // Run deleted while this save was in flight; its delete may have landed first.
                // Queued so an offline failure is retried even when the orphan check is skipped.
                addPendingOrgActivityDeletes([recordName])
                await deleteOrgActivityRecords([recordID], in: location.database)
                return
            }
            if isOrgActivityPublishingSuspended() {
                // Delete Account started while this save was in flight: take it back down.
                await deleteOrgActivityRecords([recordID], in: location.database)
                return
            }
            rememberPublishedOrgActivity(recordName)
        } catch {
            let code = Self.ckErrorCode(error, for: recordID)
            if code == .serverRecordChanged {
                // Already on the server from an earlier attempt (one record name per run).
                // A run deleted meanwhile is left to its own withdrawal.
                if !isOrgActivityRunWithdrawn(runId) {
                    rememberPublishedOrgActivity(recordName)
                }
                return
            }
            // `.permissionFailure` (share still read-only — Apple doesn't document the exact code),
            // throttling and outages alike: back off; the backfill retries.
            defaults.set(Date(), forKey: backoffKey)
            #if DEBUG
            if code == .permissionFailure {
                print("CloudKitShareService: org \(orgId.uuidString) is still read-only for this member")
            } else {
                print("CloudKitShareService: org activity publish failed — \(error.localizedDescription)")
            }
            #endif
        }
        #endif
    }

    func unpublishOrgActivity(orgId: UUID, runId: UUID) async {
        await unpublishOrgActivity(orgId: orgId, runIds: [runId])
    }

    /// Deletes the activity for deleted runs (one request per 200 runs). A delete that can't
    /// finish now is retried by `retryOrgActivityWithdrawals`.
    func unpublishOrgActivity(orgId: UUID, runIds: [UUID]) async {
        #if CADENCE_DELTA
        return
        #else
        guard !runIds.isEmpty else { return }
        // Before the delete is queued or sent, so a publish racing it either sees this or had
        // already landed (and is removed by this delete).
        markOrgActivityRunsWithdrawn(runIds)
        let names = runIds.map { Self.orgActivityRecordName(orgId: orgId, runId: $0) }
        await withdrawOrgActivity(orgId: orgId, recordNames: names)
        #endif
    }

    /// Deletes these activity records from one org. Each name stays queued (and hidden from
    /// `fetchOrgActivity`, and never re-posted) until CloudKit confirms the delete or the org is
    /// gone; offline or throttled, it waits for `retryOrgActivityWithdrawals`.
    func withdrawOrgActivity(orgId: UUID, recordNames: [String]) async {
        #if CADENCE_DELTA
        return
        #else
        guard !recordNames.isEmpty else { return }
        addPendingOrgActivityDeletes(recordNames)
        let resolution = await resolveOrg(orgId: orgId)
        switch resolution {
        case .found(let location):
            let recordIDs = recordNames.map { CKRecord.ID(recordName: $0, zoneID: location.zoneID) }
            await deleteOrgActivityRecords(recordIDs, in: location.database)
        case .gone:
            finishOrgActivityDeletes(Set(recordNames))
        case .unreachable:
            break
        }
        #endif
    }

    /// Sync pass: retries queued org-activity deletes (a run deleted offline, sharing turned off
    /// offline). `localRunIDs` is every run on this device, or nil when they couldn't be read;
    /// activity this device posted for a run that no longer exists is withdrawn too.
    func retryOrgActivityWithdrawals(localRunIDs: Set<UUID>?) async {
        #if CADENCE_DELTA
        return
        #else
        if let localRunIDs {
            let orphaned = publishedOrgActivityNames().filter { name in
                guard let ids = Self.activityIDs(fromRecordName: name) else { return false }
                return !localRunIDs.contains(ids.runId)
            }
            addPendingOrgActivityDeletes(orphaned)
        }
        await withdrawOrgActivity(recordNames: Array(pendingOrgActivityDeletes()))
        #endif
    }

    /// Organizer only, at most daily per org: deletes the org's activity older than `cutoff`
    /// from our zone (members' records too; the zone owner may), so the org share and every
    /// read of that zone stay small. Needs the query indexes listed on `RecordType.orgActivity`.
    func pruneOrgActivity(orgId: UUID, olderThan cutoff: Date) async {
        #if CADENCE_DELTA
        return
        #else
        let defaults = UserDefaults.standard
        let prunedKey = Self.orgPrunedAtKeyPrefix + orgId.uuidString
        if let prunedAt = defaults.object(forKey: prunedKey) as? Date,
           Date().timeIntervalSince(prunedAt) < Self.pruneInterval {
            return
        }
        defaults.set(Date(), forKey: prunedKey)
        let query = CKQuery(
            recordType: RecordType.orgActivity,
            predicate: NSPredicate(format: "orgId == %@ AND occurredAt < %@", orgId.uuidString, cutoff as NSDate)
        )
        do {
            let (matches, _) = try await privateDB.records(
                matching: query,
                inZoneWith: communityZoneID,
                desiredKeys: [],
                resultsLimit: Self.orgActivityDeleteBatch
            )
            let recordIDs = matches.map { recordID, _ in recordID }
            await deleteOrgActivityRecords(recordIDs, in: privateDB)
            if recordIDs.count >= Self.orgActivityDeleteBatch {
                // More remain: continue on the next sync instead of tomorrow.
                defaults.removeObject(forKey: prunedKey)
            }
        } catch {
            #if DEBUG
            print("CloudKitShareService: org activity prune failed — \(error.localizedDescription)")
            #endif
        }
        #endif
    }

    /// Org activity since `since`. Empty and complete when the org is gone (share deleted, or we
    /// were removed). Nil when the org can't be reached or both the query and the zone read fail,
    /// so callers can tell "nothing" from "unknown".
    func fetchOrgActivity(orgId: UUID, since: Date) async -> OrgActivityFetch? {
        #if CADENCE_DELTA
        return nil
        #else
        let location: OrgLocation
        let resolution = await resolveOrg(orgId: orgId)
        switch resolution {
        case .found(let found):
            location = found
        case .gone:
            // Share deleted or we were removed: none of this org's activity is ours to show any more.
            return OrgActivityFetch(activity: [], isComplete: true)
        case .unreachable:
            return nil
        }
        let fetched = await orgActivityRecords(
            orgId: orgId,
            at: location,
            since: since,
            maxPages: Self.orgActivityFetchPages
        )
        guard let fetched else { return nil }
        let myUserRecordName = await currentUserRecordName()
        // Deletes not yet confirmed: the run is gone (or sharing is off) for the user already.
        let withdrawing = pendingOrgActivityDeletes()
        let activity = fetched.records.compactMap { record -> CloudOrgActivity? in
            guard !withdrawing.contains(record.recordID.recordName) else { return nil }
            // Another member's clock can be wrong; a run can't have ended after its record was saved.
            guard let postedAt = record["occurredAt"] as? Date else { return nil }
            let occurredAt = min(postedAt, record.creationDate ?? Date())
            guard occurredAt >= since else { return nil }
            // Written by other members' devices: keep it a short, human label.
            let name = String(CommunityIdentity.humanDisplayName(record["actorName"] as? String).prefix(60))
            return CloudOrgActivity(
                recordName: record.recordID.recordName,
                localRunId: (record["localRunId"] as? String).flatMap { UUID(uuidString: $0) },
                actorName: name == "Friend" ? "Member" : name,
                distanceMeters: ckDouble(record, "distanceMeters") ?? 0,
                durationSeconds: ckDouble(record, "durationSeconds") ?? 0,
                runModeRaw: (record["runMode"] as? String) ?? RunMode.distance.rawValue,
                occurredAt: occurredAt,
                isMine: isMine(record, myUserRecordName: myUserRecordName)
            )
        }
        return OrgActivityFetch(
            activity: activity.sorted { $0.occurredAt > $1.occurredAt },
            isComplete: fetched.isComplete
        )
        #endif
    }

    /// Remove the activity this iCloud account posted to each org, by CloudKit creator, so posts
    /// from before a reinstall go too. Delete Account calls it before `stopAllShares`, which
    /// leaves the org zones this device writes through; "Share runs with my units" off calls it too.
    /// `purgeOwnedOrgs` (Delete Account only): for orgs we organize, delete every member's
    /// activity too — it lives in our zone, and once the share is gone nobody else can remove it.
    func deleteMyOrgActivity(orgIds: [UUID], purgeOwnedOrgs: Bool = false) async {
        #if CADENCE_DELTA
        return
        #else
        let myUserRecordName = await currentUserRecordName()
        for orgId in Set(orgIds) {
            guard let location = await resolveOrgLocation(orgId: orgId),
                  let fetched = await orgActivityRecords(orgId: orgId, at: location, since: nil, maxPages: 50) else {
                continue
            }
            // Our own private database means we're the organizer and the zone is ours.
            let purgeAll = purgeOwnedOrgs && location.database.databaseScope == .private
            let doomed = fetched.records
                .filter { purgeAll || isMine($0, myUserRecordName: myUserRecordName) }
                .map(\.recordID)
            await deleteOrgActivityRecords(doomed, in: location.database)
        }
        #endif
    }

    /// "Share runs with my units" turned off: delete the activity this device published.
    func withdrawPublishedOrgActivity() async {
        #if CADENCE_DELTA
        return
        #else
        await withdrawOrgActivity(recordNames: publishedOrgActivityNames())
        #endif
    }

    /// True when this device already posted the run to the org.
    func hasPublishedOrgActivity(orgId: UUID, runId: UUID) -> Bool {
        publishedOrgActivityNames().contains(Self.orgActivityRecordName(orgId: orgId, runId: runId))
    }

    /// Delete Account, before `deleteMyOrgActivity`: an in-flight sync would otherwise re-post
    /// runs into organizers' zones after they were deleted. Lasts until the app relaunches; the
    /// next launch's backfill posts anything a new account ran meanwhile.
    func suspendOrgActivityPublishing() {
        orgActivityStateLock.lock()
        orgActivityPublishingSuspended = true
        orgActivityStateLock.unlock()
    }

    /// Delete Account: forget cached org zones, share flags and published activity names.
    static func clearLocalOrgActivityState() {
        let defaults = UserDefaults.standard
        let prefixes = [orgZoneOwnerKeyPrefix, orgShareWritableKeyPrefix, orgPublishBackoffKeyPrefix, orgPrunedAtKeyPrefix]
        for key in defaults.dictionaryRepresentation().keys where prefixes.contains(where: { key.hasPrefix($0) }) {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: publishedOrgActivityKey)
        defaults.removeObject(forKey: pendingOrgActivityDeletesKey)
        defaults.removeObject(forKey: userRecordNameKey)
    }

    /// Groups names by org (parsed from the name) for `withdrawOrgActivity(orgId:recordNames:)`.
    private func withdrawOrgActivity(recordNames: [String]) async {
        var namesByOrg: [UUID: [String]] = [:]
        for name in recordNames {
            guard let ids = Self.activityIDs(fromRecordName: name) else { continue }
            namesByOrg[ids.orgId, default: []].append(name)
        }
        for (orgId, names) in namesByOrg {
            await withdrawOrgActivity(orgId: orgId, recordNames: names)
        }
    }

    /// "org-activity-<org UUID>-<run UUID>" → its two ids.
    private static func activityIDs(fromRecordName name: String) -> (orgId: UUID, runId: UUID)? {
        guard name.hasPrefix(orgActivityRecordPrefix) else { return nil }
        let ids = name.dropFirst(orgActivityRecordPrefix.count)
        guard let orgId = UUID(uuidString: String(ids.prefix(36))),
              let runId = UUID(uuidString: String(ids.suffix(36))) else { return nil }
        return (orgId: orgId, runId: runId)
    }

    /// Where an org's records live — our private database for an org we organize, the organizer's shared zone
    /// otherwise — for other org features (`OrgWorkoutBoardService`). Nil when it can't be reached.
    func orgRecordLocation(orgId: UUID) async -> (database: CKDatabase, rootID: CKRecord.ID)? {
        guard let location = await resolveOrgLocation(orgId: orgId) else { return nil }
        return (location.database, location.rootID)
    }

    /// The iCloud user's record name, cached for offline use.
    func myUserRecordName() async -> String? {
        await currentUserRecordName()
    }

    private func resolveOrgLocation(orgId: UUID) async -> OrgLocation? {
        let resolution = await resolveOrg(orgId: orgId)
        if case .found(let location) = resolution {
            return location
        }
        return nil
    }

    /// Organizer → private DB, own community zone. Member → the shared-DB zone holding
    /// "org-<id>"; its owner name is cached per org and re-checked on every use.
    private func resolveOrg(orgId: UUID) async -> OrgResolution {
        let rootName = "org-\(orgId.uuidString)"
        let ownerKey = Self.orgZoneOwnerKeyPrefix + orgId.uuidString
        let defaults = UserDefaults.standard

        if let cachedOwner = defaults.string(forKey: ownerKey) {
            let cached = orgLocation(rootName: rootName, ownerName: cachedOwner)
            do {
                _ = try await cached.database.record(for: cached.rootID)
                return .found(cached)
            } catch let error as CKError where Self.isZoneOrRecordGone(error) {
                defaults.removeObject(forKey: ownerKey)
            } catch {
                // Offline or throttled: don't rediscover now.
                return .unreachable
            }
        }

        let owned = orgLocation(rootName: rootName, ownerName: CKCurrentUserDefaultName)
        do {
            _ = try await privateDB.record(for: owned.rootID)
            defaults.set(CKCurrentUserDefaultName, forKey: ownerKey)
            return .found(owned)
        } catch let error as CKError where Self.isZoneOrRecordGone(error) {
            // Not ours: look for the organizer's zone in the shared database.
        } catch {
            return .unreachable
        }

        let zones: [CKRecordZone]
        do {
            zones = try await sharedDB.allRecordZones()
        } catch {
            return .unreachable
        }
        var sawFailure = false
        for zone in zones {
            let rootID = CKRecord.ID(recordName: rootName, zoneID: zone.zoneID)
            do {
                _ = try await sharedDB.record(for: rootID)
                defaults.set(zone.zoneID.ownerName, forKey: ownerKey)
                return .found(OrgLocation(database: sharedDB, rootID: rootID))
            } catch let error as CKError where Self.isZoneOrRecordGone(error) || error.code == .permissionFailure {
                // Another zone (a friend's share, another org).
            } catch {
                sawFailure = true
            }
        }
        return sawFailure ? .unreachable : .gone
    }

    private func orgLocation(rootName: String, ownerName: String) -> OrgLocation {
        if ownerName == CKCurrentUserDefaultName {
            return OrgLocation(
                database: privateDB,
                rootID: CKRecord.ID(recordName: rootName, zoneID: communityZoneID)
            )
        }
        let zoneID = CKRecordZone.ID(zoneName: Self.communityZoneName, ownerName: ownerName)
        return OrgLocation(database: sharedDB, rootID: CKRecord.ID(recordName: rootName, zoneID: zoneID))
    }

    /// Query first, newest first, at most `maxPages` pages of 200 (`isComplete` false when more
    /// remain). Production needs the CDOrgActivity indexes listed on `RecordType.orgActivity`;
    /// without them the query fails and a zone-changes read (no indexes, complete) is filtered on
    /// device instead. Nil when both fail.
    private func orgActivityRecords(
        orgId: UUID,
        at location: OrgLocation,
        since: Date?,
        maxPages: Int
    ) async -> (records: [CKRecord], isComplete: Bool)? {
        let predicate: NSPredicate
        if let since {
            predicate = NSPredicate(format: "orgId == %@ AND occurredAt >= %@", orgId.uuidString, since as NSDate)
        } else {
            predicate = NSPredicate(format: "orgId == %@", orgId.uuidString)
        }
        let query = CKQuery(recordType: RecordType.orgActivity, predicate: predicate)
        query.sortDescriptors = [NSSortDescriptor(key: "occurredAt", ascending: false)]
        let keys = ["orgId", "localRunId", "actorName", "distanceMeters", "durationSeconds", "runMode", "occurredAt"]
        do {
            let (firstMatches, firstCursor) = try await location.database.records(
                matching: query,
                inZoneWith: location.zoneID,
                desiredKeys: keys,
                resultsLimit: Self.orgActivityPageSize
            )
            var records = successfulRecords(firstMatches)
            var cursor = firstCursor
            var pages = 1
            while let next = cursor, pages < maxPages {
                let (moreMatches, nextCursor) = try await location.database.records(
                    continuingMatchFrom: next,
                    desiredKeys: keys,
                    resultsLimit: Self.orgActivityPageSize
                )
                records += successfulRecords(moreMatches)
                cursor = nextCursor
                pages += 1
            }
            return (records: records, isComplete: cursor == nil)
        } catch {
            guard let dumped = await recordsInZoneIfFetched(location.zoneID, database: location.database) else {
                return nil
            }
            let matching = dumped.filter { record in
                guard record.recordType == RecordType.orgActivity,
                      (record["orgId"] as? String) == orgId.uuidString else { return false }
                guard let since else { return true }
                return ((record["occurredAt"] as? Date) ?? .distantPast) >= since
            }
            return (records: matching, isComplete: true)
        }
    }

    /// Non-atomic batch deletes. Only names CloudKit confirms (deleted, or already gone) are
    /// finished; the rest stay queued for `retryOrgActivityWithdrawals`.
    private func deleteOrgActivityRecords(_ recordIDs: [CKRecord.ID], in database: CKDatabase) async {
        var start = 0
        while start < recordIDs.count {
            let end = min(start + Self.orgActivityDeleteBatch, recordIDs.count)
            let batch = Array(recordIDs[start..<end])
            start = end
            var confirmed = Set<String>()
            do {
                let results = try await database.modifyRecords(
                    saving: [],
                    deleting: batch,
                    savePolicy: .ifServerRecordUnchanged,
                    atomically: false
                )
                for recordID in batch {
                    if case .success = results.deleteResults[recordID] {
                        confirmed.insert(recordID.recordName)
                    } else if case .failure(let error) = results.deleteResults[recordID],
                              Self.isGoneCode(Self.ckErrorCode(error, for: recordID)) {
                        confirmed.insert(recordID.recordName)
                    }
                }
            } catch {
                // A partial failure still says which records are already gone.
                for recordID in batch where Self.isGoneCode(Self.ckErrorCode(error, for: recordID)) {
                    confirmed.insert(recordID.recordName)
                }
                #if DEBUG
                print("CloudKitShareService: org activity delete failed — \(error.localizedDescription)")
                #endif
            }
            finishOrgActivityDeletes(confirmed)
        }
    }

    /// This account's user record name; falls back to the last one seen when offline.
    private func currentUserRecordName() async -> String? {
        if let userID = try? await container.userRecordID() {
            UserDefaults.standard.set(userID.recordName, forKey: Self.userRecordNameKey)
            return userID.recordName
        }
        return UserDefaults.standard.string(forKey: Self.userRecordNameKey)
    }

    /// The creator reads as `__defaultOwner__` in our own private DB; in a shared DB it may be our
    /// real user record name instead, so both count.
    private func isMine(_ record: CKRecord, myUserRecordName: String?) -> Bool {
        guard let creator = record.creatorUserRecordID?.recordName else { return false }
        if creator == CKCurrentUserDefaultName { return true }
        guard let myUserRecordName else { return false }
        return creator == myUserRecordName
    }

    private func isOrgActivityPublishingSuspended() -> Bool {
        orgActivityStateLock.lock()
        defer { orgActivityStateLock.unlock() }
        return orgActivityPublishingSuspended
    }

    private func markOrgActivityRunsWithdrawn(_ runIds: [UUID]) {
        orgActivityStateLock.lock()
        withdrawnOrgActivityRunIDs.formUnion(runIds)
        orgActivityStateLock.unlock()
    }

    private func isOrgActivityRunWithdrawn(_ runId: UUID) -> Bool {
        orgActivityStateLock.lock()
        defer { orgActivityStateLock.unlock() }
        return withdrawnOrgActivityRunIDs.contains(runId)
    }

    private func publishedOrgActivityNames() -> [String] {
        UserDefaults.standard.stringArray(forKey: Self.publishedOrgActivityKey) ?? []
    }

    private func pendingOrgActivityDeletes() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.pendingOrgActivityDeletesKey) ?? [])
    }

    private func rememberPublishedOrgActivity(_ recordName: String) {
        orgActivityStateLock.lock()
        defer { orgActivityStateLock.unlock() }
        let defaults = UserDefaults.standard
        var names = defaults.stringArray(forKey: Self.publishedOrgActivityKey) ?? []
        guard !names.contains(recordName) else { return }
        names.append(recordName)
        if names.count > Self.maxTrackedOrgActivity {
            names.removeFirst(names.count - Self.maxTrackedOrgActivity)
        }
        defaults.set(names, forKey: Self.publishedOrgActivityKey)
    }

    /// Queues deletes. Only names `retryOrgActivityWithdrawals` can map back to an org are kept.
    private func addPendingOrgActivityDeletes(_ recordNames: [String]) {
        let additions = recordNames.filter { Self.activityIDs(fromRecordName: $0) != nil }
        guard !additions.isEmpty else { return }
        orgActivityStateLock.lock()
        defer { orgActivityStateLock.unlock() }
        let defaults = UserDefaults.standard
        var names = defaults.stringArray(forKey: Self.pendingOrgActivityDeletesKey) ?? []
        var known = Set(names)
        for name in additions where !known.contains(name) {
            known.insert(name)
            names.append(name)
        }
        if names.count > Self.maxPendingOrgActivityDeletes {
            names.removeFirst(names.count - Self.maxPendingOrgActivityDeletes)
        }
        defaults.set(names, forKey: Self.pendingOrgActivityDeletesKey)
    }

    /// Deleted on the server, or nothing left there we could delete: stop tracking and retrying.
    private func finishOrgActivityDeletes(_ recordNames: Set<String>) {
        guard !recordNames.isEmpty else { return }
        orgActivityStateLock.lock()
        defer { orgActivityStateLock.unlock() }
        let defaults = UserDefaults.standard
        for key in [Self.publishedOrgActivityKey, Self.pendingOrgActivityDeletesKey] {
            guard let names = defaults.stringArray(forKey: key) else { continue }
            let kept = names.filter { !recordNames.contains($0) }
            if kept.count != names.count {
                defaults.set(kept, forKey: key)
            }
        }
    }

    /// The error code for one record, looking inside a partial failure.
    private static func ckErrorCode(_ error: Error, for recordID: CKRecord.ID) -> CKError.Code? {
        guard let ckError = error as? CKError else { return nil }
        if ckError.code == .partialFailure,
           let itemError = ckError.partialErrorsByItemID?[recordID] as? CKError {
            return itemError.code
        }
        return ckError.code
    }

    /// The org root or its zone no longer exists for us (share deleted, or we were removed).
    private static func isZoneOrRecordGone(_ error: CKError) -> Bool {
        isGoneCode(error.code)
    }

    private static func isGoneCode(_ code: CKError.Code?) -> Bool {
        guard let code else { return false }
        switch code {
        case .unknownItem, .zoneNotFound, .userDeletedZone:
            return true
        default:
            return false
        }
    }

    // MARK: - Delete

    /// Delete Account: remove everything this user has in the community databases. The history backup is
    /// not here; it sits in the default zone and `CadenceBackupService.deleteBackup` removes it.
    func stopAllShares() async -> [String] {
        // First, because it reads our own code and friends' codes from the zones deleted below.
        var errors = await deleteMyPublicRecords()
        do {
            // The whole zone in one step: our shares, friend root, shared summaries, and the orgs we own
            // with their activity, heat alerts, keys and workout boards.
            try await privateDB.deleteRecordZone(withID: communityZoneID)
        } catch let error as CKError where Self.isGoneCode(error.code) {
            // Never shared anything, or already deleted.
        } catch {
            errors.append("community zone: \(error.localizedDescription)")
        }
        errors.append(contentsOf: await leaveSharedZones())
        // Kept after a failure: the user can still cancel, and nothing on this iPhone may be wiped before then.
        if errors.isEmpty {
            UserDefaults.standard.removeObject(forKey: acceptedFriendsKey)
        }
        return errors
    }

    /// Leave every share we joined. Each is tried on its own, so one failure doesn't keep the rest,
    /// and a share its owner already ended counts as left.
    private func leaveSharedZones() async -> [String] {
        let zones: [CKRecordZone]
        do {
            zones = try await sharedDB.allRecordZones()
        } catch {
            return ["leave shares: \(error.localizedDescription)"]
        }
        var errors: [String] = []
        for zone in zones {
            do {
                try await sharedDB.deleteRecordZone(withID: zone.zoneID)
            } catch let error as CKError where Self.isGoneCode(error.code) {
                continue
            } catch {
                errors.append("leave share: \(error.localizedDescription)")
            }
        }
        return errors
    }

    /// Delete this user's records in the public database: invites, friend card and friend replies.
    /// Each record is tried on its own, so one failure doesn't keep the rest.
    private func deleteMyPublicRecords() async -> [String] {
        var names = await publicInviteRecordNames()
        var errors: [String] = []
        if let user = await currentUserRecordName() {
            names.append("friend-card-\(user)")
            for code in await joinedFriendCodes() {
                names.append(reciprocalRecordName(ownerInviteCode: code, userRecordName: user))
            }
        } else {
            errors.append("public friend records: no iCloud user")
        }
        for name in names {
            do {
                try await publicDB.deleteRecord(withID: CKRecord.ID(recordName: name))
            } catch let error as CKError where Self.isGoneCode(error.code) {
                continue
            } catch {
                errors.append("public record: \(error.localizedDescription)")
            }
        }
        return errors
    }

    /// Our own invites. The friend code is read from our friend root too, since a reinstall clears the local copy.
    private func publicInviteRecordNames() async -> [String] {
        let defaults = UserDefaults.standard
        let rootID = CKRecord.ID(recordName: Self.friendRootName, zoneID: communityZoneID)
        let root = try? await privateDB.record(for: rootID)
        let friendCodes = [root?["inviteCode"] as? String, defaults.string(forKey: friendCodeKey)]
            .compactMap { $0?.uppercased() }
        let orgCodes = defaults.stringArray(forKey: "community.orgInviteCodes") ?? []
        return Set(friendCodes).map { "friend-invite-\($0)" } + orgCodes.map { "org-invite-\($0.uppercased())" }
    }

    /// Friends' codes we entered: the ones saved on this device, plus those on friend roots still shared
    /// with us, which covers joins from before this list existed and from before a reinstall.
    private func joinedFriendCodes() async -> Set<String> {
        var codes = Set(UserDefaults.standard.stringArray(forKey: Self.joinedFriendCodesKey) ?? [])
        for zone in (try? await sharedDB.allRecordZones()) ?? [] {
            if let code = await fetchFriendRoot(in: zone.zoneID)?["inviteCode"] as? String {
                codes.insert(code.uppercased())
            }
        }
        return codes
    }

    private func rememberJoinedFriendCode(_ code: String) {
        let saved = UserDefaults.standard.stringArray(forKey: Self.joinedFriendCodesKey) ?? []
        UserDefaults.standard.set(Array(Set(saved).union([code.uppercased()])), forKey: Self.joinedFriendCodesKey)
    }

    private func reciprocalRecordName(ownerInviteCode: String, userRecordName: String) -> String {
        "friend-reciprocal-\(ownerInviteCode.uppercased())-\(sanitizeRecordName(userRecordName))"
    }

    // MARK: - Internals

    private var communityZoneID: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: Self.communityZoneName, ownerName: CKCurrentUserDefaultName)
    }

    private func ensureCommunityZone() async throws {
        let zoneID = communityZoneID
        do {
            _ = try await privateDB.recordZone(for: zoneID)
        } catch {
            _ = try await privateDB.save(CKRecordZone(zoneID: zoneID))
        }
    }

    private func fetchOrCreate(recordID: CKRecord.ID, type: String, database: CKDatabase) async throws -> CKRecord {
        do {
            return try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return CKRecord(recordType: type, recordID: recordID)
        }
    }

    private func saveRootAndShare(root: CKRecord, share: CKShare) async throws -> (root: CKRecord, share: CKShare) {
        let results = try await privateDB.modifyRecords(
            saving: [root, share],
            deleting: [],
            savePolicy: .changedKeys,
            atomically: true
        )
        var savedRoot = root
        var savedShare = share
        if case .success(let record) = results.saveResults[root.recordID] {
            savedRoot = record
        } else if case .failure(let error) = results.saveResults[root.recordID] {
            throw error
        }
        if case .success(let record) = results.saveResults[share.recordID], let asShare = record as? CKShare {
            savedShare = asShare
        } else if case .failure(let error) = results.saveResults[share.recordID] {
            throw error
        }
        return (savedRoot, savedShare)
    }

    private func loadOwnedFriendShare() async throws -> (root: CKRecord, share: CKShare)? {
        try await ensureCommunityZone()
        let rootID = CKRecord.ID(recordName: Self.friendRootName, zoneID: communityZoneID)
        let root = try await privateDB.record(for: rootID)
        guard let shareRef = root.share else { return nil }
        let shareRecord = try await privateDB.record(for: shareRef.recordID)
        guard let share = shareRecord as? CKShare else { return nil }
        return (root, share)
    }

    private func resolveShareURL(_ share: CKShare) async throws -> URL {
        if let url = share.url { return url }
        let fresh = try await privateDB.record(for: share.recordID)
        if let asShare = fresh as? CKShare, let url = asShare.url {
            return url
        }
        throw CommunityBackendError.unavailable("Cadence could not create an invite link. Try Text invite again.")
    }

    static func mappedShareAcceptError(_ error: Error) -> CommunityBackendError {
        let raw = error.localizedDescription.lowercased()
        if let ck = error as? CKError {
            switch ck.code {
            case .unknownItem, .serverRejectedRequest, .invalidArguments:
                return .unavailable("This invite is no longer valid. Ask them to send a new Text invite.")
            default:
                break
            }
        }
        if raw.contains("share not found") || raw.contains("notfound") || raw.contains("not found") {
            return .unavailable("This invite is no longer valid. Ask them to send a new Text invite.")
        }
        return .unavailable("This invite is no longer valid. Ask them to send a new Text invite.")
    }

    private func savePublicInvite(recordName: String, type: String, code: String, shareURL: String, title: String) async throws {
        let recordID = CKRecord.ID(recordName: recordName)
        let record = try await fetchOrCreate(recordID: recordID, type: type, database: publicDB)
        record["inviteCode"] = code as CKRecordValue
        record["shareURL"] = shareURL as CKRecordValue
        record["title"] = title as CKRecordValue
        _ = try await publicDB.save(record)
    }

    private func fetchPublicShareURL(recordName: String) async throws -> URL {
        let record = try await publicDB.record(for: CKRecord.ID(recordName: recordName))
        guard let string = record["shareURL"] as? String, let url = URL(string: string) else {
            throw CommunityBackendError.unavailable("Invite is missing a share URL.")
        }
        return url
    }

    private func saveReciprocal(
        ownerInviteCode: String,
        shareURL: URL,
        displayName: String?,
        username: String?,
        userType: String?
    ) async throws {
        let userID = try await container.userRecordID()
        let recordName = reciprocalRecordName(ownerInviteCode: ownerInviteCode, userRecordName: userID.recordName)
        // Before the save, so a reply that lands just as the app closes can still be found.
        rememberJoinedFriendCode(ownerInviteCode)
        let record = try await fetchOrCreate(
            recordID: CKRecord.ID(recordName: recordName),
            type: RecordType.friendReciprocal,
            database: publicDB
        )
        record["ownerInviteCode"] = ownerInviteCode.uppercased() as CKRecordValue
        record["joinerUserRecordName"] = userID.recordName as CKRecordValue
        record["shareURL"] = shareURL.absoluteString as CKRecordValue
        let name = CommunityIdentity.humanDisplayName(displayName ?? username)
        record["displayName"] = name as CKRecordValue
        let handle = CommunityIdentity.humanUsername(username, displayName: name)
        if handle != "accepted" {
            record["username"] = handle as CKRecordValue
        }
        if let userType, !userType.isEmpty {
            record["userType"] = userType as CKRecordValue
        }
        _ = try await publicDB.save(record)
    }

    private func packOrganization(record: CKRecord, database: CKDatabase) async throws -> AcceptedOrganization {
        let idString = record["orgId"] as? String ?? record.recordID.recordName.replacingOccurrences(of: "org-", with: "")
        guard let id = UUID(uuidString: idString) else {
            throw OrganizationRepositoryError.inviteNotFoundLocally
        }
        let name = record["name"] as? String ?? "Organization"
        let code = record["inviteCode"] as? String ?? ""
        let branch = record["serviceBranch"] as? String
        var members: [(name: String, role: OrganizationRole)] = []
        if let shareRef = record.share,
           let shareRecord = try? await database.record(for: shareRef.recordID),
           let share = shareRecord as? CKShare {
            for participant in share.participants {
                let labeled = await labeledFriend(from: participant)
                members.append((labeled.displayName, participant.role == .owner ? OrganizationRole.organizer : .member))
            }
        }
        return AcceptedOrganization(
            id: id,
            name: name,
            inviteCode: code,
            serviceBranch: branch,
            role: .member,
            memberNames: members
        )
    }

    private func existingOrNewFriendCode() -> String {
        if let existing = UserDefaults.standard.string(forKey: friendCodeKey), existing.count >= 4 {
            return existing.uppercased()
        }
        let code = String(UUID().uuidString.prefix(8)).uppercased()
        UserDefaults.standard.set(code, forKey: friendCodeKey)
        return code
    }

    private func labeledFriend(from participant: CKShare.Participant) async -> (displayName: String, username: String, userType: String) {
        var card: (displayName: String?, username: String?, userType: String?)?
        if let ckName = participant.userIdentity.userRecordID?.recordName {
            card = try? await fetchFriendCard(userRecordName: ckName)
            if card == nil || CommunityIdentity.isOpaqueIdentity(card?.displayName) {
                if let rec = await fetchReciprocalCard(for: ckName) {
                    card = rec
                }
            }
        }
        let fromIdentity = displayName(for: participant)
        let display = CommunityIdentity.humanDisplayName(card?.displayName ?? fromIdentity)
        let username = CommunityIdentity.humanUsername(card?.username, displayName: display)
        return (display, username, card?.userType ?? "civilian")
    }

    private func fetchFriendCard(userRecordName: String) async throws -> (displayName: String?, username: String?, userType: String?) {
        let record = try await publicDB.record(for: CKRecord.ID(recordName: "friend-card-\(userRecordName)"))
        return (
            record["displayName"] as? String,
            record["username"] as? String,
            record["userType"] as? String
        )
    }

    private func fetchReciprocalCard(for userRecordName: String) async -> (displayName: String?, username: String?, userType: String?)? {
        let myCode = UserDefaults.standard.string(forKey: friendCodeKey)?.uppercased()
        guard let myCode else { return nil }
        let recordName = "friend-reciprocal-\(myCode)-\(sanitizeRecordName(userRecordName))"
        guard let record = try? await publicDB.record(for: CKRecord.ID(recordName: recordName)) else { return nil }
        return (
            record["displayName"] as? String,
            record["username"] as? String,
            record["userType"] as? String
        )
    }

    private func displayName(for participant: CKShare.Participant) -> String {
        let comps = participant.userIdentity.nameComponents
        let joined = [comps?.givenName, comps?.familyName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if !CommunityIdentity.isOpaqueIdentity(joined) { return joined }
        return "Friend"
    }

    static func isCloudKitRecordName(_ raw: String) -> Bool {
        CommunityIdentity.isCloudKitRecordName(raw)
    }

    static func humanDisplayName(_ raw: String?) -> String {
        CommunityIdentity.humanDisplayName(raw)
    }

    static func humanUsername(_ raw: String?, displayName: String) -> String {
        CommunityIdentity.humanUsername(raw, displayName: displayName)
    }

    private func fetchFriendRoot(in zoneID: CKRecordZone.ID) async -> CKRecord? {
        let rootID = CKRecord.ID(recordName: Self.friendRootName, zoneID: zoneID)
        do {
            let record = try await sharedDB.record(for: rootID)
            if record.recordType == RecordType.friendRoot { return record }
        } catch let error as CKError where Self.isZoneOrRecordGone(error) || error.code == .permissionFailure {
            // Not shared with us, e.g. an organizer who isn't a friend. The root is always
            // "friend-root", so a zone read can't find it either; it would only download every
            // org activity record in that zone.
            return nil
        } catch {
            // Transient: try the zone read below.
        }
        let dumped = await recordsInZone(zoneID, database: sharedDB)
        return dumped.first(where: { $0.recordType == RecordType.friendRoot })
    }

    private func fetchRecordWithRetry(id: CKRecord.ID, database: CKDatabase) async -> CKRecord? {
        if let record = try? await database.record(for: id) { return record }
        try? await Task.sleep(nanoseconds: 400_000_000)
        return try? await database.record(for: id)
    }

    private func privateSharedSummaries(scope: String) async -> (distance: Double, duration: Double, pace: Double?, count: Int) {
        let query = CKQuery(recordType: RecordType.sharedSummary, predicate: NSPredicate(value: true))
        if let (matches, _) = try? await privateDB.records(
            matching: query,
            inZoneWith: communityZoneID,
            desiredKeys: ["distanceMeters", "durationSeconds", "paceSecondsPerMile", "shareWithFriends", "startedAt"]
        ) {
            return reduceSummaries(successfulRecords(matches), scope: scope)
        }
        let dumped = await recordsInZone(communityZoneID, database: privateDB)
        return reduceSummaries(dumped.filter { $0.recordType == RecordType.sharedSummary }, scope: scope)
    }

    private func sharedSummaries(in zoneID: CKRecordZone.ID, scope: String) async -> (distance: Double, duration: Double, pace: Double?, count: Int) {
        let query = CKQuery(recordType: RecordType.sharedSummary, predicate: NSPredicate(value: true))
        if let (matches, _) = try? await sharedDB.records(
            matching: query,
            inZoneWith: zoneID,
            desiredKeys: ["distanceMeters", "durationSeconds", "paceSecondsPerMile", "shareWithFriends", "routeIncluded", "startedAt"]
        ) {
            return reduceSummaries(successfulRecords(matches), scope: scope)
        }
        let dumped = await recordsInZone(zoneID, database: sharedDB)
        return reduceSummaries(dumped.filter { $0.recordType == RecordType.sharedSummary }, scope: scope)
    }

    private func successfulRecords(_ matches: [(CKRecord.ID, Result<CKRecord, Error>)]) -> [CKRecord] {
        matches.compactMap { _, result in
            if case .success(let record) = result { return record }
            return nil
        }
    }

    private func reduceSummaries(
        _ records: [CKRecord],
        scope: String
    ) -> (distance: Double, duration: Double, pace: Double?, count: Int) {
        var distance = 0.0
        var duration = 0.0
        var paceSum = 0.0
        var paceN = 0
        var count = 0
        for record in records {
            if ckBool(record, "shareWithFriends") == false { continue }
            if ckBool(record, "routeIncluded") == true { continue }
            if let started = record["startedAt"] as? Date, !Self.isDate(started, inLeaderboardScope: scope) {
                continue
            }
            distance += ckDouble(record, "distanceMeters") ?? 0
            duration += ckDouble(record, "durationSeconds") ?? 0
            if let pace = ckDouble(record, "paceSecondsPerMile"), pace > 0 {
                paceSum += pace
                paceN += 1
            }
            count += 1
        }
        return (distance, duration, paceN > 0 ? paceSum / Double(paceN) : nil, count)
    }

    static func isDate(_ date: Date, inLeaderboardScope scope: String) -> Bool {
        let calendar = Calendar.current
        let now = Date()
        switch scope.lowercased() {
        case "day":
            return calendar.isDate(date, inSameDayAs: now)
        case "week":
            guard let start = calendar.date(byAdding: .day, value: -7, to: now) else { return true }
            return date >= start
        case "month":
            guard let start = calendar.date(byAdding: .month, value: -1, to: now) else { return true }
            return date >= start
        case "year":
            return calendar.component(.year, from: date) == calendar.component(.year, from: now)
        default:
            return true
        }
    }

    private func backfillSharedSummariesFromPrivateRuns() async {
        guard CommunityPreferences.shareAllSummariesWithFriends else { return }
        guard (try? await loadOwnedFriendShare()) != nil else { return }
        let query = CKQuery(recordType: "CDRunSummary", predicate: NSPredicate(value: true))
        guard let (matches, _) = try? await privateDB.records(
            matching: query,
            desiredKeys: ["localRunId", "distanceMeters", "durationSeconds", "paceSecondsPerMile", "runMode", "startedAt", "exertionScore"]
        ) else { return }
        for (_, result) in matches {
            guard case .success(let record) = result else { continue }
            guard let idString = record["localRunId"] as? String, let uuid = UUID(uuidString: idString) else { continue }
            let summary = CommunityRunSummary(
                localRunId: uuid,
                distanceMeters: ckDouble(record, "distanceMeters") ?? 0,
                durationSeconds: ckDouble(record, "durationSeconds") ?? 0,
                paceSecondsPerMile: ckDouble(record, "paceSecondsPerMile"),
                runMode: (record["runMode"] as? String) ?? "easy",
                startedAt: (record["startedAt"] as? Date) ?? .now,
                exertionScore: ckDouble(record, "exertionScore"),
                costIndex: nil,
                outputIndex: nil,
                heatMultiplier: nil,
                objectiveBaseline: nil,
                strainTier: nil,
                isRecovery: nil,
                countsTowardHistory: nil,
                strainPlainLanguage: nil,
                costResidual: nil
            )
            await publishSharedSummary(summary)
        }
    }

    private func recordsInZone(_ zoneID: CKRecordZone.ID, database: CKDatabase) async -> [CKRecord] {
        await withCheckedContinuation { continuation in
            let collector = ZoneRecordCollector()
            let config = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
            let operation = CKFetchRecordZoneChangesOperation(
                recordZoneIDs: [zoneID],
                configurationsByRecordZoneID: [zoneID: config]
            )
            operation.fetchAllChanges = true
            operation.qualityOfService = .userInitiated
            operation.recordWasChangedBlock = { _, result in
                if case .success(let record) = result {
                    collector.add(record)
                }
            }
            operation.fetchRecordZoneChangesResultBlock = { _ in
                continuation.resume(returning: collector.records)
            }
            database.add(operation)
        }
    }

    /// Like `recordsInZone`, but nil when the fetch fails, so a failure never reads as "empty".
    private func recordsInZoneIfFetched(_ zoneID: CKRecordZone.ID, database: CKDatabase) async -> [CKRecord]? {
        await withCheckedContinuation { (continuation: CheckedContinuation<[CKRecord]?, Never>) in
            let collector = ZoneRecordCollector()
            let config = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
            let operation = CKFetchRecordZoneChangesOperation(
                recordZoneIDs: [zoneID],
                configurationsByRecordZoneID: [zoneID: config]
            )
            operation.fetchAllChanges = true
            operation.qualityOfService = .userInitiated
            operation.recordWasChangedBlock = { _, result in
                if case .success(let record) = result {
                    collector.add(record)
                }
            }
            operation.recordZoneFetchResultBlock = { _, result in
                if case .failure = result {
                    collector.markFailed()
                }
            }
            operation.fetchRecordZoneChangesResultBlock = { result in
                if case .failure = result {
                    collector.markFailed()
                }
                let records: [CKRecord]? = collector.didFail ? nil : collector.records
                continuation.resume(returning: records)
            }
            database.add(operation)
        }
    }

    private func ckDouble(_ record: CKRecord, _ key: String) -> Double? {
        if let d = record[key] as? Double { return d }
        if let n = record[key] as? NSNumber { return n.doubleValue }
        if let i = record[key] as? Int { return Double(i) }
        return nil
    }

    private func ckBool(_ record: CKRecord, _ key: String) -> Bool? {
        if let b = record[key] as? Bool { return b }
        if let n = record[key] as? NSNumber { return n.boolValue }
        return nil
    }

    private func packSharedFriend(_ record: CKRecord) -> (key: String, friend: RemoteFriend) {
        let name = CommunityIdentity.humanDisplayName(
            (record["displayName"] as? String)?.nilIfEmpty
                ?? (record["username"] as? String)?.nilIfEmpty
        )
        let username = CommunityIdentity.humanUsername(
            (record["username"] as? String)?.nilIfEmpty,
            displayName: name
        )
        let key = record.recordID.zoneID.ownerName
        let friend = RemoteFriend(
            userId: stableUUID(key),
            username: username,
            displayName: name,
            avatarUrl: nil,
            userType: (record["userType"] as? String) ?? "civilian",
            friendshipId: stableUUID("share-\(key)"),
            status: "accepted",
            since: ""
        )
        return (key, friend)
    }

    private func remoteFriend(from cached: CachedAcceptedFriend) -> RemoteFriend {
        RemoteFriend(
            userId: stableUUID(cached.key),
            username: cached.username,
            displayName: cached.displayName,
            avatarUrl: nil,
            userType: cached.userType,
            friendshipId: stableUUID("cache-\(cached.key)"),
            status: "accepted",
            since: ""
        )
    }

    private func rememberAcceptedFriend(key: String, username: String, displayName: String, userType: String) {
        let name = CommunityIdentity.humanDisplayName(displayName)
        let handle = CommunityIdentity.humanUsername(username, displayName: name)
        let next = CachedAcceptedFriend(key: key, username: handle, displayName: name, userType: userType)
        var all = loadCachedFriends()
        if let idx = all.firstIndex(where: { $0.key == key }) {
            let current = all[idx]
            let currentOpaque = CommunityIdentity.isOpaqueIdentity(current.displayName) || current.displayName == "Friend"
            let nextOpaque = CommunityIdentity.isOpaqueIdentity(next.displayName) || next.displayName == "Friend"
            if currentOpaque || !nextOpaque {
                all[idx] = next
            }
        } else {
            all.append(next)
        }
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: acceptedFriendsKey)
        }
    }

    private func loadCachedFriends() -> [CachedAcceptedFriend] {
        guard let data = UserDefaults.standard.data(forKey: acceptedFriendsKey) else { return [] }
        return (try? JSONDecoder().decode([CachedAcceptedFriend].self, from: data)) ?? []
    }

    private func sanitizeRecordName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let scaled = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(String(scaled).prefix(180))
    }

    private func stableUUID(_ raw: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        let data = Array(raw.utf8)
        for (i, b) in data.enumerated() {
            bytes[i % 16] ^= b
        }
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

private struct CachedAcceptedFriend: Codable, Equatable {
    var key: String
    var username: String
    var displayName: String
    var userType: String
}

private final class ZoneRecordCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CKRecord] = []
    private var failed = false

    func add(_ record: CKRecord) {
        lock.lock()
        storage.append(record)
        lock.unlock()
    }

    func markFailed() {
        lock.lock()
        failed = true
        lock.unlock()
    }

    var didFail: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failed
    }

    var records: [CKRecord] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private extension String {
    var nilIfEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

// MARK: - Org zones for sealed heat alerts (OrgHeatAlertService)

extension CloudKitShareService {
    /// An org's CloudKit zone as this user reaches it.
    struct OrgZone {
        let database: CKDatabase
        let rootID: CKRecord.ID
        var zoneID: CKRecordZone.ID { rootID.zoneID }
        /// The zone is in our private database: we own the org (its organizer).
        var isOwned: Bool { database.databaseScope == .private }
    }

    /// Nil when the org can't be reached or is gone (same lookup as org activity).
    func orgZone(orgId: UUID) async -> OrgZone? {
        guard let location = await resolveOrgLocation(orgId: orgId) else { return nil }
        return OrgZone(database: location.database, rootID: location.rootID)
    }

    func userRecordNameForOrgs() async -> String? {
        await currentUserRecordName()
    }

    func isMyRecord(_ record: CKRecord, myUserRecordName: String?) -> Bool {
        isMine(record, myUserRecordName: myUserRecordName)
    }

    /// One org's records of `type`, optionally between two `occurredAt` bounds. Query first (needs
    /// QUERYABLE `orgId` and QUERYABLE + SORTABLE `occurredAt` in production); without the indexes
    /// a zone read is filtered on device. Nil when both fail.
    func orgRecords(type: String, orgId: UUID, in zone: OrgZone, from: Date?, before: Date?) async -> [CKRecord]? {
        var clauses = ["orgId == %@"]
        var args: [Any] = [orgId.uuidString]
        if let from { clauses.append("occurredAt >= %@"); args.append(from as NSDate) }
        if let before { clauses.append("occurredAt < %@"); args.append(before as NSDate) }
        let query = CKQuery(recordType: type, predicate: NSPredicate(format: clauses.joined(separator: " AND "), argumentArray: args))
        do {
            let (matches, _) = try await zone.database.records(matching: query, inZoneWith: zone.zoneID, resultsLimit: 400)
            return successfulRecords(matches)
        } catch {
            guard let dumped = await recordsInZoneIfFetched(zone.zoneID, database: zone.database) else { return nil }
            return dumped.filter { record in
                guard record.recordType == type, (record["orgId"] as? String) == orgId.uuidString else { return false }
                let at = (record["occurredAt"] as? Date) ?? .distantPast
                if let from, at < from { return false }
                if let before, at >= before { return false }
                return true
            }
        }
    }
}
