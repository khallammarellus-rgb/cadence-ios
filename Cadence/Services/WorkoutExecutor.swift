import Foundation

/// Runs a `WorkoutSpec` for `RunTracker` one step at a time: plain lists, rounds, AMRAP, EMOM, for time, ladders,
/// max sets and sets-until-missed.
///
/// A value type driven by the run's active seconds (pauses already taken out) and distance, so the same inputs always
/// give the same steps. The state it hands out carries end
/// times, not countdowns: the run screen redraws from the tracker's 1 Hz live tick, and the tracker republishes only
/// when the step itself changes.
struct WorkoutExecutor {
    let spec: WorkoutSpec
    private var root: RoundsRunner
    private(set) var isFinished = false

    init(spec: WorkoutSpec) {
        let clean = spec.sanitized()
        self.spec = clean
        root = RoundsRunner(blocks: clean.blocks, rounds: 1)
    }

    mutating func start(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        finishing(root.begin(at: clock))
    }

    /// Ends timed and distance steps, rests and caps that ran out by `clock` — several after a background gap.
    mutating func tick(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard !isFinished else { return [] }
        return finishing(root.advance(at: clock))
    }

    /// Done, Missed, or the reps for the set just finished.
    mutating func perform(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard !isFinished else { return [] }
        return finishing(root.handle(action, at: clock))
    }

    var state: WorkoutStepState? {
        isFinished ? nil : root.state()
    }

    /// One entry per top-level block started, in order — an unfinished block included, so an early End still counts.
    var result: WorkoutResult {
        WorkoutResult(blocks: root.childResults + root.currentChildResults)
    }

    /// For `RunSession.hiitRoundsCompleted`: the most rounds, intervals or sets any block reached.
    var roundsCompleted: Int {
        result.blocks.map(\.count).max() ?? 0
    }

    private mutating func finishing(_ events: [WorkoutEvent]) -> [WorkoutEvent] {
        guard root.isFinished, !isFinished else { return events }
        isFinished = true
        return events + [.workoutFinished]
    }
}

struct WorkoutClockReading: Equatable {
    /// Active seconds since the run began (pauses excluded).
    var seconds: TimeInterval
    var meters: Double

    func at(_ seconds: TimeInterval) -> WorkoutClockReading {
        WorkoutClockReading(seconds: seconds, meters: meters)
    }
}

enum WorkoutAction: Equatable {
    case complete
    case miss
    case reps(Int)

    /// Entering reps works while paused; Done and Missed wait for the run to resume.
    var worksWhilePaused: Bool {
        if case .reps = self { return true }
        return false
    }
}

enum WorkoutEvent: Equatable {
    case stepStarted(title: String, kind: WorkoutStep.Kind)
    case roundStarted(Int)
    case workoutFinished
}

struct WorkoutRepEntry: Equatable {
    var label: String
    var suggested: Int
}

/// What the run screen and Live Activity show for the current step.
struct WorkoutStepState: Equatable {
    var title: String
    var target: String
    /// AMRAP, EMOM, FOR TIME, LADDER, MAX SETS, SETS, ROUND or STEP.
    var caption: String
    /// Round, interval, set or rung: "3", "4/10", "2/5".
    var counter: String
    var nextTitle: String?
    var kind: WorkoutStep.Kind
    var canComplete: Bool
    var canMiss = false
    /// Active seconds when this step ends by itself (timed work, rest).
    var stepEndsAt: TimeInterval?
    /// Active seconds when the block's clock runs out (AMRAP cap, EMOM interval).
    var blockEndsAt: TimeInterval?
    /// Active seconds the block's count-up started (for time).
    var countUpFrom: TimeInterval?
    /// Active seconds a max hold started; the screen counts it up until Done.
    var holdStartedAt: TimeInterval?
    var repEntry: WorkoutRepEntry?

    static let idle = WorkoutStepState(title: "Done", target: "", caption: "", counter: "", kind: .rest, canComplete: false)

    var isRest: Bool { kind == .rest }

    /// "0:42" left on this step, the time held so far on a max hold, or nil when it waits for Done.
    func stepClock(at now: TimeInterval) -> String? {
        if let stepEndsAt {
            return WorkoutClockText.text(Int((stepEndsAt - now).rounded(.up)))
        }
        return holdStartedAt.map { WorkoutClockText.text(Int(now - $0)) }
    }

    /// The block's countdown, else its count-up.
    func blockClock(at now: TimeInterval) -> String? {
        if let blockEndsAt {
            return WorkoutClockText.text(Int((blockEndsAt - now).rounded(.up)))
        }
        return countUpFrom.map { WorkoutClockText.text(Int(now - $0)) }
    }
}

// MARK: - Block runners

protocol WorkoutBlockRunner {
    /// When the block ended; the next block starts from here, so timing holds after a background gap.
    var finishedAt: TimeInterval? { get }
    var result: WorkoutBlockResult { get }
    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent]
    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent]
    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent]
    func state() -> WorkoutStepState
}

extension WorkoutBlockRunner {
    var isFinished: Bool { finishedAt != nil }
}

enum WorkoutRunnerFactory {
    static func make(_ block: WorkoutBlock) -> any WorkoutBlockRunner {
        switch block {
        case .steps(let steps):
            return ListRunner(steps: steps)
        case .repeatRounds(let rounds, let blocks):
            return RoundsRunner(blocks: blocks, rounds: rounds)
        case .amrap(let cap, let steps):
            return AmrapRunner(capSeconds: cap, steps: steps)
        case .emom(let every, let rounds, let steps):
            return EmomRunner(everySeconds: every, rounds: rounds, steps: steps)
        case .forTime(let rounds, let cap, let steps):
            return ForTimeRunner(rounds: rounds, capSeconds: cap, steps: steps)
        case .ladder(let exercise, let start, let step, let end, let rest, _):
            return LadderRunner(exercise: exercise, start: start, step: step, end: end, rest: rest)
        case .maxSets(let exercise, let sets, let rest, _):
            return MaxSetsRunner(exercise: exercise, sets: sets, restSeconds: rest)
        case .setsUntilMissed(let exercise, let reps, let rest, _):
            return SetsUntilMissedRunner(exercise: exercise, reps: reps, restSeconds: rest)
        }
    }
}

extension WorkoutStep {
    var startedEvent: WorkoutEvent {
        .stepStarted(title: title, kind: kind)
    }
}

/// Walks a list of steps. Timed and distance steps end on their own; rep, max-hold and open steps wait for Done;
/// Done can cut timed work short, but never a rest.
struct StepCursor {
    let steps: [WorkoutStep]
    private(set) var index = 0
    private(set) var startedAt: TimeInterval = 0
    private var startMeters: Double = 0
    /// Longest max hold in this list, seconds.
    private(set) var longestHold: Int?

    init(steps: [WorkoutStep]) {
        // An empty list has no current step; sanitized specs never get here.
        self.steps = steps.isEmpty ? [.rest(seconds: 1)] : steps
    }

    var current: WorkoutStep { steps[index] }
    var canComplete: Bool { !current.isRest }

    mutating func restart(at clock: WorkoutClockReading) -> WorkoutEvent {
        index = 0
        mark(clock)
        return current.startedEvent
    }

    /// When the current step ended by itself (time or distance reached) by `clock`, else nil.
    func autoEnd(by clock: WorkoutClockReading) -> TimeInterval? {
        switch current.target {
        case .seconds(let n):
            let end = startedAt + TimeInterval(n)
            return end <= clock.seconds ? end : nil
        case .meters(let n):
            return clock.meters - startMeters >= Double(n) ? clock.seconds : nil
        case .reps, .maxReps, .maxHold, .open:
            return nil
        }
    }

    /// Starts the next step at `clock`; nil when the list just ended.
    mutating func advance(at clock: WorkoutClockReading) -> WorkoutEvent? {
        if current.target == .maxHold {
            longestHold = max(longestHold ?? 0, Int(clock.seconds - startedAt))
        }
        guard index + 1 < steps.count else { return nil }
        index += 1
        mark(clock)
        return current.startedEvent
    }

    /// Ends every step that ran out by `clock`. `listEnd` is when the last step ended, if the list finished.
    mutating func catchUp(to clock: WorkoutClockReading) -> (events: [WorkoutEvent], listEnd: TimeInterval?) {
        var events: [WorkoutEvent] = []
        var hops = 0
        while hops < WorkoutLimits.catchUpHops, let end = autoEnd(by: clock) {
            hops += 1
            guard let event = advance(at: clock.at(end)) else { return (events, end) }
            events.append(event)
        }
        return (events, nil)
    }

    func stepState(caption: String, counter: String) -> WorkoutStepState {
        let step = current
        var state = WorkoutStepState(
            title: step.title,
            target: step.target.displayText,
            caption: caption,
            counter: counter,
            kind: step.kind,
            canComplete: canComplete
        )
        state.nextTitle = index + 1 < steps.count ? steps[index + 1].title : nil
        if case .seconds(let n) = step.target {
            state.stepEndsAt = startedAt + TimeInterval(n)
        }
        if step.target == .maxHold {
            state.holdStartedAt = startedAt
        }
        return state
    }

    private mutating func mark(_ clock: WorkoutClockReading) {
        startedAt = clock.seconds
        startMeters = clock.meters
    }
}

/// A plain list of steps, done once.
struct ListRunner: WorkoutBlockRunner {
    private var cursor: StepCursor
    private(set) var finishedAt: TimeInterval?

    init(steps: [WorkoutStep]) {
        cursor = StepCursor(steps: steps)
    }

    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        [cursor.restart(at: clock)]
    }

    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard finishedAt == nil else { return [] }
        let (events, listEnd) = cursor.catchUp(to: clock)
        finishedAt = listEnd
        return events
    }

    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard action == .complete, finishedAt == nil, cursor.canComplete else { return [] }
        if let event = cursor.advance(at: clock) { return [event] }
        finishedAt = clock.seconds
        return []
    }

    func state() -> WorkoutStepState {
        cursor.stepState(caption: "STEP", counter: "\(cursor.index + 1)/\(cursor.steps.count)")
    }

    var result: WorkoutBlockResult {
        WorkoutBlockResult(
            count: finishedAt == nil ? cursor.index : cursor.steps.count,
            total: cursor.steps.count,
            seconds: cursor.longestHold
        )
    }
}

/// Repeats its child blocks; also the executor's root (one round of the whole workout).
struct RoundsRunner: WorkoutBlockRunner {
    let blocks: [WorkoutBlock]
    let rounds: Int
    private var round = 1
    private var childIndex = 0
    private var child: (any WorkoutBlockRunner)?
    /// Results of finished children, in order (for the root: one per top-level block).
    private(set) var childResults: [WorkoutBlockResult] = []
    private(set) var finishedAt: TimeInterval?

    init(blocks: [WorkoutBlock], rounds: Int) {
        self.blocks = blocks
        self.rounds = max(1, rounds)
    }

    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard !blocks.isEmpty else {
            finishedAt = clock.seconds
            return []
        }
        return startChild(at: clock)
    }

    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        var events: [WorkoutEvent] = []
        var hops = 0
        while finishedAt == nil, hops < WorkoutLimits.catchUpHops, var current = child {
            hops += 1
            events += current.advance(at: clock)
            child = current
            guard let ended = current.finishedAt else { break }
            events += nextChild(at: clock.at(ended))
        }
        return events
    }

    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard finishedAt == nil, var current = child else { return [] }
        let events = current.handle(action, at: clock)
        child = current
        guard let ended = current.finishedAt else { return events }
        return events + nextChild(at: clock.at(ended))
    }

    func state() -> WorkoutStepState {
        guard let child else { return .idle }
        var state = child.state()
        if rounds > 1, state.caption == "STEP" {
            state.caption = "ROUND"
            state.counter = "\(round)/\(rounds)"
        }
        if state.nextTitle == nil {
            state.nextTitle = upcomingTitle
        }
        return state
    }

    /// The unfinished child's result, so ending the run early still records it.
    var currentChildResults: [WorkoutBlockResult] {
        guard finishedAt == nil, let child else { return [] }
        return [child.result]
    }

    var result: WorkoutBlockResult {
        WorkoutBlockResult(count: finishedAt == nil ? round - 1 : rounds, total: rounds)
    }

    private var upcomingTitle: String? {
        if childIndex + 1 < blocks.count {
            return blocks[childIndex + 1].firstTitle
        }
        return round < rounds ? blocks.first?.firstTitle : nil
    }

    private mutating func nextChild(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        if let child {
            childResults.append(child.result)
        }
        childIndex += 1
        if childIndex < blocks.count {
            return startChild(at: clock)
        }
        guard round < rounds else {
            finishedAt = clock.seconds
            child = nil
            return []
        }
        round += 1
        childIndex = 0
        return [.roundStarted(round)] + startChild(at: clock)
    }

    private mutating func startChild(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        var runner = WorkoutRunnerFactory.make(blocks[childIndex])
        let events = runner.begin(at: clock)
        child = runner
        return events
    }
}

/// As many rounds of the list as fit before the cap. When the cap cuts a rep step short, the block asks for the reps
/// done on it (Save, or Done to skip) and the next block starts once that's answered.
struct AmrapRunner: WorkoutBlockRunner {
    let capSeconds: Int
    private var cursor: StepCursor
    private var startedAt: TimeInterval = 0
    private var rounds = 0
    /// Target reps of the step the cap cut short, while its reps are asked for.
    private var cutStepReps: Int?
    private var partialReps: Int?
    private(set) var finishedAt: TimeInterval?

    init(capSeconds: Int, steps: [WorkoutStep]) {
        self.capSeconds = capSeconds
        cursor = StepCursor(steps: steps)
    }

    private var capEndsAt: TimeInterval { startedAt + TimeInterval(capSeconds) }

    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        startedAt = clock.seconds
        return [cursor.restart(at: clock)]
    }

    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard finishedAt == nil, cutStepReps == nil else { return [] }
        let limit = clock.at(min(clock.seconds, capEndsAt))
        var events: [WorkoutEvent] = []
        var hops = 0
        while hops < WorkoutLimits.catchUpHops {
            hops += 1
            let (stepEvents, listEnd) = cursor.catchUp(to: limit)
            events += stepEvents
            guard let listEnd else { break }
            events += nextRound(at: clock.at(listEnd))
        }
        guard clock.seconds >= capEndsAt else { return events }
        return events + capReached()
    }

    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        if let target = cutStepReps {
            finishEntry(action, target: target, at: clock.seconds)
            return []
        }
        guard action == .complete, cursor.canComplete, clock.seconds < capEndsAt else { return [] }
        if let event = cursor.advance(at: clock) { return [event] }
        return nextRound(at: clock)
    }

    func state() -> WorkoutStepState {
        if let cutStepReps {
            return entryState(target: cutStepReps)
        }
        var state = cursor.stepState(caption: "AMRAP", counter: "\(rounds + 1)")
        state.blockEndsAt = capEndsAt
        if state.nextTitle == nil {
            state.nextTitle = cursor.steps.first?.title
        }
        return state
    }

    var result: WorkoutBlockResult {
        WorkoutBlockResult(count: rounds, extraSteps: cursor.index, partialReps: partialReps)
    }

    private mutating func nextRound(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        rounds += 1
        return [.roundStarted(rounds + 1), cursor.restart(at: clock)]
    }

    /// The cap ran out. A rep step it cut short asks for its reps; anything else ends the block on the cap.
    private mutating func capReached() -> [WorkoutEvent] {
        guard case .reps(let reps) = cursor.current.target else {
            finishedAt = capEndsAt
            return []
        }
        cutStepReps = reps
        return [.stepStarted(title: "Time", kind: .rest)]
    }

    /// Save records the reps (no more than the step asked for); Done skips. The next block starts now, not at the
    /// cap, so its timed steps aren't eaten by the time spent answering.
    private mutating func finishEntry(_ action: WorkoutAction, target: Int, at time: TimeInterval) {
        switch action {
        case .reps(let count):
            partialReps = count.clamped(to: 0...target)
        case .complete:
            break
        case .miss:
            return
        }
        cutStepReps = nil
        finishedAt = time
    }

    private func entryState(target: Int) -> WorkoutStepState {
        var state = WorkoutStepState(
            title: "Time",
            target: rounds == 1 ? "1 round" : "\(rounds) rounds",
            caption: "AMRAP",
            counter: "\(rounds + 1)",
            kind: .rest,
            canComplete: true
        )
        state.repEntry = WorkoutRepEntry(label: "\(cursor.current.title) reps", suggested: target / 2)
        return state
    }
}

/// Every `everySeconds`, do the list; whatever's left of the interval is rest. Unfinished intervals count as missed.
struct EmomRunner: WorkoutBlockRunner {
    let everySeconds: Int
    let rounds: Int
    private var cursor: StepCursor
    private var startedAt: TimeInterval = 0
    private var interval = 0
    private var restingUntilNext = false
    private var completed = 0
    private(set) var finishedAt: TimeInterval?

    init(everySeconds: Int, rounds: Int, steps: [WorkoutStep]) {
        self.everySeconds = everySeconds
        self.rounds = max(1, rounds)
        cursor = StepCursor(steps: steps)
    }

    private var intervalEndsAt: TimeInterval {
        startedAt + TimeInterval((interval + 1) * everySeconds)
    }

    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        startedAt = clock.seconds
        return [cursor.restart(at: clock)]
    }

    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        var events: [WorkoutEvent] = []
        var hops = 0
        while finishedAt == nil, hops < WorkoutLimits.catchUpHops {
            hops += 1
            events += finishSteps(upTo: clock)
            guard clock.seconds >= intervalEndsAt else { break }
            events += nextInterval(meters: clock.meters)
        }
        return events
    }

    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard action == .complete, !restingUntilNext, cursor.canComplete else { return [] }
        if let event = cursor.advance(at: clock) { return [event] }
        return intervalDone()
    }

    func state() -> WorkoutStepState {
        let counter = "\(interval + 1)/\(rounds)"
        guard restingUntilNext else {
            var state = cursor.stepState(caption: "EMOM", counter: counter)
            state.blockEndsAt = intervalEndsAt
            // The interval's last step is followed by its rest, not the next block.
            state.nextTitle = state.nextTitle ?? "Rest"
            return state
        }
        var rest = WorkoutStepState(title: "Rest", target: "", caption: "EMOM", counter: counter, kind: .rest, canComplete: false)
        rest.nextTitle = interval + 1 < rounds ? cursor.steps.first?.title : nil
        rest.stepEndsAt = intervalEndsAt
        rest.blockEndsAt = intervalEndsAt
        return rest
    }

    var result: WorkoutBlockResult {
        WorkoutBlockResult(count: completed, total: rounds)
    }

    private mutating func finishSteps(upTo clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard !restingUntilNext else { return [] }
        let (events, listEnd) = cursor.catchUp(to: clock.at(min(clock.seconds, intervalEndsAt)))
        return listEnd == nil ? events : events + intervalDone()
    }

    private mutating func intervalDone() -> [WorkoutEvent] {
        restingUntilNext = true
        completed += 1
        return [.stepStarted(title: "Rest", kind: .rest)]
    }

    private mutating func nextInterval(meters: Double) -> [WorkoutEvent] {
        let boundary = intervalEndsAt
        interval += 1
        guard interval < rounds else {
            finishedAt = boundary
            return []
        }
        restingUntilNext = false
        return [.roundStarted(interval + 1), cursor.restart(at: WorkoutClockReading(seconds: boundary, meters: meters))]
    }
}

/// Every round of the list as fast as possible; the finish time is the score. An optional cap ends it early.
struct ForTimeRunner: WorkoutBlockRunner {
    let rounds: Int
    let capSeconds: Int?
    private var cursor: StepCursor
    private var startedAt: TimeInterval = 0
    private var round = 1
    private var capped = false
    private(set) var finishedAt: TimeInterval?

    init(rounds: Int, capSeconds: Int?, steps: [WorkoutStep]) {
        self.rounds = max(1, rounds)
        self.capSeconds = capSeconds
        cursor = StepCursor(steps: steps)
    }

    private var capEndsAt: TimeInterval? {
        capSeconds.map { startedAt + TimeInterval($0) }
    }

    mutating func begin(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        startedAt = clock.seconds
        return [cursor.restart(at: clock)]
    }

    mutating func advance(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        let limit = clock.at(min(clock.seconds, capEndsAt ?? clock.seconds))
        var events: [WorkoutEvent] = []
        var hops = 0
        while finishedAt == nil, hops < WorkoutLimits.catchUpHops {
            hops += 1
            let (stepEvents, listEnd) = cursor.catchUp(to: limit)
            events += stepEvents
            guard let listEnd else { break }
            events += finishRound(at: clock.at(listEnd))
        }
        capIfOver(at: clock.seconds)
        return events
    }

    mutating func handle(_ action: WorkoutAction, at clock: WorkoutClockReading) -> [WorkoutEvent] {
        capIfOver(at: clock.seconds)
        guard action == .complete, finishedAt == nil, cursor.canComplete else { return [] }
        if let event = cursor.advance(at: clock) { return [event] }
        return finishRound(at: clock)
    }

    func state() -> WorkoutStepState {
        var state = cursor.stepState(caption: "FOR TIME", counter: "\(round)/\(rounds)")
        state.countUpFrom = startedAt
        if state.nextTitle == nil, round < rounds {
            state.nextTitle = cursor.steps.first?.title
        }
        return state
    }

    var result: WorkoutBlockResult {
        let done = finishedAt != nil && !capped
        return WorkoutBlockResult(
            count: done ? rounds : round - 1,
            total: rounds,
            seconds: done ? finishedAt.map { Int($0 - startedAt) } : nil,
            capped: capped ? true : nil
        )
    }

    private mutating func finishRound(at clock: WorkoutClockReading) -> [WorkoutEvent] {
        guard round < rounds else {
            finishedAt = clock.seconds
            return []
        }
        round += 1
        return [.roundStarted(round), cursor.restart(at: clock)]
    }

    private mutating func capIfOver(at time: TimeInterval) {
        guard finishedAt == nil, let end = capEndsAt, time >= end else { return }
        capped = true
        finishedAt = end
    }
}
