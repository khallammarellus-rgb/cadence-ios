import Foundation

// MARK: - Overtraining lane (Track A strain trend + Track B output trend)
//
// Compares each run with the runner's own earlier runs, never with a population reference.
// Track A: cost (ratings + heart rate) against what this person's earlier runs predict for the
// same output (pace + distance) and heat. A one-sided CUSUM looks for a sustained rise; one hard
// run cannot trip it. Track B: output drifting below the person's own recent output.
//
// Only "in-band" runs enter either track: runs in conditions the person is used to and adapted
// to, with measured heart rate, logged as Training. Hot runs the person is not adapted to go to the
// heat horizon lane instead (HeatHorizonModel), so a heatwave cannot read as overtraining.
//
// Settings are simulation-tuned starting points, not validated medical cutoffs.

struct StrainSettings: Equatable {
    var lambda = 0.25              // EWMA recency weight
    var kSigma = 0.5               // CUSUM slack (σ units)
    var hSigma = 5.0               // CUSUM decision limit (σ units)
    var shrinkN0 = 10.0            // sessions of trust in the prior coefficients
    var minFitSessions = 5         // earlier Track A runs before the personal fit is used
    var sigmaFloor = 2.0
    var initialVariance = 16.0     // σ ≈ 4 before any history
    var priorB = 0.5               // cost per output point
    var priorC = 10.0              // cost per unit of heat multiplier
    var maxC = 40.0                // learned heat slope is capped here
    var minHotRunsForC = 5         // in-band runs with M ≥ hotM before the heat slope is learned
    var minHeatSpread = 0.05       // SD of M needed to learn the heat slope
    var hotM = 1.12
    var recentreSessions = 5       // personal intercept = mean of the first N Track A runs
    var provisionalSessions = 22   // logged Training runs before a pattern shows; detectors restart here
    var minTrendRunsToShow = 10    // …and at least this many runs in the trend
    var watchFraction = 0.5        // Watch when the CUSUM sits above this share of the limit…
    var watchRepeats = 1           // …on this many Track A runs in a row (flag early, miss less)
    /// The symptom check-in's steady-rise ask still waits for this many trend runs in a row, so
    /// showing Watch earlier doesn't mean asking more often after runs.
    var checkInRepeats = 2
    /// With low HRV or short sleep (RecoverySignals), Watch shows from this share of the limit.
    var recoveryWatchFraction = 0.25
    var unusualSigma = 2.5         // one-run "harder than usual" note
    var unusualFloor = 10.0
    var trackBHold = 8             // Track B runs before a performance dip can show
    var trackBMarginSD = 0.7
    var trackBReferenceWindow = 10
    var trackBSpreadWindow = 20
    var trackBHistoryWindow = 30   // older outputs give the slower "usual output" for pattern wording
    var patternOutputMarginSD = 0.5
    var referenceRuns = 30         // usual pace and distance = upper median of this many recent runs

    static let standard = StrainSettings()
}

/// Legacy names still read by organizer views.
enum CompoundingStrainConstants {
    static let ewmaLambda = StrainSettings.standard.lambda
    static let minSigma = StrainSettings.standard.sigmaFloor
}

// MARK: - Tiers (code names; UI uses plain language only)

enum StrainTierA: String, Codable, CaseIterable {
    case normal
    case rest      // legacy: z-rule tier from the first engine, no longer produced
    case watch
    case safety
}

enum StrainTierB: String, Codable, CaseIterable {
    case normal
    case belowPersonal
    case belowBoth  // legacy
}

/// Combined display tier for the individual (highest severity wins).
enum CombinedStrainTier: String, Codable, CaseIterable {
    case normal
    case performance   // Track B: output lower than usual, effort pattern intact
    case rest          // legacy logs only (first engine's z rule); shown like watch
    case watch         // early, repeated evidence of a rise
    case safety        // sustained rise ("Risk")

    var sortSeverity: Int {
        switch self {
        case .normal: 0
        case .performance: 1
        case .rest, .watch: 2
        case .safety: 3
        }
    }
}

enum OvertrainingPattern: String, Codable, CaseIterable {
    case sameRunsHarder        // same kind of runs, higher effort
    case easierRunsStillHard   // lighter runs, effort not coming down with them
    case easyRunsFeltHard      // recovery runs rated well above the person's usual easy runs
}

enum StrainSignature: String, Codable, CaseIterable {
    case feelsHarderHeartRateNot   // ratings up, heart rate flat or down
    case heartRateHigher           // heart rate up for the same output
}

// MARK: - Running regression sums (walk-forward: built from earlier runs only)

struct RegressionSums: Codable, Equatable {
    var n = 0.0, sx = 0.0, sm = 0.0, sxx = 0.0, sxm = 0.0, smm = 0.0, sy = 0.0, sxy = 0.0, smy = 0.0

    mutating func add(x: Double, m: Double, y: Double) {
        n += 1; sx += x; sm += m; sxx += x * x; sxm += x * m; smm += m * m
        sy += y; sxy += x * y; smy += m * y
    }

    var heatSpread: Double {
        guard n > 1 else { return 0 }
        return sqrt(max(0, (smm - sm * sm / n) / (n - 1)))
    }

    var outputSpread: Double {
        guard n > 1 else { return 0 }
        return sqrt(max(0, (sxx - sx * sx / n) / (n - 1)))
    }

    /// y − c·m on [1, x]: intercept and output slope with the heat slope held. When outputs barely
    /// vary the slope cannot be learned, so it stays at `fallbackB` and only the intercept is fitted.
    func fitHoldingHeat(_ c: Double, fallbackB: Double, minOutputSpread: Double = 2) -> (a: Double, b: Double)? {
        guard n >= 2 else { return nil }
        let ty = sy - c * sm, txy = sxy - c * sxm
        guard outputSpread >= minOutputSpread else { return ((ty - fallbackB * sx) / n, fallbackB) }
        let det = n * sxx - sx * sx
        let b = (n * txy - sx * ty) / det
        return ((ty - b * sx) / n, b)
    }

    /// y on [1, x, m]. Nil when the system is badly conditioned.
    func fitFull() -> (a: Double, b: Double, c: Double)? {
        let m = [[n, sx, sm], [sx, sxx, sxm], [sm, sxm, smm]]
        let t = [sy, sxy, smy]
        func det3(_ a: [[Double]]) -> Double {
            a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1])
                - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
                + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
        }
        let d = det3(m)
        let scale = n * sxx * smm
        guard n >= 3, abs(d) > 1e-9 * max(1, scale) else { return nil }
        func replaced(_ col: Int) -> [[Double]] {
            var r = m
            for i in 0..<3 { r[i][col] = t[i] }
            return r
        }
        return (det3(replaced(0)) / d, det3(replaced(1)) / d, det3(replaced(2)) / d)
    }
}

/// One-channel walk-forward fit (ratings or heart rate on output) for the pattern signature.
struct ChannelTrend: Codable, Equatable {
    var sums = RegressionSums()
    var ewma = 0.0

    func expected(output: Double) -> Double? {
        guard sums.n >= 5, let f = sums.fitHoldingHeat(0, fallbackB: 0.5) else { return nil }
        return f.a + f.b * output
    }

    mutating func update(value: Double, output: Double, lambda: Double) {
        if let e = expected(output: output) {
            ewma = lambda * (value - e) + (1 - lambda) * ewma
        }
        sums.add(x: output, m: 0, y: value)
    }
}

// MARK: - State and readings

struct StrainState: Codable, Equatable {
    var trainingCount = 0
    var trackACount = 0
    var sums = RegressionSums()
    var hotRunsInFit = 0
    var interceptSum = 0.0
    var interceptCount = 0
    var ratings = ChannelTrend()
    var heartRate = ChannelTrend()
    var ewma = 0.0
    var variance = StrainSettings.standard.initialVariance
    var cusum = 0.0
    var watchStreak = 0
    var riskHold = false
    var trackBCount = 0
    var outputs: [Double] = []
    var outputEWMA = 0.0
    var performanceDip = false
    var outputBelowUsual = false
    var lastTier: CombinedStrainTier = .normal
    var tierEnteredAt: Date?
}

/// What one run contributes. `entersTrackA` / `entersTrackB` are decided by the pipeline.
struct StrainObservation: Equatable {
    var date: Date
    var cost: Double
    var output: Double
    var heatMultiplier: Double
    var ratingsComponent: Double   // S, 0…100
    var heartRateComponent: Double // C2, 0…100
    var entersTrackA: Bool
    var entersTrackB: Bool
    /// A logged Training run (counts toward the learning period even when it stays out of the trend).
    var isTraining: Bool
}

struct StrainReading: Equatable {
    var expected = 0.0
    var residual = 0.0
    /// Residual scale before this run (the yardstick this run is judged by).
    var sigma = 4.0
    var zScore = 0.0
    var cusum = 0.0
    var a = 0.0, b = 0.0, c = 0.0
    var trackACount = 0
    var inTrackA = false
    var inTrackB = false
    var watch = false
    var watchStreak = 0
    var riskSignal = false
    var risk = false
    var performanceDip = false
    var outputBelowUsual = false
    var unusualEffort = false
    var provisional = true
    var tier: CombinedStrainTier = .normal
    var pattern: OvertrainingPattern?
    var signature: StrainSignature?
}

// MARK: - PersonalDriftModel (snapshot read by organizer views)

struct PersonalDriftModel: Codable, Equatable {
    var coeffA: Double
    var coeffB: Double
    var coeffC: Double
    var lastFitDate: Date
    var sessionCount: Int
    var costResidualEWMA: Double
    var costResidualVariance: Double
    var costCUSUM: Double
    var tierA: StrainTierA
    var tierAEnteredDate: Date?
    var outputEWMA: Double
    var tierB: StrainTierB
    var tierBEnteredDate: Date?
    var personalOutputBaseline: Double?
    var objectiveOutputBaseline: Double
    /// Tier as shown to the runner (nil in snapshots saved by the first engine).
    var displayTierRaw: String? = nil

    var combinedTier: CombinedStrainTier {
        if let raw = displayTierRaw, let t = CombinedStrainTier(rawValue: raw) { return t }
        switch tierA {
        case .safety: return .safety
        case .rest, .watch: return .watch
        case .normal: return tierB == .normal ? .normal : .performance
        }
    }

    var daysInCurrentTierA: Int? {
        guard let entered = tierAEnteredDate, tierA != .normal else { return nil }
        return Calendar.current.dateComponents([.day], from: entered, to: .now).day
    }
}

// MARK: - Engine

enum CompoundingStrainEngine {

    private static let storageKeyPrefix = "personalDriftModel."

    static func loadModel(userKey: String) -> PersonalDriftModel? {
        guard let data = UserDefaults.standard.data(forKey: storageKeyPrefix + userKey) else { return nil }
        return try? JSONDecoder().decode(PersonalDriftModel.self, from: data)
    }

    static func saveModel(_ model: PersonalDriftModel, userKey: String) {
        if let data = try? JSONEncoder().encode(model) {
            UserDefaults.standard.set(data, forKey: storageKeyPrefix + userKey)
        }
    }

    /// Reading for a run without changing the state (rating-sheet preview).
    static func read(_ obs: StrainObservation, state: StrainState, settings: StrainSettings = .standard) -> (StrainReading, StrainState) {
        var next = state
        let reading = advance(&next, with: obs, settings: settings)
        return (reading, next)
    }

    /// Processes one run and returns what it showed. Runs must arrive oldest → newest.
    @discardableResult
    static func advance(_ state: inout StrainState, with obs: StrainObservation, settings s: StrainSettings = .standard) -> StrainReading {
        var r = StrainReading()
        let coeffs = coefficients(state, obs: obs, settings: s)
        r.a = coeffs.a; r.b = coeffs.b; r.c = coeffs.c
        r.expected = coeffs.a + coeffs.b * obs.output + coeffs.c * obs.heatMultiplier
        r.residual = obs.cost - r.expected
        r.sigma = max(sqrt(max(state.variance, s.sigmaFloor * s.sigmaFloor)), s.sigmaFloor)
        if obs.isTraining {
            state.trainingCount += 1
            if state.trainingCount == s.provisionalSessions {
                // Restart at the end of the learning period so evidence built while nothing was
                // shown cannot surface all at once on the first visible run.
                state.cusum = 0; state.ewma = 0; state.watchStreak = 0; state.riskHold = false
            }
        }
        if obs.entersTrackA { updateTrackA(&state, obs: obs, reading: &r, settings: s) }
        r.trackACount = state.trackACount
        r.provisional = state.trainingCount < s.provisionalSessions || state.trackACount < s.minTrendRunsToShow
        if obs.entersTrackB { updateTrackB(&state, output: obs.output, reading: &r, settings: s) }
        r.performanceDip = state.performanceDip
        r.outputBelowUsual = state.outputBelowUsual
        r.watchStreak = state.watchStreak
        r.watch = state.watchStreak >= s.watchRepeats
        r.risk = state.riskHold
        r.tier = r.risk ? .safety : (r.watch ? .watch : (r.performanceDip ? .performance : .normal))
        if r.tier == .watch || r.tier == .safety {
            r.pattern = r.outputBelowUsual ? .easierRunsStillHard : .sameRunsHarder
            r.signature = signature(state)
        }
        if r.tier != state.lastTier {
            state.tierEnteredAt = r.tier == .normal ? nil : obs.date
            state.lastTier = r.tier
        }
        return r
    }

    /// Walk-forward coefficients from earlier Track A runs, shrunk toward the person's own
    /// recentred intercept and the prior slopes.
    private static func coefficients(_ st: StrainState, obs: StrainObservation, settings s: StrainSettings) -> (a: Double, b: Double, c: Double) {
        let a0: Double = {
            if st.interceptCount > 0 && st.interceptCount >= s.recentreSessions { return st.interceptSum / Double(st.interceptCount) }
            // Still recentring: this run is part of the mean, so the first runs read as the person's normal.
            let own = obs.entersTrackA ? obs.cost - s.priorB * obs.output - s.priorC * obs.heatMultiplier : nil
            let sum = st.interceptSum + (own ?? 0)
            let count = st.interceptCount + (own == nil ? 0 : 1)
            return count > 0 ? sum / Double(count) : obs.cost - s.priorB * obs.output - s.priorC * obs.heatMultiplier
        }()
        let n = st.sums.n
        guard Int(n) >= s.minFitSessions else { return (a0, s.priorB, s.priorC) }
        let w = n / (n + s.shrinkN0)
        let learnHeat = st.hotRunsInFit >= s.minHotRunsForC && st.sums.heatSpread >= s.minHeatSpread
        if learnHeat, let f = st.sums.fitFull(), f.c >= 0, f.c <= s.maxC {
            return (w * f.a + (1 - w) * a0, w * f.b + (1 - w) * s.priorB, w * f.c + (1 - w) * s.priorC)
        }
        guard let f = st.sums.fitHoldingHeat(s.priorC, fallbackB: s.priorB) else { return (a0, s.priorB, s.priorC) }
        return (w * f.a + (1 - w) * a0, w * f.b + (1 - w) * s.priorB, s.priorC)
    }

    private static func updateTrackA(_ st: inout StrainState, obs: StrainObservation, reading r: inout StrainReading, settings s: StrainSettings) {
        if obs.heatMultiplier >= s.hotM && st.hotRunsInFit < s.minHotRunsForC {
            // Learn before judging: the first adapted hot runs teach this runner's own heat cost
            // and are not counted for or against a pattern.
            learn(&st, obs: obs, settings: s)
            return
        }
        st.trackACount += 1
        r.inTrackA = true
        let prevEWMA = st.ewma
        let prevVar = max(st.variance, s.sigmaFloor * s.sigmaFloor)
        st.ewma = s.lambda * r.residual + (1 - s.lambda) * prevEWMA
        st.variance = s.lambda * pow(r.residual - prevEWMA, 2) + (1 - s.lambda) * prevVar
        let sigma = max(sqrt(st.variance), s.sigmaFloor)
        let k = s.kSigma * sigma, h = s.hSigma * sigma
        st.cusum = max(0, st.cusum + r.residual - k)
        r.zScore = st.ewma / sigma
        // Judged against the scale before this run: a large residual would otherwise widen its own yardstick.
        r.unusualEffort = st.trackACount > 10 && r.residual >= max(s.unusualSigma * r.sigma, s.unusualFloor)
        if st.cusum >= h {
            r.riskSignal = true
            st.riskHold = true
            st.cusum = 0
            st.watchStreak = 0
        } else if st.riskHold && st.ewma < k {
            st.riskHold = false   // the rise has ended: clear instead of lingering
        }
        st.watchStreak = st.cusum >= s.watchFraction * h ? st.watchStreak + 1 : 0
        r.cusum = st.cusum
        learn(&st, obs: obs, settings: s)   // walk-forward: only after this run has been judged
    }

    private static func learn(_ st: inout StrainState, obs: StrainObservation, settings s: StrainSettings) {
        st.sums.add(x: obs.output, m: obs.heatMultiplier, y: obs.cost)
        if obs.heatMultiplier >= s.hotM { st.hotRunsInFit += 1 }
        if st.interceptCount < s.recentreSessions {
            st.interceptSum += obs.cost - s.priorB * obs.output - s.priorC * obs.heatMultiplier
            st.interceptCount += 1
        }
        st.ratings.update(value: obs.ratingsComponent, output: obs.output, lambda: s.lambda)
        st.heartRate.update(value: obs.heartRateComponent, output: obs.output, lambda: s.lambda)
    }

    private static func updateTrackB(_ st: inout StrainState, output: Double, reading r: inout StrainReading, settings s: StrainSettings) {
        st.performanceDip = false
        st.outputBelowUsual = false
        st.trackBCount += 1
        r.inTrackB = true
        st.outputs.append(output)
        if st.outputs.count > s.trackBHistoryWindow { st.outputs.removeFirst(st.outputs.count - s.trackBHistoryWindow) }
        st.outputEWMA = st.trackBCount == 1 ? output : s.lambda * output + (1 - s.lambda) * st.outputEWMA
        guard st.trackBCount > s.trackBHold else { return }
        let recent = Array(st.outputs.suffix(s.trackBReferenceWindow)).sorted()
        let ref = recent.count % 2 == 0
            ? (recent[recent.count / 2 - 1] + recent[recent.count / 2]) / 2
            : recent[recent.count / 2]
        let spread = standardDeviation(Array(st.outputs.suffix(s.trackBSpreadWindow)))
        st.performanceDip = st.outputEWMA < ref - s.trackBMarginSD * spread
        // Pattern wording needs a slower "usual": outputs from before the newest 8 runs.
        let older = Array(st.outputs.dropLast(8)).sorted()
        let usual = older.count >= 8 ? older[older.count / 2] : ref
        st.outputBelowUsual = st.outputEWMA < usual - s.patternOutputMarginSD * spread
    }

    private static func signature(_ st: StrainState) -> StrainSignature? {
        if st.heartRate.ewma >= 4 { return .heartRateHigher }
        if st.ratings.ewma >= 4 && st.heartRate.ewma < 2 { return .feelsHarderHeartRateNot }
        return nil
    }

    static func standardDeviation(_ xs: [Double]) -> Double {
        guard xs.count > 1 else { return 0 }
        let m = xs.reduce(0, +) / Double(xs.count)
        return sqrt(xs.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(xs.count - 1))
    }

    /// Snapshot for organizer views (medic-level detail on this device).
    static func snapshot(state: StrainState, reading: StrainReading?, now: Date) -> PersonalDriftModel {
        let tier = reading?.tier ?? state.lastTier
        let tierA: StrainTierA = tier == .safety ? .safety : (tier == .watch ? .watch : .normal)
        return PersonalDriftModel(
            coeffA: reading?.a ?? 0,
            coeffB: reading?.b ?? StrainSettings.standard.priorB,
            coeffC: reading?.c ?? StrainSettings.standard.priorC,
            lastFitDate: now,
            sessionCount: state.trackACount,
            costResidualEWMA: state.ewma,
            costResidualVariance: state.variance,
            costCUSUM: state.cusum,
            tierA: tierA,
            tierAEnteredDate: tierA == .normal ? nil : state.tierEnteredAt,
            outputEWMA: state.outputEWMA,
            tierB: tier == .performance ? .belowPersonal : .normal,
            tierBEnteredDate: tier == .performance ? state.tierEnteredAt : nil,
            personalOutputBaseline: state.outputs.isEmpty ? nil : state.outputs.sorted()[state.outputs.count / 2],
            objectiveOutputBaseline: 60,
            displayTierRaw: tier.rawValue
        )
    }

    // MARK: Plain language (individual) — pattern only, no diagnosis names

    static func plainLanguage(tier: CombinedStrainTier, heatElevated: Bool, daysInTierA: Int?) -> String {
        plainLanguage(tier: tier, pattern: nil, signature: nil, daysInTier: daysInTierA)
    }

    static func plainLanguage(
        tier: CombinedStrainTier,
        pattern: OvertrainingPattern?,
        signature: StrainSignature?,
        daysInTier: Int?
    ) -> String {
        let days: String = {
            guard let d = daysInTier, d > 0 else { return "" }
            return d == 1 ? " About a day on this pattern." : " About \(d) days on this pattern."
        }()
        let why: String = {
            switch signature {
            case .feelsHarderHeartRateNot?: return " Your ratings are up while your heart rate isn't, a common sign of built-up fatigue."
            case .heartRateHigher?: return " Your heart rate is running higher for the same pace. Fatigue, illness, short sleep or low fluids can all do this."
            case nil: return ""
            }
        }()
        let what: String = {
            switch pattern {
            case .easierRunsStillHard?: return "Your runs have been lighter, but your effort hasn't come down with them."
            case .easyRunsFeltHard?: return "Your easy runs have been feeling harder than your easy runs usually do."
            case .sameRunsHarder?, nil: return "Your effort has been running higher than usual for the same kind of runs."
            }
        }()
        switch tier {
        case .normal:
            return "Your effort for the work you're doing looks steady against your own history."
        case .performance:
            return "Your pace and distance have been lower than usual while your effort for them looks normal."
        case .rest, .watch:
            return what + why + days
        case .safety:
            return what + " This has held for several runs and can mean you're training harder than you're recovering." + why
                + " A few lighter days, more sleep and fluids, or a check-in could help." + days
        }
    }

    /// Short label for cards (never CUSUM/z).
    static func shortLabel(for tier: CombinedStrainTier) -> String {
        switch tier {
        case .normal: return "Normal"
        case .performance: return "Lower output"
        case .rest, .watch: return "Watch"
        case .safety: return "Risk"
        }
    }

    /// Organizer glance terms: No data / Normal / Elevated / Risk.
    static func glanceLabel(for tier: CombinedStrainTier, hasData: Bool) -> String {
        guard hasData else { return "No data" }
        switch tier {
        case .normal: return "Normal"
        case .performance, .rest, .watch: return "Elevated"
        case .safety: return "Risk"
        }
    }

    /// Flame severity for org roster / org leaderboard avatars only.
    static func flameKind(for tier: CombinedStrainTier, hasData: Bool) -> StrainFlameKind {
        guard hasData else { return .empty }
        switch tier {
        case .normal: return .normal
        case .performance, .rest, .watch: return .elevated
        case .safety: return .risk
        }
    }
}

enum StrainFlameKind: Equatable {
    case empty
    case normal
    case elevated
    case risk
}
