import Foundation

// MARK: - Heat horizon lane
//
// How close a runner is to a heat-illness event, judged against their own history: the heat
// they are used to and adapted to, when they usually run, how their body responded today, and
// what the last few days looked like. One hard hot run is enough to raise it; heat-illness events
// happen within a single bout, so this lane never waits for a trend.
//
// The factors are recognised heat-illness risk factors (NATA 2015 and ACSM 2023 statements,
// TB MED 507, NWS heat index bands); how they are combined is a rule, not a validated
// prediction. No heat-illness outcomes were used to set it. Not a diagnosis.

enum HeatHorizonLevel: Int, Codable, CaseIterable, Comparable {
    case clear = 0
    case headsUp
    case strain
    case high

    static func < (lhs: HeatHorizonLevel, rhs: HeatHorizonLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    var label: String {
        switch self {
        case .clear: return "Clear"
        case .headsUp: return "Heads-up"
        case .strain: return "Strain"
        case .high: return "High"
        }
    }
}

enum HeatHorizonFactor: String, Codable, CaseIterable {
    // Conditions, against the runner's own habit and adaptation
    case hotterThanHabit
    case notHeatAdapted
    case sunOutsideHabit
    case longerOrFasterThanUsual
    case dangerHeat
    // Body
    case harderThanUsual
    case muchHarderThanUsual
    case maxBreathOrCramping
    case heartRateDrift
    case restingHeartRateUp
    // Check-in answers (ExertionCheckIn)
    case warningSigns
    case severeMuscleSigns
    case emergencySigns
    // Recent days
    case recentHeatStrain
    case notSettling

    var label: String { Self.labels[self] ?? rawValue }

    private static let labels: [HeatHorizonFactor: String] = [
        .hotterThanHabit: "Hotter than you're used to",
        .notHeatAdapted: "Not heat-adapted yet",
        .sunOutsideHabit: "Sun you don't usually run in",
        .longerOrFasterThanUsual: "Longer or faster than usual",
        .dangerHeat: "Dangerous heat",
        .harderThanUsual: "Harder than usual for this run",
        .muchHarderThanUsual: "Much harder than usual",
        .maxBreathOrCramping: "Max breathing or cramping",
        .heartRateDrift: "Heart rate climbed during the run",
        .restingHeartRateUp: "Resting heart rate up",
        .warningSigns: "Warning signs reported",
        .severeMuscleSigns: "Severe muscle pain or dark urine",
        .emergencySigns: "Emergency signs reported",
        .recentHeatStrain: "Heat strain in the last 3 days",
        .notSettling: "Not settling into the heat",
    ]

    /// Body factors are today's response; the rest raise how far that response matters.
    var isBodyResponse: Bool {
        switch self {
        case .harderThanUsual, .muchHarderThanUsual, .maxBreathOrCramping, .heartRateDrift,
             .warningSigns, .severeMuscleSigns, .emergencySigns:
            return true
        default:
            return false
        }
    }

    /// Symptoms the runner reported carry more weight than what the model inferred.
    var bodyWeight: Int {
        switch self {
        case .warningSigns, .severeMuscleSigns: return 2
        default: return isBodyResponse ? 1 : 0
        }
    }
}

struct HeatHorizonAssessment: Codable, Equatable {
    var level: HeatHorizonLevel = .clear
    var factors: [HeatHorizonFactor] = []
    /// Today's conditions reached the heat gate (feels-like 80 °F, or 75 °F outside the runner's habit).
    var exposed = false
    var isPreRun = false

    var factorLine: String { factors.map(\.label).joined(separator: " · ") }

    var note: String? {
        switch (level, isPreRun) {
        case (.clear, _): return nil
        case (.headsUp, false): return "Conditions were tougher than you're adapted to. Ease into the heat over the next week or two."
        case (.strain, _): return "Your body worked harder than usual in the heat. Cool down, drink, and keep the next run easy."
        case (.high, false): return "Strong heat strain for you today. Stop and get cool if you feel dizzy, sick or confused."
        case (.headsUp, true): return "Today's heat is more than you're adapted to. Go easier and shorter than usual."
        case (.high, true): return "High heat risk for you today. Pick a cooler time, go indoors, or keep it very easy."
        }
    }
}

struct HeatHorizonSettings: Equatable {
    var heatF = 80.0                 // NWS "caution" starts at a heat index of 80 °F
    var outsideHabitF = 75.0         // below this, sun or habit alone does not open the lane
    var dangerF = 103.0              // NWS "danger"
    var habitMarginF = 5.0
    var habitWindowDays = 30.0
    var minHabitRuns = 5
    var adaptationWindowDays = 14.0
    var adaptedRuns = 6              // heat runs (≥ 80 °F, ≥ 15 min) in the window
    var minHeatRunMinutes = 15.0
    var sunUV = 6                    // UV index "high"
    var middayHours = 10..<16
    var sunHabitShare = 0.25
    var longerFactor = 1.5
    var fasterFraction = 0.08
    var residualSigma = 2.0
    var residualFloor = 8.0
    var muchHarderSigma = 4.0
    var muchHarderFloor = 16.0
    var minTrackARuns = 10
    var coldStartRatingMean = 13.0 / 3.0
    var restingUpBPM = 5.0
    var minRestingValues = 7
    var driftFraction = 0.10
    var recentStrainHours = 72.0
    var settlingWindowDays = 21.0

    static let standard = HeatHorizonSettings()
}

/// What the heat lane remembers about earlier runs. Lists are bounded by time or count.
struct HeatMemory: Codable, Equatable {
    struct Run: Codable, Equatable {
        var date: Date
        var feelsLikeF: Double?
        var sunExposed: Bool
        var durationSeconds: Double
        var strained: Bool
        /// The heat gate was open (80 °F, or warm and outside the runner's habit).
        var exposed: Bool
    }
    struct Dated: Codable, Equatable {
        var date: Date
        var value: Double
    }
    var runs: [Run] = []
    var resting: [Dated] = []
    var breath: [Int] = []
    var fatigue: [Int] = []
    var durations: [Double] = []
}

/// Today's run as the heat lane sees it.
struct HeatToday: Equatable {
    var date: Date
    var feelsLikeF: Double?
    var uvIndex: Int?
    var isDaylight: Bool?
    var durationSeconds: Double
    var paceVsUsual: Double?          // usual pace ÷ today's pace (above 1 = faster than usual)
    var breath: Int?
    var fatigue: Int?
    var ratingsMean: Double?
    var residual: Double?
    var sigma: Double?
    var trackARuns = 0
    var heartRateDrift: Double?
    var restingHeartRateBPM: Double?
    var isRecovery = false
    var easyRunFeltHard = false
    /// Check-in answers (empty when not asked or none ticked).
    var symptoms: Set<CheckInSymptom> = []
}

enum HeatHorizonModel {

    // MARK: Assess

    static func assess(_ t: HeatToday, memory: HeatMemory, settings s: HeatHorizonSettings = .standard) -> HeatHorizonAssessment {
        var factors = conditionFactors(date: t.date, feelsLikeF: t.feelsLikeF, uvIndex: t.uvIndex, isDaylight: t.isDaylight, memory: memory, settings: s)
        if longerOrFaster(t, memory: memory, settings: s) { factors.insert(.longerOrFasterThanUsual) }
        if restingUp(t, memory: memory, settings: s) { factors.insert(.restingHeartRateUp) }
        factors.formUnion(bodyFactors(t, memory: memory, settings: s))
        if recentStrain(before: t.date, memory: memory, settings: s) { factors.insert(.recentHeatStrain) }
        if factors.contains(where: \.isBodyResponse), previousHotRunsStrained(before: t.date, memory: memory, settings: s) {
            factors.insert(.notSettling)
        }
        let exposed = isExposed(feelsLikeF: t.feelsLikeF, factors: factors, settings: s)
        let shown = exposed ? factors : []
        return HeatHorizonAssessment(level: level(exposed: exposed, factors: shown), factors: ordered(shown), exposed: exposed)
    }

    /// Before a run: conditions and recent days only (no body response yet).
    static func preRun(
        date: Date,
        feelsLikeF: Double?,
        uvIndex: Int?,
        isDaylight: Bool?,
        memory: HeatMemory,
        settings s: HeatHorizonSettings = .standard
    ) -> HeatHorizonAssessment {
        var factors = conditionFactors(date: date, feelsLikeF: feelsLikeF, uvIndex: uvIndex, isDaylight: isDaylight, memory: memory, settings: s)
        if recentStrain(before: date, memory: memory, settings: s) { factors.insert(.recentHeatStrain) }
        if previousHotRunsStrained(before: date, memory: memory, settings: s) { factors.insert(.notSettling) }
        let exposed = isExposed(feelsLikeF: feelsLikeF, factors: factors, settings: s)
        let shown = exposed ? factors : []
        let points = conditionPoints(shown)
        let level: HeatHorizonLevel = !exposed || points == 0 ? .clear : (points >= 3 ? .high : .headsUp)
        return HeatHorizonAssessment(level: level, factors: ordered(shown), exposed: exposed, isPreRun: true)
    }

    /// The combination rule. Body factors show today's response
    /// (reported warning signs count 2); condition factors count 1 (dangerous heat 2) and
    /// recent-days factors 2. Reported emergency signs are always High.
    static func level(exposed: Bool, factors: Set<HeatHorizonFactor>) -> HeatHorizonLevel {
        guard exposed else { return .clear }
        if factors.contains(.emergencySigns) { return .high }
        let body = factors.map(\.bodyWeight).reduce(0, +)
        let points = conditionPoints(factors)
        if body == 0 { return points > 0 ? .headsUp : .clear }
        if factors.contains(.notSettling) || points + body >= 3 { return .high }
        return .strain
    }

    private static func conditionPoints(_ f: Set<HeatHorizonFactor>) -> Int {
        let single: [HeatHorizonFactor] = [.hotterThanHabit, .notHeatAdapted, .sunOutsideHabit, .longerOrFasterThanUsual, .restingHeartRateUp]
        var points = single.filter(f.contains).count
        if f.contains(.dangerHeat) { points += 2 }
        if f.contains(.recentHeatStrain) { points += 2 }
        if f.contains(.notSettling) { points += 2 }
        return points
    }

    private static func ordered(_ f: Set<HeatHorizonFactor>) -> [HeatHorizonFactor] {
        HeatHorizonFactor.allCases.filter(f.contains)
    }

    private static func isExposed(feelsLikeF: Double?, factors: Set<HeatHorizonFactor>, settings s: HeatHorizonSettings) -> Bool {
        // Exertional heat illness happens year-round, even in cool weather (APHC fact sheet).
        if factors.contains(.emergencySigns) { return true }
        guard let f = feelsLikeF else { return false }
        if f >= s.heatF { return true }
        return f >= s.outsideHabitF && (factors.contains(.hotterThanHabit) || factors.contains(.sunOutsideHabit))
    }

    // MARK: Conditions

    private static func conditionFactors(
        date: Date,
        feelsLikeF: Double?,
        uvIndex: Int?,
        isDaylight: Bool?,
        memory: HeatMemory,
        settings s: HeatHorizonSettings
    ) -> Set<HeatHorizonFactor> {
        var out: Set<HeatHorizonFactor> = []
        guard let f = feelsLikeF else { return out }
        if f >= s.dangerF { out.insert(.dangerHeat) }
        if f >= s.heatF && !isAdapted(memory: memory, at: date, settings: s) { out.insert(.notHeatAdapted) }
        if hotterThanHabit(feelsLikeF: f, memory: memory, at: date, settings: s) { out.insert(.hotterThanHabit) }
        if f >= s.outsideHabitF, sunExposed(date: date, uvIndex: uvIndex, isDaylight: isDaylight, settings: s),
           let share = sunShare(memory: memory, at: date, settings: s), share < s.sunHabitShare {
            out.insert(.sunOutsideHabit)
        }
        return out
    }

    /// Heat runs (≥ 80 °F for ≥ 15 min) in the last two weeks. Acclimatisation builds over about
    /// 10–14 days of exposure and fades within a few weeks without it.
    static func isAdapted(memory: HeatMemory, at date: Date, settings s: HeatHorizonSettings = .standard) -> Bool {
        let from = date.addingTimeInterval(-s.adaptationWindowDays * 86_400)
        let heatRuns = memory.runs.filter {
            $0.date >= from && $0.date < date && ($0.feelsLikeF ?? 0) >= s.heatF && $0.durationSeconds >= s.minHeatRunMinutes * 60
        }
        return heatRuns.count >= s.adaptedRuns
    }

    /// Feels-like well above the 90th percentile of this runner's last 30 days.
    static func hotterThanHabit(feelsLikeF f: Double, memory: HeatMemory, at date: Date, settings s: HeatHorizonSettings = .standard) -> Bool {
        guard f >= s.outsideHabitF else { return false }
        let from = date.addingTimeInterval(-s.habitWindowDays * 86_400)
        let temps = memory.runs.filter { $0.date >= from && $0.date < date }.compactMap(\.feelsLikeF).sorted()
        guard temps.count >= s.minHabitRuns else { return false }
        let p90 = temps[min(temps.count - 1, Int((Double(temps.count) * 0.9).rounded(.up)) - 1)]
        return f >= p90 + s.habitMarginF
    }

    /// Warm conditions (75 °F or more) hotter or sunnier than this runner's habit.
    static func outsideHabit(
        feelsLikeF f: Double,
        uvIndex: Int?,
        isDaylight: Bool?,
        date: Date,
        memory: HeatMemory,
        settings s: HeatHorizonSettings = .standard
    ) -> Bool {
        guard f >= s.outsideHabitF else { return false }
        if hotterThanHabit(feelsLikeF: f, memory: memory, at: date, settings: s) { return true }
        guard sunExposed(date: date, uvIndex: uvIndex, isDaylight: isDaylight, settings: s),
              let share = sunShare(memory: memory, at: date, settings: s) else { return false }
        return share < s.sunHabitShare
    }

    static func sunExposed(date: Date, uvIndex: Int?, isDaylight: Bool?, settings s: HeatHorizonSettings = .standard) -> Bool {
        if let uv = uvIndex { return uv >= s.sunUV }
        let hour = Calendar.current.component(.hour, from: date)
        return (isDaylight ?? true) && s.middayHours.contains(hour)
    }

    private static func sunShare(memory: HeatMemory, at date: Date, settings s: HeatHorizonSettings) -> Double? {
        let from = date.addingTimeInterval(-s.habitWindowDays * 86_400)
        let recent = memory.runs.filter { $0.date >= from && $0.date < date }
        guard recent.count >= s.minHabitRuns else { return nil }
        // Only sun runs handled without strain make the sun part of the habit.
        return Double(recent.filter { $0.sunExposed && !$0.strained }.count) / Double(recent.count)
    }

    private static func longerOrFaster(_ t: HeatToday, memory: HeatMemory, settings s: HeatHorizonSettings) -> Bool {
        guard (t.feelsLikeF ?? 0) >= s.heatF else { return false }
        if let ratio = t.paceVsUsual, ratio >= 1 + s.fasterFraction { return true }
        guard memory.durations.count >= s.minHabitRuns else { return false }
        let usual = memory.durations.sorted()[memory.durations.count / 2]
        return t.durationSeconds >= s.longerFactor * usual
    }

    // MARK: Body

    private static func bodyFactors(_ t: HeatToday, memory: HeatMemory, settings s: HeatHorizonSettings) -> Set<HeatHorizonFactor> {
        var out: Set<HeatHorizonFactor> = []
        if harderThanUsual(t, settings: s) { out.insert(.harderThanUsual) }
        if !t.isRecovery, t.trackARuns >= s.minTrackARuns, let r = t.residual, let sigma = t.sigma,
           r >= max(s.muchHarderSigma * sigma, s.muchHarderFloor) {
            out.insert(.muchHarderThanUsual)
        }
        if nonHabitualMax(t.breath, habit: memory.breath) || nonHabitualMax(t.fatigue, habit: memory.fatigue) {
            out.insert(.maxBreathOrCramping)
        }
        if let drift = t.heartRateDrift, drift >= s.driftFraction { out.insert(.heartRateDrift) }
        if t.symptoms.contains(where: { $0.severity == .warning }) { out.insert(.warningSigns) }
        if t.symptoms.contains(where: { $0.severity == .urgent }) { out.insert(.severeMuscleSigns) }
        if t.symptoms.contains(where: { $0.severity == .emergency }) { out.insert(.emergencySigns) }
        return out
    }

    private static func harderThanUsual(_ t: HeatToday, settings s: HeatHorizonSettings) -> Bool {
        if t.easyRunFeltHard { return true }
        if !t.isRecovery, t.trackARuns >= s.minTrackARuns, let r = t.residual, let sigma = t.sigma {
            return r >= max(s.residualSigma * sigma, s.residualFloor)
        }
        // Too few comparable runs yet: near-maximal ratings stand in.
        return (t.ratingsMean ?? 0) >= s.coldStartRatingMean
    }

    /// A 5 counts only when it is above this runner's habit (a habitual 5-rater says nothing new).
    static func nonHabitualMax(_ rating: Int?, habit: [Int]) -> Bool {
        guard rating == 5 else { return false }
        guard habit.count >= 5 else { return true }
        return habit.sorted()[habit.count / 2] <= 3
    }

    private static func restingUp(_ t: HeatToday, memory: HeatMemory, settings s: HeatHorizonSettings) -> Bool {
        guard let today = t.restingHeartRateBPM else { return false }
        let from = t.date.addingTimeInterval(-s.habitWindowDays * 86_400)
        let values = memory.resting.filter { $0.date >= from && $0.date < t.date }.map(\.value).sorted()
        guard values.count >= s.minRestingValues else { return false }
        return today >= values[values.count / 2] + s.restingUpBPM
    }

    // MARK: Recent days

    private static func recentStrain(before date: Date, memory: HeatMemory, settings s: HeatHorizonSettings) -> Bool {
        let from = date.addingTimeInterval(-s.recentStrainHours * 3600)
        return memory.runs.contains { $0.date >= from && $0.date < date && $0.strained }
    }

    /// The previous two heat-exposed runs (within three weeks) were both strained.
    private static func previousHotRunsStrained(before date: Date, memory: HeatMemory, settings s: HeatHorizonSettings) -> Bool {
        let from = date.addingTimeInterval(-s.settlingWindowDays * 86_400)
        let hot = memory.runs.filter { $0.date >= from && $0.date < date && $0.exposed }
        guard hot.count >= 2 else { return false }
        return hot.suffix(2).allSatisfy(\.strained)
    }

    // MARK: Memory

    /// Records a run after it has been assessed. Unrated runs still count as heat exposure.
    static func remember(
        _ t: HeatToday,
        assessment: HeatHorizonAssessment?,
        in memory: inout HeatMemory,
        settings s: HeatHorizonSettings = .standard
    ) {
        let strained = (assessment?.level ?? .clear) >= .strain
        let sun = sunExposed(date: t.date, uvIndex: t.uvIndex, isDaylight: t.isDaylight, settings: s)
        let exposed = assessment?.exposed ?? ((t.feelsLikeF ?? 0) >= s.heatF)
        memory.runs.append(HeatMemory.Run(date: t.date, feelsLikeF: t.feelsLikeF, sunExposed: sun,
                                          durationSeconds: t.durationSeconds, strained: strained, exposed: exposed))
        let keepFrom = t.date.addingTimeInterval(-max(s.habitWindowDays, s.settlingWindowDays) * 86_400)
        memory.runs.removeAll { $0.date < keepFrom }
        if let rest = t.restingHeartRateBPM {
            memory.resting.append(HeatMemory.Dated(date: t.date, value: rest))
            memory.resting.removeAll { $0.date < t.date.addingTimeInterval(-s.habitWindowDays * 86_400) }
        }
        if !t.isRecovery {
            if let b = t.breath { memory.breath = Array((memory.breath + [b]).suffix(20)) }
            if let f = t.fatigue { memory.fatigue = Array((memory.fatigue + [f]).suffix(20)) }
        }
        if t.durationSeconds > 0 { memory.durations = Array((memory.durations + [t.durationSeconds]).suffix(12)) }
    }
}
