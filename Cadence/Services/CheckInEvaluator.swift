import Foundation

struct RunningTrend {
    let averageMilesPerWeek: Double
    let averageRunDaysPerWeek: Double
    let typicalDaysBetweenRuns: Double
}

struct CheckInRecommendation {
    let daysSinceLastRun: Int
    let lastWeekMiles: Double
    let lastWeekRuns: Int
    let trend: RunningTrend
}

enum CheckInEvaluator {
    private static let minimumHistoryDays = 30

    static func recommendation(from sessions: [RunSession], now: Date = .now) -> CheckInRecommendation? {
        let completed = sessions
            .filter { $0.endedAt != nil }
            .sorted { ($0.endedAt ?? .distantPast) < ($1.endedAt ?? .distantPast) }

        guard let first = completed.first?.endedAt,
              let last = completed.last?.endedAt else { return nil }

        let historyDays = Calendar.current.dateComponents([.day], from: first, to: now).day ?? 0
        guard historyDays >= minimumHistoryDays else { return nil }

        let trend = computeTrend(from: completed, now: now)
        let daysSince = Calendar.current.dateComponents([.day], from: last, to: now).day ?? 0
        let threshold = max(3, Int(ceil(trend.typicalDaysBetweenRuns * 1.5)))
        guard daysSince >= threshold else { return nil }

        let weekStats = RunStatsCalculator.snapshot(for: .week, sessions: completed)
        return CheckInRecommendation(
            daysSinceLastRun: daysSince,
            lastWeekMiles: weekStats.milesRun,
            lastWeekRuns: weekStats.runsCompleted,
            trend: trend
        )
    }

    static func computeTrend(from sessions: [RunSession], now: Date = .now) -> RunningTrend {
        let calendar = Calendar.current
        guard let windowStart = calendar.date(byAdding: .day, value: -30, to: now) else {
            return RunningTrend(averageMilesPerWeek: 0, averageRunDaysPerWeek: 0, typicalDaysBetweenRuns: 7)
        }

        let recent = sessions.filter { ($0.endedAt ?? .distantPast) >= windowStart }
        let totalMeters = recent.reduce(0) { $0 + $1.distanceMeters }
        let miles = totalMeters / 1609.34
        let weeks = max(1, Double(calendar.dateComponents([.day], from: windowStart, to: now).day ?? 30) / 7.0)
        let milesPerWeek = miles / weeks

        let runDays = Set(recent.compactMap { session -> Date? in
            guard let ended = session.endedAt else { return nil }
            return calendar.startOfDay(for: ended)
        })
        let runDaysPerWeek = Double(runDays.count) / weeks

        let gaps = gapDaysBetweenRuns(in: recent, calendar: calendar)
        let typicalGap = gaps.isEmpty ? 7.0 : gaps.reduce(0, +) / Double(gaps.count)

        return RunningTrend(
            averageMilesPerWeek: milesPerWeek,
            averageRunDaysPerWeek: runDaysPerWeek,
            typicalDaysBetweenRuns: max(1, typicalGap)
        )
    }

    private static func gapDaysBetweenRuns(in sessions: [RunSession], calendar: Calendar) -> [Double] {
        let dates = sessions.compactMap(\.endedAt).sorted()
        guard dates.count > 1 else { return [] }
        var gaps: [Double] = []
        for index in 1..<dates.count {
            let days = calendar.dateComponents([.day], from: dates[index - 1], to: dates[index]).day ?? 0
            if days > 0 { gaps.append(Double(days)) }
        }
        return gaps
    }
}