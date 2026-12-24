import Foundation

/// What the workout builder is asked for, for one workout. Phase 4's plan
/// engine fills the same request for each session it schedules. Pure Foundation.
struct WorkoutRequest: Equatable, Codable {
    static let minuteRange = 15...90

    /// Liked styles, in the order picked. Each new seed moves to the next style's turn (`sessionStyle`).
    var styles: [WorkoutStylePick] = [WorkoutStylePick(style: .calisthenics)]
    /// The style the user picked for this session; nil = whose turn it is.
    var session: WorkoutSessionStyle?
    var format: WorkoutFormatChoice = .auto
    var minutes = 30
    var focus: WorkoutFocus = .fullBody
    var level: WorkoutLevel = .regular
    var equipment: WorkoutEquipment = []
    var noJumping = false
    /// Latest max per catalog id (reps, or seconds for holds), at most 6 weeks old. Missing maxes aren't guessed:
    /// those moves are sized by level instead.
    var maxes: [String: Int] = [:]
    /// Picks the style's turn and everything after it: the same request and seed always build the same workout.
    var seed: UInt64 = 0

    /// What's kept between visits: the choices, not the seed or the maxes.
    private enum CodingKeys: String, CodingKey {
        case styles, session, format, minutes, focus, level, equipment, noJumping
    }
}

struct WorkoutStylePick: Equatable, Codable {
    var style: WorkoutSessionStyle
    /// Every second time around instead of every time (the spec's "occasional").
    var occasional = false
}

extension WorkoutRequest {
    /// The style this workout is: the one picked for the session, else the seed's turn in the rotation.
    var sessionStyle: WorkoutSessionStyle {
        if let session { return session }
        let turns = Self.rotation(styles)
        return turns[Int(seed % UInt64(turns.count))]
    }

    /// Regular styles every time around, occasional ones every second time: calisthenics, fartlek and laps with an
    /// occasional long run go calisthenics, fartlek, laps, long run, calisthenics, fartlek, laps, then repeat.
    static func rotation(_ picks: [WorkoutStylePick]) -> [WorkoutSessionStyle] {
        let regular = picks.filter { !$0.occasional }.map(\.style)
        let occasional = picks.filter(\.occasional).map(\.style)
        guard !regular.isEmpty else { return occasional.isEmpty ? [.calisthenics] : occasional }
        return occasional.isEmpty ? regular : regular + occasional + regular
    }

    var likesRunning: Bool { styles.contains { $0.style.isRun } }
    var likesCalisthenics: Bool { styles.contains { $0.style == .calisthenics } }

    /// The builder's style chip: off → on → occasional → off. The last style left stays on, and a style taken out
    /// stops being the session's pick.
    mutating func cycleStyle(_ style: WorkoutSessionStyle) {
        guard let index = styles.firstIndex(where: { $0.style == style }) else {
            styles.append(WorkoutStylePick(style: style))
            return
        }
        if !styles[index].occasional {
            if styles.count > 1 { styles[index].occasional = true }
            return
        }
        styles.remove(at: index)
        if session == style { session = nil }
    }

    /// Today's first seed: the rotation moves on one style a day, and reopening the builder the same day shows the same
    /// workout.
    static func daySeed(for date: Date) -> UInt64 {
        UInt64(max(0, Int(date.timeIntervalSinceReferenceDate / 86_400)))
    }

    /// The choices as JSON, for the builder to keep between visits.
    var storedJSON: String? { WorkoutCoding.string(self) }

    static func stored(_ json: String) -> WorkoutRequest? {
        WorkoutCoding.value(WorkoutRequest.self, from: json)
    }
}

enum WorkoutSessionStyle: String, CaseIterable, Codable, Identifiable {
    case calisthenics, intervals, fartlek, lap, tempo, hills, longRun

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .calisthenics: return "Calisthenics"
        case .intervals: return "Intervals"
        case .fartlek: return "Fartlek"
        case .lap: return "Laps"
        case .tempo: return "Tempo"
        case .hills: return "Hills"
        case .longRun: return "Long Run"
        }
    }

    var isRun: Bool { self != .calisthenics }

    var tags: [WorkoutStyleTag] {
        switch self {
        case .calisthenics: return [.hiit, .calisthenics]
        case .intervals: return [.hiit, .intervals]
        case .fartlek: return [.fartlek]
        case .lap: return [.lap]
        case .tempo: return [.tempo]
        case .hills: return [.hills]
        case .longRun: return [.long]
        }
    }
}

/// The calisthenics main set's shape. Run sessions have shapes of their own.
enum WorkoutFormatChoice: String, CaseIterable, Codable, Identifiable {
    case auto, rounds, amrap, emom, forTime, ladder, maxSets

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .rounds: return "Rounds"
        case .amrap: return "AMRAP"
        case .emom: return "EMOM"
        case .forTime: return "For Time"
        case .ladder: return "Ladder"
        case .maxSets: return "Max Sets"
        }
    }

    /// What Auto picks from. Max sets are test-prep work, so they're only built when picked.
    static let autoChoices: [WorkoutFormatChoice] = [.amrap, .emom, .forTime, .rounds, .ladder]
}

enum WorkoutFocus: String, CaseIterable, Codable, Identifiable {
    case fullBody, upper, lower, core, cardio, speed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fullBody: return "Full Body"
        case .upper: return "Upper Body"
        case .lower: return "Lower Body"
        case .core: return "Core"
        case .cardio: return "Cardio"
        case .speed: return "Speed"
        }
    }

    /// "Full-Body HIIT · AMRAP 20".
    var titleWord: String {
        switch self {
        case .fullBody: return "Full-Body"
        case .upper: return "Upper-Body"
        case .lower: return "Lower-Body"
        case .core, .cardio, .speed: return displayName
        }
    }

    /// Movement patterns in the order a block fills them (rotate push, pull, squat, lunge or hinge, core,
    /// plyometric and cardio). The focus's main patterns come first, then its extras in seeded order; the list
    /// repeats so a long session can take a second move from a pattern. Speed leans on plyometric and single-leg work,
    /// which improves running economy (Balsalobre-Fernández 2016; Saunders 2006).
    func families(using random: inout WorkoutRandom) -> [ExerciseFamily] {
        let order = mainFamilies + random.shuffled(extraFamilies)
        return order + order
    }

    private var mainFamilies: [ExerciseFamily] {
        switch self {
        case .fullBody: return [.push, .squat, .core, .cardio]
        case .upper: return [.push, .pull, .core, .push]
        case .lower: return [.squat, .lunge, .hinge, .plyo]
        case .core: return [.core, .push, .core, .cardio]
        case .cardio: return [.cardio, .squat, .push, .plyo]
        case .speed: return [.plyo, .lunge, .core, .hinge]
        }
    }

    private var extraFamilies: [ExerciseFamily] {
        switch self {
        case .fullBody: return [.pull, .lunge, .hinge, .plyo]
        case .upper: return [.pull, .cardio, .core]
        case .lower: return [.core, .squat, .lunge, .cardio]
        case .core: return [.core, .hinge, .pull]
        case .cardio: return [.core, .lunge, .cardio, .pull]
        case .speed: return [.plyo, .cardio, .squat, .core]
        }
    }
}

/// Picked by the athlete until the athlete snapshot can tell.
enum WorkoutLevel: String, CaseIterable, Codable, Identifiable {
    case new, regular, advanced

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .new: return "New"
        case .regular: return "Regular"
        case .advanced: return "Advanced"
        }
    }

    /// Share of a catalog base, in percent, for reps and for holds.
    var repPercent: Int { [60, 100, 140][index] }
    var holdPercent: Int { [70, 100, 150][index] }
    /// Circuit work and rest, seconds.
    var workRest: (work: Int, rest: Int) { [(30, 30), (40, 20), (45, 15)][index] }
    var maxSets: Int { [3, 4, 5][index] }
    /// Jumping moves allowed in one block (jumping volume is capped for new users).
    var jumpLimit: Int { [1, 2, 3][index] }
    /// Longest continuous tempo, seconds.
    var longestTempo: Int { [900, 1500, 1800][index] }
    /// Catalog tiers to pick from: easier variants and standard moves for a new athlete, standard for regular,
    /// standard and harder variants for advanced. The Easier and Harder buttons reach the rest.
    var tiers: ClosedRange<Int> { [0...1, 1...1, 1...2][index] }

    private var index: Int {
        switch self {
        case .new: return 0
        case .regular: return 1
        case .advanced: return 2
        }
    }
}

/// SplitMix64 (Steele, Lea & Flood 2014), written out so a stored seed rebuilds the same workout on any device and
/// Swift version: the standard library's `random(in:using:)` and `shuffled(using:)` don't promise a fixed algorithm.
struct WorkoutRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0..<n, or 0 when n ≤ 1 (without drawing). The modulo bias is negligible for the small n used here.
    mutating func below(_ n: Int) -> Int {
        n <= 1 ? 0 : Int(next() % UInt64(n))
    }

    mutating func chance(_ percent: Int) -> Bool {
        below(100) < percent
    }

    mutating func pick<T>(_ items: [T]) -> T? {
        items.isEmpty ? nil : items[below(items.count)]
    }

    /// Fisher–Yates.
    mutating func shuffled<T>(_ items: [T]) -> [T] {
        var copy = items
        var index = copy.count - 1
        while index > 0 {
            copy.swapAt(index, below(index + 1))
            index -= 1
        }
        return copy
    }
}
