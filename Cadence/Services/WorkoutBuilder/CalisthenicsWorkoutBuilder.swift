import Foundation

/// Calisthenics HIIT for `WorkoutGenerator`.
///
/// Movement patterns rotate by focus and are filtered by equipment and limits. Reps come from the athlete's known max
/// (about a third of it a round) or from the level. Long main sets split into pieces with their own moves. Circuits
/// follow Klika & Jordan 2013, Tabata follows Tabata 1996 (20 s on, 10 s off, eight times), and ladders and max sets
/// are the strength-endurance formats of the timed-reps block. When the athlete also likes a run style, an AMRAP or
/// for-time block may carry a run; otherwise strides follow the main set ("calisthenics HIIT + 6 strides").
struct CalisthenicsWorkoutBuilder {
    private static let openers = ["marchip", "jogip"]

    private var draft: WorkoutDraft
    private let format: WorkoutFormatChoice
    private let families: [ExerciseFamily]
    /// Where the next piece starts in `families`, so each piece trains the next patterns.
    private var cursor = 0
    /// A run inside the main block (AMRAP or for time only).
    private let runInside: Bool
    /// Strides after the main set.
    private let stridesAfter: Bool

    init(request: WorkoutRequest) {
        var draft = WorkoutDraft(request: request)
        let format = request.format == .auto
            ? draft.random.pick(WorkoutFormatChoice.autoChoices) ?? .amrap
            : request.format
        let carriesRun = format == .amrap || format == .forTime
        runInside = request.likesRunning && carriesRun && draft.random.chance(50)
        stridesAfter = request.likesRunning && !runInside
        families = request.focus.families(using: &draft.random)
        self.format = format
        self.draft = draft
    }

    mutating func build() -> WorkoutSpec? {
        let plan = budget()
        let main = mainSet(seconds: plan.main)
        guard !main.blocks.isEmpty else { return nil }
        var blocks = [warmUp(seconds: plan.warmUp)] + main.blocks
        if plan.strides > 0 {
            blocks.append(WorkoutDraft.strides(plan.strides))
        }
        blocks.append(coolDown(seconds: plan.coolDown))
        return WorkoutSpec(
            title: title(main.label, strides: plan.strides > 0),
            tags: isStrength ? [.calisthenics, .strength] : [.hiit, .calisthenics],
            source: WorkoutSource(kind: .cadence),
            blocks: blocks
        )
    }

    /// Warm-up 5–8 minutes and cool-down 3–4, strides when the main set keeps at least 7 minutes, the rest for
    /// the main set.
    private func budget() -> (warmUp: Int, coolDown: Int, strides: Int, main: Int) {
        let minutes = draft.request.minutes
        let warmUp = minutes < 30 ? 300 : (minutes < 45 ? 360 : 480)
        let coolDown = minutes < 30 ? 180 : 240
        let open = minutes * 60 - warmUp - coolDown
        let strides = stridesAfter && open >= 660 ? (minutes < 30 ? 4 : 6) : 0
        return (warmUp, coolDown, strides, open - strides * 60)
    }

    private var isStrength: Bool {
        format == .ladder || format == .maxSets
    }

    /// "Full-Body HIIT · AMRAP 20 + Strides", "Upper-Body Max Sets".
    private func title(_ label: String, strides: Bool) -> String {
        let focus = draft.request.focus.titleWord
        let base = isStrength ? "\(focus) \(label)" : "\(focus) HIIT · \(label)"
        return strides ? base + " + Strides" : base
    }

    /// `count` moves for one piece, from the patterns after the last piece's.
    private mutating func pick(_ count: Int, where fit: (CatalogExercise) -> Bool) -> [CatalogExercise] {
        let order = Array(families[cursor...] + families[..<cursor])
        cursor = (cursor + count) % max(1, families.count)
        return draft.moves(count, from: order, where: fit)
    }

    /// The main set, and its name for the title.
    private mutating func mainSet(seconds: Int) -> (blocks: [WorkoutBlock], label: String) {
        switch format {
        case .amrap, .auto: return amraps(seconds: seconds)
        case .emom: return emoms(seconds: seconds)
        case .forTime: return forTimes(seconds: seconds)
        case .rounds: return circuits(seconds: seconds)
        case .ladder: return ladders(seconds: seconds)
        case .maxSets: return maxSets(seconds: seconds)
        }
    }

    // MARK: - AMRAP, EMOM, for time

    /// AMRAPs of at most 20 minutes, 2:00 apart, four or five moves each.
    private mutating func amraps(seconds: Int) -> (blocks: [WorkoutBlock], label: String) {
        let split = WorkoutDraft.pieces(seconds, longest: 1200, gap: 120)
        let cap = split.each / 60 * 60
        var pieces: [WorkoutBlock] = []
        for index in 0..<split.count {
            pieces += amrap(capSeconds: cap, withRun: runInside && index == 0)
        }
        let label = split.count == 1 ? "AMRAP \(cap / 60)" : "\(split.count) × AMRAP \(cap / 60)"
        return (WorkoutDraft.joined(pieces, between: .rest(seconds: 120)), label)
    }

    private mutating func amrap(capSeconds: Int, withRun: Bool) -> [WorkoutBlock] {
        let picked = pick(capSeconds >= 900 ? 5 : 4) { _ in true }
        var steps = picked.map { WorkoutDraft.step($0, draft.target($0, maxShare: 35)) }
        if withRun {
            steps.insert(WorkoutDraft.run("run", .meters(200), effort: 7), at: 0)
        }
        return steps.isEmpty ? [] : [.amrap(capSeconds: capSeconds, steps: steps)]
    }

    /// EMOMs of at most 16 minutes, a minute apart: two moves every minute, sized to leave at least 15 s of rest.
    private mutating func emoms(seconds: Int) -> (blocks: [WorkoutBlock], label: String) {
        let split = WorkoutDraft.pieces(seconds, longest: 960, gap: 60)
        let rounds = max(1, split.each / 60)
        var pieces: [WorkoutBlock] = []
        for _ in 0..<split.count {
            pieces += emom(rounds: rounds)
        }
        let label = split.count == 1 ? "EMOM \(rounds)" : "\(split.count) × EMOM \(rounds)"
        return (WorkoutDraft.joined(pieces, between: .rest(seconds: 60)), label)
    }

    private mutating func emom(rounds: Int) -> [WorkoutBlock] {
        let picked = pick(2) { !$0.holds }
        let sized = picked.map { WorkoutDraft.step($0, draft.target($0, maxShare: 30, baseShare: 80)) }
        let steps = WorkoutDraft.fitted(sized, within: 45)
        return steps.isEmpty ? [] : [.emom(everySeconds: 60, rounds: rounds, steps: steps)]
    }

    /// For-time pieces of at most 15 minutes, 2:00 apart, each with its own moves. Rounds are set so a steady pace
    /// finishes about a tenth inside the cap.
    private mutating func forTimes(seconds: Int) -> (blocks: [WorkoutBlock], label: String) {
        let split = WorkoutDraft.pieces(seconds, longest: 900, gap: 120)
        let cap = split.each / 60 * 60
        var pieces: [WorkoutBlock] = []
        for index in 0..<split.count {
            pieces += forTime(capSeconds: cap, withRun: runInside && index == 0)
        }
        let label = split.count == 1 ? "For Time" : "\(split.count) × For Time"
        return (WorkoutDraft.joined(pieces, between: .rest(seconds: 120)), label)
    }

    private mutating func forTime(capSeconds: Int, withRun: Bool) -> [WorkoutBlock] {
        let picked = pick(4) { !$0.holds }
        var steps = picked.map { WorkoutDraft.step($0, draft.target($0, maxShare: 35)) }
        if withRun {
            steps.insert(WorkoutDraft.run("run", .meters(400), effort: 7), at: 0)
        }
        guard !steps.isEmpty else { return [] }
        let round = max(1, WorkoutTimeEstimate.seconds(steps))
        let rounds = min(12, max(2, (capSeconds * 9 / 10 + round / 2) / round))
        return [.forTime(rounds: rounds, capSeconds: capSeconds, steps: steps)]
    }

    // MARK: - Circuits and Tabata

    /// Timed circuits: work and rest by level, a full minute's rest closing each round, at most six rounds a circuit.
    /// Cardio sessions past the new level sometimes get Tabata instead.
    private mutating func circuits(seconds: Int) -> (blocks: [WorkoutBlock], label: String) {
        let level = draft.request.level
        if draft.request.focus == .cardio, level != .new, draft.random.chance(50) {
            return tabatas(seconds: seconds)
        }
        let count = seconds >= 1200 ? 5 : 4
        let round = count * (level.workRest.work + level.workRest.rest) + 60 - level.workRest.rest
        let split = WorkoutDraft.pieces(seconds, longest: round * 6, gap: 0)
        var pieces: [WorkoutBlock] = []
        for _ in 0..<split.count {
            pieces += circuit(moves: count, rounds: max(1, split.each / round))
        }
        return (pieces, pieces.count > 1 ? "\(pieces.count) Circuits" : "Circuit")
    }

    private mutating func circuit(moves count: Int, rounds: Int) -> [WorkoutBlock] {
        let (work, rest) = draft.request.level.workRest
        let picked = pick(count) { _ in true }
        guard !picked.isEmpty else { return [] }
        var steps = picked.flatMap { [WorkoutDraft.step($0, .seconds(work)), WorkoutStep.rest(seconds: rest)] }
        steps[steps.count - 1] = .rest(seconds: 60)
        return [.repeatRounds(rounds: rounds, blocks: [.steps(steps)])]
    }

    /// One move per Tabata: 20 s all-out and 10 s rest, eight times, a minute between moves.
    private mutating func tabatas(seconds: Int) -> (blocks: [WorkoutBlock], label: String) {
        let count = min(16, max(1, (seconds + 60) / 300))
        let picked = pick(count) { !$0.holds }
        let pieces = picked.map { move -> WorkoutBlock in
            .repeatRounds(rounds: 8, blocks: [.steps([WorkoutDraft.step(move, .seconds(20)), .rest(seconds: 10)])])
        }
        return (WorkoutDraft.joined(pieces, between: .rest(seconds: 60)), "Tabata")
    }

    // MARK: - Ladders and max sets

    /// Ladders a minute apart, cycling through three moves until the time is used (30 at most). The top rung is about
    /// half the athlete's max, or a level-sized round; rest grows with each rung (3 s a rep).
    private mutating func ladders(seconds: Int) -> (blocks: [WorkoutBlock], label: String) {
        let picked = pick(3) { !$0.holds && $0.impact != .high }
        guard !picked.isEmpty else { return ([], "") }
        var pieces: [WorkoutBlock] = []
        var left = seconds
        while pieces.count < 30 {
            let piece = ladder(picked[pieces.count % picked.count])
            let time = WorkoutTimeEstimate.seconds(piece) + (pieces.isEmpty ? 0 : 60)
            if time > left, !pieces.isEmpty { break }
            pieces.append(piece)
            left -= time
        }
        return (WorkoutDraft.joined(pieces, between: .rest(seconds: 60)), "Ladders")
    }

    private func ladder(_ move: CatalogExercise) -> WorkoutBlock {
        let top = max(3, draft.amount(move, maxShare: 50))
        let step = max(1, top / 5)
        return .ladder(
            exercise: move.name, start: step, step: step, end: top / step * step, rest: .perRep(seconds: 3),
            exerciseID: move.id
        )
    }

    /// Max sets of push, pull and core moves (the timed-reps block's session A): 90 s between sets, 2:00 between
    /// moves. Test events with a known max come first, then moves that use the athlete's equipment. A lower-body
    /// focus doesn't change them.
    private mutating func maxSets(seconds: Int) -> (blocks: [WorkoutBlock], label: String) {
        let plan = Self.maxSetPlan(seconds: seconds, most: draft.request.level.maxSets)
        let sets = plan.sets
        let order: [ExerciseFamily] = [.push, .pull, .core, .push, .core, .pull, .push, .core, .pull, .core]
        let maxes = draft.request.maxes
        let picked = draft.moves(plan.moves, from: order, prefer: { maxes[$0.id] != nil }) { $0.suitsMaxSets }
        let pieces = picked.map { move -> WorkoutBlock in
            .maxSets(exercise: move.name, sets: sets, restSeconds: 90, exerciseID: move.id)
        }
        return (WorkoutDraft.joined(pieces, between: .rest(seconds: 120)), "Max Sets")
    }

    /// How many moves fill the time at the level's sets (about 45 s a set), then as many sets as fit that many moves.
    private static func maxSetPlan(seconds: Int, most: Int) -> (moves: Int, sets: Int) {
        let full = 135 * most - 90
        let moves = min(8, max(1, (seconds + 120 + (full + 120) / 2) / (full + 120)))
        let sets = (seconds + 60 - 120 * (moves - 1) + 90 * moves) / (135 * moves)
        return (moves, min(most, max(2, sets)))
    }

    // MARK: - Warm-up and cool-down

    /// An easy jog when the athlete runs too (they're outside anyway), else marching or jogging in place, then
    /// dynamic moves of 45 s each.
    private mutating func warmUp(seconds: Int) -> WorkoutBlock {
        let count = min(6, (seconds - 120) / 45)
        let moves = draft.moves(count, from: Array(repeating: .warmUp, count: count), holds: count) {
            !Self.openers.contains($0.id)
        }
        let opening = openingStep(seconds: seconds - 45 * moves.count)
        return .steps([opening] + moves.map { WorkoutDraft.step($0, .seconds(45)) })
    }

    private func openingStep(seconds: Int) -> WorkoutStep {
        let request = draft.request
        if request.likesRunning {
            return WorkoutDraft.run("jog", .seconds(seconds), effort: 3)
        }
        let id = request.noJumping || request.level == .new ? "marchip" : "jogip"
        let move = ExerciseCatalog.exercise(id)
        return move.map { WorkoutDraft.step($0, .seconds(seconds)) } ?? .rest(seconds: seconds)
    }

    /// Stretches of 45 s; the last one takes what's left.
    private mutating func coolDown(seconds: Int) -> WorkoutBlock {
        let count = max(1, seconds / 45)
        let moves = draft.moves(count, from: Array(repeating: .stretch, count: count), holds: count) { _ in true }
        var steps = moves.map { WorkoutDraft.step($0, .seconds(45)) }
        if let last = moves.last {
            steps[steps.count - 1] = WorkoutDraft.step(last, .seconds(seconds - 45 * (moves.count - 1)))
        }
        return .steps(steps)
    }
}
