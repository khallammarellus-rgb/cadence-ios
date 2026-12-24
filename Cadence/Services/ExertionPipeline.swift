import Foundation

// MARK: - Exertion pipeline
//
// One pure path from a run plus the runner's own history to everything Exertion shows: the
// 0–100 score, the overtraining lane (CompoundingStrainEngine) and the heat horizon lane
// (HeatHorizonModel). The rating sheet, the backup restore and the simulation harness call the same code, so they can't disagree.
//
// History is replayed oldest → newest and re-scored with today's formulas, so a runner's model is
// always consistent with their logs. Nothing is compared with a population reference.

struct ExertionProfile: Equatable {
    var ageYears: Int?
    var gender: Gender
    var branch: ServiceBranch = .marineCorps
}

enum HeartRateSource: String, Codable {
    case measured   // live samples or Apple Health for this run
    case filledIn   // average of recent measured runs (estimated)
    case estimated  // age/sex placeholder (estimated)
}

/// A workout as the exertion model sees it. Built from a RunSession in the app.
struct ExertionRunRecord: Equatable {
    var startedAt: Date
    var durationSeconds: Double
    var distanceMeters: Double
    var paceSecondsPerMile: Double?
    var effort: Int?
    var breath: Int?
    var fatigue: Int?
    /// Measured on this run only (live samples or Apple Health); nil when there was none.
    var averageHeartRateBPM: Double?
    var peakHeartRateBPM: Double?
    var restingHeartRateBPM: Double?
    /// Late-run vs early-run heart rate at a steady pace (0.1 = 10 % climb).
    var heartRateDrift: Double?
    var feelsLikeF: Double?
    var uvIndex: Int?
    var isDaylight: Bool?
    var isRecovery = false
    var workDensity = 1.0
    var activeEnergyKcal: Double?
    /// Check-in answers: nil when not asked or skipped, empty when none applied.
    var symptoms: Set<CheckInSymptom>? = nil
    /// The check-in was shown for this run (answered or skipped).
    var checkInShown = false
    /// Optional recovery context from Apple Health (RecoverySignals); nil without a tracker.
    var hrvLow: Bool? = nil
    var sleepShort: Bool? = nil

    var isRated: Bool { effort != nil && breath != nil && fatigue != nil }
    var ratingsMean: Double? {
        guard let e = effort, let b = breath, let f = fatigue else { return nil }
        return Double(e + b + f) / 3
    }
}

/// Everything the pipeline carries from earlier runs. Bounded lists only.
struct ExertionMemory: Equatable {
    var strain = StrainState()
    /// The same trend run on the 1–5 ratings alone, for every logged Training run with or without
    /// heart rate. Internal: it decides the check-in and stands in for heart-rate users' trend
    /// when judging "harder than usual" for runners without heart rate.
    var ratingsLane = StrainState()
    var heat = HeatMemory()
    var lastCheckIn: Date?
    var lastCheckInFoundSigns = false
    var paces: [Double] = []            // newest qualifying Training paces (s/mi)
    var distances: [Double] = []        // newest qualifying Training distances (mi)
    var peaks: [HeatMemory.Dated] = []  // session peaks, last 90 days
    var measuredHR: [Double] = []       // newest 20 measured averages
    var scores: [Double] = []           // newest 10 Training scores (personal baseline)
    var recoveryRatings: [Double] = []  // newest 10 recovery-run rating means
    var easyRunsFeltHard: [Date] = []   // last 14 days
    var lastReading: StrainReading?
    var lastRunDate: Date?
}

struct ExertionEvaluation {
    var score: ExertionScoreCalculator.Result
    var heartRateSource: HeartRateSource
    var personalBaseline: Double?
    var inBand: Bool
    var strain: StrainReading
    var nextStrain: StrainState
    var ratings: StrainReading
    var nextRatings: StrainState
    /// Why this run warrants the symptom check-in; nil when it doesn't.
    var checkIn: CheckInReason?
    /// Pattern shown to the runner; nil while their baseline is still being learned.
    var tier: CombinedStrainTier?
    var pattern: OvertrainingPattern?
    var learningRunsDone: Int
    var learningRunsNeeded: Int
    var heat: HeatHorizonAssessment
    var heatInput: HeatToday
    var easyRunFeltHard: Bool
    var unusualEffort: Bool
    var patternNote: String?
    /// Why recovery added weight to the pattern. Shown on the sheet only: never saved or uploaded.
    var recoveryNote: String? = nil
}

enum ExertionPipeline {

    static let learningWindowDays = 90.0

    // MARK: Replay

    /// Rebuilds a runner's memory from their history (any order; sorted here).
    static func replay(_ runs: [ExertionRunRecord], profile: ExertionProfile, settings: StrainSettings = .standard) -> ExertionMemory {
        var memory = ExertionMemory()
        for run in runs.sorted(by: { $0.startedAt < $1.startedAt }) {
            if run.isRated {
                let e = evaluate(run, memory: memory, profile: profile, settings: settings)
                commit(e, run: run, to: &memory, settings: settings)
            } else {
                rememberExposure(run, in: &memory)
            }
        }
        return memory
    }

    // MARK: Evaluate (pure)

    static func evaluate(
        _ run: ExertionRunRecord,
        memory: ExertionMemory,
        profile: ExertionProfile,
        settings: StrainSettings = .standard,
        heatSettings: HeatHorizonSettings = .standard
    ) -> ExertionEvaluation {
        let clean = sanitized(run)
        let (score, source, paceRef) = scoreRun(clean, memory: memory, profile: profile)
        let inBand = isInBand(clean, memory: memory)
        let outputKnown = clean.distanceMeters / 1609.34 >= 0.05 || (clean.activeEnergyKcal ?? 0) > 15
        let training = clean.isRated && !clean.isRecovery
        let obs = StrainObservation(
            date: clean.startedAt,
            cost: score.costIndex,
            output: score.outputIndex,
            heatMultiplier: score.heatMultiplier,
            ratingsComponent: score.subjective,
            heartRateComponent: score.hrComponent,
            entersTrackA: training && inBand && outputKnown && source == .measured,
            entersTrackB: training && inBand && outputKnown,
            isTraining: training
        )
        let (reading, next) = CompoundingStrainEngine.read(obs, state: memory.strain, settings: settings)
        var ratingsObs = obs
        ratingsObs.cost = score.subjective
        ratingsObs.heartRateComponent = 0
        ratingsObs.entersTrackA = training && inBand && outputKnown
        ratingsObs.entersTrackB = false
        let (ratingsReading, nextRatings) = CompoundingStrainEngine.read(ratingsObs, state: memory.ratingsLane, settings: settings)
        let easyHard = easyRunFeltHard(clean, memory: memory)
        // "Harder than usual" in the heat: the heart-rate trend when it has enough runs, else the
        // ratings trend, else (too few comparable runs) near-maximal ratings.
        let comparable = [reading, ratingsReading].first { $0.trackACount >= heatSettings.minTrackARuns }
        let heatInput = heatToday(clean, reading: comparable, paceRef: paceRef, easyRunFeltHard: easyHard)
        let heat = HeatHorizonModel.assess(heatInput, memory: memory.heat, settings: heatSettings)
        let unusual = (reading.inTrackA && reading.unusualEffort)
            || (!reading.inTrackA && ratingsReading.inTrackA && ratingsReading.unusualEffort)
        var e = ExertionEvaluation(
            score: score,
            heartRateSource: source,
            personalBaseline: personalBaseline(memory.scores),
            inBand: inBand,
            strain: reading,
            nextStrain: next,
            ratings: ratingsReading,
            nextRatings: nextRatings,
            checkIn: nil,
            tier: nil,
            pattern: nil,
            learningRunsDone: min(next.trainingCount, settings.provisionalSessions - (reading.provisional ? 1 : 0)),
            learningRunsNeeded: settings.provisionalSessions,
            heat: heat,
            heatInput: heatInput,
            easyRunFeltHard: easyHard,
            unusualEffort: unusual,
            patternNote: nil
        )
        resolveTier(&e, run: clean, memory: memory, next: next, settings: settings)
        e.checkIn = checkInReason(e, run: clean, memory: memory, settings: settings, heatSettings: heatSettings)
        return e
    }

    /// The check-in is warranted by a sharp change on this run, or by a steady rise over recent
    /// runs that hasn't come back down (with a 72-hour pause after a check-in that found nothing).
    private static func checkInReason(
        _ e: ExertionEvaluation,
        run: ExertionRunRecord,
        memory: ExertionMemory,
        settings: StrainSettings,
        heatSettings: HeatHorizonSettings
    ) -> CheckInReason? {
        guard run.isRated else { return nil }
        let r = e.ratings
        let enoughRatings = r.trackACount >= heatSettings.minTrackARuns
        var sharp = e.heat.level >= .strain || e.unusualEffort || e.easyRunFeltHard
        if !run.isRecovery {
            if enoughRatings {
                // Ratings well above what this runner's own runs predict for this pace and distance.
                sharp = sharp || r.residual >= max(settings.unusualSigma * r.sigma, 2 * settings.unusualFloor)
            } else {
                sharp = sharp || (run.ratingsMean ?? 0) >= heatSettings.coldStartRatingMean
            }
            sharp = sharp
                || HeatHorizonModel.nonHabitualMax(run.breath, habit: memory.heat.breath)
                || HeatHorizonModel.nonHabitualMax(run.fatigue, habit: memory.heat.fatigue)
        }
        // A steady rise: repeated evidence, not a single Watch run.
        let repeats = settings.checkInRepeats
        let patternShown = e.tier != nil
            && (e.strain.risk || e.strain.watchStreak >= repeats || e.pattern == .easyRunsFeltHard)
        let ratingsRising = enoughRatings && (r.risk || r.watchStreak >= repeats)
        return ExertionCheckIn.reason(
            sharpChange: sharp,
            steadyElevation: patternShown || ratingsRising,
            runDate: run.startedAt,
            lastCheckIn: memory.lastCheckIn,
            lastCheckInFoundSigns: memory.lastCheckInFoundSigns
        )
    }

    /// Commits an evaluated run so the next one sees it.
    static func commit(_ e: ExertionEvaluation, run: ExertionRunRecord, to memory: inout ExertionMemory, settings: StrainSettings = .standard) {
        let clean = sanitized(run)
        memory.strain = e.nextStrain
        memory.ratingsLane = e.nextRatings
        memory.lastReading = e.strain
        if clean.checkInShown {
            memory.lastCheckIn = clean.startedAt
            memory.lastCheckInFoundSigns = !(clean.symptoms ?? []).isEmpty
        }
        HeatHorizonModel.remember(e.heatInput, assessment: e.heat, in: &memory.heat)
        rememberBody(clean, in: &memory)
        if clean.isRecovery {
            if let mean = clean.ratingsMean { memory.recoveryRatings = Array((memory.recoveryRatings + [mean]).suffix(10)) }
            if e.easyRunFeltHard { memory.easyRunsFeltHard.append(clean.startedAt) }
        } else {
            memory.scores = Array((memory.scores + [e.score.score]).suffix(ExertionScoreCalculator.personalBaselineWindow))
            rememberReferences(clean, in: &memory, window: settings.referenceRuns)
        }
        if e.heartRateSource == .measured, let hr = clean.averageHeartRateBPM {
            memory.measuredHR = Array((memory.measuredHR + [hr]).suffix(20))
        }
        memory.easyRunsFeltHard.removeAll { $0 < clean.startedAt.addingTimeInterval(-14 * 86_400) }
        memory.lastRunDate = clean.startedAt
    }

    /// Unrated runs still count as heat exposure (and their peaks and resting values).
    static func rememberExposure(_ run: ExertionRunRecord, in memory: inout ExertionMemory) {
        let clean = sanitized(run)
        let t = HeatToday(date: clean.startedAt, feelsLikeF: clean.feelsLikeF, uvIndex: clean.uvIndex,
                          isDaylight: clean.isDaylight, durationSeconds: clean.durationSeconds,
                          restingHeartRateBPM: clean.restingHeartRateBPM, isRecovery: clean.isRecovery)
        HeatHorizonModel.remember(t, assessment: nil, in: &memory.heat)
        rememberBody(clean, in: &memory)
        memory.lastRunDate = clean.startedAt
    }

    // MARK: Pre-run

    static func preRunHeat(memory: ExertionMemory, date: Date, feelsLikeF: Double?, uvIndex: Int?, isDaylight: Bool?) -> HeatHorizonAssessment {
        HeatHorizonModel.preRun(date: date, feelsLikeF: plausibleFeelsLike(feelsLikeF), uvIndex: uvIndex, isDaylight: isDaylight, memory: memory.heat)
    }

    // MARK: Snapshot for organizer views

    static func driftSnapshot(_ memory: ExertionMemory) -> PersonalDriftModel {
        CompoundingStrainEngine.snapshot(state: memory.strain, reading: memory.lastReading, now: memory.lastRunDate ?? .now)
    }

    // MARK: Scoring

    private static func scoreRun(
        _ run: ExertionRunRecord,
        memory: ExertionMemory,
        profile: ExertionProfile
    ) -> (ExertionScoreCalculator.Result, HeartRateSource, Double?) {
        let paceRef = upperMedian(memory.paces, minCount: 3)
        let fillIn = memory.measuredHR.count >= 3 ? memory.measuredHR.reduce(0, +) / Double(memory.measuredHR.count) : nil
        let source: HeartRateSource = run.averageHeartRateBPM != nil ? .measured : (fillIn != nil ? .filledIn : .estimated)
        let resting = run.restingHeartRateBPM ?? upperMedian(memory.heat.resting.map(\.value), minCount: 3)
        let inputs = ExertionScoreCalculator.SessionInputs(
            distanceMeters: run.distanceMeters,
            durationSeconds: run.durationSeconds,
            averagePaceSecondsPerMile: run.paceSecondsPerMile,
            averageHeartRateBPM: run.averageHeartRateBPM ?? fillIn,
            workDensity: run.workDensity,
            subjectiveMean1to5: run.ratingsMean ?? 3,
            feelsLikeF: run.feelsLikeF ?? ExertionScoreCalculator.objectiveReferenceFeelsLikeF,
            humidity: ExertionScoreCalculator.objectiveReferenceHumidity,
            ageYears: profile.ageYears,
            gender: profile.gender,
            userBaselinePaceSecondsPerMile: paceRef,
            restingHeartRateBPM: resting,
            activeEnergyKcal: run.activeEnergyKcal,
            branch: profile.branch,
            personalDistanceReferenceMiles: upperMedian(memory.distances, minCount: 3),
            personalMaxHeartRateBPM: personalMaxHeartRate(memory.peaks, at: run.startedAt),
            heartRateIsEstimated: source != .measured
        )
        return (ExertionScoreCalculator.compute(inputs: inputs), source, paceRef)
    }

    /// Runs in heat or sun the person isn't adapted to belong to the heat lane, not the trend.
    private static func isInBand(_ run: ExertionRunRecord, memory: ExertionMemory) -> Bool {
        guard let f = run.feelsLikeF else { return true }
        if HeatHorizonModel.outsideHabit(feelsLikeF: f, uvIndex: run.uvIndex, isDaylight: run.isDaylight,
                                         date: run.startedAt, memory: memory.heat) { return false }
        guard f >= HeatHorizonSettings.standard.heatF else { return true }
        return HeatHorizonModel.isAdapted(memory: memory.heat, at: run.startedAt)
    }

    private static func heatToday(_ run: ExertionRunRecord, reading: StrainReading?, paceRef: Double?, easyRunFeltHard: Bool) -> HeatToday {
        var t = HeatToday(date: run.startedAt, feelsLikeF: run.feelsLikeF, uvIndex: run.uvIndex, isDaylight: run.isDaylight,
                          durationSeconds: run.durationSeconds)
        if let ref = paceRef, let pace = run.paceSecondsPerMile, pace > 0, !run.isRecovery { t.paceVsUsual = ref / pace }
        t.breath = run.breath
        t.fatigue = run.fatigue
        t.ratingsMean = run.ratingsMean
        t.residual = reading?.residual
        t.sigma = reading?.sigma
        t.trackARuns = reading?.trackACount ?? 0
        t.heartRateDrift = run.heartRateDrift
        t.restingHeartRateBPM = run.restingHeartRateBPM
        t.isRecovery = run.isRecovery
        t.easyRunFeltHard = easyRunFeltHard
        t.symptoms = run.symptoms ?? []
        return t
    }

    // MARK: Tier and notes

    private static func resolveTier(
        _ e: inout ExertionEvaluation,
        run: ExertionRunRecord,
        memory: ExertionMemory,
        next: StrainState,
        settings: StrainSettings
    ) {
        guard !e.strain.provisional else { return }
        var tier = e.strain.tier
        var pattern = e.strain.pattern
        let recentEasyHard = memory.easyRunsFeltHard.filter { $0 >= run.startedAt.addingTimeInterval(-14 * 86_400) }.count
            + (e.easyRunFeltHard ? 1 : 0)
        if recentEasyHard >= 2 && tier.sortSeverity < CombinedStrainTier.watch.sortSeverity {
            tier = .watch
            pattern = .easyRunsFeltHard
        } else if tier == .watch || tier == .safety {
            pattern = runsLighterThanUsual(memory) ? .easierRunsStillHard : .sameRunsHarder
        }
        // Low HRV or short sleep never flags on its own; it shows Watch earlier when the heart-rate
        // trend is already a quarter of the way to its limit.
        let recovery = RecoveryContext(hrvLow: run.hrvLow, sleepShort: run.sleepShort)
        let limit = settings.hSigma * max(e.strain.sigma, settings.sigmaFloor)
        if tier == .normal, recovery.anyLow, e.strain.inTrackA, e.strain.cusum >= settings.recoveryWatchFraction * limit {
            tier = .watch
            pattern = runsLighterThanUsual(memory) ? .easierRunsStillHard : .sameRunsHarder
        }
        if tier != .normal { e.recoveryNote = RecoverySignals.note(recovery) }
        e.tier = tier
        e.pattern = pattern
        let days = next.tierEnteredAt.flatMap { Calendar.current.dateComponents([.day], from: $0, to: run.startedAt).day }
        var notes: [String] = []
        if tier != .normal {
            notes.append(CompoundingStrainEngine.plainLanguage(tier: tier, pattern: pattern, signature: e.strain.signature, daysInTier: days))
        } else if e.unusualEffort {
            notes.append("Harder than usual for this run. Short sleep, low fluids, stress or a cold can all show up like this.")
        }
        if e.easyRunFeltHard && pattern != .easyRunsFeltHard {
            notes.append("This easy run felt harder than your easy runs usually do.")
        }
        e.patternNote = notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    /// Lighter running than this runner's established normal, judged on pace and distance
    /// themselves (the output index follows recent runs, so it stops showing a long slowdown).
    private static func runsLighterThanUsual(_ memory: ExertionMemory) -> Bool {
        func recentVsEarlier(_ xs: [Double]) -> (recent: Double, earlier: Double)? {
            guard xs.count >= 12,
                  let recent = upperMedian(Array(xs.suffix(6)), minCount: 1),
                  let earlier = upperMedian(Array(xs.dropLast(6)), minCount: 1) else { return nil }
            return (recent, earlier)
        }
        if let p = recentVsEarlier(memory.paces), p.recent >= p.earlier * 1.05 { return true }
        if let d = recentVsEarlier(memory.distances), d.recent <= d.earlier * 0.8 { return true }
        return false
    }

    /// A recovery run rated well above this runner's usual easy runs.
    private static func easyRunFeltHard(_ run: ExertionRunRecord, memory: ExertionMemory) -> Bool {
        guard run.isRecovery, let mean = run.ratingsMean else { return false }
        let usual = upperMedian(memory.recoveryRatings, minCount: 3) ?? 2.5
        return mean >= max(11.0 / 3.0, usual + 1)
    }

    // MARK: Memory helpers

    private static func rememberBody(_ run: ExertionRunRecord, in memory: inout ExertionMemory) {
        if let peak = run.peakHeartRateBPM {
            memory.peaks.append(HeatMemory.Dated(date: run.startedAt, value: peak))
        }
        memory.peaks.removeAll { $0.date < run.startedAt.addingTimeInterval(-learningWindowDays * 86_400) }
    }

    private static func rememberReferences(_ run: ExertionRunRecord, in memory: inout ExertionMemory, window: Int) {
        guard run.distanceMeters >= 320 else { return }
        let miles = run.distanceMeters / 1609.34
        let pace = run.paceSecondsPerMile ?? (run.durationSeconds > 60 ? run.durationSeconds / miles : 0)
        if pace > 180 && pace < 1200 {
            memory.paces = Array((memory.paces + [pace]).suffix(window))
        }
        memory.distances = Array((memory.distances + [miles]).suffix(window))
    }

    /// Robust observed maximum: the 99th percentile of session peaks in the last 90 days.
    private static func personalMaxHeartRate(_ peaks: [HeatMemory.Dated], at date: Date) -> Double? {
        let recent = peaks.filter { $0.date >= date.addingTimeInterval(-learningWindowDays * 86_400) && $0.date < date }
            .map(\.value).sorted()
        guard recent.count >= 3 else { return nil }
        return recent[min(recent.count - 1, Int((Double(recent.count) * 0.99).rounded(.up)) - 1)]
    }

    private static func personalBaseline(_ scores: [Double]) -> Double? {
        guard scores.count >= ExertionScoreCalculator.personalBaselineMinSessions else { return nil }
        return upperMedian(scores, minCount: 1).map(ExertionScoreCalculator.normalizeScore)
    }

    static func upperMedian(_ xs: [Double], minCount: Int) -> Double? {
        guard xs.count >= minCount, !xs.isEmpty else { return nil }
        let s = xs.sorted()
        return s[s.count / 2]
    }

    // MARK: Input plausibility

    /// Drops values a sensor or import could not really have produced, so one glitch can't
    /// crash the sheet or read as a maximal or effortless run.
    static func sanitized(_ run: ExertionRunRecord) -> ExertionRunRecord {
        var r = run
        sanitizeWork(&r)
        sanitizeHeart(&r)
        r.feelsLikeF = plausibleFeelsLike(r.feelsLikeF)
        if let uv = r.uvIndex, !(0...15).contains(uv) { r.uvIndex = nil }
        r.effort = r.effort.map { min(5, max(1, $0)) }
        r.breath = r.breath.map { min(5, max(1, $0)) }
        r.fatigue = r.fatigue.map { min(5, max(1, $0)) }
        return r
    }

    private static func sanitizeWork(_ r: inout ExertionRunRecord) {
        r.durationSeconds = r.durationSeconds.isFinite ? max(0, r.durationSeconds) : 0
        r.distanceMeters = r.distanceMeters.isFinite ? min(max(0, r.distanceMeters), 100_000) : 0
        if !r.workDensity.isFinite { r.workDensity = 1 }
        // Faster than 2:30 per mile is a GPS glitch: the distance is unknown, not a maximal run.
        let miles = r.distanceMeters / 1609.34
        if miles >= 0.2, r.durationSeconds > 0, r.durationSeconds / miles < 150 {
            r.distanceMeters = 0
            r.paceSecondsPerMile = nil
            return
        }
        if let p = r.paceSecondsPerMile, !(p.isFinite && p >= 150 && p <= 1800) { r.paceSecondsPerMile = nil }
        if r.paceSecondsPerMile == nil, r.distanceMeters >= 320, r.durationSeconds > 60 {
            let derived = r.durationSeconds / miles
            r.paceSecondsPerMile = derived >= 150 && derived <= 1800 ? derived : nil
        }
    }

    private static func sanitizeHeart(_ r: inout ExertionRunRecord) {
        if let rest = r.restingHeartRateBPM, !(rest.isFinite && rest >= 30 && rest <= 110) { r.restingHeartRateBPM = nil }
        if let avg = r.averageHeartRateBPM {
            let floor = max(60, (r.restingHeartRateBPM ?? 40) + 5)
            if !(avg.isFinite && avg >= floor && avg <= 230) { r.averageHeartRateBPM = nil }
        }
        if let peak = r.peakHeartRateBPM, !(peak.isFinite && peak >= 100 && peak <= 230) { r.peakHeartRateBPM = nil }
        if let d = r.heartRateDrift, !(d.isFinite && abs(d) < 0.6) { r.heartRateDrift = nil }
    }

    static func plausibleFeelsLike(_ f: Double?) -> Double? {
        guard let f, f.isFinite, f >= -60, f <= 140 else { return nil }
        return f
    }
}
