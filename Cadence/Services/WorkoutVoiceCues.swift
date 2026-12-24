import Foundation

/// What the coach says in a format-v2 workout besides step names: the round when a new one starts ("Round 4 of 10"),
/// the time left on an AMRAP ("Round 4, 6 minutes left", "1 minute left") and "Time" when its cap runs out. A value type fed the executor's events and state; `RunTracker` speaks it through `PaceCoach`.
struct WorkoutVoiceCues {
    /// "1 minute left" is said only on AMRAP caps at least this long.
    static let minuteWarningMinimumCap: TimeInterval = 180

    /// The AMRAP being timed: when its cap ends and when Cadence first saw it.
    private var cap: (endsAt: TimeInterval, seenAt: TimeInterval)?
    private var warnedMinute = false

    /// What to say after `events` (none on a plain tick), given the state they left; nil when there's nothing new.
    mutating func phrase(after events: [WorkoutEvent], state: WorkoutStepState?, now: TimeInterval) -> String? {
        var parts: [String] = []
        if let cap, now >= cap.endsAt {
            parts.append("Time")
            self.cap = nil
        }
        if events.contains(where: Self.isRoundStart), let state {
            parts.append(roundPhrase(state, now: now))
        }
        // After a background gap several steps can end at once; say only the one that's on now.
        if let title = Self.lastStartedTitle(events), !parts.contains(title) {
            parts.append(title)
        }
        if parts.isEmpty, let warning = minuteWarning(now: now) {
            parts.append(warning)
        }
        track(state, now: now)
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }

    /// "Round 4 of 10"; on an AMRAP "Round 4, 6 minutes left".
    private mutating func roundPhrase(_ state: WorkoutStepState, now: TimeInterval) -> String {
        let numbers = state.counter.split(separator: "/")
        let round = numbers.count == 2 ? "Round \(numbers[0]) of \(numbers[1])" : "Round \(state.counter)"
        guard state.caption == "AMRAP", let end = state.blockEndsAt, let left = Self.timeLeft(end - now) else {
            return round
        }
        warnedMinute = warnedMinute || end - now <= 60
        return "\(round), \(left)"
    }

    private mutating func minuteWarning(now: TimeInterval) -> String? {
        guard let cap, !warnedMinute, cap.endsAt - cap.seenAt >= Self.minuteWarningMinimumCap else { return nil }
        let left = cap.endsAt - now
        // A step change can hold the warning back a tick or two; much later it would be wrong.
        guard left <= 60, left > 45 else { return nil }
        warnedMinute = true
        return "1 minute left"
    }

    /// Starts timing a new AMRAP when the state shows one.
    private mutating func track(_ state: WorkoutStepState?, now: TimeInterval) {
        guard let state, state.caption == "AMRAP", let end = state.blockEndsAt, cap?.endsAt != end else { return }
        cap = (end, now)
        warnedMinute = false
    }

    /// "6 minutes left", "1 minute left", "40 seconds left"; nil under 10 seconds.
    static func timeLeft(_ seconds: TimeInterval) -> String? {
        let whole = Int(seconds.rounded())
        if whole >= 120 { return "\(whole / 60) minutes left" }
        if whole >= 60 { return "1 minute left" }
        return whole >= 10 ? "\(whole) seconds left" : nil
    }

    private static func isRoundStart(_ event: WorkoutEvent) -> Bool {
        if case .roundStarted = event { return true }
        return false
    }

    private static func lastStartedTitle(_ events: [WorkoutEvent]) -> String? {
        for event in events.reversed() {
            if case .stepStarted(let title, _) = event { return title }
        }
        return nil
    }
}
