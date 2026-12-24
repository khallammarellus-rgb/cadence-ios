import Foundation
import OSLog
import SwiftData

/// Uploads **run summaries only** (never GPS routes) after a workout is saved.
/// Primary transport: CloudKit private DB (user’s iCloud via Cadence container).
/// AWS HTTP path remains only if `APIConfiguration.isConfigured` (archived re-plug).
@MainActor
final class RunSummaryUploader {
    static let shared = RunSummaryUploader()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Community")

    private let httpClient = CadenceAPIClient.shared

    /// Completed runs this recent are (re)posted to the user's orgs on sync if not yet posted.
    private static let orgBackfillWindow: TimeInterval = 14 * 24 * 60 * 60

    private init() {}

    /// Best-effort upload. Failures are queued for retry so local save always wins.
    func uploadIfPossible(_ session: RunSession) {
        Task {
            do {
                try await upload(session)
            } catch {
                Self.log.error("\(error.localizedDescription, privacy: .public) — queuing for retry")
                if let request = makeHTTPRequest(from: session) {
                    OfflineUploadQueue.shared.enqueue(request)
                }
            }
        }
    }

    func upload(_ session: RunSession) async throws {
        #if CADENCE_DELTA
        return
        #else
        // Restored runs were posted when they were recorded; a backup is never a source for others.
        guard !session.restoredFromBackup else { return }
        let summary = makeCommunitySummary(from: session)

        // 1) CloudKit (preferred live path)
        await CommunityBackendProvider.prepare()
        let backend = CommunityBackendProvider.current
        if backend.isAvailable, let summary {
            try await backend.uploadRunSummary(summary)
            await CloudKitShareService.shared.publishSharedSummary(summary)
            await publishOrgActivity(for: [session])
            await OrgHeatAlertService.shared.publish(for: session)
            Self.log.info("CloudKit summary for \(session.id, privacy: .public) via \(backend.transportName, privacy: .public)")
        }

        // 2) Optional AWS re-plug
        guard APIConfiguration.isConfigured else { return }
        guard AuthSessionManager.shared.isAuthenticated else {
            if let request = makeHTTPRequest(from: session) {
                OfflineUploadQueue.shared.enqueue(request)
            }
            return
        }
        guard let request = makeHTTPRequest(from: session) else { return }
        do {
            _ = try await httpClient.uploadRunSummary(request)
            Self.log.info("HTTP summary for \(session.id, privacy: .public)")
        } catch {
            OfflineUploadQueue.shared.enqueue(request)
            throw error
        }
        #endif
    }

    /// Re-publish completed local runs onto the friend share so leaderboards
    /// and teammates see existing mileage after a first invite. `includeFriendSummaries: false`
    /// does only the org backfill (the friend re-save is batched: about 4 CloudKit requests in all).
    func republishCompleted(_ sessions: [RunSession], includeFriendSummaries: Bool = true) async {
        #if CADENCE_DELTA
        return
        #else
        // Read the models only before the first await: a run may be deleted (and saved) meanwhile.
        let context = sessions.first?.modelContext
        var summaries: [CommunityRunSummary] = []
        if includeFriendSummaries {
            for session in sessions.prefix(80) where session.endedAt != nil {
                if let summary = makeCommunitySummary(from: session) {
                    summaries.append(summary)
                }
            }
        }
        await CloudKitShareService.shared.publishSharedSummaries(summaries)
        // Fetched again: runs deleted during the friend loop may already have had their org posts
        // withdrawn, and must not be posted again. The backfill applies its own 14-day window.
        let current = context.flatMap { try? $0.fetch(RunSession.summariesNewestFirst) } ?? []
        await backfillOrgActivity(current)
        #endif
    }

    /// Org activity for runs that ended in the last 14 days and were not posted yet (offline at
    /// save, joined the org later, organizer's share was still read-only). With sharing off,
    /// withdraws what this device posted instead. Also run by `OrganizationRepository.syncCloudActivity`
    /// on every pull. Pass freshly fetched runs: they are read before the first await.
    func backfillOrgActivity(_ sessions: [RunSession]) async {
        guard CommunityPreferences.shareRunsWithOrganizations else {
            await CloudKitShareService.shared.withdrawPublishedOrgActivity()
            return
        }
        guard CommunityBackendProvider.current.isAvailable else { return }
        let cutoff = Date().addingTimeInterval(-Self.orgBackfillWindow)
        let recent = sessions.filter { ($0.endedAt ?? .distantPast) >= cutoff }
        await publishOrgActivity(for: recent)
    }

    /// Posts completed runs to each organization the user belongs to: display name, distance,
    /// time and run type (never GPS). Skips runs this device already posted.
    private func publishOrgActivity(for sessions: [RunSession]) async {
        guard CommunityPreferences.shareRunsWithOrganizations,
              let context = sessions.first?.modelContext else { return }
        let orgIDs = OrganizationRepository.shared.myOrganizationIDs(in: context)
        guard !orgIDs.isEmpty else { return }
        let actorName = orgActorName(context: context)

        // Copy values up front: the loop awaits, and a run may be deleted meanwhile.
        let runs = sessions.compactMap { session -> OrgRunPost? in
            guard let endedAt = session.endedAt, !session.restoredFromBackup else { return nil }
            return OrgRunPost(
                runID: session.id,
                endedAt: endedAt,
                distanceMeters: session.distanceMeters,
                durationSeconds: session.durationSeconds,
                runModeRaw: session.runModeRaw
            )
        }
        for run in runs {
            // Sharing can be turned off while this loop awaits; Delete Account is caught by
            // `CloudKitShareService.suspendOrgActivityPublishing`.
            guard CommunityPreferences.shareRunsWithOrganizations else { return }
            for orgID in orgIDs where !CloudKitShareService.shared.hasPublishedOrgActivity(orgId: orgID, runId: run.runID) {
                await CloudKitShareService.shared.publishOrgActivity(
                    orgId: orgID,
                    runId: run.runID,
                    actorName: actorName,
                    distanceMeters: run.distanceMeters,
                    durationSeconds: run.durationSeconds,
                    runModeRaw: run.runModeRaw,
                    occurredAt: run.endedAt
                )
            }
        }
    }

    private struct OrgRunPost {
        let runID: UUID
        let endedAt: Date
        let distanceMeters: Double
        let durationSeconds: Double
        let runModeRaw: String
    }

    /// Same name the friend card and CloudKit profile use: profile name, else the last community
    /// display name, else the username.
    func orgActorName(context: ModelContext) -> String {
        let profiles = (try? context.fetch(FetchDescriptor<UserProfile>())) ?? []
        let me = profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
        let raw = (me?.name.isEmpty == false ? me?.name : nil)
            ?? UserDefaults.standard.string(forKey: "lastCommunityDisplayName")
            ?? me?.username
        let name = CommunityIdentity.humanDisplayName(raw)
        return name == "Friend" ? "Member" : name
    }

    private func makeCommunitySummary(from session: RunSession) -> CommunityRunSummary? {
        guard !session.restoredFromBackup else { return nil }
        let effort = session.effortRating
        return CommunityRunSummary(
            localRunId: session.id,
            distanceMeters: session.distanceMeters,
            durationSeconds: session.durationSeconds,
            paceSecondsPerMile: session.averagePaceSecondsPerMile,
            runMode: session.runMode.rawValue,
            startedAt: session.startedAt,
            exertionScore: effort?.computedScore.map { ExertionScoreCalculator.normalizeScore($0) },
            costIndex: effort?.costIndex,
            outputIndex: effort?.outputIndex,
            heatMultiplier: effort?.heatMultiplier,
            objectiveBaseline: effort?.objectiveBaseline,
            strainTier: effort?.strainTierRaw,
            isRecovery: effort?.isRecoverySession,
            countsTowardHistory: effort?.countsTowardExertionHistory,
            strainPlainLanguage: effort?.strainPlainLanguage,
            costResidual: effort?.costResidual
        )
    }

    private func makeHTTPRequest(from session: RunSession) -> RunSummaryUploadRequest? {
        let isoFormatter: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f
        }()
        var started = isoFormatter.string(from: session.startedAt)
        if started.isEmpty {
            started = ISO8601DateFormatter().string(from: session.startedAt)
        }
        let effort = session.effortRating
        return RunSummaryUploadRequest(
            localRunId: session.id,
            distanceMeters: session.distanceMeters,
            durationSeconds: session.durationSeconds,
            paceSecondsPerMile: session.averagePaceSecondsPerMile,
            runMode: session.runMode.rawValue,
            startedAt: started,
            exertionScore: effort?.computedScore.map { ExertionScoreCalculator.normalizeScore($0) },
            costIndex: effort?.costIndex,
            outputIndex: effort?.outputIndex,
            heatMultiplier: effort?.heatMultiplier,
            objectiveBaseline: effort?.objectiveBaseline,
            strainTier: effort?.strainTierRaw,
            isRecovery: effort?.isRecoverySession,
            countsTowardHistory: effort?.countsTowardExertionHistory,
            strainPlainLanguage: effort?.strainPlainLanguage,
            costResidual: effort?.costResidual
        )
    }
}
