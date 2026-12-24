import Foundation

/// Forecasts Cadence expected goal dates from **user-provided** capability only.
///
/// - Skip / missing last score / missing mile baseline → **nil** expected date or partial forecast.
/// - Never invents first-class / 286 as a default capability or goal.
/// - Uses exertion-style load budgeting only as a tool when sizing weekly progress.
enum GoalForecastService {

    /// Training days per week (rest/recovery make up the remainder of the calendar week).
    static let trainingDaysPerWeek = 5

    struct Capability: Equatable {
        var lastFitnessScore: Int?
        var fastestMileSeconds: TimeInterval?
        var maxDistanceMeters: Double?
        var maxDistancePaceSecondsPerMile: TimeInterval?
        var ageYears: Int?
        var gender: Gender
    }

    struct ForecastResult: Equatable {
        var cadenceExpectedDate: Date?
        var weeksNeeded: Int?
        var aggressiveMode: Bool
        var milestones: [GoalMilestone]
        var assumptionsNote: String
        /// True when capability inputs were insufficient for a date (user date still OK).
        var insufficientData: Bool
    }

    // MARK: - Fitness test goal

    static func forecastFitnessTest(
        lastScore: Int?,
        targetScore: Int,
        /// Max test total (USMC 300, Navy 100, Army 500…); weekly gains scale with it.
        scoreScale: Int = 300,
        from date: Date = .now,
        userTargetDate: Date? = nil
    ) -> ForecastResult {
        guard let last = lastScore else {
            return ForecastResult(
                cadenceExpectedDate: nil,
                weeksNeeded: nil,
                aggressiveMode: false,
                milestones: [],
                assumptionsNote: "Add a last score to estimate a Cadence expected date. No capability is assumed.",
                insufficientData: true
            )
        }

        let gap = max(0, targetScore - last)
        if gap == 0 {
            return ForecastResult(
                cadenceExpectedDate: date,
                weeksNeeded: 0,
                aggressiveMode: false,
                milestones: [],
                assumptionsNote: "Current score already meets the goal.",
                insufficientData: false
            )
        }

        // Conservative: ~2–4 points/week (300-point scale) on a 5-day training week with recovery.
        // Larger gaps need longer; cap weekly improvement to avoid fantasy timelines.
        let scale = Double(max(1, scoreScale)) / 300
        let scaledGap = Double(gap) / scale
        let pointsPerWeek = max(2.0, min(4.0, 3.0 - scaledGap / 200.0)) * scale
        let weeks = max(1, Int(ceil(Double(gap) / pointsPerWeek)))
        let expected = Calendar.current.date(byAdding: .weekOfYear, value: weeks, to: date) ?? date

        var aggressive = false
        var milestones = buildFitnessMilestones(last: last, target: targetScore, weeks: weeks)

        if let userDate = userTargetDate, userDate < expected {
            aggressive = true
            let userWeeks = max(1, Calendar.current.dateComponents([.weekOfYear], from: date, to: userDate).weekOfYear ?? 1)
            milestones = aggressiveFitnessMilestones(last: last, target: targetScore, weeks: userWeeks)
        }

        return ForecastResult(
            cadenceExpectedDate: expected,
            weeksNeeded: weeks,
            aggressiveMode: aggressive,
            milestones: milestones,
            assumptionsNote: "Assumes ~\(trainingDaysPerWeek) training days/week with rest/recovery days. Cadence expected date is not a first-class or 286 assumption.",
            insufficientData: false
        )
    }

    // MARK: - Personal goals

    static func forecastPersonal(
        kind: UserGoalKind,
        capability: Capability,
        targetPaceSecondsPerMile: TimeInterval? = nil,
        targetDistanceMeters: Double? = nil,
        targetDurationSeconds: TimeInterval? = nil,
        distanceIncludesPace: Bool = false,
        from date: Date = .now,
        userTargetDate: Date? = nil
    ) -> ForecastResult {
        switch kind {
        case .personalPace:
            return forecastPace(
                current: capability.fastestMileSeconds,
                target: targetPaceSecondsPerMile,
                maxDistanceMeters: capability.maxDistanceMeters,
                from: date,
                userTargetDate: userTargetDate
            )
        case .personalDistance:
            let distanceResult = forecastDistance(
                currentMeters: capability.maxDistanceMeters,
                targetMeters: targetDistanceMeters,
                from: date,
                userTargetDate: userTargetDate
            )
            guard distanceIncludesPace, targetPaceSecondsPerMile != nil else {
                return distanceResult
            }
            let paceResult = forecastPace(
                current: capability.fastestMileSeconds ?? capability.maxDistancePaceSecondsPerMile,
                target: targetPaceSecondsPerMile,
                maxDistanceMeters: capability.maxDistanceMeters,
                from: date,
                userTargetDate: userTargetDate
            )
            return mergeDistanceAndPaceForecasts(
                distance: distanceResult,
                pace: paceResult,
                from: date,
                userTargetDate: userTargetDate
            )
        case .personalTime:
            return forecastTime(
                currentSeconds: estimatedCurrentLongRunSeconds(capability),
                targetSeconds: targetDurationSeconds,
                from: date,
                userTargetDate: userTargetDate
            )
        case .fitnessTest:
            return ForecastResult(
                cadenceExpectedDate: nil,
                weeksNeeded: nil,
                aggressiveMode: false,
                milestones: [],
                assumptionsNote: "Use fitness-test forecast path.",
                insufficientData: true
            )
        }
    }

    /// Take the longer of distance vs pace timelines when both are required.
    private static func mergeDistanceAndPaceForecasts(
        distance: ForecastResult,
        pace: ForecastResult,
        from date: Date,
        userTargetDate: Date?
    ) -> ForecastResult {
        if distance.insufficientData && pace.insufficientData {
            return ForecastResult(
                cadenceExpectedDate: nil,
                weeksNeeded: nil,
                aggressiveMode: false,
                milestones: [],
                assumptionsNote: "Enter max distance and mile pace capability for a Cadence expected date.",
                insufficientData: true
            )
        }
        let weeks = max(distance.weeksNeeded ?? 0, pace.weeksNeeded ?? 0)
        let expected: Date? = {
            if weeks == 0, !distance.insufficientData || !pace.insufficientData {
                return date
            }
            guard weeks > 0 else { return distance.cadenceExpectedDate ?? pace.cadenceExpectedDate }
            return Calendar.current.date(byAdding: .weekOfYear, value: weeks, to: date)
        }()
        var aggressive = false
        var milestones = distance.milestones + pace.milestones
        if let userDate = userTargetDate, let expected, userDate < expected {
            aggressive = true
            milestones.insert(
                GoalMilestone(
                    weekOffset: 1,
                    metric: "Combo",
                    target: "Extra volume + speed",
                    note: "Aggressive date for distance + pace: add quality and long-run work"
                ),
                at: 0
            )
        }
        return ForecastResult(
            cadenceExpectedDate: expected,
            weeksNeeded: weeks > 0 ? weeks : (distance.weeksNeeded ?? pace.weeksNeeded),
            aggressiveMode: aggressive,
            milestones: milestones,
            assumptionsNote: "Distance + pace: Cadence expected uses the longer of the two builds (~\(trainingDaysPerWeek) training days/week).",
            insufficientData: false
        )
    }

    // MARK: - Private personal

    private static func forecastPace(
        current: TimeInterval?,
        target: TimeInterval?,
        maxDistanceMeters: Double?,
        from date: Date,
        userTargetDate: Date?
    ) -> ForecastResult {
        guard let current, let target, current > 0, target > 0 else {
            return insufficient("Enter a known mile time and target pace. Nothing is assumed.")
        }
        // Faster = lower seconds. Gap in seconds/mile to improve.
        let gap = max(0, current - target)
        if gap == 0 {
            return met(date: date)
        }

        // ~3–5 sec/mi per week is aggressive; use ~2–4 with recovery-aware week.
        let secPerWeek = max(2.0, min(4.0, 3.0))
        var weeks = max(1, Int(ceil(gap / secPerWeek)))
        // Longer base distance slightly speeds adaptation budget (not inventing fitness class).
        if let meters = maxDistanceMeters, meters >= 5 * 1609.34 {
            weeks = max(1, Int(Double(weeks) * 0.9))
        }

        let expected = Calendar.current.date(byAdding: .weekOfYear, value: weeks, to: date) ?? date
        var aggressive = false
        var milestones = paceMilestones(current: current, target: target, weeks: weeks)

        if let userDate = userTargetDate, userDate < expected {
            aggressive = true
            let userWeeks = max(1, Calendar.current.dateComponents([.weekOfYear], from: date, to: userDate).weekOfYear ?? 1)
            milestones = aggressivePaceMilestones(current: current, target: target, weeks: userWeeks)
        }

        return ForecastResult(
            cadenceExpectedDate: expected,
            weeksNeeded: weeks,
            aggressiveMode: aggressive,
            milestones: milestones,
            assumptionsNote: "~\(trainingDaysPerWeek) training days/week; rest/recovery included. Uses your entered mile time only.",
            insufficientData: false
        )
    }

    private static func forecastDistance(
        currentMeters: Double?,
        targetMeters: Double?,
        from date: Date,
        userTargetDate: Date?
    ) -> ForecastResult {
        guard let current = currentMeters, let target = targetMeters, current > 0, target > 0 else {
            return insufficient("Enter a known max distance and target distance. Nothing is assumed.")
        }
        let gap = max(0, target - current)
        if gap == 0 { return met(date: date) }

        // ~0.5–1.0 mi/week long-run growth with recovery weeks.
        let metersPerWeek = 0.75 * 1609.34
        let weeks = max(1, Int(ceil(gap / metersPerWeek)))
        let expected = Calendar.current.date(byAdding: .weekOfYear, value: weeks, to: date) ?? date

        var aggressive = false
        var milestones = distanceMilestones(current: current, target: target, weeks: weeks)
        if let userDate = userTargetDate, userDate < expected {
            aggressive = true
            let userWeeks = max(1, Calendar.current.dateComponents([.weekOfYear], from: date, to: userDate).weekOfYear ?? 1)
            milestones = aggressiveDistanceMilestones(current: current, target: target, weeks: userWeeks)
        }

        return ForecastResult(
            cadenceExpectedDate: expected,
            weeksNeeded: weeks,
            aggressiveMode: aggressive,
            milestones: milestones,
            assumptionsNote: "Long-run growth ~0.75 mi/week with rest days. Based on your max distance only.",
            insufficientData: false
        )
    }

    private static func forecastTime(
        currentSeconds: TimeInterval?,
        targetSeconds: TimeInterval?,
        from date: Date,
        userTargetDate: Date?
    ) -> ForecastResult {
        guard let current = currentSeconds, let target = targetSeconds, current > 0, target > 0 else {
            return insufficient("Enter current long-run duration (from max distance × pace if known) and target time.")
        }
        let gap = max(0, target - current)
        if gap == 0 { return met(date: date) }

        // ~5–8 minutes of continuous time per week.
        let secPerWeek: TimeInterval = 6 * 60
        let weeks = max(1, Int(ceil(gap / secPerWeek)))
        let expected = Calendar.current.date(byAdding: .weekOfYear, value: weeks, to: date) ?? date

        var aggressive = false
        var milestones = timeMilestones(current: current, target: target, weeks: weeks)
        if let userDate = userTargetDate, userDate < expected {
            aggressive = true
            let userWeeks = max(1, Calendar.current.dateComponents([.weekOfYear], from: date, to: userDate).weekOfYear ?? 1)
            milestones = aggressiveTimeMilestones(current: current, target: target, weeks: userWeeks)
        }

        return ForecastResult(
            cadenceExpectedDate: expected,
            weeksNeeded: weeks,
            aggressiveMode: aggressive,
            milestones: milestones,
            assumptionsNote: "Continuous-time build ~6 min/week with recovery. No first-class default.",
            insufficientData: false
        )
    }

    private static func estimatedCurrentLongRunSeconds(_ capability: Capability) -> TimeInterval? {
        if let meters = capability.maxDistanceMeters,
           let pace = capability.maxDistancePaceSecondsPerMile,
           meters > 0, pace > 0 {
            let miles = meters / 1609.34
            return miles * pace
        }
        return nil
    }

    private static func insufficient(_ note: String) -> ForecastResult {
        ForecastResult(
            cadenceExpectedDate: nil,
            weeksNeeded: nil,
            aggressiveMode: false,
            milestones: [],
            assumptionsNote: note,
            insufficientData: true
        )
    }

    private static func met(date: Date) -> ForecastResult {
        ForecastResult(
            cadenceExpectedDate: date,
            weeksNeeded: 0,
            aggressiveMode: false,
            milestones: [],
            assumptionsNote: "Current capability already meets the goal.",
            insufficientData: false
        )
    }

    // MARK: - Milestones

    private static func buildFitnessMilestones(last: Int, target: Int, weeks: Int) -> [GoalMilestone] {
        guard weeks > 0 else { return [] }
        let steps = min(4, weeks)
        return (1...steps).map { i in
            let w = max(1, (weeks * i) / steps)
            let score = last + Int(Double(target - last) * Double(i) / Double(steps))
            return GoalMilestone(
                weekOffset: w,
                metric: "Score",
                target: "\(score)",
                note: "Checkpoint on a ~\(trainingDaysPerWeek)-day training week"
            )
        }
    }

    private static func aggressiveFitnessMilestones(last: Int, target: Int, weeks: Int) -> [GoalMilestone] {
        var items = buildFitnessMilestones(last: last, target: target, weeks: weeks)
        items.insert(
            GoalMilestone(
                weekOffset: 1,
                metric: "Volume",
                target: "Extra session",
                note: "Compressed timeline: plan an additional quality session this week"
            ),
            at: 0
        )
        return items
    }

    private static func paceMilestones(current: TimeInterval, target: TimeInterval, weeks: Int) -> [GoalMilestone] {
        let steps = min(4, max(1, weeks))
        return (1...steps).map { i in
            let w = max(1, (weeks * i) / steps)
            let pace = current - (current - target) * Double(i) / Double(steps)
            return GoalMilestone(
                weekOffset: w,
                metric: "Pace",
                target: UserGoal.formatPace(pace),
                note: "Mile-pace checkpoint"
            )
        }
    }

    private static func aggressivePaceMilestones(current: TimeInterval, target: TimeInterval, weeks: Int) -> [GoalMilestone] {
        var items = paceMilestones(current: current, target: target, weeks: weeks)
        items.insert(
            GoalMilestone(
                weekOffset: 1,
                metric: "Intervals",
                target: "Extra speed work",
                note: "Aggressive date: add quality intervals within the week"
            ),
            at: 0
        )
        return items
    }

    private static func distanceMilestones(current: Double, target: Double, weeks: Int) -> [GoalMilestone] {
        let steps = min(4, max(1, weeks))
        return (1...steps).map { i in
            let w = max(1, (weeks * i) / steps)
            let meters = current + (target - current) * Double(i) / Double(steps)
            let miles = meters / 1609.34
            return GoalMilestone(
                weekOffset: w,
                metric: "Distance",
                target: String(format: "%.1f mi", miles),
                note: "Long-run checkpoint"
            )
        }
    }

    private static func aggressiveDistanceMilestones(current: Double, target: Double, weeks: Int) -> [GoalMilestone] {
        var items = distanceMilestones(current: current, target: target, weeks: weeks)
        items.insert(
            GoalMilestone(
                weekOffset: 1,
                metric: "Miles",
                target: "Extra weekly volume",
                note: "Aggressive date: increase weekly miles beyond the easy build"
            ),
            at: 0
        )
        return items
    }

    private static func timeMilestones(current: TimeInterval, target: TimeInterval, weeks: Int) -> [GoalMilestone] {
        let steps = min(4, max(1, weeks))
        return (1...steps).map { i in
            let w = max(1, (weeks * i) / steps)
            let secs = current + (target - current) * Double(i) / Double(steps)
            return GoalMilestone(
                weekOffset: w,
                metric: "Duration",
                target: UserGoal.formatDuration(secs),
                note: "Continuous-time checkpoint"
            )
        }
    }

    private static func aggressiveTimeMilestones(current: TimeInterval, target: TimeInterval, weeks: Int) -> [GoalMilestone] {
        var items = timeMilestones(current: current, target: target, weeks: weeks)
        items.insert(
            GoalMilestone(
                weekOffset: 1,
                metric: "Duration",
                target: "Longer continuous block",
                note: "Aggressive date: extend continuous time mid-week"
            ),
            at: 0
        )
        return items
    }
}
