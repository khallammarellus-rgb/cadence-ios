import Foundation

/// The builder's line-by-line view of a workout, and the changes it offers on a move: easier, harder or swap. A change keeps the request's equipment and jumping limits and never
/// swaps a jumping move in for a new athlete. Pure Foundation.
struct WorkoutOutlineRow: Equatable, Identifiable {
    /// Block, then inner block, then step: [2, 0, 3] is step 3 of block 2's first inner block.
    let path: [Int]
    let text: String
    let depth: Int
    /// The catalog move on this line: a step, or a ladder or max-sets block.
    let exerciseID: String?
    let isHeader: Bool
    /// The first line of a top-level block, so the builder can space blocks apart.
    var startsBlock = false

    var id: String {
        path.map(String.init).joined(separator: ".") + (isHeader ? "h" : "")
    }
}

enum WorkoutMoveChange: String, CaseIterable, Identifiable {
    case easier, harder, swap

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .easier: return "Easier"
        case .harder: return "Harder"
        case .swap: return "Swap"
        }
    }
}

extension WorkoutSpec {
    /// Every line of the workout, for the builder.
    func outlineRows() -> [WorkoutOutlineRow] {
        blocks.enumerated().flatMap { index, block in
            WorkoutOutlineRow.marked(block.outlineRows(at: [index], depth: 0))
        }
    }

    /// Every catalog move in the workout, in order.
    var exerciseIDs: [String] {
        outlineRows().compactMap(\.exerciseID)
    }

    /// The workout with the move at `path` made easier, harder or swapped for the next move of its family. Nil when
    /// there's nothing to change it to, or no catalog move there.
    func changingMove(at path: [Int], _ change: WorkoutMoveChange, within request: WorkoutRequest) -> WorkoutSpec? {
        guard let index = path.first, blocks.indices.contains(index) else { return nil }
        let context = WorkoutMoveContext(change: change, request: request, avoiding: exerciseIDs)
        guard let block = blocks[index].changingMove(at: path.dropFirst(), context) else { return nil }
        var copy = self
        copy.blocks[index] = block
        return copy
    }

    /// The changes each line offers, by row id, so the builder's menus can show only what works.
    func availableChanges(within request: WorkoutRequest) -> [String: [WorkoutMoveChange]] {
        let rows = outlineRows().filter { $0.exerciseID != nil }
        return Dictionary(rows.map { ($0.id, changes(at: $0.path, within: request)) }, uniquingKeysWith: { first, _ in first })
    }

    private func changes(at path: [Int], within request: WorkoutRequest) -> [WorkoutMoveChange] {
        WorkoutMoveChange.allCases.filter { changingMove(at: path, $0, within: request) != nil }
    }
}

/// One change being worked out: what's asked, the athlete's limits, and the moves already in the workout.
struct WorkoutMoveContext {
    let change: WorkoutMoveChange
    let request: WorkoutRequest
    /// Moves already in the workout, which Swap passes over while it can.
    let avoiding: [String]

    /// The move that replaces `current`, if any. `counted` = it must count reps (ladders, max sets).
    func replacement(for current: CatalogExercise, counted: Bool) -> CatalogExercise? {
        switch change {
        case .easier: return variant(of: current, \.easier, counted: counted)
        case .harder: return variant(of: current, \.harder, counted: counted)
        case .swap: return swap(for: current, counted: counted)
        }
    }

    private func usable(_ move: CatalogExercise, counted: Bool) -> Bool {
        let noJumps = request.noJumping || request.level == .new
        return move.fits(equipment: request.equipment, noJumping: noJumps) && !(counted && move.holds)
    }

    /// Follows the easier (or harder) chain to the first variant the athlete can do.
    private func variant(
        of move: CatalogExercise,
        _ next: KeyPath<CatalogExercise, String?>,
        counted: Bool
    ) -> CatalogExercise? {
        var candidate = ExerciseCatalog.exercise(move[keyPath: next])
        var hops = 0
        while let current = candidate, hops < 6 {
            if usable(current, counted: counted) { return current }
            candidate = ExerciseCatalog.exercise(current[keyPath: next])
            hops += 1
        }
        return nil
    }

    /// The next move of the same family in catalog order, wrapping around and preferring one not already in the
    /// workout, so tapping Swap again walks the whole family.
    private func swap(for move: CatalogExercise, counted: Bool) -> CatalogExercise? {
        let all = ExerciseCatalog.all
        let start = (all.firstIndex(of: move) ?? -1) + 1
        let ring = (all[start...] + all[..<start]).filter { $0.family == move.family && usable($0, counted: counted) }
        let others = ring.filter { $0.id != move.id }
        return others.first { !avoiding.contains($0.id) } ?? others.first
    }
}

extension WorkoutBlock {
    func outlineRows(at path: [Int], depth: Int) -> [WorkoutOutlineRow] {
        switch self {
        case .steps(let steps):
            return WorkoutOutlineRow.stepRows(steps, at: path, depth: depth)
        case .repeatRounds(_, let blocks):
            let inner = blocks.enumerated().flatMap { $1.outlineRows(at: path + [$0], depth: depth + 1) }
            return [WorkoutOutlineRow(header: headline, at: path, depth: depth)] + inner
        case .amrap(_, let steps), .emom(_, _, let steps), .forTime(_, _, let steps):
            let inner = WorkoutOutlineRow.stepRows(steps, at: path, depth: depth + 1)
            return [WorkoutOutlineRow(header: headline, at: path, depth: depth)] + inner
        case .ladder, .maxSets, .setsUntilMissed:
            let text = planLines(indent: "").first ?? headline
            return [WorkoutOutlineRow(path: path, text: text, depth: depth, exerciseID: setExerciseID, isHeader: false)]
        }
    }

    /// The catalog id of a ladder, max-sets or sets-until-missed block.
    var setExerciseID: String? {
        switch self {
        case .ladder(_, _, _, _, _, let id), .maxSets(_, _, _, let id), .setsUntilMissed(_, _, _, let id):
            return id
        case .steps, .repeatRounds, .amrap, .emom, .forTime:
            return nil
        }
    }

    func changingMove(at path: ArraySlice<Int>, _ context: WorkoutMoveContext) -> WorkoutBlock? {
        switch self {
        case .steps(let steps):
            return WorkoutStep.changing(steps, at: path, context).map { .steps($0) }
        case .amrap(let cap, let steps):
            return WorkoutStep.changing(steps, at: path, context).map { .amrap(capSeconds: cap, steps: $0) }
        case .emom(let every, let rounds, let steps):
            return WorkoutStep.changing(steps, at: path, context).map { .emom(everySeconds: every, rounds: rounds, steps: $0) }
        case .forTime(let rounds, let cap, let steps):
            return WorkoutStep.changing(steps, at: path, context).map { .forTime(rounds: rounds, capSeconds: cap, steps: $0) }
        case .repeatRounds(let rounds, let blocks):
            guard let index = path.first, blocks.indices.contains(index),
                  let inner = blocks[index].changingMove(at: path.dropFirst(), context) else { return nil }
            var copy = blocks
            copy[index] = inner
            return .repeatRounds(rounds: rounds, blocks: copy)
        case .ladder, .maxSets, .setsUntilMissed:
            return path.isEmpty ? changingSetMove(context) : nil
        }
    }

    /// A ladder's rungs (and a sets-until-missed rep count) scale with the two moves' base amounts; max sets stay.
    private func changingSetMove(_ context: WorkoutMoveContext) -> WorkoutBlock? {
        guard let current = ExerciseCatalog.exercise(setExerciseID),
              let next = context.replacement(for: current, counted: true) else { return nil }
        let scale = { (reps: Int) in Swift.max(1, reps * next.base / Swift.max(1, current.base)) }
        switch self {
        case .ladder(_, let start, let step, let end, let rest, _):
            return .ladder(
                exercise: next.name, start: scale(start), step: scale(step), end: end.map(scale), rest: rest,
                exerciseID: next.id
            )
        case .maxSets(_, let sets, let rest, _):
            return .maxSets(exercise: next.name, sets: sets, restSeconds: rest, exerciseID: next.id)
        case .setsUntilMissed(_, let reps, let rest, _):
            return .setsUntilMissed(exercise: next.name, reps: scale(reps), restSeconds: rest, exerciseID: next.id)
        case .steps, .repeatRounds, .amrap, .emom, .forTime:
            return nil
        }
    }
}

extension WorkoutStep {
    /// `steps` with the one at `path` changed; nil when the path isn't a step or the step has nothing to change to.
    static func changing(
        _ steps: [WorkoutStep],
        at path: ArraySlice<Int>,
        _ context: WorkoutMoveContext
    ) -> [WorkoutStep]? {
        guard path.count == 1, let index = path.first, steps.indices.contains(index),
              let changed = steps[index].changed(context) else { return nil }
        var copy = steps
        copy[index] = changed
        return copy
    }

    /// Moves change; runs and rests don't. The target follows the new move (`WorkoutTarget.rescaled`).
    func changed(_ context: WorkoutMoveContext) -> WorkoutStep? {
        guard kind == .exercise, let current = ExerciseCatalog.exercise(exerciseID),
              let next = context.replacement(for: current, counted: false) else { return nil }
        let newTarget = target.rescaled(from: current, to: next)
        return WorkoutStep(kind: kind, title: next.name, target: newTarget, intensity: intensity, exerciseID: next.id)
    }
}

extension WorkoutTarget {
    /// About the same work for a replacement move: reps scale by the two moves' base amounts, and a hold takes a rep
    /// count's place the same way. Timed work, distances and max efforts stay as they are.
    func rescaled(from old: CatalogExercise, to new: CatalogExercise) -> WorkoutTarget {
        switch self {
        case .reps(let n):
            let amount = WorkoutDraft.readable(n * new.base / Swift.max(1, old.base), holds: new.holds)
            return new.holds ? .seconds(amount) : .reps(amount)
        case .maxReps, .maxHold:
            return new.holds ? .maxHold : .maxReps
        case .seconds, .meters, .open:
            return self
        }
    }
}

extension WorkoutOutlineRow {
    init(header text: String, at path: [Int], depth: Int) {
        self.init(path: path, text: text, depth: depth, exerciseID: nil, isHeader: true)
    }

    static func stepRows(_ steps: [WorkoutStep], at path: [Int], depth: Int) -> [WorkoutOutlineRow] {
        steps.enumerated().map { index, step in
            WorkoutOutlineRow(
                path: path + [index], text: step.planLine, depth: depth, exerciseID: step.exerciseID, isHeader: false
            )
        }
    }

    /// Flags a block's first row.
    static func marked(_ rows: [WorkoutOutlineRow]) -> [WorkoutOutlineRow] {
        var copy = rows
        if !copy.isEmpty {
            copy[0].startsBlock = true
        }
        return copy
    }
}
