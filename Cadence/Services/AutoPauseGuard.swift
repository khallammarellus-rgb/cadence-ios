import Foundation

/// Smart auto-pause: stops auto-pause from undoing the runner's own Start.
///
/// - A manual resume holds off auto-pause until the runner has moved for `suspendUntilMovingSeconds`
///   or `suspendMaxSeconds` have passed, whichever comes first.
/// - Overriding an *auto*-pause `overridesToDisable` times within `overrideWindowSeconds`
///   turns auto-pause off for the rest of the run.
///
/// Pure value type with time passed in.
struct AutoPauseGuard {
    static let suspendUntilMovingSeconds: TimeInterval = 5
    static let suspendMaxSeconds: TimeInterval = 60
    static let overrideWindowSeconds: TimeInterval = 180
    static let overridesToDisable = 2

    private(set) var suspendedSince: Date?
    private(set) var disabledForRun = false
    private var movingSince: Date?
    private var overrideTimes: [Date] = []

    /// Manual resume. Returns `true` when this resume turned auto-pause off for the run.
    mutating func manualResume(overridingAutoPause: Bool, at now: Date) -> Bool {
        guard !disabledForRun else { return false }
        suspendedSince = now
        movingSince = nil
        guard overridingAutoPause else { return false }
        overrideTimes = overrideTimes.filter { now.timeIntervalSince($0) < Self.overrideWindowSeconds } + [now]
        guard overrideTimes.count >= Self.overridesToDisable else { return false }
        disabledForRun = true
        suspendedSince = nil
        return true
    }

    /// Whether auto-pause may arm now. Call on every evaluation while running; it tracks
    /// sustained movement and lifts the suspension itself.
    mutating func allowsAutoPause(moving: Bool, at now: Date) -> Bool {
        if disabledForRun { return false }
        guard let since = suspendedSince else { return true }
        if moving {
            if movingSince == nil { movingSince = now }
        } else {
            movingSince = nil
        }
        let movedLongEnough = movingSince.map { now.timeIntervalSince($0) >= Self.suspendUntilMovingSeconds } ?? false
        guard movedLongEnough || now.timeIntervalSince(since) >= Self.suspendMaxSeconds else { return false }
        suspendedSince = nil
        movingSince = nil
        return true
    }
}
