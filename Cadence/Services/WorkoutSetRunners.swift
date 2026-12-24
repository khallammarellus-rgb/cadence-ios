import Foundation

/// Set-based blocks for `WorkoutExecutor`: ladders, max sets and sets-until-missed — work, rest, work again, with
/// the athlete saying when a set is done or missed.

/// Work, rest, work again — the rhythm ladders, max sets and sets-until-missed share.
struct SetCycle {
    let exercise: String
    private(set) var restEndsAt: TimeInterval?

    init(exercise: String) {
        self.exercise = exercise
    }

    var isResting: Bool { restEndsAt != nil }
    var workEvent: WorkoutEvent { .stepStarted(title: exercise, kind: .exercise) }

    mutating func rest(from time: TimeInterval, seconds: Int) -> [WorkoutEvent] {
        restEndsAt = time + TimeInterval(seconds)
        return [.stepStarted(title: "Rest", kind: .rest)]
    }

    /// True once when the rest has run out by `time` — the next set starts.
    mutating func restEnded(by time: TimeInterval) -> Bool {
        guard let end = restEndsAt, end <= time else { return false }
        restEndsAt = nil
        return true
    }

    func workState(target: String, caption: String, counter: String) -> WorkoutStepState {
        WorkoutStepState(title: exercise, target: target, caption: caption, counter: counter, kind: .exercise, canComplete: true)
    }

    func restState(caption: String, counter: String, next: String?) -> WorkoutStepState {
        var state = WorkoutStepState(title: "Rest", target: "", caption: caption, counter: counter, kind: .rest, canComplete: false)
        state.nextTitle = next
        state.stepEndsAt = restEndsAt
        return state
    }
}

/// 1, 2, 3… reps (or any start and step), resting between rungs, until a rung is missed or the top is reached.
struct LadderRunner: WorkoutBlockRunner {
    let start: Int
    let step: Int
    let end: Int?
    let restRule: WorkoutRestRule
    private var cycle: SetCycle
    private var rung = 0
    private var finishedRungs: [Int?] = []
    private(set) var finishedAt: TimeInterval?

    init(exercise: String, start: Int, step: Int, end: Int?, rest: WorkoutRestRule) {
        self.start = start
        self.step = max(1, step)
        self.end = end
        restRule = rest
        cycle = SetCycle(exercise: exercise)
    }

    private var reps: Int { start + step * rung }

    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        [cycle.workEvent]
    }

    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard cycle.restEnded(by: clock.seconds) else { return [] }
        rung += 1
        return [cycle.workEvent]
    }

    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard finishedAt == nil, !cycle.isResting else { return [] }
        switch action {
        case .complete:
            return completeRung(at: clock.seconds)
        case .miss:
            finishedAt = clock.seconds
            return []
        case .reps:
            return []
        }
    }

    func state() -> WorkoutStepState {
        guard cycle.isResting else {
            var state = cycle.workState(target: WorkoutTarget.reps(reps).displayText, caption: "LADDER", counter: "\(reps)")
            state.canMiss = true
            return state
        }
        let next = WorkoutTarget.reps(reps + step).displayText
        return cycle.restState(caption: "LADDER", counter: "\(reps + step)", next: "\(cycle.exercise) · \(next)")
    }

    var result: WorkoutBlockResult {
        WorkoutBlockResult(count: finishedRungs.count, reps: finishedRungs)
    }

    private mutating func completeRung(at time: TimeInterval) -> [WorkoutEvent] {
        finishedRungs.append(reps)
        let topReached = end.map { reps + step > $0 } ?? false
        guard !topReached, finishedRungs.count < WorkoutLimits.ladderRungs else {
            finishedAt = time
            return []
        }
        return cycle.rest(from: time, seconds: restRule.seconds(afterReps: reps))
    }
}

/// N all-out sets with rest between. Reps for each set are entered during the rest (or after the last set).
struct MaxSetsRunner: WorkoutBlockRunner {
    let sets: Int
    let restSeconds: Int
    private var cycle: SetCycle
    private var setIndex = 0
    private var completedSets = 0
    private var reps: [Int?]
    /// A set is done and its reps aren't in yet.
    private var awaitingEntry = false
    private(set) var finishedAt: TimeInterval?

    init(exercise: String, sets: Int, restSeconds: Int) {
        self.sets = max(1, sets)
        self.restSeconds = restSeconds
        cycle = SetCycle(exercise: exercise)
        reps = Array(repeating: nil, count: max(1, sets))
    }

    private var isLastSet: Bool { setIndex == sets - 1 }

    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        [cycle.workEvent]
    }

    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard cycle.restEnded(by: clock.seconds) else { return [] }
        setIndex += 1
        awaitingEntry = false
        return [cycle.workEvent]
    }

    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard finishedAt == nil else { return [] }
        switch action {
        case .complete:
            return completeSet(at: clock.seconds)
        case .reps(let count):
            record(count, at: clock.seconds)
            return []
        case .miss:
            return []
        }
    }

    func state() -> WorkoutStepState {
        let counter = "\(setIndex + 1)/\(sets)"
        var state = cycle.isResting
            ? cycle.restState(caption: "MAX SETS", counter: counter, next: "\(cycle.exercise) · set \(setIndex + 2)")
            : cycle.workState(target: awaitingEntry ? "Reps" : "Max reps", caption: "MAX SETS", counter: counter)
        if awaitingEntry {
            state.repEntry = WorkoutRepEntry(label: "Set \(setIndex + 1)", suggested: suggestedReps)
        }
        return state
    }

    var result: WorkoutBlockResult {
        WorkoutBlockResult(count: completedSets, total: sets, reps: reps)
    }

    /// Last set's entry, else 10.
    private var suggestedReps: Int {
        reps.prefix(setIndex).compactMap { $0 }.last ?? 10
    }

    private mutating func completeSet(at time: TimeInterval) -> [WorkoutEvent] {
        if awaitingEntry, isLastSet {
            // Done again on the last set skips its entry.
            finishedAt = time
            return []
        }
        guard !cycle.isResting else { return [] }
        completedSets += 1
        awaitingEntry = true
        return isLastSet ? [] : cycle.rest(from: time, seconds: restSeconds)
    }

    private mutating func record(_ count: Int, at time: TimeInterval) {
        guard awaitingEntry else { return }
        reps[setIndex] = max(0, count)
        awaitingEntry = false
        if isLastSet {
            finishedAt = time
        }
    }
}

/// Sets of a fixed rep count with rest between, until a set is missed.
struct SetsUntilMissedRunner: WorkoutBlockRunner {
    let reps: Int
    let restSeconds: Int
    private var cycle: SetCycle
    private var setsDone = 0
    private(set) var finishedAt: TimeInterval?

    init(exercise: String, reps: Int, restSeconds: Int) {
        self.reps = reps
        self.restSeconds = restSeconds
        cycle = SetCycle(exercise: exercise)
    }

    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        [cycle.workEvent]
    }

    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        cycle.restEnded(by: clock.seconds) ? [cycle.workEvent] : []
    }

    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard finishedAt == nil, !cycle.isResting else { return [] }
        switch action {
        case .complete:
            setsDone += 1
            guard setsDone < WorkoutLimits.setsUntilMissed else {
                finishedAt = clock.seconds
                return []
            }
            return cycle.rest(from: clock.seconds, seconds: restSeconds)
        case .miss:
            finishedAt = clock.seconds
            return []
        case .reps:
            return []
        }
    }

    func state() -> WorkoutStepState {
        let counter = "\(setsDone + 1)"
        let target = WorkoutTarget.reps(reps).displayText
        guard cycle.isResting else {
            var state = cycle.workState(target: target, caption: "SETS", counter: counter)
            state.canMiss = true
            return state
        }
        return cycle.restState(caption: "SETS", counter: counter, next: "\(cycle.exercise) · \(target)")
    }

    var result: WorkoutBlockResult {
        WorkoutBlockResult(count: setsDone)
    }
}
