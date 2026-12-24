import Foundation

/// Workout format v2 — a small tree of blocks, so one workout can hold rounds, AMRAP, EMOM, for time, ladders and
/// max sets. `WorkoutExecutor` runs it; plain rounds still run on the segment
/// engine through `HIITWorkoutTemplate`.
///
/// Stored as compact JSON (`"v":2`, short keys, tokens such as `"r10"` for 10 reps) in `SavedWorkout.configJSON` and
/// `RunSession.workoutConfigJSON`. Older JSON (a `HIITWorkoutTemplate`) converts with `WorkoutSpec(template:title:)`.
/// Pure Foundation.
struct WorkoutSpec: Equatable {
    static let formatVersion = 2

    var title: String
    var tags: [WorkoutStyleTag] = []
    var source: WorkoutSource?
    var blocks: [WorkoutBlock]
}

enum WorkoutStyleTag: String, CaseIterable {
    case hiit, calisthenics, intervals, fartlek, lap, tempo, long, strength, hills

    var isRun: Bool {
        switch self {
        case .intervals, .fartlek, .lap, .tempo, .long, .hills: return true
        case .hiit, .calisthenics, .strength: return false
        }
    }
}

/// What a workout mainly is, for Apple Health.
enum WorkoutMainStyle {
    case running, hiit, strength
}

extension WorkoutSpec {
    /// Any run style makes it a run, even with strides or a core finisher. Strength (ladders, max sets) only when it isn't
    /// HIIT too. Anything else, untagged included, is HIIT.
    var mainStyle: WorkoutMainStyle {
        if tags.contains(where: \.isRun) { return .running }
        return tags.contains(.strength) && !tags.contains(.hiit) ? .strength : .hiit
    }
}

struct WorkoutSource: Equatable {
    enum Kind: String {
        case cadence, user, shared, armstrong
    }

    var kind: Kind
    var author: String?
}

struct WorkoutStep: Equatable {
    enum Kind: String {
        case run = "r"
        case exercise = "x"
        case rest = "z"
    }

    var kind: Kind
    var title: String
    var target: WorkoutTarget
    var intensity: WorkoutIntensity?
    /// `ExerciseCatalog` id. The title still travels with it, so a Cadence without that id shows the plain text.
    var exerciseID: String?

    init(
        kind: Kind,
        title: String,
        target: WorkoutTarget,
        intensity: WorkoutIntensity? = nil,
        exerciseID: String? = nil
    ) {
        self.kind = kind
        self.title = title
        self.target = target
        self.intensity = intensity
        self.exerciseID = exerciseID
    }

    static func rest(seconds: Int) -> WorkoutStep {
        WorkoutStep(kind: .rest, title: "Rest", target: .seconds(seconds))
    }

    var isRest: Bool { kind == .rest }
}

enum WorkoutTarget: Equatable {
    case reps(Int)
    case maxReps
    case seconds(Int)
    case maxHold
    case meters(Int)
    case open
}

enum WorkoutIntensity: Equatable {
    /// Effort 1–10.
    case effort(Int)
    /// The pace you could hold all-out for this many minutes.
    case paceAnchor(minutes: Int)
    case goalPace
    case hrZone(Int)
    case percentOfMax(Int)
}

enum WorkoutRestRule: Equatable {
    case fixed(seconds: Int)
    /// Rest grows with the set: seconds × reps just done.
    case perRep(seconds: Int)

    func seconds(afterReps reps: Int) -> Int {
        switch self {
        case .fixed(let seconds): return seconds
        case .perRep(let seconds): return seconds * reps
        }
    }
}

enum WorkoutBlock: Equatable {
    case steps([WorkoutStep])
    case repeatRounds(rounds: Int, blocks: [WorkoutBlock])
    case amrap(capSeconds: Int, steps: [WorkoutStep])
    case emom(everySeconds: Int, rounds: Int, steps: [WorkoutStep])
    case forTime(rounds: Int, capSeconds: Int?, steps: [WorkoutStep])
    /// `end` nil = keep climbing until a rung is missed. `exerciseID` (here and below) is the `ExerciseCatalog` id; the
    /// exercise name still travels with it.
    case ladder(exercise: String, start: Int, step: Int, end: Int?, rest: WorkoutRestRule, exerciseID: String? = nil)
    case maxSets(exercise: String, sets: Int, restSeconds: Int, exerciseID: String? = nil)
    case setsUntilMissed(exercise: String, reps: Int, restSeconds: Int, exerciseID: String? = nil)
}

// MARK: - Limits

/// Every number the executor sees is clamped here, so a hand-made or shared workout can't stall or flood a run.
enum WorkoutLimits {
    static let rounds = 1...100
    static let seconds = 1...10_800
    static let restSeconds = 0...600
    static let perRepRestSeconds = 0...60
    static let reps = 1...500
    static let meters = 1...50_000
    static let sets = 1...20
    static let ladderRungReps = 1...200
    static let stepsPerList = 50
    static let depth = 3
    /// Upper bound on steps ended in one catch-up after the app wakes from a long background gap.
    static let catchUpHops = 2_000
    static let ladderRungs = 50
    static let setsUntilMissed = 50
    static let textLength = 80

    /// Titles, exercise names and authors are cut to `textLength` characters.
    static func text(_ value: String) -> String {
        String(value.prefix(textLength))
    }
}

extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(range.upperBound, Swift.max(range.lowerBound, self))
    }
}

extension WorkoutSpec {
    /// Clamps every number into range and drops empty or too-deep blocks. `WorkoutExecutor` only runs sanitized specs.
    func sanitized() -> WorkoutSpec {
        var copy = self
        copy.title = WorkoutLimits.text(title)
        copy.source?.author = source?.author.map(WorkoutLimits.text)
        copy.blocks = blocks.compactMap { $0.sanitized(depth: 1) }
        return copy
    }
}

extension WorkoutBlock {
    func sanitized(depth: Int) -> WorkoutBlock? {
        switch self {
        case .steps(let steps):
            return WorkoutStep.sanitized(steps).map { .steps($0) }
        case .repeatRounds(let rounds, let blocks):
            guard depth < WorkoutLimits.depth else { return nil }
            let inner = blocks.compactMap { $0.sanitized(depth: depth + 1) }
            return inner.isEmpty ? nil : .repeatRounds(rounds: rounds.clamped(to: WorkoutLimits.rounds), blocks: inner)
        case .amrap(let cap, let steps):
            return WorkoutStep.sanitized(steps).map { .amrap(capSeconds: cap.clamped(to: WorkoutLimits.seconds), steps: $0) }
        case .emom(let every, let rounds, let steps):
            return WorkoutStep.sanitized(steps).map {
                .emom(everySeconds: every.clamped(to: WorkoutLimits.seconds), rounds: rounds.clamped(to: WorkoutLimits.rounds), steps: $0)
            }
        case .forTime(let rounds, let cap, let steps):
            let safeCap = cap.map { $0.clamped(to: WorkoutLimits.seconds) }
            return WorkoutStep.sanitized(steps).map {
                .forTime(rounds: rounds.clamped(to: WorkoutLimits.rounds), capSeconds: safeCap, steps: $0)
            }
        case .ladder(let exercise, let start, let step, let end, let rest, let id):
            return .ladder(
                exercise: WorkoutLimits.text(exercise),
                start: start.clamped(to: WorkoutLimits.ladderRungReps),
                step: step.clamped(to: 1...20),
                end: end.map { $0.clamped(to: WorkoutLimits.ladderRungReps) },
                rest: rest.sanitized(),
                exerciseID: id.map(WorkoutLimits.text)
            )
        case .maxSets(let exercise, let sets, let rest, let id):
            return .maxSets(
                exercise: WorkoutLimits.text(exercise),
                sets: sets.clamped(to: WorkoutLimits.sets),
                restSeconds: rest.clamped(to: WorkoutLimits.restSeconds),
                exerciseID: id.map(WorkoutLimits.text)
            )
        case .setsUntilMissed(let exercise, let reps, let rest, let id):
            return .setsUntilMissed(
                exercise: WorkoutLimits.text(exercise),
                reps: reps.clamped(to: WorkoutLimits.reps),
                restSeconds: rest.clamped(to: WorkoutLimits.restSeconds),
                exerciseID: id.map(WorkoutLimits.text)
            )
        }
    }
}

extension WorkoutRestRule {
    func sanitized() -> WorkoutRestRule {
        switch self {
        case .fixed(let seconds): return .fixed(seconds: seconds.clamped(to: WorkoutLimits.restSeconds))
        case .perRep(let seconds): return .perRep(seconds: seconds.clamped(to: WorkoutLimits.perRepRestSeconds))
        }
    }
}

extension WorkoutStep {
    /// Nil when nothing is left to run.
    static func sanitized(_ steps: [WorkoutStep]) -> [WorkoutStep]? {
        let kept = steps.prefix(WorkoutLimits.stepsPerList).map { $0.withSafeTarget() }
        return kept.isEmpty ? nil : Array(kept)
    }

    private func withSafeTarget() -> WorkoutStep {
        var copy = self
        copy.title = WorkoutLimits.text(title)
        copy.exerciseID = exerciseID.map(WorkoutLimits.text)
        switch target {
        case .reps(let n): copy.target = .reps(n.clamped(to: WorkoutLimits.reps))
        case .seconds(let n): copy.target = .seconds(n.clamped(to: WorkoutLimits.seconds))
        case .meters(let n): copy.target = .meters(n.clamped(to: WorkoutLimits.meters))
        case .maxReps, .maxHold, .open: break
        }
        return copy
    }
}

// MARK: - Reading a workout

enum WorkoutClockText {
    /// `75` → `1:15`.
    static func text(_ seconds: Int) -> String {
        let s = Swift.max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension WorkoutTarget {
    var displayText: String {
        switch self {
        case .reps(let n): return n == 1 ? "1 rep" : "\(n) reps"
        case .maxReps: return "Max reps"
        case .seconds(let n): return WorkoutClockText.text(n)
        case .maxHold: return "Max hold"
        case .meters(let n): return "\(n) m"
        case .open: return ""
        }
    }
}

extension WorkoutIntensity {
    var displayText: String {
        switch self {
        case .goalPace: return "goal pace"
        case .paceAnchor(let minutes): return "\(minutes)-min pace"
        case .effort(let n): return "intensity \(n)/10"
        case .percentOfMax(let n): return "\(n)% of max"
        case .hrZone(let n): return "zone \(n)"
        }
    }
}

extension WorkoutRestRule {
    var displayText: String {
        switch self {
        case .fixed(let seconds): return WorkoutClockText.text(seconds)
        case .perRep(let seconds): return "\(seconds) s per rep"
        }
    }
}

extension WorkoutStep {
    var planLine: String {
        let detail = [target.displayText, intensity?.displayText].compactMap { $0 }.filter { !$0.isEmpty }
        return detail.isEmpty ? title : "\(title) — \(detail.joined(separator: " · "))"
    }
}

extension WorkoutSpec {
    /// Plain-text outline for Saved Workouts, sharing and Run Analysis.
    func planLines() -> [String] {
        blocks.flatMap { $0.planLines(indent: "") }
    }

    /// Short name for titles: "AMRAP 12:00", "EMOM 10 × 1:00", "Push-ups · max sets"…
    var headline: String {
        blocks.count == 1 ? (blocks.first?.headline ?? title) : "\(blocks.count) parts"
    }
}

extension WorkoutBlock {
    var headline: String {
        switch self {
        case .steps(let steps): return steps.count == 1 ? steps[0].title : "\(steps.count) steps"
        case .repeatRounds(let rounds, _): return "\(rounds) rounds"
        case .amrap(let cap, _): return "AMRAP \(WorkoutClockText.text(cap))"
        case .emom(let every, let rounds, _): return "EMOM \(rounds) × \(WorkoutClockText.text(every))"
        case .forTime(let rounds, let cap, _):
            return "For time · \(rounds) rounds" + (cap.map { " · cap \(WorkoutClockText.text($0))" } ?? "")
        case .ladder(let exercise, let start, let step, let end, _, _):
            return "\(exercise) ladder \(start), \(start + step), \(start + 2 * step)…" + (end.map { " to \($0)" } ?? "")
        case .maxSets(let exercise, let sets, _, _): return "\(exercise) · \(sets) max sets"
        case .setsUntilMissed(let exercise, let reps, _, _): return "\(exercise) · sets of \(reps) until missed"
        }
    }

    /// Title of the first thing the athlete does in this block.
    var firstTitle: String {
        switch self {
        case .steps(let steps), .amrap(_, let steps), .emom(_, _, let steps), .forTime(_, _, let steps):
            return steps.first?.title ?? headline
        case .repeatRounds(_, let blocks): return blocks.first?.firstTitle ?? headline
        case .ladder(let exercise, _, _, _, _, _), .maxSets(let exercise, _, _, _), .setsUntilMissed(let exercise, _, _, _):
            return exercise
        }
    }

    func planLines(indent: String) -> [String] {
        let inner = indent + "  "
        switch self {
        case .steps(let steps):
            return steps.map { indent + $0.planLine }
        case .repeatRounds(_, let blocks):
            return [indent + headline] + blocks.flatMap { $0.planLines(indent: inner) }
        case .amrap(_, let steps), .emom(_, _, let steps), .forTime(_, _, let steps):
            return [indent + headline] + steps.map { inner + $0.planLine }
        case .ladder(_, _, _, _, let rest, _):
            return [indent + headline + " · rest \(rest.displayText)"]
        case .maxSets(_, _, let rest, _), .setsUntilMissed(_, _, let rest, _):
            return [indent + headline + " · rest \(WorkoutClockText.text(rest))"]
        }
    }
}

// MARK: - Compact JSON

/// Shared coders (formatters are cached, not built per call).
enum WorkoutCoding {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()
    static let decoder = JSONDecoder()

    static func string<T: Encodable>(_ value: T) -> String? {
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func value<T: Decodable>(_ type: T.Type, from json: String?) -> T? {
        guard let data = json?.data(using: .utf8) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    /// `"r10"` → ("r", 10); `"mr"` → ("mr", nil).
    static func split(_ token: String) -> (code: String, value: Int?) {
        let code = String(token.prefix { $0.isLetter })
        let digits = token.dropFirst(code.count)
        return (code, digits.isEmpty ? nil : Int(digits))
    }
}

extension WorkoutSpec: Codable {
    private enum Keys: String, CodingKey { case v, t, g, s, b }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard try c.decode(Int.self, forKey: .v) == Self.formatVersion else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "Not workout format v2")
        }
        title = try c.decode(String.self, forKey: .t)
        // Unknown tags (from a newer Cadence) are skipped, not fatal.
        tags = (try c.decodeIfPresent([String].self, forKey: .g) ?? []).compactMap(WorkoutStyleTag.init(rawValue:))
        source = try c.decodeIfPresent(WorkoutSource.self, forKey: .s)
        blocks = try c.decode([WorkoutBlock].self, forKey: .b)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(Self.formatVersion, forKey: .v)
        try c.encode(title, forKey: .t)
        if !tags.isEmpty { try c.encode(tags.map(\.rawValue), forKey: .g) }
        try c.encodeIfPresent(source, forKey: .s)
        try c.encode(blocks, forKey: .b)
    }

    func encodedJSON() -> String? {
        WorkoutCoding.string(self)
    }

    /// Format v2 only; older saves go through `HIITWorkoutTemplate.decode(from:)`.
    static func decode(from json: String?) -> WorkoutSpec? {
        WorkoutCoding.value(WorkoutSpec.self, from: json)
    }
}

extension WorkoutSource: Codable {
    private enum Keys: String, CodingKey { case k, a }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = Kind(rawValue: try c.decode(String.self, forKey: .k)) ?? .shared
        author = try c.decodeIfPresent(String.self, forKey: .a)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(kind.rawValue, forKey: .k)
        try c.encodeIfPresent(author, forKey: .a)
    }
}

extension WorkoutStep: Codable {
    private enum Keys: String, CodingKey { case k, t, g, y, i }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = Kind(rawValue: try c.decode(String.self, forKey: .k)) ?? .exercise
        title = try c.decode(String.self, forKey: .t)
        target = WorkoutTarget(token: try c.decode(String.self, forKey: .g)) ?? .open
        intensity = try c.decodeIfPresent(String.self, forKey: .y).flatMap(WorkoutIntensity.init(token:))
        exerciseID = try c.decodeIfPresent(String.self, forKey: .i)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(kind.rawValue, forKey: .k)
        try c.encode(title, forKey: .t)
        try c.encode(target.token, forKey: .g)
        try c.encodeIfPresent(intensity?.token, forKey: .y)
        try c.encodeIfPresent(exerciseID, forKey: .i)
    }
}

extension WorkoutTarget {
    var token: String {
        switch self {
        case .reps(let n): return "r\(n)"
        case .maxReps: return "mr"
        case .seconds(let n): return "s\(n)"
        case .maxHold: return "mh"
        case .meters(let n): return "d\(n)"
        case .open: return "o"
        }
    }

    init?(token: String) {
        switch WorkoutCoding.split(token) {
        case ("r", let n?): self = .reps(n)
        case ("mr", nil): self = .maxReps
        case ("s", let n?): self = .seconds(n)
        case ("mh", nil): self = .maxHold
        case ("d", let n?): self = .meters(n)
        case ("o", nil): self = .open
        default: return nil
        }
    }
}

extension WorkoutIntensity {
    var token: String {
        switch self {
        case .effort(let n): return "e\(n)"
        case .paceAnchor(let minutes): return "a\(minutes)"
        case .goalPace: return "gp"
        case .hrZone(let n): return "h\(n)"
        case .percentOfMax(let n): return "p\(n)"
        }
    }

    init?(token: String) {
        switch WorkoutCoding.split(token) {
        case ("e", let n?): self = .effort(n)
        case ("a", let n?): self = .paceAnchor(minutes: n)
        case ("gp", nil): self = .goalPace
        case ("h", let n?): self = .hrZone(n)
        case ("p", let n?): self = .percentOfMax(n)
        default: return nil
        }
    }
}

extension WorkoutRestRule {
    var token: String {
        switch self {
        case .fixed(let seconds): return "f\(seconds)"
        case .perRep(let seconds): return "p\(seconds)"
        }
    }

    init?(token: String) {
        switch WorkoutCoding.split(token) {
        case ("f", let n?): self = .fixed(seconds: n)
        case ("p", let n?): self = .perRep(seconds: n)
        default: return nil
        }
    }
}

extension WorkoutBlock: Codable {
    /// k = kind; s = steps; b = blocks; n = rounds / sets; c = cap; e = every; x = exercise;
    /// f = first rung; d = rung step; u = last rung; r = rest; p = reps per set; i = exercise catalog id.
    private enum Keys: String, CodingKey { case k, s, b, n, c, e, x, f, d, u, r, p, i }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let kind = try c.decode(String.self, forKey: .k)
        switch kind {
        case "s": self = .steps(try c.decode([WorkoutStep].self, forKey: .s))
        case "r": self = .repeatRounds(rounds: try c.decode(Int.self, forKey: .n), blocks: try c.decode([WorkoutBlock].self, forKey: .b))
        case "a": self = .amrap(capSeconds: try c.decode(Int.self, forKey: .c), steps: try c.decode([WorkoutStep].self, forKey: .s))
        case "e":
            self = .emom(
                everySeconds: try c.decode(Int.self, forKey: .e),
                rounds: try c.decode(Int.self, forKey: .n),
                steps: try c.decode([WorkoutStep].self, forKey: .s)
            )
        case "f":
            self = .forTime(
                rounds: try c.decode(Int.self, forKey: .n),
                capSeconds: try c.decodeIfPresent(Int.self, forKey: .c),
                steps: try c.decode([WorkoutStep].self, forKey: .s)
            )
        case "l": self = try Self.decodeLadder(c)
        case "m", "u": self = try Self.decodeSets(kind: kind, c)
        default:
            throw DecodingError.dataCorruptedError(forKey: .k, in: c, debugDescription: "Unknown block \(kind)")
        }
    }

    private static func decodeLadder(_ c: KeyedDecodingContainer<Keys>) throws -> WorkoutBlock {
        let rest = WorkoutRestRule(token: try c.decode(String.self, forKey: .r)) ?? .fixed(seconds: 60)
        return .ladder(
            exercise: try c.decode(String.self, forKey: .x),
            start: try c.decode(Int.self, forKey: .f),
            step: try c.decode(Int.self, forKey: .d),
            end: try c.decodeIfPresent(Int.self, forKey: .u),
            rest: rest,
            exerciseID: try c.decodeIfPresent(String.self, forKey: .i)
        )
    }

    private static func decodeSets(kind: String, _ c: KeyedDecodingContainer<Keys>) throws -> WorkoutBlock {
        let exercise = try c.decode(String.self, forKey: .x)
        let rest = try c.decode(Int.self, forKey: .r)
        let id = try c.decodeIfPresent(String.self, forKey: .i)
        if kind == "m" {
            return .maxSets(exercise: exercise, sets: try c.decode(Int.self, forKey: .n), restSeconds: rest, exerciseID: id)
        }
        return .setsUntilMissed(exercise: exercise, reps: try c.decode(Int.self, forKey: .p), restSeconds: rest, exerciseID: id)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .steps(let steps):
            try c.encode("s", forKey: .k)
            try c.encode(steps, forKey: .s)
        case .repeatRounds(let rounds, let blocks):
            try c.encode("r", forKey: .k)
            try c.encode(rounds, forKey: .n)
            try c.encode(blocks, forKey: .b)
        case .amrap(let cap, let steps):
            try c.encode("a", forKey: .k)
            try c.encode(cap, forKey: .c)
            try c.encode(steps, forKey: .s)
        case .emom(let every, let rounds, let steps):
            try c.encode("e", forKey: .k)
            try c.encode(every, forKey: .e)
            try c.encode(rounds, forKey: .n)
            try c.encode(steps, forKey: .s)
        case .forTime(let rounds, let cap, let steps):
            try c.encode("f", forKey: .k)
            try c.encode(rounds, forKey: .n)
            try c.encodeIfPresent(cap, forKey: .c)
            try c.encode(steps, forKey: .s)
        case .ladder, .maxSets, .setsUntilMissed:
            try encodeSetBlock(into: &c)
        }
    }

    private func encodeSetBlock(into c: inout KeyedEncodingContainer<Keys>) throws {
        switch self {
        case .ladder(let exercise, let start, let step, let end, let rest, let id):
            try c.encode("l", forKey: .k)
            try c.encode(start, forKey: .f)
            try c.encode(step, forKey: .d)
            try c.encodeIfPresent(end, forKey: .u)
            try c.encode(rest.token, forKey: .r)
            try c.encode(exercise, forKey: .x)
            try c.encodeIfPresent(id, forKey: .i)
        case .maxSets(let exercise, let sets, let rest, let id):
            try c.encode("m", forKey: .k)
            try c.encode(sets, forKey: .n)
            try c.encode(rest, forKey: .r)
            try c.encode(exercise, forKey: .x)
            try c.encodeIfPresent(id, forKey: .i)
        case .setsUntilMissed(let exercise, let reps, let rest, let id):
            try c.encode("u", forKey: .k)
            try c.encode(reps, forKey: .p)
            try c.encode(rest, forKey: .r)
            try c.encode(exercise, forKey: .x)
            try c.encodeIfPresent(id, forKey: .i)
        case .steps, .repeatRounds, .amrap, .emom, .forTime:
            break
        }
    }
}
