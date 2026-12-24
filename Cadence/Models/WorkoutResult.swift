import Foundation

/// What was actually done in a format-v2 workout, one entry per top-level block in order — the numbers the workout
/// builder's progressions read. Stored compact on `RunSession.workoutResultJSON`;
/// the planned workout stays in `workoutConfigJSON`. Pure Foundation.
struct WorkoutResult: Equatable {
    var blocks: [WorkoutBlockResult]
}

struct WorkoutBlockResult: Equatable {
    /// Rounds (repeat, AMRAP, for time), intervals finished (EMOM), rungs (ladder), sets (max sets, sets until missed)
    /// or steps (a plain list).
    var count: Int
    /// Planned rounds, intervals, sets or steps, when there is a plan to compare against.
    var total: Int?
    /// AMRAP: steps finished in the round the cap cut off.
    var extraSteps: Int?
    /// AMRAP: reps done on the step the cap cut short, when entered.
    var partialReps: Int?
    /// Max sets: reps per set (nil = not entered). Ladders: reps of each finished rung.
    var reps: [Int?]?
    /// For time: finish time. Plain lists: longest max hold.
    var seconds: Int?
    /// For time: the cap ran out first.
    var capped: Bool?

    init(
        count: Int,
        total: Int? = nil,
        extraSteps: Int? = nil,
        partialReps: Int? = nil,
        reps: [Int?]? = nil,
        seconds: Int? = nil,
        capped: Bool? = nil
    ) {
        self.count = count
        self.total = total
        self.extraSteps = extraSteps
        self.partialReps = partialReps
        self.reps = reps
        self.seconds = seconds
        self.capped = capped
    }
}

extension WorkoutResult {
    /// One line per block for Run Analysis: "AMRAP 12:00 — 6 rounds + 14 reps", "Push-ups · 5 max sets — 22, 18, 15".
    /// Rests between pieces get no line.
    func summaryLines(for spec: WorkoutSpec) -> [String] {
        zip(spec.blocks, blocks).compactMap { block, result in
            block.isRestOnly ? nil : "\(block.headline) — \(block.summary(of: result))"
        }
    }
}

extension WorkoutBlock {
    /// A list of nothing but rest: the gap the workout builder puts between pieces.
    var isRestOnly: Bool {
        guard case .steps(let steps) = self else { return false }
        return steps.allSatisfy(\.isRest)
    }

    /// What a result's `count` counts.
    var resultUnit: String {
        switch self {
        case .steps: return "steps"
        case .repeatRounds, .amrap, .forTime: return "rounds"
        case .emom: return "intervals"
        case .ladder: return "rungs"
        case .maxSets, .setsUntilMissed: return "sets"
        }
    }

    /// The result in words. An AMRAP's unfinished round is told in reps, the way AMRAP scores are written.
    func summary(of result: WorkoutBlockResult) -> String {
        switch self {
        case .amrap(_, let steps): return result.amrapSummary(steps: steps)
        case .steps: return result.listSummary
        default: return result.summary(unit: resultUnit)
        }
    }
}

extension WorkoutBlockResult {
    /// "6 rounds + 2", "9/10 intervals", "22, 18, –", "14:32", "capped · 2 rounds".
    func summary(unit: String) -> String {
        if let reps, !reps.isEmpty {
            return reps.map(Self.repText).joined(separator: ", ")
        }
        if capped == true {
            return "capped · \(Self.counted(count, unit))"
        }
        if let seconds {
            return WorkoutClockText.text(seconds)
        }
        return countSummary(unit: unit)
    }

    private static func repText(_ value: Int?) -> String {
        guard let value else { return "–" }
        return String(value)
    }

    /// "1 round", "6 rounds".
    private static func counted(_ count: Int, _ unit: String) -> String {
        count == 1 ? "1 \(unit.dropLast())" : "\(count) \(unit)"
    }

    private func countSummary(unit: String) -> String {
        let base = total.map { "\(count)/\($0) \(unit)" } ?? Self.counted(count, unit)
        guard let extraSteps, extraSteps > 0 else { return base }
        return "\(base) + \(extraSteps)"
    }

    /// "6 rounds", "6 rounds + 14 reps" (the finished steps of the cut-off round plus the reps entered on the step the
    /// cap cut), or "6 rounds + 1 step + 4 reps" when a finished step there isn't counted in reps.
    func amrapSummary(steps: [WorkoutStep]) -> String {
        let base = Self.counted(count, "rounds")
        let finished = steps.prefix(extraSteps ?? 0).filter { !$0.isRest }
        let partial = partialReps ?? 0
        if let finishedReps = Self.repsTotal(finished) {
            let extra = finishedReps + partial
            return extra > 0 ? "\(base) + \(extra) reps" : base
        }
        let stepsText = Self.counted(finished.count, "steps")
        return partial > 0 ? "\(base) + \(stepsText) + \(partial) reps" : "\(base) + \(stepsText)"
    }

    /// A plain list: "held 1:05" when it had a max hold, else "done" or "2 of 3 done".
    var listSummary: String {
        if let seconds {
            return "held \(WorkoutClockText.text(seconds))"
        }
        let planned = total ?? count
        return count >= planned ? "done" : "\(count) of \(planned) done"
    }

    /// The steps' rep targets added up, or nil when one of them isn't a rep count.
    private static func repsTotal(_ steps: [WorkoutStep]) -> Int? {
        var total = 0
        for step in steps {
            guard case .reps(let reps) = step.target else { return nil }
            total += reps
        }
        return total
    }
}

extension WorkoutResult: Codable {
    private enum Keys: String, CodingKey { case v, b }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        blocks = try c.decode([WorkoutBlockResult].self, forKey: .b)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(1, forKey: .v)
        try c.encode(blocks, forKey: .b)
    }

    func encodedJSON() -> String? {
        WorkoutCoding.string(self)
    }

    static func decode(from json: String?) -> WorkoutResult? {
        WorkoutCoding.value(WorkoutResult.self, from: json)
    }
}

extension WorkoutBlockResult: Codable {
    /// n = count; t = total; x = extra steps; r = partial reps; p = reps; s = seconds; c = capped.
    private enum Keys: String, CodingKey { case n, t, x, r, p, s, c }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        count = try c.decode(Int.self, forKey: .n)
        total = try c.decodeIfPresent(Int.self, forKey: .t)
        extraSteps = try c.decodeIfPresent(Int.self, forKey: .x)
        partialReps = try c.decodeIfPresent(Int.self, forKey: .r)
        reps = try c.decodeIfPresent([Int?].self, forKey: .p)
        seconds = try c.decodeIfPresent(Int.self, forKey: .s)
        capped = try c.decodeIfPresent(Bool.self, forKey: .c)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(count, forKey: .n)
        try c.encodeIfPresent(total, forKey: .t)
        try c.encodeIfPresent(extraSteps, forKey: .x)
        try c.encodeIfPresent(partialReps, forKey: .r)
        try c.encodeIfPresent(reps, forKey: .p)
        try c.encodeIfPresent(seconds, forKey: .s)
        try c.encodeIfPresent(capped, forKey: .c)
    }
}
