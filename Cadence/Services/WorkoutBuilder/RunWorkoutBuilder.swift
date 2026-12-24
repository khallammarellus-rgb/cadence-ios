import Foundation

/// Run sessions for `WorkoutGenerator`: fartlek, lap reps,
/// tempo and cruise intervals, hill repeats, short 30/30 intervals and long 4-minute intervals (Buchheit & Laursen
/// 2013; Helgerud 2007), and easy long or recovery runs.
///
/// Targets are effort (1–10) until the pace curve can anchor paces. Rep
/// counts fit the time at Cadence's default paces (`WorkoutTimeEstimate`). Hard sessions open with an easy jog
/// (plus strides from 40 minutes) and close with a cool-down jog. When the athlete also likes calisthenics, a
/// 5-minute upper-body and core finisher follows from 35 minutes. Easy runs get nothing added: easy
/// days stay easy (Seiler 2010).
struct RunWorkoutBuilder {
    private static let lapShapes: [(meters: Int, jog: Int, effort: Int, most: Int)] = [
        (400, 200, 8, 12), (200, 200, 9, 16), (800, 400, 8, 8)
    ]

    let style: WorkoutSessionStyle
    private var draft: WorkoutDraft

    init(style: WorkoutSessionStyle, request: WorkoutRequest) {
        self.style = style
        draft = WorkoutDraft(request: request)
    }

    mutating func build() -> WorkoutSpec? {
        guard style != .longRun else { return easyRun() }
        let plan = budget()
        let main = mainSet(seconds: plan.main)
        guard !main.blocks.isEmpty else { return nil }
        var blocks: [WorkoutBlock] = [.steps([WorkoutDraft.run("jog", .seconds(plan.warmUp), effort: 3)])]
        if plan.strides > 0 {
            blocks.append(WorkoutDraft.strides(plan.strides))
        }
        blocks += main.blocks
        // Rep caps (by level, or the most a session should hold) can leave time over: it's easy running.
        let spare = (plan.main - WorkoutTimeEstimate.seconds(main.blocks)) / 60 * 60
        if spare >= 120 {
            blocks.append(.steps([WorkoutDraft.run("jog", .seconds(spare), effort: 3)]))
        }
        let finisher = plan.finisher > 0 ? coreFinisher(seconds: plan.finisher) : []
        blocks += finisher
        blocks.append(.steps([WorkoutDraft.run("cooljog", .seconds(plan.coolDown), effort: 2)]))
        return WorkoutSpec(
            title: finisher.isEmpty ? main.title : main.title + " + Core",
            tags: finisher.isEmpty ? style.tags : style.tags + [.calisthenics],
            source: WorkoutSource(kind: .cadence),
            blocks: blocks
        )
    }

    /// Warm-up jog about a fifth of the session (5–10 minutes), strides from 40 minutes, cool-down 3–5 minutes, the
    /// finisher when it applies; the main set gets the rest.
    private func budget() -> (warmUp: Int, strides: Int, main: Int, finisher: Int, coolDown: Int) {
        let minutes = draft.request.minutes
        let warmUp = min(600, max(300, minutes * 12))
        let strides = minutes >= 40 ? 4 : 0
        let coolDown = minutes < 30 ? 180 : 300
        let finisher = draft.request.likesCalisthenics && minutes >= 35 ? 300 : 0
        return (warmUp, strides, minutes * 60 - warmUp - strides * 60 - coolDown - finisher, finisher, coolDown)
    }

    private mutating func mainSet(seconds: Int) -> (blocks: [WorkoutBlock], title: String) {
        switch style {
        case .intervals: return intervals(seconds: seconds)
        case .fartlek: return fartlek(seconds: seconds)
        case .lap: return laps(seconds: seconds)
        case .tempo: return tempo(seconds: seconds)
        case .hills: return hills(seconds: seconds)
        case .calisthenics, .longRun: return ([], "")
        }
    }

    /// How many reps of `each` seconds fit, within `range`; a new athlete stops at `newMost`.
    private func count(_ seconds: Int, each: Int, _ range: ClosedRange<Int>, newMost: Int? = nil) -> Int {
        let most = draft.request.level == .new ? min(range.upperBound, newMost ?? range.upperBound) : range.upperBound
        return min(most, max(range.lowerBound, seconds / max(1, each)))
    }

    private static func repeated(_ rounds: Int, _ steps: [WorkoutStep]) -> WorkoutBlock {
        rounds > 1 ? .repeatRounds(rounds: rounds, blocks: [.steps(steps)]) : .steps(steps)
    }

    // MARK: - Hard sessions

    /// 30/30s, in two sets past 12; or 4-minute reps with 3-minute jogs when there's room and the athlete isn't new.
    private mutating func intervals(seconds: Int) -> (blocks: [WorkoutBlock], title: String) {
        if seconds >= 1500, draft.request.level != .new, draft.random.chance(50) {
            let reps = count(seconds, each: 420, 2...4)
            let set = [WorkoutDraft.run("fast", .seconds(240), effort: 8), WorkoutDraft.run("recjog", .seconds(180), effort: 3)]
            return ([Self.repeated(reps, set)], "\(reps) × 4:00 Intervals")
        }
        let pair = [WorkoutDraft.run("fast", .seconds(30), effort: 9), WorkoutDraft.run("recjog", .seconds(30), effort: 2)]
        let reps = count(seconds, each: 60, 4...24, newMost: 12)
        guard reps > 12 else { return ([Self.repeated(reps, pair)], "30/30 Intervals × \(reps)") }
        let half = count(seconds - 180, each: 60, 4...24) / 2
        let jog = WorkoutDraft.run("recjog", .seconds(180), effort: 2)
        let sets = WorkoutDraft.joined([Self.repeated(half, pair), Self.repeated(half, pair)], between: jog)
        return (sets, "30/30 Intervals × \(half * 2)")
    }

    /// One of three classic fartlek shapes: 1:00 fast and 2:00 easy, 0:30 and 1:00, or a 1-2-3-2-1-minute pyramid.
    private mutating func fartlek(seconds: Int) -> (blocks: [WorkoutBlock], title: String) {
        let shape = draft.random.below(seconds >= 870 ? 3 : 2)
        guard shape < 2 else { return pyramid(seconds: seconds) }
        let fast = shape == 0 ? 60 : 30
        let pair = [WorkoutDraft.run("fast", .seconds(fast), effort: 8), WorkoutDraft.run("jog", .seconds(fast * 2), effort: 3)]
        let reps = shape == 0 ? count(seconds, each: 180, 2...12, newMost: 8) : count(seconds, each: 90, 4...16, newMost: 10)
        return ([Self.repeated(reps, pair)], "Fartlek \(reps) × \(WorkoutClockText.text(fast))")
    }

    /// 1, 2, 3, 2 and 1 minutes fast, each followed by half as much easy running (at least a minute): 14:30 a time
    /// through, twice when there's room.
    private func pyramid(seconds: Int) -> (blocks: [WorkoutBlock], title: String) {
        let steps = [60, 120, 180, 120, 60].flatMap { fast -> [WorkoutStep] in
            [
                WorkoutDraft.run("fast", .seconds(fast), effort: 8),
                WorkoutDraft.run("jog", .seconds(max(60, fast / 2)), effort: 3)
            ]
        }
        let times = seconds >= 2 * WorkoutTimeEstimate.seconds(steps) ? 2 : 1
        return ([Self.repeated(times, steps)], times == 2 ? "Pyramid Fartlek × 2" : "Pyramid Fartlek")
    }

    /// Reps at exact distances (a track lap is 400 m): 400s or 200s with 200 m jogs, or 800s with 400 m jogs when
    /// there's room.
    private mutating func laps(seconds: Int) -> (blocks: [WorkoutBlock], title: String) {
        let shapes = seconds >= 1200 ? Self.lapShapes : Array(Self.lapShapes.prefix(2))
        let shape = draft.random.pick(shapes) ?? Self.lapShapes[0]
        let set = [
            WorkoutDraft.run("fast", .meters(shape.meters), effort: shape.effort),
            WorkoutDraft.run("recjog", .meters(shape.jog), effort: 2)
        ]
        let reps = count(seconds, each: WorkoutTimeEstimate.seconds(set), 2...shape.most, newMost: shape.most * 2 / 3)
        return ([Self.repeated(reps, set)], "Laps \(reps) × \(shape.meters) m")
    }

    /// Continuous tempo (up to 15, 25 or 30 minutes by level, easy running after it), or 8-minute cruise intervals
    /// with 2-minute jogs when there's room.
    private mutating func tempo(seconds: Int) -> (blocks: [WorkoutBlock], title: String) {
        if seconds >= 1200, draft.random.chance(50) {
            let reps = count(seconds, each: 600, 2...5, newMost: 3)
            let set = [WorkoutDraft.run("tempo", .seconds(480), effort: 7), WorkoutDraft.run("recjog", .seconds(120), effort: 3)]
            return ([Self.repeated(reps, set)], "Cruise Intervals \(reps) × 8:00")
        }
        let work = min(seconds, draft.request.level.longestTempo) / 60 * 60
        var steps = [WorkoutDraft.run("tempo", .seconds(work), effort: 7)]
        if seconds - work >= 120 {
            steps.append(WorkoutDraft.run("jog", .seconds(seconds - work), effort: 3))
        }
        return ([.steps(steps)], "Tempo \(work / 60) min")
    }

    /// Hill repeats: 45 s hard uphill (30 s for a new athlete), then 1:30 to jog back down.
    private func hills(seconds: Int) -> (blocks: [WorkoutBlock], title: String) {
        let work = draft.request.level == .new ? 30 : 45
        let reps = count(seconds, each: work + 90, 2...12, newMost: 8)
        let set = [WorkoutDraft.run("hill", .seconds(work), effort: 8), WorkoutDraft.run("recjog", .seconds(90), effort: 2)]
        return ([Self.repeated(reps, set)], "Hill Repeats \(reps) × \(WorkoutClockText.text(work))")
    }

    /// Push-up and core moves as a 5-minute AMRAP after the main set. Nothing for the legs, which just did the work.
    private mutating func coreFinisher(seconds: Int) -> [WorkoutBlock] {
        let picked = draft.moves(3, from: [.core, .push, .core, .pull]) { $0.impact == .low }
        let steps = picked.map { WorkoutDraft.step($0, draft.target($0, maxShare: 25, baseShare: 70)) }
        return steps.isEmpty ? [] : [.amrap(capSeconds: seconds, steps: steps)]
    }

    // MARK: - Easy runs

    /// Five easier minutes to start, the rest easy, three minutes' walk. A long run from 45 minutes, else a recovery
    /// run.
    private func easyRun() -> WorkoutSpec {
        let minutes = draft.request.minutes
        let isLong = minutes >= 45
        return WorkoutSpec(
            title: isLong ? "Long Run \(minutes) min" : "Recovery Run \(minutes) min",
            tags: style.tags,
            source: WorkoutSource(kind: .cadence),
            blocks: [
                .steps([WorkoutDraft.run("jog", .seconds(300), effort: 2)]),
                .steps([WorkoutDraft.run("easyrun", .seconds(minutes * 60 - 480), effort: isLong ? 4 : 3)]),
                .steps([WorkoutDraft.run("walk", .seconds(180), effort: 2)])
            ]
        )
    }
}
