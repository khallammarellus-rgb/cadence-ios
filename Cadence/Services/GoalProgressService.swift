import Foundation

/// Live progress for goals from runs / fitness logs / last scores.
/// Never invents capability: missing data → 0% or unknown, not first-class.
enum GoalProgressService {

    struct Progress: Equatable {
        var fraction: Double // 0...1
        var detail: String
        var isAchieved: Bool
        var currentLabel: String
        var targetLabel: String
    }

    static func progress(
        for goal: UserGoal,
        sessions: [RunSession],
        fitnessLogs: [FitnessTestLog]
    ) -> Progress {
        switch goal.kind {
        case .fitnessTest:
            return fitnessProgress(goal: goal, fitnessLogs: fitnessLogs)
        case .personalPace:
            return paceProgress(goal: goal, sessions: sessions)
        case .personalDistance:
            return distanceProgress(goal: goal, sessions: sessions)
        case .personalTime:
            return timeProgress(goal: goal, sessions: sessions)
        }
    }

    // MARK: - Fitness

    private static func fitnessProgress(goal: UserGoal, fitnessLogs: [FitnessTestLog]) -> Progress {
        let target = goal.targetTotalScore ?? 0
        let targetLabel = target > 0 ? "\(target)" : "—"

        // Prefer latest matching log; else lastScore on the goal.
        var current: Int?
        if let logType = goal.fitnessTestType?.logType {
            let match = fitnessLogs
                .filter { $0.testType == logType }
                .sorted { $0.testedAt > $1.testedAt }
                .first
            current = match?.totalScore ?? goal.lastScore
        } else {
            current = goal.lastScore
        }

        guard let cur = current, target > 0 else {
            return Progress(
                fraction: 0,
                detail: current == nil ? "No last score yet" : "Set a target score",
                isAchieved: false,
                currentLabel: current.map(String.init) ?? "—",
                targetLabel: targetLabel
            )
        }

        // If current already >= target, achieved.
        if cur >= target {
            return Progress(
                fraction: 1,
                detail: "Goal met",
                isAchieved: true,
                currentLabel: "\(cur)",
                targetLabel: targetLabel
            )
        }

        // Relative progress using lastScore as baseline when lower than current.
        let baseline = min(goal.lastScore ?? 0, cur)
        let span = max(1, target - baseline)
        let fraction = min(1, max(0, Double(cur - baseline) / Double(span)))
        // If baseline == cur, show absolute cur/target for visibility.
        let displayFraction = baseline == cur
            ? min(1, Double(cur) / Double(target))
            : fraction

        return Progress(
            fraction: displayFraction,
            detail: "\(cur) → \(target)",
            isAchieved: false,
            currentLabel: "\(cur)",
            targetLabel: targetLabel
        )
    }

    // MARK: - Personal

    private static func paceProgress(goal: UserGoal, sessions: [RunSession]) -> Progress {
        let target = goal.targetPaceSecondsPerMile
        let best = bestPaceSecondsPerMile(sessions: sessions)
            ?? goal.baselineFastestMileSeconds

        guard let target else {
            return Progress(fraction: 0, detail: "No target pace", isAchieved: false, currentLabel: "—", targetLabel: "—")
        }
        let targetLabel = UserGoal.formatPace(target)
        guard let current = best else {
            return Progress(
                fraction: 0,
                detail: "No pace data yet",
                isAchieved: false,
                currentLabel: "—",
                targetLabel: targetLabel
            )
        }
        // Lower is better.
        if current <= target {
            return Progress(
                fraction: 1,
                detail: "Goal met",
                isAchieved: true,
                currentLabel: UserGoal.formatPace(current),
                targetLabel: targetLabel
            )
        }
        let start = goal.baselineFastestMileSeconds ?? current
        let span = max(1, start - target)
        let done = max(0, start - current)
        let fraction = min(1, done / span)
        return Progress(
            fraction: fraction,
            detail: "\(UserGoal.formatPace(current)) → \(targetLabel)",
            isAchieved: false,
            currentLabel: UserGoal.formatPace(current),
            targetLabel: targetLabel
        )
    }

    private static func distanceProgress(goal: UserGoal, sessions: [RunSession]) -> Progress {
        let target = goal.targetDistanceMeters
        let best = sessions.map(\.distanceMeters).max()
            ?? goal.baselineMaxDistanceMeters
        let paceTarget = goal.targetPaceSecondsPerMile
        let isCombo = paceTarget != nil

        guard let target, target > 0 else {
            return Progress(fraction: 0, detail: "No target distance", isAchieved: false, currentLabel: "—", targetLabel: "—")
        }
        let distLabel = String(format: "%.1f mi", target / 1609.34)
        let targetLabel: String = {
            if isCombo, let paceTarget {
                return "\(distLabel) @ \(UserGoal.formatPace(paceTarget))"
            }
            return distLabel
        }()

        guard let current = best else {
            return Progress(
                fraction: 0,
                detail: "No distance data yet",
                isAchieved: false,
                currentLabel: "—",
                targetLabel: targetLabel
            )
        }

        let distFraction = min(1, current / target)
        let distMet = current >= target

        if isCombo, let paceTarget {
            let bestPace = bestPaceSecondsPerMile(sessions: sessions)
                ?? goal.baselineFastestMileSeconds
            let paceFraction: Double = {
                guard let bestPace else { return 0 }
                if bestPace <= paceTarget { return 1 }
                let start = goal.baselineFastestMileSeconds ?? bestPace
                let span = max(1, start - paceTarget)
                return min(1, max(0, (start - bestPace) / span))
            }()
            let paceMet = (bestPace ?? .infinity) <= paceTarget
            let fraction = min(distFraction, paceFraction)
            let achieved = distMet && paceMet
            let paceLabel = bestPace.map { UserGoal.formatPace($0) } ?? "—"
            return Progress(
                fraction: fraction,
                detail: achieved
                    ? "Goal met"
                    : String(format: "%.1f mi · %@ pace", current / 1609.34, paceLabel),
                isAchieved: achieved,
                currentLabel: String(format: "%.1f mi", current / 1609.34),
                targetLabel: targetLabel
            )
        }

        if distMet {
            return Progress(
                fraction: 1,
                detail: "Goal met",
                isAchieved: true,
                currentLabel: String(format: "%.1f mi", current / 1609.34),
                targetLabel: targetLabel
            )
        }
        return Progress(
            fraction: distFraction,
            detail: String(format: "%.1f → %.1f mi", current / 1609.34, target / 1609.34),
            isAchieved: false,
            currentLabel: String(format: "%.1f mi", current / 1609.34),
            targetLabel: targetLabel
        )
    }

    private static func timeProgress(goal: UserGoal, sessions: [RunSession]) -> Progress {
        let target = goal.targetDurationSeconds
        let best = sessions
            .filter { $0.endedAt != nil && $0.durationSeconds > 0 }
            .map(\.durationSeconds)
            .max()

        guard let target, target > 0 else {
            return Progress(fraction: 0, detail: "No target time", isAchieved: false, currentLabel: "—", targetLabel: "—")
        }
        let targetLabel = UserGoal.formatDuration(target)
        guard let current = best else {
            return Progress(
                fraction: 0,
                detail: "No run duration yet",
                isAchieved: false,
                currentLabel: "—",
                targetLabel: targetLabel
            )
        }
        if current >= target {
            return Progress(
                fraction: 1,
                detail: "Goal met",
                isAchieved: true,
                currentLabel: UserGoal.formatDuration(current),
                targetLabel: targetLabel
            )
        }
        return Progress(
            fraction: min(1, current / target),
            detail: "\(UserGoal.formatDuration(current)) → \(targetLabel)",
            isAchieved: false,
            currentLabel: UserGoal.formatDuration(current),
            targetLabel: targetLabel
        )
    }

    private static func bestPaceSecondsPerMile(sessions: [RunSession]) -> TimeInterval? {
        let paces = sessions.compactMap { session -> TimeInterval? in
            guard session.distanceMeters >= 400 else { return nil }
            guard let pace = session.averagePaceSecondsPerMile, pace > 0, pace < 30 * 60 else { return nil }
            return pace
        }
        return paces.min()
    }

    /// Mark achieved goals in context (caller saves).
    static func applyAchievementIfNeeded(
        goal: UserGoal,
        sessions: [RunSession],
        fitnessLogs: [FitnessTestLog]
    ) {
        let p = progress(for: goal, sessions: sessions, fitnessLogs: fitnessLogs)
        if p.isAchieved, goal.status == .active {
            goal.status = .achieved
            goal.updatedAt = .now
        }
    }
}
