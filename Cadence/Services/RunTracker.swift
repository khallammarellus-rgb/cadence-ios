import CoreLocation
import Foundation
import HealthKit
import OSLog
import SwiftData
import SwiftUI
import UIKit

/// What the run screen shows, at the resolution it shows it. Only the run screen observes this object.
/// Time, distance and pace change every 0.1 s tick, but the dashboard only displays whole seconds and
/// ~0.01 mi, so this publishes ~1×/s. Keeping them off `RunTracker`'s own publisher means views that just
/// need `isActive` / `completedSession` (RootView, Landing, the pager pages under them) don't re-render
/// during a run at all.
@MainActor
final class RunLiveMetrics: ObservableObject {
    struct DisplayKey: Equatable {
        var elapsedSecond = 0
        var distanceStep = 0
        var paceSecond = -1
        var countdownSecond = -1
        var phaseSecond = -1
    }

    @Published fileprivate(set) var displayKey = DisplayKey()
}

@MainActor
final class RunTracker: NSObject, ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var isPaused = false

    /// Observe this (not the tracker) to redraw when time / distance / pace change on screen.
    let live = RunLiveMetrics()
    private(set) var elapsedSeconds: TimeInterval = 0
    private(set) var distanceMeters: Double = 0
    private(set) var currentPaceSecondsPerMile: TimeInterval?
    private(set) var route: [RouteCoordinate] = []
    private(set) var hiitPhaseRemaining: TimeInterval = 0
    private(set) var countdownRemaining: TimeInterval?

    @Published private(set) var lapCount = 0
    @Published private(set) var lapSplits: [LapSplitRecord] = []
    @Published private(set) var hiitRound = 1
    @Published private(set) var hiitSegmentIndex = 0
    @Published private(set) var hiitCompletedSegmentIDs: Set<UUID> = []
    @Published private(set) var statusLabel = "Running"
    @Published private(set) var completedSession: RunSession?
    @Published private(set) var awaitingFirstLapAnchor = false
    @Published private(set) var featuredStatIndex = 0
    /// The current step of a format-v2 workout. Changes only when the step does; clocks come from its end times.
    @Published private(set) var workoutStep: WorkoutStepState?

    private(set) var configuration = RunConfiguration()
    private(set) var settings = RunSettings()
    private var modelContext: ModelContext?

    private let locationManager = CLLocationManager()
    private let paceCoach = PaceCoach()
    private var healthKit: HealthKitWorkoutService { HealthKitWorkoutService.shared }
    private let motionActivity = MotionActivityService()
    /// Snapshot of Health profile metrics captured at run end for exertion scoring.
    private var healthMetricsAtEnd: HealthKitSessionMetrics?
    private var tickTimer: Timer?
    private var lastLocation: CLLocation?
    private var lapStartLocation: CLLocation?
    private var lapSegmentStartDate = Date()
    private var lapSegmentStartDistance: Double = 0
    private var lastMilestoneAnnounced: Double = 0
    private var halfWayAnnounced = false
    private var startDate = Date()
    private var pausedAccumulated: TimeInterval = 0
    private var pauseBeganAt: Date?
    /// Pause / resume / lap markers for the Health workout write.
    private var healthKitEvents: [(type: HKWorkoutEventType, date: Date)] = []
    private var hiitPhaseStartedAt = Date()
    /// Accumulated pause time attributed to the current HIIT phase only.
    private var hiitPhasePausedAccumulated: TimeInterval = 0
    private var totalHiitRoundsCompleted = 0
    private var hasLeftLapRadius = false
    private var lowMovementSince: Date?
    private var autoPauseMovingSince: Date?
    /// Latest GPS sample fields for movement fusion.
    private var lastGPSDelta: CLLocationDistance = 0
    private var lastGPSSpeed: CLLocationSpeed = -1
    private var lastGPSAccuracy: CLLocationAccuracy = -1
    /// Last time fused sensors indicated real movement (debug).
    private var lastMovementAt: Date?
    private var darwinObserverToken: UnsafeMutableRawPointer?
    private var heartRateSamples: [HeartRateSample] = []
    private var intervalEvents: [IntervalEvent] = []
    private var lastHRSampleAt: Date?
    /// User hit pause (UI / Live Activity / Action Button) — never auto-resume.
    private var userInitiatedPause = false
    /// System auto-paused from stillness — may auto-resume when moving.
    private var autoPaused = false
    /// R3: manual resume holds off auto-pause; repeated overrides turn it off for the run.
    private var autoPauseGuard = AutoPauseGuard()
    /// Recent GPS samples for live rolling pace (10s / 30m).
    private var paceTrail: [(distance: Double, elapsed: TimeInterval)] = []
    /// Last cumulative pedometer distance seen (GPS-off runs); deltas advance `distanceMeters`.
    private var lastPedometerDistance: Double = 0
    /// Frozen at `start` for HIIT/Fartlek — saved templates use the **planned** workout, not what was completed.
    private var plannedWorkoutConfigJSON: String?
    /// Workout format v2 (AMRAP, EMOM, ladders…) runs through this; plain rounds and fartlek keep the segment engine.
    private var workoutExecutor: WorkoutExecutor?
    /// Round, time-left and "Time" cues for the executor's workout.
    private var workoutVoiceCues = WorkoutVoiceCues()

    /// Re-entry floor (m). Multi-mile outdoor GPS often drifts 15–40 m; 10–22 m was too tight (zero laps on 3.5 mi / 0.79 mi loops).
    private let lapReentryFloorMeters: CLLocationDistance = 20
    /// Re-entry ceiling (m). Caps very bad accuracy without reopening a stadium-sized disk.
    private let lapReentryCeilingMeters: CLLocationDistance = 50
    /// Minimum path length in the segment before auto-lap can fire (blocks ghost re-entry near start).
    private let minLapSegmentMeters: CLLocationDistance = 150
    /// Hard mute on auto-lap after a mark (standstill jitter near the line).
    private let autoLapCooldownSeconds: TimeInterval = 15
    /// Ignore auto-lap complete when horizontal accuracy is worse than this.
    private let lapFireMaxAccuracyMeters: CLLocationAccuracy = 55
    /// Throttle lap-detector DEBUG logs.
    private var lastLapDebugLogAt: Date?
    /// Legacy standstill helper (fallback if accuracy never settles and Start-press anchor missing).
    private let firstLapAutoMarkSeconds: TimeInterval = 8
    /// Start settle: no auto-pause until this many active seconds (product: ~20s).
    private let autoPauseGraceSeconds: TimeInterval = 20
    /// Global: auto-pause after this many seconds of no movement (product: 2s).
    private let autoPauseNoMovementSeconds: TimeInterval = 2
    /// Sustained movement before auto-resume.
    private let autoPauseResumeSeconds: TimeInterval = 2
    /// GPS-fallback: treat as still when speed below this (m/s).
    private let gpsFallbackMaxSpeed: CLLocationSpeed = 0.45
    /// GPS-fallback: treat as still when inter-fix delta below this (m).
    private let gpsFallbackMaxDelta: CLLocationDistance = 2.5
    /// When movement last stopped (unified 2s still timer).
    private var noMovementSince: Date?
    /// Throttle DEBUG auto-pause diagnostics to ~1 Hz.
    private var lastAutoPauseDebugLogAt: Date?
    /// Lap line captured when user hits **Start** (countdown arm) — not at GO.
    private var pendingLapAnchorFromStartPress: CLLocation?
    /// True after `captureLapAnchorAtStartPress` until GO / cancel (allows first-fix fill if Start had no GPS).
    private var awaitingStartPressLapFix = false
    /// Last time an auto-lap completed (cooldown gate).
    private var lastAutoLapAt: Date?
    /// Closest approach to lap line after leaving (catches fly-by when no fix lands inside the disk).
    private var minDistFromStartSinceLeave: CLLocationDistance = .greatestFiniteMagnitude
    /// False until GPS has settled after GO; fixes before that draw on the map but add no distance.
    private var distanceSettled = false
    /// Start settle: distance begins at the first fix at least this accurate (m)…
    private let distanceSettleAccuracyMeters: CLLocationAccuracy = 20
    /// …or after this long, so a run under poor sky still counts distance (s).
    private let distanceSettleWindowSeconds: TimeInterval = 30

    var currentHIITSegment: HIITSegment? {
        guard configuration.mode.usesIntervalSegments, workoutExecutor == nil else { return nil }
        let segments = configuration.hiitSegments
        guard hiitSegmentIndex < segments.count else { return nil }
        return segments[hiitSegmentIndex]
    }

    var hiitSegmentsForDisplay: [HIITSegment] {
        configuration.hiitSegments
    }

    /// Live configuration for the in-progress run (may differ from Set Workout store during Quick Run).
    var activeConfiguration: RunConfiguration {
        configuration
    }

    var heartRateDisplay: String {
        healthKit.displayValue
    }

    /// Health metrics for the completed session (exertion / analysis).
    var lastHealthMetrics: HealthKitSessionMetrics? { healthMetricsAtEnd }

    /// Wall-clock workout start (for continuous stopwatch UI).
    var workoutStartDate: Date { startDate }

    /// Accumulated pause before the current pause (for continuous stopwatch UI).
    var totalPausedAccumulated: TimeInterval { pausedAccumulated }

    /// When the current pause began, if paused.
    var currentPauseBeganAt: Date? { pauseBeganAt }

    /// Live elapsed including fractions (for stopwatch / Live Activity anchor).
    var liveElapsedSeconds: TimeInterval {
        guard isActive else { return elapsedSeconds }
        if isPaused, let pauseBeganAt {
            return max(0, pauseBeganAt.timeIntervalSince(startDate) - pausedAccumulated)
        }
        return max(0, Date().timeIntervalSince(startDate) - pausedAccumulated)
    }

    /// Date such that `Date() - clockAnchorDate ≈ liveElapsed` while running.
    /// Used by Live Activity `Text(timerInterval:)` for continuous system-driven ticks.
    var clockAnchorDate: Date {
        Date().addingTimeInterval(-liveElapsedSeconds)
    }

    override init() {
        super.init()
        locationManager.delegate = self
        // NearestTenMeters, not Best: route/pace math doesn't need sub-10m fixes, and Best
        // forces the GPS chip into its highest-power fusion mode for the whole run.
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        // Default coarse filter; startGPSTracking tightens when auto-pause is on.
        locationManager.distanceFilter = 5
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.activityType = .fitness
        registerHIITStepObserver()
        motionActivity.onDistanceUpdate = { [weak self] meters in
            self?.processPedometerDistance(meters)
        }
    }

    deinit {
        if let darwinObserverToken {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            for name in [
                "com.cadence.completeHIITStep",
                "com.cadence.workout.pause",
                "com.cadence.workout.resume",
                "com.cadence.workout.markLap",
                "com.cadence.workout.requestEnd"
            ] {
                CFNotificationCenterRemoveObserver(
                    center,
                    darwinObserverToken,
                    CFNotificationName(name as CFString),
                    nil
                )
            }
        }
    }

    func configure(context: ModelContext, settings: RunSettings) {
        self.modelContext = context
        self.settings = settings
        // Phase C: warm Neural2 pack so begin cue is less likely to race a cold audio session.
        paceCoach.prewarmVoice()
    }

    func cycleFeaturedStat() {
        featuredStatIndex = (featuredStatIndex + 1) % 4  // Pace / HR / Distance / Time for distance & timed
        updateLiveActivity(force: true)
    }

    /// Warm Neural2 + GPS before countdown finishes (reduces first-GO crash / silent begin cue).
    func prewarmForUpcomingRun(configuration: RunConfiguration) {
        paceCoach.prewarmVoice()
        if configuration.mode == .lap,
           configuration.lapDetection == .geoFence,
           configuration.usesGPSTracking {
            // Warm the GPS chip so Start-press (or GO fallback) has a usable fix.
            startGPSTrackingForPrewarm()
        }
    }

    /// Capture lap line **when user hits Start** (countdown arm), not at GO.
    /// Call from `WorkoutStartCoordinator.beginRun` before the countdown runs.
    func captureLapAnchorAtStartPress(configuration: RunConfiguration) {
        guard configuration.mode == .lap,
              configuration.lapDetection == .geoFence,
              configuration.usesGPSTracking else {
            pendingLapAnchorFromStartPress = nil
            awaitingStartPressLapFix = false
            return
        }
        awaitingStartPressLapFix = true
        startGPSTrackingForPrewarm()
        if let fix = bestAvailableLapAnchorFix() {
            pendingLapAnchorFromStartPress = fix
            #if DEBUG
            print(String(
                format: "RunTracker: lap anchor at Start-press acc=%.0fm lat=%.6f lon=%.6f",
                fix.horizontalAccuracy,
                fix.coordinate.latitude,
                fix.coordinate.longitude
            ))
            #endif
        } else {
            pendingLapAnchorFromStartPress = nil
            #if DEBUG
            print("RunTracker: lap anchor Start-press — no usable fix yet (first good fix during countdown will fill)")
            #endif
        }
    }

    func clearPendingLapAnchor() {
        pendingLapAnchorFromStartPress = nil
        awaitingStartPressLapFix = false
    }

    func start(configuration: RunConfiguration, settings: RunSettings) {
        guard !isActive else { return }
        self.configuration = configuration
        self.settings = settings
        // Preserve Start-press lap line across resetState().
        let startPressAnchor = pendingLapAnchorFromStartPress
        resetState()
        pendingLapAnchorFromStartPress = startPressAnchor

        // Snapshot the planned HIIT/Fartlek structure at begin — recycle template must ignore mid-run skips.
        plannedWorkoutConfigJSON = plannedWorkoutSnapshot()

        isActive = true
        isPaused = false
        startDate = .now
        statusLabel = statusForMode()
        completedSession = nil

        if configuration.mode == .time, let target = configuration.targetDurationSeconds {
            countdownRemaining = target
        }

        beginIntervalWorkout()

        if configuration.mode == .lap, configuration.lapDetection == .geoFence {
            statusLabel = "Lap Run"
            // Prefer lap line from **Start press**; do not re-anchor to first fix after GO.
            if let anchor = startPressAnchor, isUsableLapAnchor(anchor) {
                setFirstLapAnchor(at: anchor)
                awaitingFirstLapAnchor = false
                #if DEBUG
                print("RunTracker: applied Start-press lap anchor at GO")
                #endif
            } else if let late = bestAvailableLapAnchorFix(), isUsableLapAnchor(late) {
                // Countdown with no fix at Start — use best fix available at GO (still not “walk then settle”).
                setFirstLapAnchor(at: late)
                awaitingFirstLapAnchor = false
                #if DEBUG
                print("RunTracker: lap anchor from GO-time fix (Start-press had none)")
                #endif
            } else {
                awaitingFirstLapAnchor = true
                #if DEBUG
                print("RunTracker: awaiting first good GPS fix for lap anchor (fallback)")
                #endif
            }
        }
        pendingLapAnchorFromStartPress = nil
        awaitingStartPressLapFix = false

        if configuration.usesGPSTracking {
            startGPSTracking()
        }

        startTickTimer()
        // Health auth is requested once after account/login — not every workout.
        let isIndoor = configuration.treadmillMode || !configuration.usesGPSTracking
        healthKit.startWorkoutSession(activityType: configuration.healthActivityType, isIndoor: isIndoor)
        healthMetricsAtEnd = nil
        if allowsAutoPause || usesPedometerDistance {
            motionActivity.start()
        }
        // Screen-on is opt-in (settings) — Lock Screen Live Activity covers glanceable stats
        // either way, and forcing the display on for the whole run is the single biggest
        // battery cost of an active workout.
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwakeDuringRun
        lastMovementAt = .now
        if allowsAutoPause {
            #if DEBUG
            print("RunTracker: auto-pause/resume armed grace=\(Int(autoPauseGraceSeconds))s noMove=\(Int(autoPauseNoMovementSeconds))s resume=\(Int(autoPauseResumeSeconds))s gps=\(autoPauseUsesGPS) motionAvail=\(MotionActivityService.isActivityAvailable) mode=\(configuration.mode.rawValue)")
            #endif
        }
        // Live Activity first (lock screen) — do not delay behind music/voice. Style unchanged.
        Task { @MainActor in
            await RunLiveActivityManager.shared.startAsync(
                runModeName: self.workoutDisplayTitle,
                runModeRaw: self.configuration.mode.rawValue
            )
            guard self.isActive else { return }
            self.updateLiveActivity(force: true)
            #if DEBUG
            print("RunTracker: Live Activity start finished hasActive=\(RunLiveActivityManager.shared.hasActiveActivity)")
            #endif
        }
        // Stagger music / begin cue so cold first GO is less likely to crash or mute.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard self.isActive else { return }
            MusicFadeController.shared.startWorkoutMusic(using: settings)
        }
        // Lifecycle voice (not gated by coaching): settle music, then begin cue.
        // One delayed retry if the first attempt could not activate the duck session.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard self.isActive else { return }
            self.paceCoach.announceBeginningRun()
            #if DEBUG
            print("RunTracker: requested beginning-run voice")
            #endif
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard self.isActive else { return }
            if !self.paceCoach.isAnnouncerPlaying {
                #if DEBUG
                print("RunTracker: beginning-run voice retry")
                #endif
                self.paceCoach.announceBeginningRun()
            }
        }
    }

    /// Manual pause from UI / Live Activity / Action Button — stays paused until the user resumes.
    func pause() {
        pause(manual: true)
    }

    /// Manual resume from UI / Live Activity / Action Button.
    func resume() {
        resume(manual: true)
    }

    private func pause(manual: Bool) {
        guard isActive, !isPaused else { return }
        isPaused = true
        pauseBeganAt = .now
        healthKitEvents.append((.pause, pauseBeganAt ?? .now))
        healthKit.pauseLiveSession()
        autoPauseMovingSince = nil
        if manual {
            userInitiatedPause = true
            autoPaused = false
            statusLabel = "Paused"
            // Keep GPS on so user can still be located; distance frozen while paused.
        } else {
            userInitiatedPause = false
            autoPaused = true
            statusLabel = "Auto-paused"
            #if DEBUG
            print("RunTracker: auto-paused (stillness) motion=\(motionActivity.hint.rawValue) gps=\(autoPauseUsesGPS)")
            #endif
        }
        // GPS stays on while paused: location + auto-resume after *system* auto-pause.
        // Manual pause does not auto-resume (mid-run strength work, water, etc.).
        if configuration.usesGPSTracking {
            startGPSTracking()
        }
        // Lifecycle voice for manual + auto-pause (not gated by coaching).
        paceCoach.announceRunPaused()
        // Force so lock-screen pause icon flips immediately (not waiting for 1 Hz throttle).
        updateLiveActivity(force: true)
    }

    private func resume(manual: Bool) {
        guard isActive, isPaused else { return }
        // Manual / Action Button / Live Activity pause is sticky. Only a system
        // auto-pause (stillness) may auto-resume when the runner starts moving.
        if !manual, userInitiatedPause {
            return
        }
        if let pauseBeganAt {
            let pauseDelta = Date().timeIntervalSince(pauseBeganAt)
            pausedAccumulated += pauseDelta
            if configuration.mode.usesIntervalSegments {
                hiitPhasePausedAccumulated += pauseDelta
            }
        }
        let wasAuto = autoPaused && !manual
        // Tapping Start while auto-paused is an override; don't let stillness re-pause 2 s later.
        let autoPauseTurnedOff = manual && allowsAutoPause
            && autoPauseGuard.manualResume(overridingAutoPause: autoPaused, at: .now)
        isPaused = false
        healthKitEvents.append((.resume, .now))
        healthKit.resumeLiveSession()
        pauseBeganAt = nil
        userInitiatedPause = false
        autoPaused = false
        autoPauseMovingSince = nil
        noMovementSince = nil
        lastMovementAt = .now
        statusLabel = statusForMode()
        if configuration.usesGPSTracking {
            startGPSTracking()
        }
        // Lifecycle voice for manual + auto-resume (not gated by coaching).
        paceCoach.announceRunResumed(autoPauseOff: autoPauseTurnedOff)
        if autoPauseTurnedOff {
            #if DEBUG
            print("RunTracker: auto-pause off for this run (\(AutoPauseGuard.overridesToDisable) overrides)")
            #endif
        }
        if wasAuto {
            #if DEBUG
            print("RunTracker: auto-resumed (movement) motion=\(motionActivity.hint.rawValue) gps=\(autoPauseUsesGPS)")
            #endif
        }
        updateLiveActivity(force: true)
    }

    /// Mid-run auto-pause / auto-resume only (never auto-Begin a new workout).
    /// Quick Run + distance/time/lap/fartlek when toggle ON. HIIT off.
    /// Primary: Core Motion stationary/moving for 2s. GPS only as fallback when motion unusable.
    private var allowsAutoPause: Bool {
        guard settings.motionBasedStartStop else { return false }
        switch configuration.mode {
        case .distance, .time, .lap, .fartlek:
            return true
        case .hiit:
            return false
        }
    }

    private var autoPauseUsesGPS: Bool {
        configuration.usesGPSTracking
    }

    /// GPS off (treadmill / indoor track): distance comes from the pedometer instead.
    /// Indoor GPS drifts too far to trust for distance or a route.
    private var usesPedometerDistance: Bool {
        !configuration.usesGPSTracking
    }

    /// Fused “am I actually moving?” for the global 2s auto-pause rule.
    /// GPS can veto stale Core Motion “walking” while standing still outdoors.
    private var isClearlyMoving: Bool {
        // Strong pedometer cadence = moving.
        if let spm = motionActivity.effectiveStepsPerMinute, spm >= 50 {
            return true
        }
        let gpsReliable = lastGPSAccuracy >= 0 && lastGPSAccuracy < 35
        let gpsSlowStandstill = gpsReliable
            && lastGPSSpeed >= 0
            && lastGPSSpeed < gpsFallbackMaxSpeed
            && lastGPSDelta < gpsFallbackMaxDelta
        // Credible GPS speed = moving.
        if gpsReliable, lastGPSSpeed >= 1.0 {
            return true
        }
        // CM walking/running — unless GPS shows a clear standstill (CM lag after stop).
        if motionActivity.hint == .moving || motionActivity.hint == .automotive {
            if gpsSlowStandstill { return false }
            return true
        }
        // Low SPM residual should not count as moving once pedometer aged out.
        if let spm = motionActivity.effectiveStepsPerMinute, spm >= 40, !gpsSlowStandstill {
            return true
        }
        return false
    }

    func endRun() {
        guard isActive else { return }
        isActive = false
        isPaused = false
        tickTimer?.invalidate()
        tickTimer = nil

        let endDate = Date()
        let runStart = startDate
        let dist = distanceMeters
        let duration = elapsedSeconds
        let isIndoor = configuration.treadmillMode || !configuration.usesGPSTracking
        let mode = configuration.mode
        let healthActivityType = configuration.healthActivityType
        let gpsOn = configuration.gpsEnabled
        let treadmill = configuration.treadmillMode
        let laps = lapSplits
        let hrSamples = heartRateSamples
        let events = intervalEvents
        let healthMarkers = healthKitEvents
        let hiitRounds = completedRoundsForSave
        let workoutResultJSON = workoutExecutor?.result.encodedJSON()
        let avgPace = duration > 0 && dist > 0 ? duration / (dist / 1609.34) : nil
        let configSnapshot: String? = {
            if let planned = plannedWorkoutConfigJSON { return planned }
            if configuration.isQuickRun {
                return #"{"kind":"quickRun"}"#
            }
            guard configuration.mode.usesIntervalSegments else { return nil }
            return HIITWorkoutTemplate(from: configuration).encodeJSON()
        }()
        var storedRoute = route
        var routeObfuscated = false
        let firstCoord = storedRoute.first.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
        let userType = resolvedUserType()
        if !storedRoute.isEmpty,
           OCONUSRouteObfuscator.shouldObfuscate(
            userType: userType,
            firstCoordinate: firstCoord,
            mode: settings.oconusPrivacyMode
           ) {
            storedRoute = OCONUSRouteObfuscator.obfuscate(storedRoute)
            routeObfuscated = true
        }
        let ownerID = resolvedOwnerUserID()
        let saveToHealth = settings.saveWorkoutsToHealth

        // Stop sensors immediately; finalize Health energy async then persist session.
        motionActivity.stop()
        stopGPSTracking()
        UIApplication.shared.isIdleTimerDisabled = false

        Task { @MainActor in
            await self.healthKit.finalizeSessionEnergy(start: runStart, end: endDate)
            let metrics = self.healthKit.sessionMetrics
            self.healthMetricsAtEnd = metrics
            let session = RunSession(
                startedAt: runStart,
                endedAt: endDate,
                distanceMeters: dist,
                durationSeconds: duration,
                averagePaceSecondsPerMile: avgPace,
                runMode: mode,
                gpsEnabled: gpsOn,
                treadmillMode: treadmill,
                route: storedRoute,
                lapSplits: laps,
                hiitRoundsCompleted: hiitRounds,
                heartRateSamples: hrSamples,
                intervalEvents: events,
                workoutConfigJSON: configSnapshot,
                routeObfuscated: routeObfuscated,
                ownerUserID: ownerID,
                healthKitMetrics: metrics,
                workoutResultJSON: workoutResultJSON
            )

            self.modelContext?.insert(session)
            try? self.modelContext?.save()
            if let context = self.modelContext {
                // Home Screen widget: run stats + last run without waiting for the next launch.
                WidgetSnapshotPublisher.publishRunStats(context: context)
            }
            self.completedSession = session
            RunSummaryUploader.shared.uploadIfPossible(session)

            let wroteHealth = await self.healthKit.saveWorkout(
                start: runStart,
                end: endDate,
                distanceMeters: dist,
                localRunID: session.id,
                saveEnabled: saveToHealth,
                isIndoor: isIndoor,
                activityType: healthActivityType,
                averageHeartRateBPM: metrics.averageHeartRateBPM,
                maxHeartRateBPM: metrics.maxHeartRateBPM,
                events: healthMarkers,
                intervalEvents: events
            )
            if wroteHealth {
                session.savedToAppleHealth = true
                try? self.modelContext?.save()
            }
            self.healthKit.stopWorkoutSession()
            await StravaService.shared.autoUploadIfEnabled(session)
        }

        announceEndOfWorkoutVoice()
        MusicFadeController.shared.endWorkoutMusic()
        // Ordered audio teardown after end cue (or safety timeout) — never blind 5s + double deactivate.
        Task { @MainActor in
            // Wait for Neural2 “Run complete” / goal phrase, cap at ~3.5s.
            let deadline = Date().addingTimeInterval(3.5)
            while self.paceCoach.isSpeaking, Date() < deadline {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            // Short pad so last phoneme / unduck settles before we take the session down.
            try? await Task.sleep(nanoseconds: 350_000_000)
            self.paceCoach.restoreMusic(releaseSession: true)
            #if DEBUG
            print("RunTracker: end-of-run audio released")
            #endif
        }
        RunLiveActivityManager.shared.end(statusLabel: "Complete")
    }

    func clearCompletedSession() {
        completedSession = nil
    }

    /// Kudos disabled — analysis is silent; only begin / milestones / end speak.
    func announceAnalysisKudos(isMarine: Bool) {
        // Intentionally no-op (product: no kudos announcements).
        _ = isMarine
    }

    /// Goal-specific completion, or generic complete. Lifecycle voice — not gated by coaching.
    private func announceEndOfWorkoutVoice() {
        switch configuration.mode {
        case .distance:
            if let target = configuration.targetDistanceMeters,
               target > 0,
               distanceMeters + 1 >= target {
                paceCoach.announceDistanceGoal(
                    distanceMeters: target,
                    unit: settings.distanceUnit
                )
                return
            }
        case .time:
            if let target = configuration.targetDurationSeconds,
               target > 0,
               elapsedSeconds + 0.5 >= target {
                paceCoach.announceTimeGoal(totalSeconds: target)
                return
            }
        case .lap, .hiit, .fartlek:
            break
        }

        paceCoach.announceRunComplete()
    }

    func markManualLap() {
        guard configuration.mode == .lap else { return }
        if awaitingFirstLapAnchor {
            setFirstLapAnchor(at: lastLocation ?? lapStartLocation ?? locationManager.location)
            // Free-text has no Neural2 map — silent; status already says Lap Run.
            #if DEBUG
            print("RunTracker: manual first lap anchor set")
            #endif
            updateLiveActivity(force: true)
            return
        }
        completeLap(at: .now, isAuto: false)
    }

    /// On-demand Distance/Time/Pace at current position (Action Button / Siri).
    /// Does **not** advance the interval milestone watermark.
    func announceOnDemandStats() {
        guard isActive else { return }
        guard configuration.mode != .hiit else { return }
        paceCoach.announceOnDemandStats(
            settings: settings,
            distanceMeters: distanceMeters,
            elapsedSeconds: liveElapsedSeconds,
            unit: settings.distanceUnit
        )
    }

    /// Mode-aware hardware primary action (after 1s hold confirmation in the intent).
    /// - Manual lap + running → mark lap
    /// - HIIT + running → complete step
    /// - Else running → pause; paused → resume
    func performHardwarePrimaryAction() {
        guard isActive else { return }
        if isPaused {
            resume(manual: true)
            return
        }
        switch configuration.mode {
        case .lap where configuration.lapDetection == .manualButton:
            markManualLap()
        case .hiit:
            completeCurrentHIITStep()
        case .distance, .time, .lap, .fartlek:
            pause(manual: true)
        }
    }

    func completeCurrentHIITStep() {
        if workoutExecutor != nil {
            performWorkoutAction(.complete)
            return
        }
        guard configuration.mode.usesIntervalSegments, let segment = currentHIITSegment else { return }
        guard !hiitCompletedSegmentIDs.contains(segment.id) else { return }
        // Rest periods are never skippable (lock screen or in-app).
        if isRestSegment(segment) { return }
        advanceHIITFromCurrentSegment(segment)
        // Immediate lock-screen push (Live Activity complete-step intent / in-app Done)
        if isActive {
            updateLiveActivity(force: true)
        }
    }

    func isRestSegment(_ segment: HIITSegment) -> Bool {
        let title = segment.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.localizedCaseInsensitiveCompare("Rest") == .orderedSame
            || title.localizedCaseInsensitiveCompare("Recovery") == .orderedSame
    }

    func isHIITSegmentCompleted(_ segment: HIITSegment) -> Bool {
        guard configuration.mode.usesIntervalSegments else { return false }
        let segments = configuration.hiitSegments
        // Prefer index-based completion so shared/duplicate IDs never collapse state.
        guard let index = segments.firstIndex(where: { $0.id == segment.id }) else { return false }
        if index < hiitSegmentIndex { return true }
        if index == hiitSegmentIndex { return hiitCompletedSegmentIDs.contains(segment.id) }
        return false
    }

    /// 1-based current interval / total (Fartlek N/X and HIIT step index within round).
    var intervalProgressLabel: String {
        let total = max(configuration.hiitSegments.count, 1)
        let current = min(hiitSegmentIndex + 1, total)
        return "\(current)/\(total)"
    }

    // MARK: - Private

    private var canUseBackgroundLocation: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?
            .contains("location") == true
    }

    private func registerHIITStepObserver() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let token = Unmanaged.passUnretained(self).toOpaque()
        darwinObserverToken = token

        let callback: CFNotificationCallback = { _, observer, name, _, _ in
            guard let observer else { return }
            let tracker = Unmanaged<RunTracker>.fromOpaque(observer).takeUnretainedValue()
            let raw = name.map { String($0.rawValue) } ?? ""
            Task { @MainActor in
                tracker.handleLiveActivityDarwin(raw)
            }
        }

        for name in [
            "com.cadence.completeHIITStep",
            "com.cadence.workout.pause",
            "com.cadence.workout.resume",
            "com.cadence.workout.markLap",
            "com.cadence.workout.requestEnd"
        ] {
            CFNotificationCenterAddObserver(
                center,
                token,
                callback,
                name as CFString,
                nil,
                .deliverImmediately
            )
        }

        NotificationCenter.default.addObserver(
            forName: .completeHIITStep,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.completeCurrentHIITStep()
            }
        }
    }

    private func handleLiveActivityDarwin(_ name: String) {
        switch name {
        case "com.cadence.completeHIITStep":
            completeCurrentHIITStep()
        case "com.cadence.workout.pause":
            guard isActive, !isPaused else { return }
            pause()
        case "com.cadence.workout.resume":
            guard isActive, isPaused else { return }
            resume()
        case "com.cadence.workout.markLap":
            guard isActive, configuration.mode == .lap else { return }
            markManualLap()
        case "com.cadence.workout.requestEnd":
            if isActive {
                NotificationCenter.default.post(name: .siriShowActiveRun, object: nil)
                NotificationCenter.default.post(name: .liveActivityRequestEnd, object: nil)
            } else {
                // Stuck lock-screen widget after process death / desync — clear it.
                Task { @MainActor in
                    await RunLiveActivityManager.shared.endAllOrphanedActivities(
                        statusLabel: "Ended",
                        runIsActive: false
                    )
                }
            }
        default:
            break
        }
    }

    /// Lightweight GPS warm-up during countdown / Start-press (not a full workout session yet).
    /// Does **not** present the location permission sheet mid-countdown (that waits for GO / `start`).
    private func startGPSTrackingForPrewarm() {
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.activityType = .fitness
        switch locationManager.authorizationStatus {
        case .notDetermined:
            // Defer system prompt to `startGPSTracking()` at GO — avoids countdown crashes / UI fights.
            #if DEBUG
            print("RunTracker: prewarm GPS skipped — auth notDetermined (will request at GO)")
            #endif
        case .authorizedWhenInUse, .authorizedAlways:
            // No background indicator until the run is actually active.
            applyBackgroundLocationConfiguration(enabled: false)
            locationManager.startUpdatingLocation()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    private func startGPSTracking() {
        // Auto-pause needs continuous fixes while stopped; a 5 m filter starves stillness detection.
        locationManager.distanceFilter = allowsAutoPause ? kCLDistanceFilterNone : 5
        // Prefer Always for lock-screen / background reliability; When In Use still gets
        // continuous updates with background mode + blue indicator while a workout is active.
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            // Upgrade prompt (system shows only if Always usage string is present).
            locationManager.requestAlwaysAuthorization()
            applyBackgroundLocationConfiguration(enabled: true)
            locationManager.startUpdatingLocation()
        case .authorizedAlways:
            applyBackgroundLocationConfiguration(enabled: true)
            locationManager.startUpdatingLocation()
        case .denied, .restricted:
            applyBackgroundLocationConfiguration(enabled: false)
        @unknown default:
            locationManager.requestWhenInUseAuthorization()
        }
    }

    private func bestAvailableLapAnchorFix() -> CLLocation? {
        if let last = lastLocation, isUsableLapAnchor(last) { return last }
        if let current = locationManager.location, isUsableLapAnchor(current) { return current }
        // Accept a slightly looser fix for *setting* the line than for *firing* a lap.
        if let current = locationManager.location,
           current.horizontalAccuracy > 0,
           current.horizontalAccuracy <= 40 {
            return current
        }
        return nil
    }

    private func isUsableLapAnchor(_ location: CLLocation) -> Bool {
        location.horizontalAccuracy > 0 && location.horizontalAccuracy <= 35
    }

    /// Accuracy-scaled re-entry disk. Uses ~1.2× reported accuracy, clamped to outdoor-safe bounds.
    private func lapReentryRadius(for location: CLLocation) -> CLLocationDistance {
        let acc = location.horizontalAccuracy > 0 ? location.horizontalAccuracy : lapReentryFloorMeters
        return min(lapReentryCeilingMeters, max(lapReentryFloorMeters, acc * 1.2))
    }

    private func lapLeaveRadius(reentry: CLLocationDistance) -> CLLocationDistance {
        // Must leave far enough that re-entry is a real loop, not GPS jitter at the line.
        max(reentry * 2.0, 40)
    }

    private func applyBackgroundLocationConfiguration(enabled: Bool) {
        guard canUseBackgroundLocation else { return }
        locationManager.allowsBackgroundLocationUpdates = enabled
        if #available(iOS 11.0, *) {
            locationManager.showsBackgroundLocationIndicator = enabled
        }
        // Critical for pocket / lock screen — never let Core Location auto-pause GPS mid-run.
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.activityType = .fitness
    }

    private func stopGPSTracking() {
        locationManager.stopUpdatingLocation()
        applyBackgroundLocationConfiguration(enabled: false)
    }

    private func resetState() {
        featuredStatIndex = 0
        elapsedSeconds = 0
        distanceMeters = 0
        currentPaceSecondsPerMile = nil
        route = []
        lapCount = 0
        lapSplits = []
        lapStartLocation = nil
        lastLocation = nil
        lastMilestoneAnnounced = 0
        halfWayAnnounced = false
        pausedAccumulated = 0
        pauseBeganAt = nil
        lapSegmentStartDate = .now
        lapSegmentStartDistance = 0
        totalHiitRoundsCompleted = 0
        countdownRemaining = nil
        hasLeftLapRadius = false
        hiitRound = 1
        hiitSegmentIndex = 0
        hiitCompletedSegmentIDs = []
        hiitPhaseRemaining = 0
        hiitPhasePausedAccumulated = 0
        awaitingFirstLapAnchor = false
        lowMovementSince = nil
        heartRateSamples = []
        intervalEvents = []
        healthKitEvents = []
        lastHRSampleAt = nil
        userInitiatedPause = false
        autoPaused = false
        autoPauseGuard = AutoPauseGuard()
        autoPauseMovingSince = nil
        noMovementSince = nil
        lastGPSDelta = 0
        lastGPSSpeed = -1
        lastGPSAccuracy = -1
        lastMovementAt = nil
        lastAutoPauseDebugLogAt = nil
        lastAutoLapAt = nil
        minDistFromStartSinceLeave = .greatestFiniteMagnitude
        distanceSettled = false
        paceTrail = []
        lastPedometerDistance = 0
        plannedWorkoutConfigJSON = nil
        workoutExecutor = nil
        workoutVoiceCues = WorkoutVoiceCues()
        workoutStep = nil
        // pendingLapAnchorFromStartPress intentionally NOT cleared here — start() may re-apply it.
        publishLiveIfNeeded(force: true)
    }

    private func startTickTimer() {
        tickTimer?.invalidate()
        // 0.1s so lap clock can show centiseconds; modes still advance on second boundaries where needed.
        // .common so ticks keep firing while UI is tracking / scrolling (and better while screen is on).
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func tick() {
        guard isActive else { return }

        // Elapsed still advances conceptually for display; freeze distance while paused.
        if !isPaused {
            elapsedSeconds = Date().timeIntervalSince(startDate) - pausedAccumulated
            currentPaceSecondsPerMile = computePace()
            recordHeartRateSampleIfNeeded()

            switch configuration.mode {
            case .time:
                tickTimeMode()
            case .distance:
                tickDistanceMode()
            case .hiit, .fartlek:
                tickHIITMode()
            case .lap:
                break
            }

            checkMilestones()
            // Tick backup: auto-pause when location callbacks stall while still.
            evaluateAutoPauseFromTick()
        } else if let pauseBeganAt {
            // Keep displayed elapsed frozen at pause point.
            elapsedSeconds = pauseBeganAt.timeIntervalSince(startDate) - pausedAccumulated
            evaluateAutoPauseFromTick()
        }

        // Tick is 0.1s for in-app stopwatch only. Live Activity is throttled to ~1 Hz inside the manager.
        updateLiveActivity(force: false)
        publishLiveIfNeeded()
    }

    /// Publishes `live` only when a value the run screen displays has changed. Skipped in the background
    /// (nothing is on screen; the first foreground tick, ≤ 0.1 s later, catches up). `force` resets the screen.
    private func publishLiveIfNeeded(force: Bool = false) {
        guard force || UIApplication.shared.applicationState != .background else { return }
        let key = RunLiveMetrics.DisplayKey(
            elapsedSecond: Int(elapsedSeconds.rounded(.down)),
            distanceStep: Int(distanceMeters / 5),
            paceSecond: currentPaceSecondsPerMile.map { Int($0.rounded(.down)) } ?? -1,
            countdownSecond: countdownRemaining.map { Int($0.rounded(.down)) } ?? -1,
            phaseSecond: Int(hiitPhaseRemaining.rounded(.down))
        )
        if force || key != live.displayKey {
            live.displayKey = key
        }
    }

    /// Global 2s no-movement auto-pause / resume (tick + GPS-sample updates).
    private func evaluateAutoPauseFromTick() {
        evaluateAutoPauseState()
    }

    private func evaluateAutoPauseState() {
        guard allowsAutoPause, isActive else { return }
        let runningFor = Date().timeIntervalSince(startDate) - pausedAccumulated
        guard runningFor >= autoPauseGraceSeconds else {
            // Keep movement clock warm during grace so the 2s window starts clean after grace.
            if isClearlyMoving {
                lastMovementAt = .now
                noMovementSince = nil
            }
            #if DEBUG
            logAutoPauseDebug(phase: "grace", runningFor: runningFor)
            #endif
            return
        }

        let moving = isClearlyMoving

        // --- Auto-resume (system auto-pause only; manual pause is sticky) ---
        if isPaused {
            guard autoPaused, !userInitiatedPause else { return }
            if moving {
                lastMovementAt = .now
                noMovementSince = nil
                if autoPauseMovingSince == nil { autoPauseMovingSince = .now }
                if let started = autoPauseMovingSince,
                   Date().timeIntervalSince(started) >= autoPauseResumeSeconds {
                    #if DEBUG
                    let spmText = motionActivity.effectiveStepsPerMinute.map { String(format: "%.0f", $0) } ?? "nil"
                    print("RunTracker: auto-resume fused moving spm=\(spmText)")
                    #endif
                    resume(manual: false)
                }
            } else {
                autoPauseMovingSince = nil
            }
            return
        }

        // --- R3: held off after a manual resume, or off for the run after repeated overrides ---
        guard autoPauseGuard.allowsAutoPause(moving: moving, at: .now) else {
            if moving { lastMovementAt = .now }
            noMovementSince = nil
            #if DEBUG
            logAutoPauseDebug(phase: autoPauseGuard.disabledForRun ? "off-for-run" : "suspended", runningFor: runningFor)
            #endif
            return
        }

        // --- Auto-pause: exactly 2s of fused no-movement ---
        if moving {
            lastMovementAt = .now
            noMovementSince = nil
            autoPauseMovingSince = nil
            #if DEBUG
            logAutoPauseDebug(phase: "moving", runningFor: runningFor)
            #endif
            return
        }

        if noMovementSince == nil { noMovementSince = .now }
        if let started = noMovementSince,
           Date().timeIntervalSince(started) >= autoPauseNoMovementSeconds {
            #if DEBUG
            print(String(
                format: "RunTracker: auto-pause no-movement %.1fs hint=%@ spm=%@ spd=%.2f",
                Date().timeIntervalSince(started),
                motionActivity.hint.rawValue,
                motionActivity.effectiveStepsPerMinute.map { String(format: "%.0f", $0) } ?? "nil",
                lastGPSSpeed
            ))
            #endif
            pause(manual: false)
            return
        }

        #if DEBUG
        logAutoPauseDebug(phase: "still-arming", runningFor: runningFor)
        #endif
    }

    #if DEBUG
    private func logAutoPauseDebug(phase: String, runningFor: TimeInterval) {
        let now = Date()
        if let last = lastAutoPauseDebugLogAt, now.timeIntervalSince(last) < 1.0 { return }
        lastAutoPauseDebugLogAt = now
        let spm = motionActivity.effectiveStepsPerMinute.map { String(format: "%.0f", $0) } ?? "nil"
        let still = noMovementSince.map { String(format: "%.1f", now.timeIntervalSince($0)) } ?? "—"
        print(
            "RunTracker: autoPause[\(phase)] t=\(String(format: "%.0f", runningFor))s hint=\(motionActivity.hint.rawValue) conf=\(motionActivity.lastConfidenceRaw) spm=\(spm) fusedMoving=\(isClearlyMoving) stillFor=\(still)s gpsAcc=\(String(format: "%.0f", lastGPSAccuracy)) spd=\(String(format: "%.2f", lastGPSSpeed))"
        )
    }
    #endif

    private func recordHeartRateSampleIfNeeded() {
        guard let bpm = Int(healthKit.displayValue), bpm > 0 else { return }
        let now = Date()
        if let last = lastHRSampleAt, now.timeIntervalSince(last) < 2 { return }
        lastHRSampleAt = now
        heartRateSamples.append(HeartRateSample(offsetSeconds: elapsedSeconds, bpm: Double(bpm)))
    }

    private func tickTimeMode() {
        guard let target = configuration.targetDurationSeconds else { return }
        countdownRemaining = max(0, target - elapsedSeconds)
        if elapsedSeconds >= target {
            endRun()
        } else if !halfWayAnnounced && elapsedSeconds >= target / 2 {
            halfWayAnnounced = true
            // Timed-run halfway cue (lifecycle / status — not coaching).
            paceCoach.announceHalfwayMark()
        }
    }

    private func tickDistanceMode() {
        guard let target = configuration.targetDistanceMeters else { return }
        if distanceMeters >= target {
            endRun()
        }
    }

    private func tickHIITMode() {
        if workoutExecutor != nil {
            advanceWorkoutExecutor()
            return
        }
        guard let segment = currentHIITSegment else { return }
        guard segment.kind == .interval else {
            hiitPhaseRemaining = 0
            setStatusLabel(segment.title)
            return
        }

        let elapsed = Date().timeIntervalSince(hiitPhaseStartedAt) - hiitPhasePausedAccumulated
        hiitPhaseRemaining = max(0, segment.durationSeconds - elapsed)
        // Runs every tick: only publish when the text actually changes.
        setStatusLabel("\(configuration.mode.displayName) · \(segment.title)")

        guard elapsed >= segment.durationSeconds else { return }
        advanceHIITFromCurrentSegment(segment)
    }

    /// `@Published` fires on every assignment, even an equal one; this keeps tick-rate callers quiet.
    private func setStatusLabel(_ label: String) {
        if statusLabel != label { statusLabel = label }
    }

    private func beginHIITSegment(at index: Int) {
        let segments = configuration.hiitSegments
        guard index < segments.count else {
            endRun()
            return
        }

        hiitSegmentIndex = index
        hiitPhaseStartedAt = .now
        hiitPhasePausedAccumulated = 0
        let segment = segments[index]
        hiitPhaseRemaining = segment.kind == .interval ? segment.durationSeconds : 0
        statusLabel = "\(configuration.mode.displayName) · \(segment.title)"

        intervalEvents.append(
            IntervalEvent(
                segmentIndex: index,
                title: segment.title,
                kindRaw: segment.kind.rawValue,
                startedAtOffset: elapsedSeconds
            )
        )

        // Always voice the segment that is starting (HIIT exercise, Fartlek phase, etc.).
        if configuration.mode.usesIntervalSegments {
            paceCoach.announceSegmentChange(title: segment.title)
        }
        updateLiveActivity(force: true)
    }

    private func advanceHIITFromCurrentSegment(_ segment: HIITSegment) {
        hiitCompletedSegmentIDs.insert(segment.id)

        let segments = configuration.hiitSegments
        let nextIndex = hiitSegmentIndex + 1

        if nextIndex >= segments.count {
            totalHiitRoundsCompleted += 1
            let totalRounds = configuration.hiitRounds ?? 8
            if totalHiitRoundsCompleted >= totalRounds {
                endRun()
                return
            }
            hiitRound += 1
            hiitCompletedSegmentIDs = []
            beginHIITSegment(at: 0)
            return
        }

        let nextSegment = segments[nextIndex]
        if segment.isCustom, segment.autoAdvanceOnComplete, nextSegment.title == "Rest" {
            beginHIITSegment(at: nextIndex)
            return
        }

        beginHIITSegment(at: nextIndex)
    }

    // MARK: - Workout format v2 (WorkoutExecutor)

    /// Outline of the format-v2 workout for the run screen's expanded list.
    var workoutPlanLines: [String] {
        workoutExecutor?.spec.planLines() ?? []
    }

    /// Done, Missed or reps — from the run screen, the Live Activity, the Action Button or Siri.
    func performWorkoutAction(_ action: WorkoutAction) {
        guard isActive, !isPaused || action.worksWhilePaused, var executor = workoutExecutor else { return }
        let events = executor.perform(action, at: workoutClock)
        workoutExecutor = executor
        handleWorkoutEvents(events)
    }

    private var workoutClock: WorkoutClockReading {
        WorkoutClockReading(seconds: liveElapsedSeconds, meters: distanceMeters)
    }

    private func plannedWorkoutSnapshot() -> String? {
        if let spec = configuration.executorSpec {
            return spec.encodedJSON()
        }
        guard configuration.mode.usesIntervalSegments else { return nil }
        return HIITWorkoutTemplate(from: configuration).encodeJSON()
    }

    private func beginIntervalWorkout() {
        if let spec = configuration.executorSpec {
            var executor = WorkoutExecutor(spec: spec)
            // The run's clock was just reset; start at exactly 0 so countdowns don't read a second long.
            let events = executor.start(at: WorkoutClockReading(seconds: 0, meters: 0))
            workoutExecutor = executor
            handleWorkoutEvents(events)
        } else if configuration.mode.usesIntervalSegments {
            beginHIITSegment(at: 0)
        }
    }

    private func advanceWorkoutExecutor() {
        guard var executor = workoutExecutor else { return }
        let events = executor.tick(at: workoutClock)
        workoutExecutor = executor
        if events.isEmpty {
            // Time-left warnings come between steps.
            speakWorkoutCue(after: [])
        } else {
            handleWorkoutEvents(events)
        }
    }

    private func handleWorkoutEvents(_ events: [WorkoutEvent]) {
        let state = workoutExecutor?.state
        if state != workoutStep {
            workoutStep = state
        }
        var stepChanged = false
        for event in events {
            switch event {
            case .stepStarted(let title, let kind):
                logWorkoutStep(title: title, kind: kind)
                stepChanged = true
            case .roundStarted(let round):
                hiitRound = round
                totalHiitRoundsCompleted = round - 1
            case .workoutFinished:
                totalHiitRoundsCompleted = workoutExecutor?.roundsCompleted ?? totalHiitRoundsCompleted
            }
        }
        if stepChanged {
            setStatusLabel(workoutDisplayTitle)
        }
        speakWorkoutCue(after: events)
        if workoutExecutor?.isFinished == true {
            endRun()
        } else if isActive {
            updateLiveActivity(force: true)
        }
    }

    /// Step names, plus the round and time left ("Round 4, 6 minutes left. Burpees") and "Time" at an AMRAP cap.
    private func speakWorkoutCue(after events: [WorkoutEvent]) {
        let state = workoutExecutor?.state
        guard let phrase = workoutVoiceCues.phrase(after: events, state: state, now: liveElapsedSeconds) else { return }
        paceCoach.announceSegmentChange(title: phrase)
    }

    /// For `RunSession.hiitRoundsCompleted`. Format v2 asks the executor, so an early End still counts what was done.
    private var completedRoundsForSave: Int? {
        guard configuration.mode.usesIntervalSegments else { return nil }
        return workoutExecutor?.roundsCompleted ?? totalHiitRoundsCompleted
    }

    /// Apple Health splits the workout into running, strength and recovery from these (`HealthKitWorkoutService`).
    private func logWorkoutStep(title: String, kind: WorkoutStep.Kind) {
        let kindRaw = kind == .exercise ? HIITSegmentKind.reps.rawValue : HIITSegmentKind.interval.rawValue
        intervalEvents.append(
            IntervalEvent(
                segmentIndex: intervalEvents.count,
                title: title,
                kindRaw: kindRaw,
                startedAtOffset: elapsedSeconds
            )
        )
    }

    private func processLocation(_ location: CLLocation) {
        // Countdown / Start-press prewarm: cache GPS without advancing the workout.
        if !isActive {
            guard location.horizontalAccuracy >= 0, location.horizontalAccuracy < 80 else { return }
            lastLocation = location
            // Start pressed with no fix yet: first usable fix during countdown ≈ Start mark
            // (runner is usually still lined up). Do not overwrite once set.
            if awaitingStartPressLapFix,
               pendingLapAnchorFromStartPress == nil,
               isUsableLapAnchor(location) {
                pendingLapAnchorFromStartPress = location
                #if DEBUG
                print(String(
                    format: "RunTracker: lap anchor filled during countdown acc=%.0fm",
                    location.horizontalAccuracy
                ))
                #endif
            }
            return
        }
        guard configuration.usesGPSTracking else { return }
        guard location.horizontalAccuracy >= 0 else { return }
        let age = abs(Date().timeIntervalSince(location.timestamp))
        guard age <= 5 else { return }
        // Breadcrumb / Apple workout-route ballpark. Tighter cap is used for *distance*.
        guard location.horizontalAccuracy <= 50 else { return }

        let delta: CLLocationDistance
        var segmentSeconds: TimeInterval = 0
        if let last = lastLocation {
            delta = location.distance(from: last)
            segmentSeconds = location.timestamp.timeIntervalSince(last.timestamp)
            if segmentSeconds > 0, (delta / segmentSeconds) > 9.0 {
                return
            }
        } else {
            delta = 0
        }

        // Auto-pause / auto-resume from motion (distance frozen while paused).
        evaluateAutoPauseResume(
            delta: delta,
            speed: location.speed,
            accuracy: location.horizontalAccuracy
        )

        if !isPaused {
            if lastLocation != nil,
               shouldCountDistance(delta: delta, seconds: segmentSeconds, location: location) {
                distanceMeters += delta
            }

            lastLocation = location
            route.append(RouteCoordinate(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                timestamp: location.timestamp,
                speedMetersPerSecond: location.speed >= 0 ? location.speed : nil
            ))

            // Keep elapsed fresh from wall clock so milestones work even if the
            // UI timer is throttled in background (phone in pocket).
            elapsedSeconds = Date().timeIntervalSince(startDate) - pausedAccumulated

            appendPaceTrailSample()

            processLapModeLocation(location, delta: delta)

            // Milestones must fire from GPS path — tick timer often does not run in background.
            checkMilestones()

            switch configuration.mode {
            case .distance:
                tickDistanceMode()
            case .time:
                // Halfway + auto-end still driven primarily by tick, but GPS path
                // can also catch completion if timer is cold.
                if let target = configuration.targetDurationSeconds {
                    countdownRemaining = max(0, target - elapsedSeconds)
                    if elapsedSeconds >= target {
                        endRun()
                    } else if !halfWayAnnounced && elapsedSeconds >= target / 2 {
                        halfWayAnnounced = true
                        paceCoach.announceHalfwayMark()
                    }
                }
            case .hiit, .fartlek:
                tickHIITMode()
            default:
                break
            }

            // CRITICAL: tick Timer often does not fire while locked. Without this push,
            // Live Activity stays at 0.00 mi / — pace for the entire pocket run.
            if isActive {
                currentPaceSecondsPerMile = computePace()
                updateLiveActivity(force: false)
            }
        } else {
            // Still update last fix for motion sensing while auto-paused
            lastLocation = location
            // CRITICAL: keep evaluating geo-fence while auto-paused. Stopping on the lap
            // line used to freeze detection (distance frozen is fine; re-entry still needed).
            processLapModeLocation(location, delta: delta)
            // Keep lock-screen pause state / metrics fresh while auto-paused in background.
            if isActive {
                updateLiveActivity(force: false)
            }
        }
    }

    /// Distance gate for one GPS segment. Skips fixes until accuracy settles after GO and
    /// segments faster than any runner (GPS settling / multipath jumps). The caller still
    /// appends the route point and advances `lastLocation`, so the map draws and the next
    /// segment is measured from this fix rather than from a stale anchor.
    private func shouldCountDistance(
        delta: CLLocationDistance,
        seconds: TimeInterval,
        location: CLLocation
    ) -> Bool {
        if !distanceSettled {
            let sinceStart = location.timestamp.timeIntervalSince(startDate)
            if location.horizontalAccuracy <= distanceSettleAccuracyMeters
                || sinceStart >= distanceSettleWindowSeconds {
                distanceSettled = true
            }
            // The settling segment itself is measured from an unsettled fix — skip it too.
            return false
        }
        guard delta >= 1, location.horizontalAccuracy <= 40 else { return false }
        return GPSSegmentFilter.isPlausible(distanceMeters: delta, seconds: seconds)
    }

    /// GPS-off runs: advance distance from the pedometer's cumulative distance.
    /// Deltas that arrive while paused are consumed but not counted, so pauses stay frozen.
    private func processPedometerDistance(_ cumulativeMeters: Double) {
        guard isActive, usesPedometerDistance else { return }
        let delta = cumulativeMeters - lastPedometerDistance
        lastPedometerDistance = cumulativeMeters
        guard !isPaused, delta > 0 else { return }

        distanceMeters += delta
        // Same as the GPS path: tick often does not fire while locked.
        elapsedSeconds = Date().timeIntervalSince(startDate) - pausedAccumulated
        appendPaceTrailSample()
        checkMilestones()
        if configuration.mode == .distance {
            tickDistanceMode()
        }
        if isActive {
            currentPaceSecondsPerMile = computePace()
            updateLiveActivity(force: false)
        }
    }

    /// Rolling distance/time samples for live pace; keeps a little more than 30s.
    private func appendPaceTrailSample() {
        paceTrail.append((distance: distanceMeters, elapsed: elapsedSeconds))
        while paceTrail.count > 2,
              let first = paceTrail.first,
              elapsedSeconds - first.elapsed > 45 {
            paceTrail.removeFirst()
        }
    }

    /// Lap anchor + geo-fence (runs while running **and** while auto-paused).
    private func processLapModeLocation(_ location: CLLocation, delta: CLLocationDistance) {
        guard configuration.mode == .lap else { return }
        if configuration.lapDetection == .geoFence, awaitingFirstLapAnchor {
            if location.horizontalAccuracy > 0, location.horizontalAccuracy <= 40 {
                setFirstLapAnchor(at: location)
            } else {
                trackFirstLapAnchor(delta: delta)
            }
        }
        processLapDetection(at: location)
    }

    /// Location callback: stash GPS sample for fallback, then run motion-first evaluator.
    /// Does **not** use noisy GPS alone to force "moving" (that blocked outdoor auto-pause).
    private func evaluateAutoPauseResume(
        delta: CLLocationDistance,
        speed: CLLocationSpeed,
        accuracy: CLLocationAccuracy
    ) {
        lastGPSDelta = delta
        lastGPSSpeed = speed
        lastGPSAccuracy = accuracy
        evaluateAutoPauseState()
    }

    private func trackFirstLapAnchor(delta: CLLocationDistance) {
        if delta < 0.8 {
            if lowMovementSince == nil {
                lowMovementSince = .now
            } else if let started = lowMovementSince,
                      Date().timeIntervalSince(started) >= firstLapAutoMarkSeconds {
                setFirstLapAnchor(at: lastLocation)
                paceCoach.speak("First lap auto-marked from pause.")
            }
        } else {
            lowMovementSince = nil
        }
    }

    private func setFirstLapAnchor(at location: CLLocation?) {
        guard let location else { return }
        lapStartLocation = location
        lapSegmentStartDate = .now
        lapSegmentStartDistance = distanceMeters
        hasLeftLapRadius = false
        awaitingFirstLapAnchor = false
        minDistFromStartSinceLeave = .greatestFiniteMagnitude
        lastAutoLapAt = nil
        statusLabel = "Lap Run"
        lowMovementSince = nil
        #if DEBUG
        print(String(
            format: "RunTracker: lap line set acc=%.0fm lat=%.6f lon=%.6f",
            location.horizontalAccuracy,
            location.coordinate.latitude,
            location.coordinate.longitude
        ))
        #endif
    }

    private func processLapDetection(at location: CLLocation) {
        if awaitingFirstLapAnchor || configuration.lapDetection == .manualButton {
            return
        }

        guard let start = lapStartLocation else { return }
        // Ignore poor fixes — do not wipe leave/closest-approach progress.
        guard location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= lapFireMaxAccuracyMeters else {
            return
        }

        let reentry = lapReentryRadius(for: location)
        let leave = lapLeaveRadius(reentry: reentry)
        let distFromStart = location.distance(from: start)
        // Distance still advances only while running; when auto-paused, segment is frozen (OK).
        let segmentMeters = distanceMeters - lapSegmentStartDistance

        // Leave-arm once far enough from the line (or path length proves we left).
        if distFromStart > leave, segmentMeters > 30 {
            if !hasLeftLapRadius {
                hasLeftLapRadius = true
                minDistFromStartSinceLeave = distFromStart
                #if DEBUG
                print(String(format: "RunTracker: lap left line dist=%.1fm leave=%.1fm seg=%.0fm", distFromStart, leave, segmentMeters))
                #endif
            }
        }

        let inCooldown: Bool = {
            guard let last = lastAutoLapAt else { return false }
            return Date().timeIntervalSince(last) < autoLapCooldownSeconds
        }()

        if hasLeftLapRadius {
            minDistFromStartSinceLeave = min(minDistFromStartSinceLeave, distFromStart)
        }

        #if DEBUG
        logLapDetectionDebug(
            distFromStart: distFromStart,
            reentry: reentry,
            leave: leave,
            segmentMeters: segmentMeters,
            accuracy: location.horizontalAccuracy
        )
        #endif

        // Fire when segment is long enough and we are at/near the line:
        // - current fix inside re-entry, OR
        // - we already approached within re-entry (fly-by) and are still nearby (≤ 1.8× re-entry).
        // Closest-approach alone while far away must not fire (stale min after an early miss).
        let insideNow = distFromStart <= reentry
        let recentFlyBy = minDistFromStartSinceLeave <= reentry
            && distFromStart <= reentry * 1.8
        if hasLeftLapRadius,
           (insideNow || recentFlyBy),
           segmentMeters > minLapSegmentMeters,
           !inCooldown {
            #if DEBUG
            print(String(
                format: "RunTracker: auto-lap FIRE dist=%.1fm minSinceLeave=%.1fm reentry=%.1fm leave=%.1fm seg=%.0fm acc=%.0fm paused=%@",
                distFromStart, minDistFromStartSinceLeave, reentry, leave, segmentMeters,
                location.horizontalAccuracy,
                isPaused ? "Y" : "N"
            ))
            #endif
            completeLap(at: .now, isAuto: true)
            hasLeftLapRadius = false
            minDistFromStartSinceLeave = .greatestFiniteMagnitude
            // Keep original Start-press anchor as the lap line (do not drift to re-entry).
        }
    }

    #if DEBUG
    private func logLapDetectionDebug(
        distFromStart: CLLocationDistance,
        reentry: CLLocationDistance,
        leave: CLLocationDistance,
        segmentMeters: Double,
        accuracy: CLLocationAccuracy
    ) {
        let now = Date()
        if let last = lastLapDebugLogAt, now.timeIntervalSince(last) < 2.0 { return }
        lastLapDebugLogAt = now
        print(String(
            format: "RunTracker: lapDetect dist=%.1fm minLeave=%.1fm left=%@ reentry=%.1fm leave=%.1fm seg=%.0fm acc=%.0fm paused=%@",
            distFromStart,
            minDistFromStartSinceLeave == .greatestFiniteMagnitude ? -1 : minDistFromStartSinceLeave,
            hasLeftLapRadius ? "Y" : "N",
            reentry,
            leave,
            segmentMeters,
            accuracy,
            isPaused ? "Y" : "N"
        ))
    }
    #endif

    private func completeLap(at date: Date, isAuto: Bool = false) {
        let duration = date.timeIntervalSince(lapSegmentStartDate)
        let lapDistance = max(0, distanceMeters - lapSegmentStartDistance)
        lapCount += 1
        lapSplits.append(LapSplitRecord(lapNumber: lapCount, durationSeconds: duration, distanceMeters: lapDistance))
        healthKitEvents.append((.lap, date))
        if isAuto {
            lastAutoLapAt = date
        }
        #if DEBUG
        print(String(
            format: "RunTracker: completeLap #%d dist=%.0fm t=%.0fs auto=%@",
            lapCount, lapDistance, duration, isAuto ? "Y" : "N"
        ))
        #endif
        // Neural2: “Lap N done” + split distance.
        paceCoach.announceLapComplete(
            lapNumber: lapCount,
            distanceMeters: lapDistance,
            durationSeconds: duration,
            settings: settings
        )
        lapSegmentStartDate = date
        lapSegmentStartDistance = distanceMeters

        // Target laps is a goal, not a stop — the run keeps recording past it until End.
        // (Auto-ending here dropped any laps run after the target.)
        // Geo-fence laps also need an immediate LA push (manual path already forces separately).
        if isActive {
            updateLiveActivity(force: true)
        }
    }

    /// Distance-based milestone callouts (Distance / Time / Pace).
    /// Product: **milestones ≠ coaching** — not gated by `coachingEnabled`.
    /// Modes: distance, time, lap, **fartlek**. HIIT skips (interval segments only).
    ///
    /// Speaks the **interval boundary** (0.25 / 0.50 / 0.75 mi…), not the raw GPS total,
    /// so a fix at 0.27 mi still says "point two five". Each crossed boundary is advanced;
    /// if GPS jumps several at once we voice only the highest so speech does not stack.
    private func checkMilestones() {
        // HIIT uses segment cues only; Fartlek still gets distance milestones.
        guard configuration.mode != .hiit else { return }

        // Legacy stored setting: halfway-only suppresses distance packages
        // (time-mode halfway cue is separate in tickTimeMode).
        if settings.coachingMilestone == .halfwayOnly {
            return
        }

        let interval = milestoneIntervalMeters()
        guard interval > 0 else { return }

        let highestCrossed = floor(distanceMeters / interval) * interval
        guard highestCrossed >= interval, highestCrossed > lastMilestoneAnnounced else { return }

        // If we only moved one interval, speak that boundary. If GPS jumped over several,
        // speak the highest only and mark all intermediate as consumed.
        let nextSequential = lastMilestoneAnnounced + interval
        let spokenBoundary = (highestCrossed <= nextSequential + 0.01)
            ? nextSequential
            : highestCrossed
        lastMilestoneAnnounced = highestCrossed

        #if DEBUG
        print(String(
            format: "RunTracker: milestone boundary %.0fm (speak %.0fm, interval %.0fm, total %.0fm)",
            highestCrossed, spokenBoundary, interval, distanceMeters
        ))
        #endif

        // Distance words = clean boundary; pace uses live GPS total.
        paceCoach.announceMilestone(
            settings: settings,
            distanceMeters: distanceMeters,
            elapsedSeconds: elapsedSeconds,
            unit: settings.distanceUnit,
            spokenDistanceMeters: spokenBoundary
        )
    }

    private func milestoneIntervalMeters() -> Double {
        settings.coachingMilestone.intervalMeters
    }

    /// Live “how hard am I going” pace: last ~10s or ~30m of movement (whichever is available).
    /// Pedometer cadence for the live dashboard; nil when motion isn't running or has gone stale.
    var liveStepsPerMinute: Double? {
        motionActivity.effectiveStepsPerMinute
    }

    private func computePace() -> TimeInterval? {
        guard distanceMeters > 5, elapsedSeconds > 1, paceTrail.count >= 2 else {
            guard distanceMeters > 10, elapsedSeconds > 0 else { return nil }
            return elapsedSeconds / (distanceMeters / 1609.34)
        }

        let nowD = paceTrail.last!.distance
        let nowT = paceTrail.last!.elapsed

        // Prefer 30 m window
        if let anchor = paceTrail.last(where: { nowD - $0.distance >= 30 }) {
            let d = nowD - anchor.distance
            let t = nowT - anchor.elapsed
            if d > 5, t > 1 {
                return clampLivePace(t / (d / 1609.34))
            }
        }
        // Else last ~10 seconds
        if let anchor = paceTrail.last(where: { nowT - $0.elapsed >= 10 }) {
            let d = nowD - anchor.distance
            let t = nowT - anchor.elapsed
            if d > 3, t > 1 {
                return clampLivePace(t / (d / 1609.34))
            }
        }
        // Fallback: whole run so far
        return clampLivePace(elapsedSeconds / (distanceMeters / 1609.34))
    }

    private func clampLivePace(_ pace: TimeInterval) -> TimeInterval? {
        guard pace.isFinite, pace > 0 else { return nil }
        return min(20 * 60, max(3 * 60, pace))
    }

    var workoutDisplayTitle: String {
        // Quick Run must not surface as generic "Distance Run" on LA / Active Run.
        if configuration.isQuickRun {
            return "Quick Run"
        }
        // Custom titles (coached) take precedence for non-interval modes.
        if let title = configuration.workoutTitle, !title.isEmpty,
           configuration.mode != .hiit, configuration.mode != .fartlek {
            return title
        }
        let modeName: String = {
            switch configuration.mode {
            case .distance: return "Distance Run"
            case .time: return "Timed Run"
            case .lap: return "Lap Run"
            case .hiit: return "HIIT"
            case .fartlek: return "Fartlek"
            }
        }()
        if let step = workoutStep {
            return "\(modeName) · \(step.title)"
        }
        if configuration.mode == .hiit || configuration.mode == .fartlek,
           let segment = currentHIITSegment {
            return "\(modeName) · \(segment.title)"
        }
        return modeName
    }

    private func resolvedUserType() -> UserType {
        guard let modelContext else { return .civilian }
        let descriptor = FetchDescriptor<UserProfile>()
        let profiles = (try? modelContext.fetch(descriptor)) ?? []
        return profiles.first(where: { !$0.isDemoPersona })?.userType
            ?? profiles.first?.userType
            ?? .civilian
    }

    private func resolvedOwnerUserID() -> UUID? {
        guard let modelContext else { return nil }
        let descriptor = FetchDescriptor<UserProfile>()
        let profiles = (try? modelContext.fetch(descriptor)) ?? []
        return profiles.first(where: { !$0.isDemoPersona })?.id ?? profiles.first?.id
    }

    private func statusForMode() -> String {
        workoutDisplayTitle
    }


    func formatPace(_ secondsPerMile: TimeInterval?) -> String {
        guard let s = secondsPerMile, s.isFinite, s > 0 else { return "—" }
        return String(format: "%d:%02d /mi", Int(s) / 60, Int(s) % 60)
    }

    func formatDistance(_ meters: Double, unit: DistanceUnit) -> String {
        switch unit {
        case .miles:
            return String(format: "%.2f mi", meters / 1609.34)
        case .kilometers:
            return String(format: "%.2f km", meters / 1000)
        }
    }

    /// Gym / WOD style clock always `HH:MM:SS` with leading zeros.
    func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    /// Lap clock with centiseconds: `HH:MM:SS.cc`
    func formatElapsedLap(_ seconds: TimeInterval) -> String {
        let total = max(0, seconds)
        let h = Int(total) / 3600
        let m = (Int(total) % 3600) / 60
        let s = Int(total) % 60
        let cs = Int((total.truncatingRemainder(dividingBy: 1)) * 100)
        return String(format: "%02d:%02d:%02d.%02d", h, m, s, cs)
    }

    /// Workout clock with milliseconds for Live Activity digital display.
    func formatElapsedMillis(_ seconds: TimeInterval) -> String {
        let total = max(0, seconds)
        let h = Int(total) / 3600
        let m = (Int(total) % 3600) / 60
        let s = Int(total) % 60
        let ms = Int((total.truncatingRemainder(dividingBy: 1)) * 1000)
        if h > 0 {
            return String(format: "%02d:%02d:%02d.%03d", h, m, s, ms)
        }
        return String(format: "%02d:%02d.%03d", m, s, ms)
    }
}

extension RunTracker: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            processLocation(location)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard isActive, configuration.usesGPSTracking else { return }
            // User may grant When In Use mid-prompt, then Always — re-apply background GPS.
            startGPSTracking()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        #if DEBUG
        print("RunTracker GPS fail: \(error.localizedDescription)")
        #endif
    }
}

// Heart rate + HealthKit write path lives in HealthKitWorkoutService.