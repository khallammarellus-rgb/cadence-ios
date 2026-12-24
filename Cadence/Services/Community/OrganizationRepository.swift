import CryptoKit
import Foundation
import OSLog
import SwiftData

/// Organization create/join/sync.
/// - **Local-first** when AWS is off (SwiftData shells + invite codes on-device).
/// - Optional HTTP sync when `APIConfiguration.isConfigured` (archived AWS re-plug).
/// - CloudKit: the org share carries name/code plus members' run activity (`syncCloudActivity`).
@MainActor
final class OrganizationRepository: ObservableObject {
    static let shared = OrganizationRepository()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Organization")

    @Published private(set) var lastError: String?
    @Published private(set) var isSyncing = false

    private let client = CadenceAPIClient.shared

    /// Org activity older than this is neither fetched nor kept.
    private static let cloudActivityWindow: TimeInterval = 30 * 24 * 60 * 60
    /// Organizers delete their org's activity from CloudKit past this age (nobody reads it).
    private static let cloudActivityServerRetention: TimeInterval = 35 * 24 * 60 * 60
    /// Launch, resume, tab appearances and background refresh overlap; one pull per interval.
    private static let cloudActivityMinimumInterval: TimeInterval = 30
    /// Members' activity dated further ahead than this (a badly wrong clock) is not shown.
    private static let cloudActivityMaxFutureSkew: TimeInterval = 24 * 60 * 60
    private var isSyncingCloudActivity = false
    private var lastCloudActivitySyncAt: Date?

    private init() {}

    func syncAll(into context: ModelContext) async {
        guard APIConfiguration.isConfigured, AuthSessionManager.shared.isAuthenticated else { return }
        // Ensure we have a live JWT before hitting community APIs.
        do {
            _ = try await AuthSessionManager.shared.validIDToken()
        } catch {
            // Stale session — sign-in gate will handle; don't spam console.
            return
        }

        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        do {
            let remoteOrgs = try await client.listOrganizations()
            try upsertOrganizations(remoteOrgs, context: context)

            for org in remoteOrgs {
                try await syncOrgDetails(orgId: org.id, context: context)
            }

            try context.save()
            // Community inbox lives in NotificationInboxStore (not org-scoped).
            await NotificationInboxStore.shared.refresh()
        } catch let error as CadenceAPIError where error == .unauthorized {
            lastError = error.localizedDescription
            // Avoid noisy "OrganizationRepository: unauthorized" on every cold launch with bad tokens.
        } catch {
            lastError = error.localizedDescription
            Self.log.error("\(String(describing: error), privacy: .public)")
        }
    }

    /// Creates an organization. **Local-first** (SwiftData) when AWS is off; optional HTTP when re-plugged.
    func createOrganization(
        name: String,
        serviceBranch: ServiceBranch? = nil,
        context: ModelContext
    ) async throws -> Organization {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            throw OrganizationRepositoryError.invalidName
        }

        if !APIConfiguration.isConfigured {
            let org = try createOrganizationLocally(
                name: trimmed,
                serviceBranch: serviceBranch,
                context: context
            )
            #if !CADENCE_DELTA
            do {
                try await CloudKitShareService.shared.publishOrganization(
                    id: org.id,
                    name: org.name,
                    inviteCode: org.inviteCode,
                    serviceBranch: org.serviceBranch?.rawValue
                )
            } catch {
                lastError = error.localizedDescription
            }
            #endif
            return org
        }

        do {
            let remote = try await client.createOrganization(name: trimmed)
            try upsertOrganizations([remote], context: context)
            try context.save()
            let remoteId = remote.id
            let descriptor = FetchDescriptor<Organization>(predicate: #Predicate { $0.id == remoteId })
            if let existing = try context.fetch(descriptor).first {
                existing.serviceBranch = serviceBranch
                try context.save()
                return existing
            }
            throw CadenceAPIError.decodingFailed
        } catch {
            // AWS failed but user still needs orgs — fall back to local.
            Self.log.error("create remote failed, local fallback: \(String(describing: error), privacy: .public)")
            return try createOrganizationLocally(
                name: trimmed,
                serviceBranch: serviceBranch,
                context: context
            )
        }
    }

    /// Join by invite code. Local-first: matches orgs already on this device (same install / future shared store).
    func joinOrganization(code: String, context: ModelContext) async throws -> Organization {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalized.count >= 4 else {
            throw OrganizationRepositoryError.invalidInviteCode
        }

        if !APIConfiguration.isConfigured {
            #if !CADENCE_DELTA
            do {
                let accepted = try await CloudKitShareService.shared.acceptOrgInvite(code: normalized)
                let org = try upsertAcceptedCloudOrg(accepted, context: context)
                // Members' recent runs for the Activity Log and Unit widget, without waiting
                // for the next sync.
                lastCloudActivitySyncAt = nil
                Task { await self.syncCloudActivity(into: context) }
                return org
            } catch {
                if let local = try? joinOrganizationLocally(code: normalized, context: context) {
                    return local
                }
                throw error
            }
            #else
            return try joinOrganizationLocally(code: normalized, context: context)
            #endif
        }

        do {
            let remote = try await client.joinOrganization(inviteCode: normalized)
            try upsertOrganizations([remote], context: context)
            try await syncOrgDetails(orgId: remote.id, context: context)
            try context.save()
            let remoteId = remote.id
            let descriptor = FetchDescriptor<Organization>(predicate: #Predicate { $0.id == remoteId })
            if let existing = try context.fetch(descriptor).first {
                return existing
            }
            throw CadenceAPIError.decodingFailed
        } catch {
            // Try local code match if remote fails (e.g. offline).
            if let local = try? joinOrganizationLocally(code: normalized, context: context) {
                return local
            }
            throw error
        }
    }

    // MARK: - CloudKit org activity

    /// Pulls members' runs for each of the user's orgs from CloudKit into
    /// `OrganizationActivityEvent` rows (last 30 days), then republishes the Unit widget.
    /// No-op in Delta, when signed out, with the AWS path on, or when CloudKit is unavailable.
    func syncCloudActivity(into context: ModelContext) async {
        #if CADENCE_DELTA
        return
        #else
        guard !APIConfiguration.isConfigured, AuthSessionManager.shared.isAuthenticated else { return }
        guard !isSyncingCloudActivity else { return }
        if let last = lastCloudActivitySyncAt,
           Date().timeIntervalSince(last) < Self.cloudActivityMinimumInterval {
            return
        }
        isSyncingCloudActivity = true
        defer { isSyncingCloudActivity = false }

        if !CloudKitCommunityBackend.shared.isAvailable {
            await CommunityBackendProvider.prepare()
        }
        guard CommunityBackendProvider.current.isAvailable else { return }

        let orgIDs = myOrganizationIDs(in: context)
        let organizerOrgIDs = Set(
            myMemberships(in: context)
                .filter { $0.role == .organizer }
                .map(\.organizationID)
        )
        let windowStart = Date().addingTimeInterval(-Self.cloudActivityWindow)
        let unit = DistanceUnit(rawValue: UserDefaults.standard.string(forKey: "distanceUnitRaw") ?? "") ?? .miles
        // Backs up the CloudKit creator check: a run saved on this device is "You" either way.
        let localRunIDs: Set<UUID> = Set(((try? context.fetch(RunSession.idsOnly)) ?? []).map { $0.id })
        let sharingRuns = CommunityPreferences.shareRunsWithOrganizations

        // Deletes that failed or never ran (run deleted offline, sharing turned off offline), and
        // runs deleted since they were posted. Before the fetch, so they don't come back. An empty
        // or failed run fetch skips the deleted-run check rather than withdrawing every post.
        await CloudKitShareService.shared.retryOrgActivityWithdrawals(
            localRunIDs: localRunIDs.isEmpty ? nil : localRunIDs
        )

        // Runs whose org post failed at save (offline, iCloud full, organizer's share still
        // read-only): retried on every pull instead of waiting for a cold-launch `syncAll`, and
        // before the fetch so the user's own run is in the Activity Log and Unit widget it feeds.
        // Already-posted runs and orgs in publish backoff are skipped. Fetched again after the
        // await above, which a run delete may have run during.
        if sharingRuns {
            let currentRuns = (try? context.fetch(RunSession.summariesNewestFirst)) ?? []
            await RunSummaryUploader.shared.backfillOrgActivity(currentRuns)
        }

        // Heat alerts (opt-in, sealed to organizers): independent of "Share runs with my units".
        // The week's runs are fetched only if heat sharing is on (off by default).
        let heatCutoff = Date().addingTimeInterval(-7 * 86_400)
        await OrgHeatAlertService.shared.syncAsMember(
            runs: (try? context.fetch(FetchDescriptor<RunSession>(predicate: #Predicate { $0.startedAt >= heatCutoff }))) ?? [],
            orgIds: orgIDs.filter { !organizerOrgIDs.contains($0) }
        )

        for orgID in orgIDs {
            if organizerOrgIDs.contains(orgID) {
                await OrgHeatAlertService.shared.syncAsOrganizer(orgId: orgID)
                await CloudKitShareService.shared.ensureOrgShareWritable(orgId: orgID)
                await CloudKitShareService.shared.pruneOrgActivity(
                    orgId: orgID,
                    olderThan: Date().addingTimeInterval(-Self.cloudActivityServerRetention)
                )
            }
            // Nil = unreachable (offline, throttled): keep what we have rather than treating it as
            // "no activity". An org whose share is gone (deleted, or we were removed) comes back
            // empty and complete, which clears its rows below.
            guard var fetched = await CloudKitShareService.shared.fetchOrgActivity(orgId: orgID, since: windowStart) else {
                continue
            }
            if !sharingRuns {
                // "Share runs with my units" is off: take down anything of ours still posted
                // (from before a reinstall, or a backfill that raced the toggle).
                let mine = fetched.activity.filter { $0.isMine }.map { $0.recordName }
                if !mine.isEmpty {
                    await CloudKitShareService.shared.withdrawOrgActivity(orgId: orgID, recordNames: mine)
                    fetched = CloudKitShareService.OrgActivityFetch(
                        activity: fetched.activity.filter { !$0.isMine },
                        isComplete: fetched.isComplete
                    )
                }
            }
            // The awaits above let Delete Account, leaving the org, or run deletes run in between.
            guard AuthSessionManager.shared.isAuthenticated else { return }
            guard myOrganizationIDs(in: context).contains(orgID) else { continue }
            if !localRunIDs.isEmpty,
               let currentRuns = try? context.fetch(RunSession.idsOnly) {
                let deletedMeanwhile = localRunIDs.subtracting(currentRuns.map { $0.id })
                if !deletedMeanwhile.isEmpty {
                    fetched = CloudKitShareService.OrgActivityFetch(
                        activity: fetched.activity.filter { item in
                            guard let runID = item.localRunId else { return true }
                            return !deletedMeanwhile.contains(runID)
                        },
                        isComplete: fetched.isComplete
                    )
                }
            }
            upsertCloudActivity(
                fetched,
                organizationID: orgID,
                windowStart: windowStart,
                unit: unit,
                localRunIDs: localRunIDs,
                context: context
            )
        }

        let expired = (try? context.fetch(FetchDescriptor<OrganizationActivityEvent>(
            predicate: #Predicate { $0.occurredAt < windowStart }
        ))) ?? []
        for event in expired {
            context.delete(event)
        }
        if context.hasChanges {
            try? context.save()
        }
        lastCloudActivitySyncAt = Date()
        WidgetSnapshotPublisher.publishUnit(context: context)
        #endif
    }

    /// Deleted runs: drop their org activity on this device now, and from CloudKit best-effort.
    func withdrawRunActivity(runIDs: [UUID], context: ModelContext) {
        let orgIDs = myOrganizationIDs(in: context)
        guard !runIDs.isEmpty, !orgIDs.isEmpty else { return }

        var eventIDs = Set<UUID>()
        for orgID in orgIDs {
            for runID in runIDs {
                let recordName = CloudKitShareService.orgActivityRecordName(orgId: orgID, runId: runID)
                eventIDs.insert(Self.activityEventID(recordName: recordName))
            }
        }
        let events = (try? context.fetch(FetchDescriptor<OrganizationActivityEvent>())) ?? []
        let doomed = events.filter { eventIDs.contains($0.id) }
        if !doomed.isEmpty {
            for event in doomed {
                context.delete(event)
            }
            try? context.save()
            WidgetSnapshotPublisher.publishUnit(context: context)
        }

        #if !CADENCE_DELTA
        Task {
            for orgID in orgIDs {
                await CloudKitShareService.shared.unpublishOrgActivity(orgId: orgID, runIds: runIDs)
            }
            await OrgHeatAlertService.shared.withdraw(runIDs: runIDs)
        }
        #endif
    }

    /// The local user's membership rows — same rule as `OrganizationView.myOrganizations`:
    /// synced rows use `userID == nil` for "me", legacy rows carry the profile id.
    func myMemberships(in context: ModelContext) -> [OrganizationMembership] {
        let memberships = (try? context.fetch(FetchDescriptor<OrganizationMembership>())) ?? []
        let profiles = (try? context.fetch(FetchDescriptor<UserProfile>())) ?? []
        guard let me = profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first else {
            return memberships
        }
        let mine = memberships.filter {
            $0.userID == nil || $0.userID == me.id || $0.userID == me.remoteUserID
        }
        return mine.isEmpty ? memberships : mine
    }

    /// Organizations on this device the user belongs to, without duplicates.
    func myOrganizationIDs(in context: ModelContext) -> [UUID] {
        let known: Set<UUID> = Set(((try? context.fetch(FetchDescriptor<Organization>())) ?? []).map { $0.id })
        var seen = Set<UUID>()
        return myMemberships(in: context)
            .map(\.organizationID)
            .filter { known.contains($0) && seen.insert($0).inserted }
    }

    private func upsertCloudActivity(
        _ fetched: CloudKitShareService.OrgActivityFetch,
        organizationID: UUID,
        windowStart: Date,
        unit: DistanceUnit,
        localRunIDs: Set<UUID>,
        context: ModelContext
    ) {
        let orgID = organizationID
        let existing = (try? context.fetch(FetchDescriptor<OrganizationActivityEvent>(
            predicate: #Predicate { $0.organizationID == orgID }
        ))) ?? []
        var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var liveIDs = Set<UUID>()
        let now = Date()

        for item in fetched.activity {
            // `occurredAt` comes from other members' devices (a wrong clock, or anyone holding the
            // invite code): a future date would sort first everywhere, and neither expiry nor the
            // organizer's prune would ever remove it. Far ahead, the date means nothing: skip it
            // (and drop any row already stored for it).
            guard item.occurredAt <= now.addingTimeInterval(Self.cloudActivityMaxFutureSkew) else { continue }
            let id = Self.activityEventID(recordName: item.recordName)
            liveIDs.insert(id)
            // Slightly ahead: shown at the time this device first saw it, until its own date passes.
            // Not `now` on every sync, which would keep re-dating it to the top.
            let occurredAt: Date
            if item.occurredAt <= now {
                occurredAt = item.occurredAt
            } else if let stored = byID[id]?.occurredAt, stored <= now {
                occurredAt = stored
            } else {
                occurredAt = now
            }
            let isMine = item.isMine || item.localRunId.map { localRunIDs.contains($0) } == true
            let actor = isMine ? "You" : item.actorName
            let summary = Self.activitySummary(
                runModeRaw: item.runModeRaw,
                distanceMeters: item.distanceMeters,
                durationSeconds: item.durationSeconds,
                unit: unit
            )
            if let event = byID[id] {
                if event.actorDisplayName != actor { event.actorDisplayName = actor }
                if event.summary != summary { event.summary = summary }
                if event.occurredAt != occurredAt { event.occurredAt = occurredAt }
            } else {
                let event = OrganizationActivityEvent(
                    organizationID: orgID,
                    actorDisplayName: actor,
                    summary: summary,
                    occurredAt: occurredAt
                )
                event.id = id
                context.insert(event)
                byID[id] = event
            }
        }

        // A run its owner deleted is gone from the org: drop the local row. When a busy org returned
        // only its newest records, only rows at or after the oldest one fetched can be judged.
        var checkedFrom = windowStart
        if !fetched.isComplete, let oldest = fetched.activity.last?.occurredAt {
            checkedFrom = max(oldest, windowStart)
        }
        for event in existing where event.occurredAt >= checkedFrom && !liveIDs.contains(event.id) {
            context.delete(event)
        }
    }

    /// "Ran 3.1 mi", "Ran 30 min · 3.2 mi", "Finished a HIIT session · 24 min" — in the viewer's unit.
    static func activitySummary(
        runModeRaw: String,
        distanceMeters: Double,
        durationSeconds: Double,
        unit: DistanceUnit
    ) -> String {
        // Values come from other members' devices: keep them finite and in range before `Int(_:)`.
        let seconds = durationSeconds.isFinite ? min(max(durationSeconds, 0), 7 * 24 * 60 * 60) : 0
        let minutes = Int((seconds / 60).rounded())
        let time: String
        if minutes >= 60 {
            time = minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
        } else {
            time = "\(max(minutes, 1)) min"
        }
        let metersPerUnit = unit == .miles ? 1609.34 : 1000
        let units = distanceMeters.isFinite ? distanceMeters / metersPerUnit : 0
        let distance = String(format: "%.1f %@", units, unit.shortLabel)
        // Under ~0.05 of a unit (treadmill without distance, GPS off): describe by time instead.
        let hasDistance = units >= 0.05

        switch RunMode(rawValue: runModeRaw) ?? .distance {
        case .distance:
            return hasDistance ? "Ran \(distance)" : "Ran \(time)"
        case .time:
            return hasDistance ? "Ran \(time) · \(distance)" : "Ran \(time)"
        case .lap:
            return hasDistance ? "Ran laps · \(distance)" : "Ran laps · \(time)"
        case .hiit:
            return "Finished a HIIT session · \(time)"
        case .fartlek:
            return hasDistance ? "Ran a fartlek · \(distance)" : "Ran a fartlek · \(time)"
        }
    }

    /// Stable per CloudKit record (MD5, like `NewsFeedStore.stableUUID`), so re-syncs update rows.
    private static func activityEventID(recordName: String) -> UUID {
        let digest = Insecure.MD5.hash(data: Data("org-activity-event:\(recordName)".utf8))
        var bytes = Array(digest)
        bytes[6] = (bytes[6] & 0x0F) | 0x30
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    // MARK: - Local org shells (no AWS)

    private func createOrganizationLocally(
        name: String,
        serviceBranch: ServiceBranch?,
        context: ModelContext
    ) throws -> Organization {
        let org = Organization(
            name: name,
            inviteCode: Organization.generateInviteCode(),
            visibility: .private,
            bannerStyle: .landscape,
            notificationsEnabled: true,
            serviceBranch: serviceBranch
        )
        context.insert(org)
        // Creator is organizer. userID nil = “me” membership cache used throughout the app.
        let profileID = try currentLocalProfileID(context: context)
        context.insert(OrganizationMembership(
            organizationID: org.id,
            userID: profileID,
            role: .organizer
        ))
        try context.save()
        WidgetSnapshotPublisher.publishUnit(context: context)
        return org
    }

    private func joinOrganizationLocally(code: String, context: ModelContext) throws -> Organization {
        let all = try context.fetch(FetchDescriptor<Organization>())
        guard let org = all.first(where: { $0.inviteCode.uppercased() == code }) else {
            throw OrganizationRepositoryError.inviteNotFoundLocally
        }
        let orgID = org.id
        let profileID = try currentLocalProfileID(context: context)
        let mems = try context.fetch(FetchDescriptor<OrganizationMembership>(
            predicate: #Predicate { $0.organizationID == orgID }
        ))
        let alreadyMember = mems.contains { mem in
            mem.userID == nil || (profileID != nil && mem.userID == profileID)
        }
        if !alreadyMember {
            context.insert(OrganizationMembership(
                organizationID: org.id,
                userID: profileID,
                role: .member
            ))
        }
        try context.save()
        WidgetSnapshotPublisher.publishUnit(context: context)
        return org
    }

    private func upsertAcceptedCloudOrg(
        _ accepted: CloudKitShareService.AcceptedOrganization,
        context: ModelContext
    ) throws -> Organization {
        let existing = try context.fetch(FetchDescriptor<Organization>())
        let org: Organization
        if let found = existing.first(where: { $0.id == accepted.id || $0.inviteCode.uppercased() == accepted.inviteCode.uppercased() }) {
            found.name = accepted.name
            found.inviteCode = accepted.inviteCode
            if let raw = accepted.serviceBranch {
                found.serviceBranchRaw = raw
            }
            org = found
        } else {
            org = Organization(
                name: accepted.name,
                inviteCode: accepted.inviteCode,
                visibility: .private,
                serviceBranch: accepted.serviceBranch.flatMap { ServiceBranch(rawValue: $0) }
            )
            org.id = accepted.id
            context.insert(org)
        }
        let orgID = org.id
        let profileID = try currentLocalProfileID(context: context)
        let mems = try context.fetch(FetchDescriptor<OrganizationMembership>(
            predicate: #Predicate { $0.organizationID == orgID }
        ))
        if mems.contains(where: { $0.userID == nil || $0.userID == profileID }) == false {
            context.insert(OrganizationMembership(
                organizationID: orgID,
                userID: profileID,
                role: accepted.role
            ))
        }
        try context.save()
        WidgetSnapshotPublisher.publishUnit(context: context)
        return org
    }

    private func currentLocalProfileID(context: ModelContext) throws -> UUID? {
        let profiles = try context.fetch(FetchDescriptor<UserProfile>())
        return profiles.first(where: { !$0.isDemoPersona })?.id ?? profiles.first?.id
    }

    private func upsertOrganizations(_ remotes: [RemoteOrganization], context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<Organization>())
        var byId = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })

        for remote in remotes {
            if let org = byId[remote.id] {
                org.name = remote.name
                org.inviteCode = remote.inviteCode
                org.visibilityRaw = remote.visibility
                if let style = remote.bannerStyle {
                    org.bannerStyleRaw = style
                }
            } else {
                let org = Organization(
                    name: remote.name,
                    inviteCode: remote.inviteCode,
                    visibility: OrganizationVisibility(rawValue: remote.visibility) ?? .private,
                    bannerStyle: OrganizationBannerStyle(rawValue: remote.bannerStyle ?? "landscape") ?? .landscape
                )
                // Force server id
                org.id = remote.id
                context.insert(org)
                byId[remote.id] = org
            }

            // Membership for current user
            if let roleRaw = remote.myRole {
                let role = mapRole(roleRaw)
                let mems = try context.fetch(FetchDescriptor<OrganizationMembership>(
                    predicate: #Predicate { $0.organizationID == remote.id }
                ))
                // Keep one membership row for local user (userID nil = me cache)
                if let mine = mems.first(where: { $0.userID == nil }) ?? mems.first {
                    mine.role = role
                } else {
                    context.insert(OrganizationMembership(organizationID: remote.id, userID: nil, role: role))
                }
            }
        }
    }

    private func syncOrgDetails(orgId: UUID, context: ModelContext) async throws {
        async let roster = client.orgRoster(orgId: orgId)
        async let challenges = client.orgChallenges(orgId: orgId)
        async let bulletins = client.orgBulletins(orgId: orgId)
        async let activity = client.orgActivity(orgId: orgId)

        let (r, c, b, a) = try await (roster, challenges, bulletins, activity)

        // Challenges
        let existingChallenges = try context.fetch(FetchDescriptor<OrganizationChallenge>(
            predicate: #Predicate { $0.organizationID == orgId }
        ))
        let challengeIds = Set(c.map(\.id))
        for old in existingChallenges where !challengeIds.contains(old.id) {
            context.delete(old)
        }
        let chById = Dictionary(uniqueKeysWithValues: existingChallenges.map { ($0.id, $0) })
        for remote in c {
            if let ch = chById[remote.id] {
                ch.title = remote.title
                ch.details = remote.details ?? ""
                ch.author = remote.author ?? "Organizer"
            } else {
                let ch = OrganizationChallenge(
                    organizationID: orgId,
                    title: remote.title,
                    details: remote.details ?? "",
                    author: remote.author ?? "Organizer",
                    kind: mapChallengeKind(remote.kind)
                )
                ch.id = remote.id
                context.insert(ch)
            }
        }

        // Bulletins
        let existingBulletins = try context.fetch(FetchDescriptor<OrganizationBulletin>(
            predicate: #Predicate { $0.organizationID == orgId }
        ))
        let bulletinIds = Set(b.map(\.id))
        for old in existingBulletins where !bulletinIds.contains(old.id) {
            context.delete(old)
        }
        let bById = Dictionary(uniqueKeysWithValues: existingBulletins.map { ($0.id, $0) })
        for remote in b {
            if let bl = bById[remote.id] {
                bl.title = remote.title
                bl.body = remote.body
                bl.author = remote.author ?? "Organizer"
            } else {
                let bl = OrganizationBulletin(
                    organizationID: orgId,
                    title: remote.title,
                    body: remote.body,
                    author: remote.author ?? "Organizer"
                )
                bl.id = remote.id
                context.insert(bl)
            }
        }

        // Activity
        let existingActivity = try context.fetch(FetchDescriptor<OrganizationActivityEvent>(
            predicate: #Predicate { $0.organizationID == orgId }
        ))
        let actIds = Set(a.map(\.id))
        for old in existingActivity where !actIds.contains(old.id) {
            context.delete(old)
        }
        let aById = Dictionary(uniqueKeysWithValues: existingActivity.map { ($0.id, $0) })
        for remote in a {
            if aById[remote.id] == nil {
                let ev = OrganizationActivityEvent(
                    organizationID: orgId,
                    actorDisplayName: remote.actorDisplayName,
                    summary: remote.summary,
                    occurredAt: ISO8601DateFormatter().date(from: remote.occurredAt) ?? .now
                )
                ev.id = remote.id
                context.insert(ev)
            }
        }

        _ = r // roster available for future admin UI; memberships already track local user
    }

    private func mapRole(_ raw: String) -> OrganizationRole {
        switch raw {
        case "organizer": return .organizer
        case "co_organizer", "coOrganizer": return .coOrganizer
        default: return .member
        }
    }

    private func mapChallengeKind(_ raw: String?) -> OrganizationChallengeKind {
        switch raw {
        case "coachedWorkout", "coached_workout": return .coachedWorkout
        case "pftCFT", "pft_cft": return .pftCFT
        default: return .custom
        }
    }
}

enum OrganizationRepositoryError: LocalizedError {
    case invalidName
    case invalidInviteCode
    case inviteNotFoundLocally

    var errorDescription: String? {
        switch self {
        case .invalidName:
            "Enter an organization name (at least 2 characters)."
        case .invalidInviteCode:
            "Enter a valid invite code."
        case .inviteNotFoundLocally:
            "No organization with that code. Ask the organizer to share the Cadence invite again."
        }
    }
}
