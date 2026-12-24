import ActivityKit
import Foundation
import OSLog

@MainActor
final class RunLiveActivityManager {
    static let shared = RunLiveActivityManager()

    private static let log = Logger(subsystem: "com.cadence.app", category: "LiveActivity")

    private var activity: Activity<RunLiveActivityAttributes>?
    /// Prevents update→restart→update loops if ActivityKit rejects requests.
    private var restartAttempts = 0
    private let maxRestartAttempts = 1
    /// After a *system* dismiss mid-run, avoid thrashing re-requests. Cleared on next `start()`.
    private var suppressRestartUntilNextStart = false
    /// IDs we intentionally ended — their dismiss/end events must not suppress restarts or clear a newer activity.
    private var intentionallyEndedIDs = Set<String>()

    private var lastRunModeName: String?
    private var lastRunModeRaw: String?

    private var lastPushedAt: Date?
    private var lastPaused: Bool?
    private var lastPrimary: String?
    private var lastCenter: String?
    private var lastInteraction: String?
    private var lastModeLabel: String?
    private let minUpdateInterval: TimeInterval = 1.0
    private var updateGeneration = 0

    /// Serializes start so ActiveRun recovery + RunTracker + update-recovery cannot open 3 activities.
    private var startTask: Task<Void, Never>?
    /// True while a start request is in flight (including end-prior + sleep + request).
    private(set) var isStarting = false

    private init() {}

    var isSupported: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    /// True when ActivityKit has at least one Cadence run activity (lock screen / Island).
    var hasActiveActivity: Bool {
        activity != nil || !Activity<RunLiveActivityAttributes>.activities.isEmpty
    }

    func start(runModeName: String, runModeRaw: String) {
        Task { @MainActor in
            await self.startAsync(runModeName: runModeName, runModeRaw: runModeRaw)
        }
    }

    /// Preferred entry: single-flight start. Concurrent callers await the same work.
    func startAsync(runModeName: String, runModeRaw: String) async {
        lastRunModeName = runModeName
        lastRunModeRaw = runModeRaw
        // Always clear suppression on a deliberate start so lock screen can show again.
        suppressRestartUntilNextStart = false

        if let startTask {
            #if DEBUG
            print("LiveActivity: startAsync coalesced onto in-flight start")
            #endif
            await startTask.value
            // If the in-flight start used older labels, push mode names onto the live activity.
            if hasActiveActivity {
                return
            }
            // In-flight start failed — fall through and try once more.
        }

        restartAttempts = 0
        lastPushedAt = nil
        lastPaused = nil
        lastPrimary = nil
        lastCenter = nil
        lastInteraction = nil
        lastModeLabel = nil

        let task = Task { @MainActor in
            await self.requestNewActivity(runModeName: runModeName, runModeRaw: runModeRaw)
        }
        startTask = task
        isStarting = true
        await task.value
        if startTask == task {
            startTask = nil
            isStarting = false
        }
        #if DEBUG
        print("LiveActivity: startAsync done hasActive=\(hasActiveActivity) supported=\(isSupported)")
        #endif
    }

    private func requestNewActivity(runModeName: String, runModeRaw: String) async {
        let auth = ActivityAuthorizationInfo()
        #if DEBUG
        print("LiveActivity: request begin mode=\(runModeRaw) enabled=\(auth.areActivitiesEnabled) frequent=\(auth.frequentPushesEnabled) existing=\(Activity<RunLiveActivityAttributes>.activities.count)")
        #endif
        Self.log.info("request begin mode=\(runModeRaw, privacy: .public) enabled=\(auth.areActivitiesEnabled) frequent=\(auth.frequentPushesEnabled)")
        guard isSupported else {
            Self.log.warning("Live Activities disabled. Check Settings → Cadence → Live Activities.")
            #if DEBUG
            print("LiveActivity: BLOCKED — areActivitiesEnabled=false")
            #endif
            return
        }

        // If we already own a live activity, reuse it — do not request another.
        if let existing = activity ?? Activity<RunLiveActivityAttributes>.activities.first {
            activity = existing
            await endOrphans(keeping: existing.id)
            #if DEBUG
            print("LiveActivity: reusing existing id=\(existing.id) count=\(Activity<RunLiveActivityAttributes>.activities.count)")
            #endif
            return
        }

        await endSnapshotActivities()
        try? await Task.sleep(nanoseconds: 120_000_000)

        // Re-check after sleep — another coalesced waiter may have finished.
        if let existing = Activity<RunLiveActivityAttributes>.activities.first {
            activity = existing
            await endOrphans(keeping: existing.id)
            return
        }

        let attributes = RunLiveActivityAttributes(
            runModeName: runModeName,
            runModeRaw: runModeRaw,
            branchRaw: ServiceBranchStore.current.rawValue,
            skinRaw: WidgetSnapshotPublisher.skinRaw
        )
        let state = initialState(modeLabel: runModeName)

        do {
            let requested = try performRequest(attributes: attributes, state: state)
            activity = requested
            lastPushedAt = Date()
            watchActivityState(requested)
            await endOrphans(keeping: requested.id)
            let count = Activity<RunLiveActivityAttributes>.activities.count
            Self.log.info("started id=\(requested.id, privacy: .public) mode=\(runModeRaw, privacy: .public) activities=\(count) state=\(String(describing: requested.activityState))")
            #if DEBUG
            print("LiveActivity: STARTED id=\(requested.id) state=\(String(describing: requested.activityState)) count=\(count)")
            #endif
        } catch {
            Self.log.error("Activity.request failed: \(error.localizedDescription, privacy: .public)")
            #if DEBUG
            print("LiveActivity: request FAILED — \(error)")
            #endif
            if let existing = Activity<RunLiveActivityAttributes>.activities.first {
                activity = existing
                await endOrphans(keeping: existing.id)
                return
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            do {
                let requested = try performRequest(attributes: attributes, state: state)
                activity = requested
                lastPushedAt = Date()
                watchActivityState(requested)
                await endOrphans(keeping: requested.id)
                Self.log.info("started on retry id=\(requested.id, privacy: .public)")
                #if DEBUG
                print("LiveActivity: STARTED on retry id=\(requested.id)")
                #endif
            } catch {
                Self.log.error("retry failed: \(error.localizedDescription, privacy: .public)")
                #if DEBUG
                print("LiveActivity: retry FAILED — \(error)")
                #endif
            }
        }
    }

    private func performRequest(
        attributes: RunLiveActivityAttributes,
        state: RunLiveActivityAttributes.ContentState
    ) throws -> Activity<RunLiveActivityAttributes> {
        let stale = Date().addingTimeInterval(15 * 60)
        let content = ActivityContent(state: state, staleDate: stale, relevanceScore: 50)
        return try Activity.request(
            attributes: attributes,
            content: content,
            pushType: nil
        )
    }

    private func watchActivityState(_ requested: Activity<RunLiveActivityAttributes>) {
        Task { [weak self] in
            for await next in requested.activityStateUpdates {
                Self.log.warning("activity \(requested.id, privacy: .public) state → \(String(describing: next))")
                #if DEBUG
                print("LiveActivity: state → \(String(describing: next)) id=\(requested.id)")
                #endif
                guard let self else { return }
                await MainActor.run {
                    let intentional = self.intentionallyEndedIDs.contains(requested.id)
                    if next == .dismissed || next == .ended {
                        if self.activity?.id == requested.id {
                            self.activity = nil
                        }
                        if next == .dismissed, !intentional {
                            // Allow one recovery re-request (not permanently suppressed).
                            self.suppressRestartUntilNextStart = false
                            self.restartAttempts = 0
                            Self.log.warning("system dismissed mid-run — recovery re-request armed")
                        }
                        self.intentionallyEndedIDs.remove(requested.id)
                    }
                }
            }
        }
    }

    func update(
        paceLabel: String,
        modeLabel: String,
        lapLabel: String,
        distanceDisplay: String,
        hiitCanCompleteStep: Bool = false,
        hiitNextSegmentTitle: String? = nil,
        countdownLabel: String? = nil,
        isPaused: Bool = false,
        primaryStatLabel: String = "PACE",
        primaryStatValue: String = "—",
        centerDisplayValue: String = "—",
        centerCaption: String = "",
        centerInteractionRaw: String = LiveActivityCenterInteraction.none.rawValue,
        showEmergencyButton: Bool = false,
        force: Bool = false
    ) {
        if activity == nil {
            if let existing = Activity<RunLiveActivityAttributes>.activities.first {
                activity = existing
                // Clean siblings so update path never leaves multi-card state.
                Task { @MainActor in
                    await self.endOrphans(keeping: existing.id)
                }
            } else if !isStarting,
                      !suppressRestartUntilNextStart,
                      restartAttempts < maxRestartAttempts,
                      let name = lastRunModeName,
                      let raw = lastRunModeRaw {
                restartAttempts += 1
                Self.log.warning("missing on update — re-request attempt \(self.restartAttempts)")
                Task { @MainActor in
                    await self.startAsync(runModeName: name, runModeRaw: raw)
                }
            }
        }

        guard let activity else { return }

        let pauseChanged = lastPaused != isPaused
        let interactionChanged = lastInteraction != centerInteractionRaw
        let contentChanged = lastPrimary != primaryStatValue
            || lastCenter != centerDisplayValue
            || lastModeLabel != modeLabel

        if !force && !pauseChanged && !interactionChanged {
            if let last = lastPushedAt, Date().timeIntervalSince(last) < minUpdateInterval {
                return
            }
            if !contentChanged, lastPaused == isPaused {
                return
            }
        }

        lastPushedAt = Date()
        lastPaused = isPaused
        lastPrimary = primaryStatValue
        lastCenter = centerDisplayValue
        lastInteraction = centerInteractionRaw
        lastModeLabel = modeLabel

        let state = RunLiveActivityAttributes.ContentState(
            paceLabel: paceLabel,
            modeLabel: modeLabel,
            lapLabel: lapLabel,
            distanceDisplay: distanceDisplay,
            hiitCanCompleteStep: hiitCanCompleteStep,
            hiitNextSegmentTitle: hiitNextSegmentTitle,
            countdownLabel: countdownLabel,
            isPaused: isPaused,
            primaryStatLabel: primaryStatLabel,
            primaryStatValue: primaryStatValue,
            centerDisplayValue: centerDisplayValue,
            centerCaption: centerCaption,
            centerInteractionRaw: centerInteractionRaw,
            showEmergencyButton: showEmergencyButton
        )
        updateGeneration &+= 1
        let generation = updateGeneration
        let activityRef = activity
        let stale = Date().addingTimeInterval(15 * 60)
        Task {
            guard generation == self.updateGeneration else { return }
            await activityRef.update(ActivityContent(state: state, staleDate: stale, relevanceScore: 50))
        }
    }

    func end(statusLabel: String = "Complete") {
        _ = statusLabel
        Task { @MainActor in
            self.startTask = nil
            self.isStarting = false
            await self.endSnapshotActivities()
            self.lastRunModeName = nil
            self.lastRunModeRaw = nil
            self.restartAttempts = 0
            self.suppressRestartUntilNextStart = false
            self.lastPushedAt = nil
            self.updateGeneration &+= 1
        }
    }

    /// Ends orphan Live Activities only when the app has no active run.
    func endAllOrphanedActivities(statusLabel: String = "Ended", runIsActive: Bool) async {
        _ = statusLabel
        guard !runIsActive else {
            Self.log.info("Skip orphan cleanup — run is active")
            return
        }
        startTask = nil
        isStarting = false
        await endSnapshotActivities()
    }

    // MARK: - Private

    /// End every activity except `keepID` (triple-start recovery).
    private func endOrphans(keeping keepID: String) async {
        for existing in Activity<RunLiveActivityAttributes>.activities where existing.id != keepID {
            intentionallyEndedIDs.insert(existing.id)
            let final = makeTerminalState(modeName: existing.attributes.runModeName)
            await existing.end(
                ActivityContent(state: final, staleDate: nil),
                dismissalPolicy: .immediate
            )
            Self.log.info("Ended orphan Live Activity id=\(existing.id, privacy: .public)")
            #if DEBUG
            print("LiveActivity: ended orphan id=\(existing.id)")
            #endif
        }
    }

    private func endSnapshotActivities() async {
        var toEnd: [Activity<RunLiveActivityAttributes>] = []
        if let activity {
            toEnd.append(activity)
        }
        for existing in Activity<RunLiveActivityAttributes>.activities where !toEnd.contains(where: { $0.id == existing.id }) {
            toEnd.append(existing)
        }
        self.activity = nil
        for ending in toEnd {
            intentionallyEndedIDs.insert(ending.id)
            let final = makeTerminalState(modeName: ending.attributes.runModeName)
            await ending.end(
                ActivityContent(state: final, staleDate: nil),
                dismissalPolicy: .immediate
            )
            Self.log.info("Ended Live Activity id=\(ending.id, privacy: .public)")
        }
    }

    private func initialState(modeLabel: String) -> RunLiveActivityAttributes.ContentState {
        RunLiveActivityAttributes.ContentState(
            paceLabel: "—",
            modeLabel: modeLabel,
            lapLabel: "0",
            distanceDisplay: "0.00 mi",
            hiitCanCompleteStep: false,
            hiitNextSegmentTitle: nil,
            countdownLabel: nil,
            isPaused: false,
            primaryStatLabel: "PACE",
            primaryStatValue: "—",
            centerDisplayValue: "0.00 mi",
            centerCaption: "DISTANCE",
            centerInteractionRaw: LiveActivityCenterInteraction.none.rawValue,
            showEmergencyButton: UserDefaults.standard.bool(forKey: "runWidgetEmergencyButton")
        )
    }

    private func makeTerminalState(modeName: String) -> RunLiveActivityAttributes.ContentState {
        RunLiveActivityAttributes.ContentState(
            paceLabel: "—",
            modeLabel: modeName,
            lapLabel: "0",
            distanceDisplay: "0.00 mi",
            hiitCanCompleteStep: false,
            hiitNextSegmentTitle: nil,
            countdownLabel: nil,
            isPaused: false,
            primaryStatLabel: "PACE",
            primaryStatValue: "—",
            centerDisplayValue: "—",
            centerCaption: "",
            centerInteractionRaw: LiveActivityCenterInteraction.none.rawValue,
            showEmergencyButton: false
        )
    }
}
