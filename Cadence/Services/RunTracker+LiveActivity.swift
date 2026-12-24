import Foundation
import SwiftData

// MARK: - Live Activity bridge (lock screen / Dynamic Island)
extension RunTracker {


    /// Phase remaining as `MM : SS` for lock-screen HIIT/Fartlek timers.
    func formatPhaseClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d : %02d", m, s)
    }

    /// Pushes mode-aware metrics into the lock-screen / Dynamic Island Live Activity.
    /// - Parameter force: Bypass ~1 Hz throttle for pause/resume, lap, HIIT step, and start.
    func pushLiveActivity(force: Bool = false) {
        updateLiveActivity(force: force)
    }

    func updateLiveActivity(force: Bool = false) {
        if let state = workoutStep {
            pushWorkoutLiveActivity(state, force: force)
            return
        }
        let segment = currentHIITSegment
        let metrics = liveActivityModeMetrics()
        let layout = liveActivityLayoutSnapshot(segment: segment, metrics: metrics)

        let isRest = segment.map { isRestSegment($0) } ?? false
        let canCompleteHIIT = configuration.mode == .hiit
            && segment?.kind == .reps
            && !isRest
            && !isPaused
            && segment != nil

        let nextTitle: String? = {
            guard configuration.mode.usesIntervalSegments else { return nil }
            let segments = configuration.hiitSegments
            let next = hiitSegmentIndex + 1
            guard next < segments.count else {
                if configuration.mode == .hiit {
                    let totalRounds = configuration.hiitRounds ?? 8
                    if hiitRound < totalRounds, let first = segments.first {
                        return first.title
                    }
                }
                return nil
            }
            return segments[next].title
        }()

        RunLiveActivityManager.shared.update(
            paceLabel: formatPace(currentPaceSecondsPerMile),
            modeLabel: workoutDisplayTitle,
            lapLabel: metrics.lapLabel,
            distanceDisplay: formatDistance(distanceMeters, unit: settings.distanceUnit),
            hiitCanCompleteStep: canCompleteHIIT,
            hiitNextSegmentTitle: nextTitle,
            countdownLabel: metrics.countdownLabel,
            isPaused: isPaused,
            primaryStatLabel: layout.primaryLabel,
            primaryStatValue: layout.primaryValue,
            centerDisplayValue: layout.centerValue,
            centerCaption: layout.centerCaption,
            centerInteractionRaw: layout.centerInteraction.rawValue,
            showEmergencyButton: settings.runWidgetEmergencyButton,
            force: force
        )
    }

    /// Workout format v2 on the lock screen: the step, its clock or target, and Done when the step waits for it.
    /// Uses the same ContentState fields as HIIT, so the Live Activity extension doesn't change.
    private func pushWorkoutLiveActivity(_ state: WorkoutStepState, force: Bool) {
        let now = liveElapsedSeconds
        let stepClock = state.stepEndsAt.map { formatPhaseClock(max(0, $0 - now)) }
        // Like HIIT reps: Done only while the step waits for it; a running clock stays on screen instead.
        let waitsForDone = state.canComplete && !isPaused && stepClock == nil
        let interaction: LiveActivityCenterInteraction = waitsForDone ? .completeHIIT : .none
        RunLiveActivityManager.shared.update(
            paceLabel: formatPace(currentPaceSecondsPerMile),
            modeLabel: workoutDisplayTitle,
            lapLabel: state.counter,
            distanceDisplay: formatDistance(distanceMeters, unit: settings.distanceUnit),
            hiitCanCompleteStep: waitsForDone,
            hiitNextSegmentTitle: state.nextTitle,
            countdownLabel: state.blockClock(at: now),
            isPaused: isPaused,
            primaryStatLabel: state.isRest ? "REST" : "EXERCISE",
            primaryStatValue: state.title,
            centerDisplayValue: stepClock ?? (state.target.isEmpty ? state.counter : state.target),
            centerCaption: state.caption,
            centerInteractionRaw: interaction.rawValue,
            showEmergencyButton: settings.runWidgetEmergencyButton,
            force: force
        )
    }

    /// Left / center fields for redesigned lock-screen Live Activity.
    private func liveActivityLayoutSnapshot(
        segment: HIITSegment?,
        metrics: (lapLabel: String, countdownLabel: String?, progressFraction: Double?)
    ) -> (
        primaryLabel: String,
        primaryValue: String,
        centerValue: String,
        centerCaption: String,
        centerInteraction: LiveActivityCenterInteraction
    ) {
        let pace = formatPace(currentPaceSecondsPerMile)
        let distance = formatDistance(distanceMeters, unit: settings.distanceUnit)

        switch configuration.mode {
        case .distance:
            // Lock screen: time always advances from wall clock; distance needs GPS pushes
            // (updateLiveActivity is also called from processLocation while locked).
            let time = formatElapsed(liveElapsedSeconds)
            return ("TIME", time, distance, "DISTANCE", .none)
        case .time:
            let remaining = countdownRemaining.map { formatPhaseClock($0) }
                ?? metrics.countdownLabel
                ?? formatPhaseClock(0)
            return ("PACE", pace, remaining, "LEFT", .none)
        case .lap:
            return ("PACE", pace, metrics.lapLabel, "LAP", .markLap)
        case .fartlek:
            let title = segment?.title ?? "Interval"
            let remaining = segment?.kind == .interval
                ? formatPhaseClock(hiitPhaseRemaining)
                : metrics.lapLabel
            return ("PACE", pace, "\(title)  \(remaining)", "INTERVAL", .none)
        case .hiit:
            let current = segment?.title ?? "Exercise"
            if let segment, isRestSegment(segment) {
                return ("EXERCISE", current, formatPhaseClock(hiitPhaseRemaining), "REST", .none)
            }
            if segment?.kind == .reps {
                let reps = segment.map { "\($0.repCount) reps" } ?? "DONE"
                return ("EXERCISE", current, reps, "NEXT", .completeHIIT)
            }
            return ("EXERCISE", current, formatPhaseClock(hiitPhaseRemaining), "WORK", .none)
        }
    }

    private func liveActivityModeMetrics() -> (lapLabel: String, countdownLabel: String?, progressFraction: Double?) {
        switch configuration.mode {
        case .distance:
            var progress: Double?
            if let target = configuration.targetDistanceMeters, target > 0 {
                progress = min(1, max(0, distanceMeters / target))
            }
            return ("\(lapCount)", nil, progress)

        case .time:
            let remaining = countdownRemaining
            let countdown = remaining.map { formatElapsed($0) }
            var progress: Double?
            if let target = configuration.targetDurationSeconds, target > 0 {
                progress = min(1, max(0, elapsedSeconds / target))
            }
            return ("\(lapCount)", countdown, progress)

        case .lap:
            if let target = configuration.targetLaps, target > 0 {
                let progress = min(1, max(0, Double(lapCount) / Double(target)))
                return ("\(lapCount)/\(target)", nil, progress)
            }
            return ("\(lapCount)", nil, nil)

        case .hiit:
            let totalRounds = configuration.hiitRounds ?? 8
            let roundProgress: Double? = totalRounds > 0
                ? min(1, max(0, Double(hiitRound - 1) / Double(totalRounds)))
                : nil
            return (intervalProgressLabel, nil, roundProgress)

        case .fartlek:
            let total = max(configuration.hiitSegments.count, 1)
            let progress = Double(hiitSegmentIndex) / Double(total)
            return (intervalProgressLabel, nil, progress)
        }
    }
}
