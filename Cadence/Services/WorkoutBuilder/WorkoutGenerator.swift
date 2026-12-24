import Foundation

/// Builds one workout from a `WorkoutRequest`.
///
/// Deterministic: the request and its seed drive every choice through `WorkoutRandom`, never the system generator,
/// so the same inputs always build the same workout. A request
/// it can't meet gets a reason, never a crash. The structures are general ones (AMRAP, EMOM, for time, circuits,
/// Tabata, ladders, max sets, fartlek, laps, tempo, hills, strides); the sessions are Cadence's own. Every
/// workout opens with a warm-up and ends with a cool-down.
///
/// Mixing styles: a calisthenics session gets a run inside its AMRAP or for-time block, or strides after its
/// main set, when the athlete also likes a run style; a hard run session gets a short upper-body and core finisher
/// when they also like calisthenics; long runs stay easy.
enum WorkoutGenerator {
    /// Bump when the same request builds something different, so stored recipes (phase 4) know to rebuild.
    static let version = 2

    static func generate(_ request: WorkoutRequest) -> Result<WorkoutSpec, WorkoutBuildIssue> {
        if request.minutes < WorkoutRequest.minuteRange.lowerBound { return .failure(.tooShort) }
        if request.minutes > WorkoutRequest.minuteRange.upperBound { return .failure(.tooLong) }
        let style = request.sessionStyle
        let spec: WorkoutSpec?
        if style == .calisthenics {
            var session = CalisthenicsWorkoutBuilder(request: request)
            spec = session.build()
        } else {
            var session = RunWorkoutBuilder(style: style, request: request)
            spec = session.build()
        }
        guard let spec else { return .failure(.noMoves) }
        return .success(spec)
    }
}

enum WorkoutBuildIssue: Error, Equatable {
    case tooShort, tooLong, noMoves

    var message: String {
        switch self {
        case .tooShort: return "Pick at least \(WorkoutRequest.minuteRange.lowerBound) minutes."
        case .tooLong: return "Pick \(WorkoutRequest.minuteRange.upperBound) minutes or less."
        case .noMoves: return "No moves fit this equipment and these limits."
        }
    }
}

/// Picks and sizes the moves of one workout. Carries the seeded generator and the moves already used, so a long
/// session doesn't repeat a move until its family runs out.
struct WorkoutDraft {
    let request: WorkoutRequest
    var random: WorkoutRandom
    private(set) var used: [String] = []
    /// Blocks that got a jumping move. A new athlete gets one such block a session, however many pieces it has.
    private var jumpingBlocks = 0

    init(request: WorkoutRequest) {
        self.request = request
        random = WorkoutRandom(seed: request.seed)
    }

    /// Up to `count` moves, one per entry of `families` in order, each passing `fit`; at most `holds` timed holds and
    /// the level's jumping limit. Within a family it narrows to the level's tier, then to moves not used yet, then to
    /// `prefer`red ones, then to moves that use the athlete's equipment (they have it so they can use it).
    mutating func moves(
        _ count: Int,
        from families: [ExerciseFamily],
        holds: Int = 1,
        prefer: (CatalogExercise) -> Bool = { _ in true },
        where fit: (CatalogExercise) -> Bool
    ) -> [CatalogExercise] {
        var picked: [CatalogExercise] = []
        for family in families where picked.count < count {
            if let move = nextMove(family, after: picked, holds: holds, prefer: prefer, where: fit) {
                picked.append(move)
                used.append(move.id)
            }
        }
        jumpingBlocks += picked.contains { $0.impact == .high } ? 1 : 0
        return picked
    }

    private mutating func nextMove(
        _ family: ExerciseFamily,
        after picked: [CatalogExercise],
        holds: Int,
        prefer: (CatalogExercise) -> Bool,
        where fit: (CatalogExercise) -> Bool
    ) -> CatalogExercise? {
        let tiers = request.level.tiers
        let options = ExerciseCatalog.options(family, equipment: request.equipment, noJumping: request.noJumping)
            .filter { fit($0) && allows($0, after: picked, holds: holds) }
            .preferring { tiers.contains($0.tier) }
            .preferring { !used.contains($0.id) }
            .preferring(prefer)
            .preferring { !$0.equipment.isEmpty }
        return random.pick(options)
    }

    /// No repeats in a block, jumping capped by level (moves per block, and one jumping block a session for a new
    /// athlete), at most `holds` timed holds.
    private func allows(_ move: CatalogExercise, after picked: [CatalogExercise], holds: Int) -> Bool {
        let jumps = picked.filter { $0.impact == .high }.count
        let held = picked.filter(\.holds).count
        let sessionOK = request.level != .new || jumpingBlocks == 0
        let jumpOK = move.impact != .high || (jumps < request.level.jumpLimit && sessionOK)
        return !picked.contains(move) && jumpOK && (!move.holds || held < holds)
    }

    /// Reps (or hold seconds) for one round: a share of the athlete's known max (half of it for holds), else the
    /// catalog base scaled by level and `baseShare`. A new athlete does at most 8 of a jumping move.
    func amount(_ move: CatalogExercise, maxShare: Int, baseShare: Int = 100) -> Int {
        let known = request.maxes[move.id] ?? 0
        let raw: Int
        if known > 0 {
            raw = known * (move.holds ? 50 : maxShare) / 100
        } else if move.holds {
            raw = move.base * request.level.holdPercent / 100
        } else {
            raw = move.base * request.level.repPercent / 100 * baseShare / 100
        }
        let capped = move.impact == .high && request.level == .new ? min(raw, 8) : raw
        return Self.readable(capped, holds: move.holds)
    }

    func target(_ move: CatalogExercise, maxShare: Int, baseShare: Int = 100) -> WorkoutTarget {
        let value = amount(move, maxShare: maxShare, baseShare: baseShare)
        return move.holds ? .seconds(value) : .reps(value)
    }

    /// Numbers that read well: holds to 5 s (at least 10 s); reps exact below 20, then to 5.
    static func readable(_ value: Int, holds: Bool) -> Int {
        if holds { return max(10, value / 5 * 5) }
        return value >= 20 ? value / 5 * 5 : max(1, value)
    }

    static func step(_ move: CatalogExercise, _ target: WorkoutTarget) -> WorkoutStep {
        WorkoutStep(kind: move.family == .run ? .run : .exercise, title: move.name, target: target, exerciseID: move.id)
    }

    /// A run step named from the catalog, with an effort target: "Fast — 400 m · effort 8/10".
    static func run(_ id: String, _ target: WorkoutTarget, effort: Int) -> WorkoutStep {
        let name = ExerciseCatalog.exercise(id)?.name ?? "Run"
        return WorkoutStep(kind: .run, title: name, target: target, intensity: .effort(effort), exerciseID: id)
    }

    /// Strides: 20 s quick and relaxed, walk back, `count` times.
    static func strides(_ count: Int) -> WorkoutBlock {
        let walkBack = WorkoutStep(kind: .rest, title: "Walk Back", target: .seconds(40))
        return .repeatRounds(rounds: count, blocks: [.steps([run("stride", .seconds(20), effort: 8), walkBack])])
    }

    /// Scales rep targets down so a list fits in `seconds` (an EMOM minute keeps its rest).
    static func fitted(_ steps: [WorkoutStep], within seconds: Int) -> [WorkoutStep] {
        let total = WorkoutTimeEstimate.seconds(steps)
        guard total > seconds else { return steps }
        return steps.map { $0.scaled(by: seconds, over: total) }
    }

    /// A long main set split into pieces of at most `longest` seconds, `gap` seconds apart.
    static func pieces(_ seconds: Int, longest: Int, gap: Int) -> (count: Int, each: Int) {
        let count = max(1, (seconds + gap + longest + gap - 1) / (longest + gap))
        return (count, (seconds - gap * (count - 1)) / count)
    }

    /// The pieces in order, with `between` (a rest or an easy jog) between each pair.
    static func joined(_ pieces: [WorkoutBlock], between: WorkoutStep) -> [WorkoutBlock] {
        pieces.enumerated().flatMap { index, block -> [WorkoutBlock] in index == 0 ? [block] : [.steps([between]), block] }
    }
}

private extension Array {
    /// The elements that pass `test`, or all of them when none do.
    func preferring(_ test: (Element) -> Bool) -> [Element] {
        let kept = filter(test)
        return kept.isEmpty ? self : kept
    }
}

extension WorkoutStep {
    /// Reps × numerator ÷ denominator, at least 1; other targets unchanged.
    func scaled(by numerator: Int, over denominator: Int) -> WorkoutStep {
        guard case .reps(let n) = target, denominator > 0 else { return self }
        var copy = self
        copy.target = .reps(Swift.max(1, n * numerator / denominator))
        return copy
    }
}
