import Foundation

/// Injury-prevention **Exertion** score for completed workouts.
///
/// ## Objective Baseline (Phase 1)
/// Synthetic “286-standard” session scored with the **same** weighted blend as real sessions.
/// Institutional framing (MCO 6100.13A): max pull-ups (100) + max plank (100) + run event
/// scored so total = **286** → run event = **86** points. Age/sex enter only via the official
/// 3-mile run table (inverted through `PFTCFTScoring`), not via separate ageFactor multipliers.
///
/// Other skins (Army, Navy, Air Force, Space Force, Coast Guard): same synthetic session, run at
/// the pace that scores **85%** of that service's run event (`BranchFitnessScoring`). The
/// session's pace is scored against the USMC 286 pace — the fixed yardstick every session's
/// pace component uses — so the Objective Baseline differs per skin by how demanding its
/// standard is (USMC unchanged).
///
/// Reference assumptions: RPE ≈ 3.5/5, HR ≈ 82% HRmax,
/// continuous density, 75°F / 50% humidity.
///
/// The Standard (Objective) Baseline is display-only. Real sessions score pace and distance
/// against the runner's own usual run (P = 50, D = 70 until 3 qualifying runs exist), so the
/// cost and output that feed the strain and heat lanes depend only on the person's history.
/// Heat uses Apple Weather's feels-like temperature, which already includes humidity.
///
/// Not medical advice — training heuristic for smart load awareness.
enum ExertionScoreCalculator {

    /// Display total for SCORE/total UI. Final scores are always clamped to 0…displayTotal.
    static let displayTotal: Double = 100

    /// Normalize a stored score that may still be on the legacy 0…10 Effort scale.
    /// Also clamps to 0…displayTotal so UI `/100` never shows values above the denominator.
    static func normalizeScore(_ score: Double) -> Double {
        let scaled = score <= 12 ? score * 10 : score
        let clamped = min(displayTotal, max(0, scaled))
        return (clamped * 10).rounded() / 10
    }

    /// Institutional PFT total used for Objective Baseline (max strength + core, run brings total to this).
    static let objectivePFTTotal: Int = 286
    /// Pull-ups + plank assumed maxed at 100 each → run must score this many points.
    static let objectiveRunEventPoints: Int = objectivePFTTotal - 100 - 100 // 86
    /// Reference subjective RPE on 1…5 scale for synthetic 286 session.
    static let objectiveReferenceRPE: Double = 3.5
    /// Fraction of Tanaka HRmax for synthetic session.
    static let objectiveReferenceHRFraction: Double = 0.82
    /// Control climate for synthetic session.
    static let objectiveReferenceFeelsLikeF: Double = 75
    static let objectiveReferenceHumidity: Int = 50
    /// Distance anchor: PFT 3 mi + CFT-style ~0.5 mi hard effort (existing product model).
    static let objectiveReferenceMiles: Double = 3.5

    // MARK: - Blend weights / thresholds (the About Exertion sheet reads these)

    struct BlendWeights: Equatable {
        var subjective: Double
        var heartRate: Double
        var pace: Double
        var distance: Double
        var work: Double
        var heat: Double
    }

    /// Measured heart rate (Watch / Health).
    static let measuredHRWeights = BlendWeights(
        subjective: 0.28, heartRate: 0.22, pace: 0.16, distance: 0.16, work: 0.10, heat: 0.08
    )
    /// Estimated heart rate: weight moves from HR onto subjective + pace (known signals).
    static let estimatedHRWeights = BlendWeights(
        subjective: 0.34, heartRate: 0.12, pace: 0.20, distance: 0.16, work: 0.10, heat: 0.08
    )

    /// Personal baseline = median of up to this many recent training scores…
    static let personalBaselineWindow = 10
    /// …once at least this many exist.
    static let personalBaselineMinSessions = 5
    /// The Records scale's horizon (LIMIT mark) sits this far above the runner's normal.
    static let elevatedStrainMargin: Double = 15

    // MARK: - Result

    struct Result: Equatable {
        /// Workout exertion (same units as baselines).
        var score: Double
        /// Objective (institutional) baseline for age/sex — synthetic 286 session through same formula.
        var objectiveBaseline: Double
        /// Alias for older call sites / UI that said “control.”
        var controlBaseline: Double { objectiveBaseline }
        /// User learned baseline if enough history; else nil.
        var userBaseline: Double?
        var averageHeartRateBPM: Int?
        var hrIntensityFraction: Double?
        /// True when heart rate was estimated (missing, or filled in from recent runs).
        var usedControlHeartRate: Bool
        var heatMultiplier: Double

        // Components (for Phase 2–3 cost/output / OEI)
        var subjective: Double
        var hrComponent: Double
        var paceComponent: Double
        var distanceClamped: Double
        var workComponent: Double
        var heatComponent: Double
        var costIndex: Double
        var outputIndex: Double

        // Phase 3 — Objective Efficiency Index (same-day vs fixed 286-standard cost)
        /// Cost index of the synthetic Objective Baseline reference for this age/sex.
        var objectiveCostReference: Double
        /// costIndex − objectiveCostReference (positive = paying more than the institutional standard session).
        var objectiveResidual: Double
        /// Same as objectiveResidual for v1 display (signed delta; not a second dashboard).
        var objectiveEfficiencyIndex: Double { objectiveResidual }
    }

    /// Pure inputs so synthetic and real sessions share one pipeline.
    struct SessionInputs: Equatable {
        var distanceMeters: Double
        var durationSeconds: TimeInterval
        /// Average pace sec/mi if known; else derived from distance/duration.
        var averagePaceSecondsPerMile: TimeInterval?
        var averageHeartRateBPM: Double?
        var workDensity: Double
        /// Mean of effort/breath/fatigue on 1…5 (may be fractional for synthetic 3.5).
        var subjectiveMean1to5: Double
        var feelsLikeF: Double
        var humidity: Int
        var ageYears: Int?
        var gender: Gender
        /// When set, pace component compares against this instead of table pace.
        var userBaselinePaceSecondsPerMile: TimeInterval?
        /// HealthKit resting HR when available (improves Karvonen intensity).
        var restingHeartRateBPM: Double? = nil
        /// Active energy (kcal) from Health when available — work fallback for thin GPS.
        var activeEnergyKcal: Double? = nil
        /// Body mass (kg) from Health when profile weight missing.
        var bodyMassKg: Double? = nil
        /// Soft VO₂ max signal from Health (never treated as medical diagnosis).
        var vo2Max: Double? = nil
        /// Skin whose fitness test sets the Objective Baseline run.
        var branch: ServiceBranch = .marineCorps
        /// Runner's usual distance (miles); nil until 3 qualifying runs exist (D = 70).
        var personalDistanceReferenceMiles: Double? = nil
        /// Runner's observed maximum heart rate; the age formula is the floor.
        var personalMaxHeartRateBPM: Double? = nil
        /// Heart rate was filled in from recent runs rather than measured on this one.
        var heartRateIsEstimated: Bool = false
    }

    // MARK: - Age / pace tables (via PFT scoring invert)

    /// Aligns with `PFTCFTScoring.ageBracket`.
    static func ageBracket(ageYears: Int) -> Int {
        PFTCFTScoring.ageBracket(for: ageYears)
    }

    /// 3-mile time (seconds) that scores `objectiveRunEventPoints` (86) for age/sex —
    /// i.e. the run that yields **286** when pull-ups and plank are maxed.
    static func objectiveThreeMileSeconds(ageYears: Int?, gender: Gender) -> TimeInterval {
        PFTCFTScoring.threeMileSeconds(
            forRunPoints: objectiveRunEventPoints,
            gender: gender,
            ageYears: ageYears ?? 25
        )
    }

    static func objectiveThreeMilePaceSecondsPerMile(ageYears: Int?, gender: Gender) -> TimeInterval {
        objectiveThreeMileSeconds(ageYears: ageYears, gender: gender) / 3.0
    }

    /// Objective Baseline run pace for a skin: USMC 286 pace, else the pace that scores 85% of
    /// the service's run event (falls back to the USMC pace if a test has no run).
    static func objectiveRunPaceSecondsPerMile(ageYears: Int?, gender: Gender, branch: ServiceBranch) -> TimeInterval {
        let usmc = objectiveThreeMilePaceSecondsPerMile(ageYears: ageYears, gender: gender)
        guard branch != .marineCorps else { return usmc }
        return BranchFitnessScoring.objectiveRunPaceSecondsPerMile(
            ServiceFitnessTestCatalog.primaryTest(for: branch),
            ageYears: ageYears ?? 25,
            gender: gender
        ) ?? usmc
    }

    /// Pace component (0…100): 50 at the control pace, faster sessions score higher.
    static func paceScore(controlPace: TimeInterval, sessionPace: TimeInterval) -> Double {
        let paceRatio = min(1.4, max(0.6, controlPace / max(1, sessionPace)))
        return ((paceRatio - 0.6) / 0.8) * 100.0
    }

    static func controlRestingBPM(ageYears: Int?, gender: Gender) -> Double {
        let age = Double(ageYears ?? 25)
        let base = gender == .female ? 64.0 : 60.0
        return base + max(0, (age - 25) * 0.15)
    }

    /// Heat multiplier from feels-like °F. Apple Weather's feels-like already includes humidity,
    /// so humidity is not added on top (it was counted twice before).
    static func heatMultiplier(feelsLikeF: Double) -> Double {
        guard feelsLikeF.isFinite else { return 1.0 }
        let m: Double
        switch feelsLikeF {
        case ...75: m = 1.0
        case ...84: m = 1.0 + (feelsLikeF - 75) / 9.0 * 0.12
        case ...90: m = 1.12 + (feelsLikeF - 84) / 6.0 * 0.13
        case ...99: m = 1.25 + (feelsLikeF - 90) / 9.0 * 0.20
        default: m = min(1.65, 1.45 + (feelsLikeF - 99) / 20.0 * 0.20)
        }
        return min(1.65, max(1.0, m))
    }

    // MARK: - Objective Baseline (synthetic → same score function)

    /// Population/institutional baseline: score of the skin's standard synthetic session.
    static func objectiveBaseline(ageYears: Int?, gender: Gender, branch: ServiceBranch = .marineCorps) -> Double {
        objectiveReferenceResult(ageYears: ageYears, gender: gender, branch: branch).score
    }

    /// Full result for the synthetic session (components for Phase 2 population prior).
    static func objectiveReferenceResult(ageYears: Int?, gender: Gender, branch: ServiceBranch = .marineCorps) -> Result {
        compute(inputs: makeObjectiveReferenceInputs(ageYears: ageYears, gender: gender, branch: branch))
    }

    static func makeObjectiveReferenceInputs(
        ageYears: Int?,
        gender: Gender,
        branch: ServiceBranch = .marineCorps
    ) -> SessionInputs {
        let age = ageYears ?? 25
        let pace = objectiveRunPaceSecondsPerMile(ageYears: age, gender: gender, branch: branch)
        let miles = objectiveReferenceMiles
        let duration = pace * miles
        let hrMax = estimatedMaxHeartRate(ageYears: age)
        let avgHR = hrMax * objectiveReferenceHRFraction
        return SessionInputs(
            distanceMeters: miles * 1609.34,
            durationSeconds: duration,
            averagePaceSecondsPerMile: pace,
            averageHeartRateBPM: avgHR,
            workDensity: 1.0,
            subjectiveMean1to5: objectiveReferenceRPE,
            feelsLikeF: objectiveReferenceFeelsLikeF,
            humidity: objectiveReferenceHumidity,
            ageYears: age,
            gender: gender,
            // Scored against the USMC 286 table pace: paceComponent = 50 on USMC, other skins
            // land above/below by how fast their 85% run is.
            userBaselinePaceSecondsPerMile: nil,
            branch: branch
        )
    }

    // MARK: - Personal baseline and horizon

    /// Median of the most recent training scores (newest first) once there are
    /// `personalBaselineMinSessions`; nil before. prefix, not suffix — the list is newest first,
    /// and suffix used to skip the latest sessions once there were more than the window.
    static func personalBaseline(recentScores: [Double]) -> Double? {
        guard recentScores.count >= personalBaselineMinSessions else { return nil }
        let recent = Array(recentScores.prefix(personalBaselineWindow)).sorted()
        return recent[recent.count / 2]
    }

    /// Where the Exertion scale draws this member's limit: the rating at which a session reads as
    /// elevated for them — their normal plus `elevatedStrainMargin`, the margin the single-session
    /// flag uses. Their normal is the personal baseline of `recentScores` (0…100, newest first,
    /// training logs only); until there are enough logs, the Standard Baseline for their age, sex
    /// and service stands in. Clamped to the 0…displayTotal scale.
    static func horizon(recentScores: [Double], ageYears: Int?, gender: Gender, branch: ServiceBranch) -> Double {
        let normal = personalBaseline(recentScores: recentScores)
            ?? objectiveBaseline(ageYears: ageYears, gender: gender, branch: branch)
        return min(displayTotal, max(0, normal + elevatedStrainMargin))
    }

    // MARK: - Core blend (shared)

    static func compute(inputs: SessionInputs) -> Result {
        let synthetic = isObjectiveReferenceShape(inputs)
        // Synthetic inputs are the baseline itself; real sessions evaluate the synthetic separately.
        let objectiveBL = synthetic
            ? 0.0
            : computeObjectiveBaselineScoreOnly(ageYears: inputs.ageYears, gender: inputs.gender, branch: inputs.branch)

        let subjective = (min(5, max(1, inputs.subjectiveMean1to5)) / 5.0) * 100.0
        let heart = heartComponent(inputs)
        let miles = max(0, inputs.distanceMeters.isFinite ? inputs.distanceMeters : 0) / 1609.34
        let distanceClamped = distanceComponent(inputs, miles: miles, synthetic: synthetic)
        let paceComponent = paceComponent(inputs, miles: miles, synthetic: synthetic)
        let workComponent = min(1, max(0.25, inputs.workDensity)) * 100.0
        let heatM = heatMultiplier(feelsLikeF: inputs.feelsLikeF)
        let heatComponent = (heatM - 1.0) / 0.75 * 100.0

        // When HR is estimated, reallocate some of its weight onto subjective + pace (known signals).
        let w = heart.estimated ? estimatedHRWeights : measuredHRWeights
        let raw =
            w.subjective * subjective +
            w.heartRate * heart.component +
            w.pace * paceComponent +
            w.distance * distanceClamped +
            w.work * workComponent +
            w.heat * min(100, max(0, heatComponent))
        let finalScore = min(displayTotal, max(0, raw * (0.85 + 0.15 * heatM)))

        let costIndex = (subjective + heart.component) / 2.0
        let outputIndex = (paceComponent + distanceClamped) / 2.0
        // Display only: same-day cost against the fixed standard session (not used by the lanes).
        let objCostRef = objectiveCostReference(ageYears: inputs.ageYears, gender: inputs.gender)
        let roundedScore = normalizeScore(finalScore)

        return Result(
            score: roundedScore,
            objectiveBaseline: synthetic ? roundedScore : normalizeScore(objectiveBL),
            userBaseline: nil,
            averageHeartRateBPM: heart.estimated || !heart.bpm.isFinite ? nil : Int(heart.bpm.rounded()),
            hrIntensityFraction: heart.estimated ? nil : heart.intensity,
            usedControlHeartRate: heart.estimated,
            heatMultiplier: heatM,
            subjective: (subjective * 10).rounded() / 10,
            hrComponent: (heart.component * 10).rounded() / 10,
            paceComponent: (paceComponent * 10).rounded() / 10,
            distanceClamped: (distanceClamped * 10).rounded() / 10,
            workComponent: (workComponent * 10).rounded() / 10,
            heatComponent: (heatComponent * 10).rounded() / 10,
            costIndex: (costIndex * 10).rounded() / 10,
            outputIndex: (outputIndex * 10).rounded() / 10,
            objectiveCostReference: (objCostRef * 10).rounded() / 10,
            objectiveResidual: ((costIndex - objCostRef) * 10).rounded() / 10
        )
    }

    /// Heart-rate component (Karvonen intensity × 100). Missing or filled-in heart rate is
    /// softened so it cannot dominate the blend.
    private static func heartComponent(_ inputs: SessionInputs) -> (component: Double, intensity: Double, bpm: Double, estimated: Bool) {
        let restBPM = inputs.restingHeartRateBPM ?? controlRestingBPM(ageYears: inputs.ageYears, gender: inputs.gender)
        let hrMax = max(estimatedMaxHeartRate(ageYears: inputs.ageYears), inputs.personalMaxHeartRateBPM ?? 0)
        let estimated = inputs.averageHeartRateBPM == nil || inputs.heartRateIsEstimated
        // Missing Watch/HR: a neutral mid-intensity placeholder, not a hard-session 82% HRmax.
        let bpm = inputs.averageHeartRateBPM ?? (restBPM + (hrMax - restBPM) * 0.55)
        let intensity = hrIntensityFraction(averageBPM: bpm, maxBPM: hrMax, restingBPM: restBPM)
        let component = estimated ? min(55, intensity * 100.0 * 0.75) : intensity * 100.0
        return (component, intensity, bpm, estimated)
    }

    /// Distance against the runner's usual distance (the 3.5 mi anchor only for the synthetic
    /// standard session). No distance and no reference read as a usual run (D = 70).
    private static func distanceComponent(_ inputs: SessionInputs, miles: Double, synthetic: Bool) -> Double {
        if miles < 0.05 {
            // Thin GPS / treadmill: Health energy stands in for distance (~350 kcal ≈ a usual run).
            if let kcal = inputs.activeEnergyKcal, kcal > 15 { return min(1.5, kcal / 350.0) * 70 }
            return 70
        }
        let reference = synthetic ? objectiveReferenceMiles : (inputs.personalDistanceReferenceMiles ?? miles)
        let ratio = min(1.8, max(0.15, miles / max(0.1, reference)))
        return min(120, max(0, ratio * 70))
    }

    /// Pace against the runner's usual pace (50 = usual). Before 3 qualifying runs, and when pace
    /// is unknown, P = 50. The synthetic standard session keeps the table-pace yardstick.
    private static func paceComponent(_ inputs: SessionInputs, miles: Double, synthetic: Bool) -> Double {
        let tablePace = objectiveThreeMilePaceSecondsPerMile(ageYears: inputs.ageYears, gender: inputs.gender)
        if synthetic {
            return paceScore(controlPace: tablePace, sessionPace: inputs.averagePaceSecondsPerMile ?? tablePace)
        }
        let derived = inputs.durationSeconds > 0 && miles >= 0.05 ? inputs.durationSeconds / miles : nil
        guard let pace = inputs.averagePaceSecondsPerMile ?? derived, pace.isFinite, pace >= 150, pace <= 1800,
              let reference = inputs.userBaselinePaceSecondsPerMile else { return 50 }
        return paceScore(controlPace: reference, sessionPace: pace)
    }

    /// Cost index of the 286-standard synthetic session (fixed institutional reference for OEI).
    static func objectiveCostReference(ageYears: Int?, gender: Gender) -> Double {
        let ref = objectiveReferenceCostComponents(ageYears: ageYears, gender: gender)
        return (ref.subjective + ref.hrComponent) / 2.0
    }

    /// Subjective + HR components of the synthetic reference (avoids full recursive compute).
    private static func objectiveReferenceCostComponents(
        ageYears: Int?,
        gender: Gender
    ) -> (subjective: Double, hrComponent: Double) {
        let subjective = (objectiveReferenceRPE / 5.0) * 100.0
        let restBPM = controlRestingBPM(ageYears: ageYears, gender: gender)
        let hrMax = estimatedMaxHeartRate(ageYears: ageYears)
        let avgBPM = hrMax * objectiveReferenceHRFraction
        let hrI = hrIntensityFraction(averageBPM: avgBPM, ageYears: ageYears, restingBPM: restBPM)
        return (subjective, hrI * 100.0)
    }

    /// One-line label for OEI (individual UI). Positive residual = higher cost than standard.
    static func objectiveEfficiencyLabel(residual: Double) -> String {
        let r = residual
        if abs(r) < 3 {
            return String(format: "Near standard (%+.0f)", r)
        }
        if r > 0 {
            return String(format: "Higher cost than standard (%+.0f)", r)
        }
        return String(format: "Lower cost than standard (%+.0f)", r)
    }

    /// Non-recursive objective score (synthetic only).
    private static func computeObjectiveBaselineScoreOnly(ageYears: Int?, gender: Gender, branch: ServiceBranch) -> Double {
        // Inline compute without calling objectiveBaseline again
        let subjective = (objectiveReferenceRPE / 5.0) * 100.0
        let restBPM = controlRestingBPM(ageYears: ageYears, gender: gender)
        let hrMax = estimatedMaxHeartRate(ageYears: ageYears)
        let avgBPM = hrMax * objectiveReferenceHRFraction
        let hrI = hrIntensityFraction(averageBPM: avgBPM, ageYears: ageYears, restingBPM: restBPM)
        let hrComponent = hrI * 100.0
        let distanceClamped = 70.0 // exactly control miles
        // 50 on USMC (286 pace is the table pace); other skins vs the same table pace.
        let paceComponent = paceScore(
            controlPace: objectiveThreeMilePaceSecondsPerMile(ageYears: ageYears, gender: gender),
            sessionPace: objectiveRunPaceSecondsPerMile(ageYears: ageYears ?? 25, gender: gender, branch: branch)
        )
        let workComponent = 100.0
        let heatComponent = 0.0
        let heatM = 1.0
        let w = measuredHRWeights
        let raw =
            w.subjective * subjective +
            w.heartRate * hrComponent +
            w.pace * paceComponent +
            w.distance * distanceClamped +
            w.work * workComponent +
            w.heat * heatComponent
        let score = raw * (0.85 + 0.15 * heatM)
        return min(displayTotal, score)
    }

    private static func isObjectiveReferenceShape(_ inputs: SessionInputs) -> Bool {
        abs(inputs.subjectiveMean1to5 - objectiveReferenceRPE) < 0.01
            && abs(inputs.workDensity - 1.0) < 0.01
            && abs(inputs.feelsLikeF - objectiveReferenceFeelsLikeF) < 0.5
            && abs(inputs.distanceMeters / 1609.34 - objectiveReferenceMiles) < 0.05
    }

    // MARK: - Helpers

    static func estimatedMaxHeartRate(ageYears: Int?) -> Double {
        guard let age = ageYears, age > 10, age < 90 else { return 185 }
        return 208.0 - 0.7 * Double(age)
    }

    static func averageBPM(from samples: [HeartRateSample]) -> Double? {
        guard !samples.isEmpty else { return nil }
        return samples.map(\.bpm).reduce(0, +) / Double(samples.count)
    }

    static func hrIntensityFraction(averageBPM: Double, ageYears: Int?, restingBPM: Double = 60) -> Double {
        hrIntensityFraction(averageBPM: averageBPM, maxBPM: estimatedMaxHeartRate(ageYears: ageYears), restingBPM: restingBPM)
    }

    static func hrIntensityFraction(averageBPM: Double, maxBPM: Double, restingBPM: Double) -> Double {
        guard averageBPM.isFinite, maxBPM.isFinite, restingBPM.isFinite else { return 0 }
        let rest = min(restingBPM, averageBPM - 1)
        let denom = max(1, maxBPM - rest)
        return min(1, max(0, (averageBPM - rest) / denom))
    }

    static func workDensity(session: RunSession) -> Double {
        let events = session.intervalEvents
        guard events.count > 1, session.durationSeconds > 0 else { return 1.0 }
        var active: TimeInterval = 0
        for (i, event) in events.enumerated() {
            let end = i + 1 < events.count ? events[i + 1].startedAtOffset : session.durationSeconds
            let dur = max(0, end - event.startedAtOffset)
            let title = event.title.lowercased()
            if title.contains("rest") || title.contains("recovery") || title.contains("cool") { continue }
            active += dur
        }
        return min(1, max(0.25, active / session.durationSeconds))
    }

}

// MARK: - Legacy wrapper

// Legacy `EffortScoreCalculator` (0…10 UI) removed — use `ExertionScoreCalculator` (0…100).
