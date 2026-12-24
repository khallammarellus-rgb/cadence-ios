import AVFoundation
import Foundation

// MARK: - Supporting Types

/// Which category of announcement this is.
/// Interrupt-class announcements stop whatever is playing;
/// Routine-class announcements are dropped if one is already in flight.
enum AnnouncementPriority {
    case interrupt   // paused, resumed, complete, pace warnings, milestones
    case routine     // periodic pace / distance / time callouts (if used)
}

/// The unit system used when composing distance/pace fragments.
enum FragmentDistanceUnit {
    case miles
    case kilometers
}

// MARK: - AnnouncementBuilder

/// Pure-Swift, zero-dependency fragment ID decomposition.
/// All methods return ordered arrays of fragment IDs that map 1:1 to .m4a files.
///
/// Spoken text contract (Neural2, en-US-Neural2-J):
/// - beginning: "Beginning Workout."
/// - paused: "Run paused."
/// - resumed: "Resuming."
/// - complete: "Run complete."
/// - milestone stems: "Distance" / "Time" / "Pace" (pace = average since start)
/// - distance goal: "Great work. You reached your distance goal of" + distance
/// - time goal: "Great work. You hit your goal of" + duration
/// - halfway: "Halfway mark."
/// - kudos: end-of-run analysis only; `kudos_04` Marine profile only
struct AnnouncementBuilder {

    // MARK: Numbers

    /// Convert an integer (0–59) to a single fragment ID.
    /// Directly maps to `num_XX.m4a` — no tens/ones seam required.
    static func sayNumber(_ n: Int) -> [String] {
        let clamped = min(max(n, 0), 59)
        return [String(format: "num_%02d", clamped)]
    }

    // MARK: Pace (average since workout start)

    /// "Pace MM minutes SS seconds" — no "per mile/kilometer" tail (product: short cue).
    static func sayPace(minutes: Int, seconds: Int, unit: FragmentDistanceUnit) -> [String] {
        _ = unit // reserved if we re-add unit tail later
        var ids: [String] = ["phrase_average_pace"]

        let mins = min(max(minutes, 0), 59)
        ids += sayNumber(mins)
        ids.append(mins == 1 ? "unit_minute" : "unit_minutes")

        let secs = min(max(seconds, 0), 59)
        ids += sayNumber(secs)
        ids.append(secs == 1 ? "unit_second" : "unit_seconds")

        return ids
    }

    // MARK: Distance (mid-run milestones)

    /// "Distance N[.DD] miles/kilometers" — two decimal places so 0.25 / 0.75 are not truncated to 0.2 / 0.7.
    static func sayDistance(_ value: Double, unit: FragmentDistanceUnit) -> [String] {
        var ids: [String] = ["phrase_distance"]
        ids += distanceValueIDs(value, unit: unit)
        return ids
    }

    /// "Great work. You reached your distance goal of N[.D] miles/kilometers"
    static func sayDistanceGoal(_ value: Double, unit: FragmentDistanceUnit) -> [String] {
        var ids: [String] = ["phrase_distance_goal"]
        ids += distanceValueIDs(value, unit: unit)
        return ids
    }

    // MARK: Elapsed / goal time

    /// "Time MM minutes SS seconds"
    static func sayElapsedTime(totalSeconds: Int) -> [String] {
        let mins = min(totalSeconds / 60, 59)
        let secs = totalSeconds % 60

        var ids: [String] = ["phrase_time_elapsed"]
        ids += sayNumber(mins)
        ids.append(mins == 1 ? "unit_minute" : "unit_minutes")
        ids += sayNumber(secs)
        ids.append(secs == 1 ? "unit_second" : "unit_seconds")
        return ids
    }

    /// "Great work. You hit your goal of MM minutes SS seconds"
    static func sayTimeGoal(totalSeconds: Int) -> [String] {
        let mins = min(max(totalSeconds, 0) / 60, 59)
        let secs = max(totalSeconds, 0) % 60

        var ids: [String] = ["phrase_time_goal"]
        ids += sayNumber(mins)
        ids.append(mins == 1 ? "unit_minute" : "unit_minutes")
        if secs > 0 {
            ids += sayNumber(secs)
            ids.append(secs == 1 ? "unit_second" : "unit_seconds")
        }
        return ids
    }

    // MARK: Static phrases

    static var beginningRun:     [String] { ["phrase_beginning_run"] }
    static var runPaused:        [String] { ["phrase_run_paused"] }
    static var runResumed:       [String] { ["phrase_run_resumed"] }
    static var autoPauseOff:     [String] { ["phrase_auto_pause_off"] }
    static var runComplete:      [String] { ["phrase_run_complete"] }
    static var halfwayMark:      [String] { ["phrase_halfway_mark"] }

    /// "Lap N done" — then caller may append split distance.
    static func sayLapDone(lapNumber: Int) -> [String] {
        var ids = ["phrase_lap"]
        ids += sayNumber(min(max(lapNumber, 1), 59))
        ids.append("phrase_done")
        return ids
    }

    /// End-of-run kudos only (when analysis appears).
    /// - Parameter isMarine: When false, excludes `kudos_04` ("Outstanding work, Marine!").
    static func randomKudos(isMarine: Bool) -> [String] {
        var pool = Array(1...10)
        if !isMarine {
            pool.removeAll { $0 == 4 }
        }
        let n = pool.randomElement() ?? 1
        return [String(format: "kudos_%02d", n)]
    }

    // MARK: - Private helpers

    /// Whole + optional hundredths (spoken digit-by-digit) + unit fragment IDs.
    ///
    /// Prior bug: only one tenths digit → 0.25 spoke as "point two", 0.75 as "point seven".
    /// Now rounds to 0.01 and speaks up to two digits after "point" (drops trailing zero).
    private static func distanceValueIDs(_ value: Double, unit: FragmentDistanceUnit) -> [String] {
        var ids: [String] = []
        // Snap to hundredths so 0.249999 / live GPS overshoot still maps cleanly.
        let rounded = (value * 100.0).rounded() / 100.0
        let wholePart = Int(rounded)
        var hundredths = Int(((rounded - Double(wholePart)) * 100.0).rounded())
        if hundredths < 0 { hundredths = 0 }
        if hundredths > 99 { hundredths = 99 }

        ids += sayNumber(min(max(wholePart, 0), 59))

        if hundredths != 0 {
            ids.append("point")
            let tenths = hundredths / 10
            let ones = hundredths % 10
            ids.append("digit_\(tenths)")
            // "0.50" → "point five"; "0.25" → "point two five"
            if ones != 0 {
                ids.append("digit_\(ones)")
            }
        }

        let isExactlyOne = abs(rounded - 1.0) < 0.001
        switch unit {
        case .miles:
            ids.append(isExactlyOne ? "unit_mile" : "unit_miles")
        case .kilometers:
            ids.append(isExactlyOne ? "unit_kilometer" : "unit_kilometers")
        }
        return ids
    }
}
