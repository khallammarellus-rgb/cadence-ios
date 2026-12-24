import Foundation

enum StatsPeriod: String, CaseIterable, Identifiable {
    case week
    case month
    case ytd
    case allTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .ytd: "YTD"
        case .allTime: "All Time"
        }
    }

    var clearStatsLabel: String {
        switch self {
        case .week: "Clear Week Stats"
        case .month: "Clear Month Stats"
        case .ytd: "Clear YTD Stats"
        case .allTime: "Clear All Stats"
        }
    }
}

struct RunStatsSnapshot {
    let milesRun: Double
    let runsCompleted: Int
    let averageMilesPerRun: Double
    let totalDurationSeconds: TimeInterval
    let caloriesEstimate: Double
    let fastestQuarterMileSeconds: TimeInterval?
    let fastestMileSeconds: TimeInterval?
    let fastest5kSeconds: TimeInterval?
    let averageEffortScore: Double?
}

enum RunStatsCalculator {
    static func snapshot(for period: StatsPeriod, sessions: [RunSession], weightKg: Double = 75) -> RunStatsSnapshot {
        let filtered = completedSessions(in: period, from: sessions)

        let totalMeters = filtered.reduce(0) { $0 + $1.distanceMeters }
        let miles = totalMeters / 1609.34
        let runCount = filtered.count
        let avgMiles = runCount > 0 ? miles / Double(runCount) : 0
        let totalDuration = filtered.reduce(0) { $0 + $1.durationSeconds }

        // Rough calorie estimate: ~0.63 * kg * miles (running rule of thumb).
        let calories = 0.63 * weightKg * miles

        // Fastest segments from available pace + distance (session-level estimates).
        let fastestMile = filtered.compactMap { session -> TimeInterval? in
            guard let pace = session.averagePaceSecondsPerMile, pace > 0, session.distanceMeters >= 1600 else { return nil }
            return pace
        }.min()

        let fastestQuarter: TimeInterval? = fastestMile.map { $0 * 0.25 }

        let fastest5k = filtered.compactMap { session -> TimeInterval? in
            guard session.distanceMeters >= 4900, session.durationSeconds > 0 else { return nil }
            // Scale session time to 5k if longer/shorter.
            return session.durationSeconds * (5000 / max(session.distanceMeters, 1))
        }.min()

        let effortScores = filtered.compactMap { session -> Double? in
            guard let score = session.effortRating?.computedScore else { return nil }
            return ExertionScoreCalculator.normalizeScore(score)
        }
        let avgEffort = effortScores.isEmpty ? nil : effortScores.reduce(0, +) / Double(effortScores.count)

        return RunStatsSnapshot(
            milesRun: miles,
            runsCompleted: runCount,
            averageMilesPerRun: avgMiles,
            totalDurationSeconds: totalDuration,
            caloriesEstimate: calories,
            fastestQuarterMileSeconds: fastestQuarter,
            fastestMileSeconds: fastestMile,
            fastest5kSeconds: fastest5k,
            averageEffortScore: avgEffort
        )
    }

    static func allTimeSnapshot(sessions: [RunSession], weightKg: Double = 75) -> RunStatsSnapshot {
        snapshot(for: .allTime, sessions: sessions, weightKg: weightKg)
    }

    /// 5K time at a steady average pace (the "Avg 5K" card). Average pace itself comes from
    /// `RunAnalysisLoader.averagePace(over:)`, so it matches the Run Analysis colors.
    static func fiveKSeconds(atPace paceSecondsPerMile: TimeInterval) -> TimeInterval {
        paceSecondsPerMile * (5000 / 1609.34)
    }

    static func completedSessions(in period: StatsPeriod, from sessions: [RunSession]) -> [RunSession] {
        sessions.filter { session in
            guard let endedAt = session.endedAt else { return false }
            return isInPeriod(endedAt, period: period)
        }
    }

    static func isInPeriod(_ date: Date, period: StatsPeriod) -> Bool {
        let calendar = Calendar.current
        let now = Date()

        switch period {
        case .week:
            guard let start = calendar.date(byAdding: .day, value: -7, to: now) else { return false }
            return date >= start
        case .month:
            guard let start = calendar.date(byAdding: .month, value: -1, to: now) else { return false }
            return date >= start
        case .ytd:
            let year = calendar.component(.year, from: now)
            guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else { return false }
            return date >= start
        case .allTime:
            return true
        }
    }
}
