import SwiftUI
import WidgetKit

// Home Screen widget, run pages: the stats card and the large run log. Shared pieces
// (header, hairline, formatting) are in CadenceHomeWidgetViews.swift.

// MARK: - Run stats

struct CadenceRunStatsView: View {
    let page: CadenceHomeEntry.RunStatsPage
    let date: Date
    let unitRaw: String
    let palette: SkinPalette
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CadenceWidgetHeader(label: periodLabel, palette: palette)

            Spacer(minLength: 0)

            if let stats = page.stats, Self.hasAnyRuns(stats) {
                let totals = stats.totals(for: page.period, now: date)
                let streak = stats.streakDays(now: date)

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(CadenceWidgetFormat.distanceValue(totals.distanceMeters, unitRaw: unitRaw))
                                .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white)
                                .widgetAccentable()
                            Text(CadenceWidgetFormat.distanceUnit(unitRaw))
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.7))
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .accessibilityElement(children: .combine)

                        HStack(spacing: 4) {
                            Text(runCountLabel(totals.runCount))
                            if streak > 1 {
                                Text("·")
                                Image(systemName: "flame.fill")
                                    .foregroundStyle(palette.rank)
                                    .accessibilityHidden(true)
                                Text(streakLabel(streak, stats: stats))
                            }
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityElement(children: .combine)
                    }

                    // Medium: a second column with time, pace and the all-time total.
                    if family == .systemMedium {
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: 5) {
                            statRow("Time", CadenceWidgetFormat.duration(totals.durationSeconds))
                            statRow("Pace", CadenceWidgetFormat.pace(
                                distanceMeters: totals.distanceMeters,
                                durationSeconds: totals.durationSeconds,
                                unitRaw: unitRaw
                            ))
                            statRow(
                                "All time",
                                CadenceWidgetFormat.distanceValue(stats.allTimeDistanceMeters, unitRaw: unitRaw)
                                    + " " + CadenceWidgetFormat.distanceUnit(unitRaw)
                            )
                        }
                    }
                }

                Spacer(minLength: 0)

                if let lastRun = stats.lastRun {
                    Text(lastRunLine(lastRun))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            } else if page.stats == nil {
                // App hasn't published run stats yet (fresh install/update, before first launch publish).
                Image(systemName: "figure.run")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(palette.rank)
                    .accessibilityHidden(true)
                Text("Your runs")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Text("Open Cadence to load your runs")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .lineLimit(2)
                Spacer(minLength: 0)
            } else {
                Image(systemName: "figure.run")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(palette.rank)
                    .accessibilityHidden(true)
                Text("No runs yet")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Text("Start a run in Cadence")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(palette.rank)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }

    private var periodLabel: String {
        Self.periodLabel(page.period)
    }

    static func periodLabel(_ period: WidgetSnapshotStore.RunStats.Period) -> String {
        switch period {
        case .week: return "Past 7 Days"
        case .month: return "Past Month"
        }
    }

    static func hasAnyRuns(_ stats: WidgetSnapshotStore.RunStats) -> Bool {
        stats.allTimeRunCount > 0 || stats.lastRun != nil || !stats.recentRuns.isEmpty
    }

    private func runCountLabel(_ count: Int) -> String {
        Self.runCountLabel(count)
    }

    static func runCountLabel(_ count: Int) -> String {
        count == 1 ? "1 run" : "\(count) runs"
    }

    private func streakLabel(_ streak: Int, stats: WidgetSnapshotStore.RunStats) -> String {
        Self.streakLabel(streak, stats: stats, date: date)
    }

    /// "12-day streak", or "45+-day streak" when the streak may continue past the runs in the
    /// snapshot (see `streakMayBeLonger`).
    static func streakLabel(_ streak: Int, stats: WidgetSnapshotStore.RunStats, date: Date) -> String {
        streakMayBeLonger(streak, stats: stats, date: date) ? "\(streak)+-day streak" : "\(streak)-day streak"
    }

    /// `recentRuns` holds only runs that ended within `recentWindowDays` of the publish (at most
    /// `maxRecentRuns`). True when the streak counted from them reaches back to that cutoff, so
    /// older runs the snapshot left out may extend it.
    private static func streakMayBeLonger(_ streak: Int, stats: WidgetSnapshotStore.RunStats, date: Date) -> Bool {
        let calendar = Calendar.current
        // Streak bounds from the app (newer snapshots) cover every run, so the count is exact.
        guard stats.streakStartDay == nil || stats.streakEndDay == nil else { return false }
        // Every completed run is in `recentRuns`, so the count is exact.
        guard streak > 0,
              stats.allTimeRunCount > stats.recentRuns.count,
              let oldest = stats.recentRuns.map(\.endedAt).min() else { return false }

        // Walk the streak back through `recentRuns` (same rules as `streakDays`) to the day before it.
        let runDays = Set(stats.recentRuns.map { calendar.startOfDay(for: $0.endedAt) })
        var day = calendar.startOfDay(for: date)
        if !runDays.contains(day), let yesterday = calendar.date(byAdding: .day, value: -1, to: day) {
            day = yesterday
        }
        var local = 0
        while runDays.contains(day) {
            local += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { return false }
            day = previous
        }
        // A longer count didn't come from `recentRuns` alone, so it is already the full streak.
        guard local == streak else { return false }

        // Runs that ended before `coveredFrom` were left out of the snapshot.
        var coveredFrom = calendar.date(
            byAdding: .day,
            value: -WidgetSnapshotStore.RunStats.recentWindowDays,
            to: stats.updatedAt
        ) ?? stats.updatedAt
        if stats.recentRuns.count >= WidgetSnapshotStore.RunStats.maxRecentRuns {
            coveredFrom = max(coveredFrom, oldest)
        }
        // `day` is the run-free day before the streak; part of it uncovered means it may have a run.
        return day < coveredFrom
    }

    private func lastRunLine(_ lastRun: WidgetSnapshotStore.LastRun) -> String {
        Self.lastRunLine(lastRun, date: date, unitRaw: unitRaw)
    }

    static func lastRunLine(_ lastRun: WidgetSnapshotStore.LastRun, date: Date, unitRaw: String) -> String {
        let day = CadenceWidgetFormat.dayLabel(for: lastRun.endedAt, at: date)
        let distance = CadenceWidgetFormat.distanceValue(lastRun.distanceMeters, unitRaw: unitRaw)
        return "Last: \(day) · \(distance) \(CadenceWidgetFormat.distanceUnit(unitRaw))"
    }
}

// MARK: - Large: run log

/// The period's distance, a bar per day, and the numbers behind it.
struct CadenceRunLogView: View {
    let stats: WidgetSnapshotStore.RunStats
    let period: WidgetSnapshotStore.RunStats.Period
    let date: Date
    let unitRaw: String
    let palette: SkinPalette

    var body: some View {
        let totals = stats.totals(for: period, now: date)
        let streak = stats.streakDays(now: date)
        let days = dayTotals()

        VStack(alignment: .leading, spacing: 0) {
            CadenceWidgetHeader(label: CadenceRunStatsView.periodLabel(period), palette: palette)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(CadenceWidgetFormat.distanceValue(totals.distanceMeters, unitRaw: unitRaw))
                    .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .widgetAccentable()
                Text(CadenceWidgetFormat.distanceUnit(unitRaw))
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.top, 4)
            .accessibilityElement(children: .combine)

            HStack(spacing: 4) {
                Text(CadenceRunStatsView.runCountLabel(totals.runCount))
                if streak > 1 {
                    Text("·")
                    Image(systemName: "flame.fill")
                        .foregroundStyle(palette.rank)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    Text(CadenceRunStatsView.streakLabel(streak, stats: stats, date: date))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.85))
            .lineLimit(1)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 10)

            CadenceDayBars(days: days, period: period, date: date, palette: palette)
                .frame(height: 96)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(chartSummary(days))

            Spacer(minLength: 10)

            HStack(spacing: 0) {
                statCell("Time", CadenceWidgetFormat.duration(totals.durationSeconds))
                statCell("Avg pace", CadenceWidgetFormat.pace(
                    distanceMeters: totals.distanceMeters,
                    durationSeconds: totals.durationSeconds,
                    unitRaw: unitRaw
                ))
                statCell(
                    "All time",
                    CadenceWidgetFormat.distanceValue(stats.allTimeDistanceMeters, unitRaw: unitRaw)
                        + " " + CadenceWidgetFormat.distanceUnit(unitRaw)
                )
            }
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.panel)
            )

            if let lastRun = stats.lastRun {
                HStack(spacing: 5) {
                    Image(systemName: lastRun.modeSymbol)
                        .foregroundStyle(palette.rank)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    Text(CadenceRunStatsView.lastRunLine(lastRun, date: date, unitRaw: unitRaw) + " · " + lastRun.modeTitle)
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 8)
            }
        }
    }

    private func statCell(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(palette.rank)
                .widgetAccentable()
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Distance per calendar day, oldest first, ending today: 7 days, or the days since the same
    /// date last month.
    private func dayTotals(calendar: Calendar = .current) -> [CadenceDayBars.Day] {
        let today = calendar.startOfDay(for: date)
        let first: Date
        switch period {
        case .week:
            first = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        case .month:
            let monthAgo = calendar.date(byAdding: .month, value: -1, to: date) ?? date
            first = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: monthAgo)) ?? today
        }
        var byDay: [Date: Double] = [:]
        for run in stats.recentRuns where run.endedAt <= date {
            let day = calendar.startOfDay(for: run.endedAt)
            guard day >= first else { continue }
            byDay[day, default: 0] += run.distanceMeters
        }
        var days: [CadenceDayBars.Day] = []
        var day = first
        while day <= today {
            days.append(CadenceDayBars.Day(start: day, meters: byDay[day] ?? 0))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }

    private func chartSummary(_ days: [CadenceDayBars.Day]) -> String {
        let runDays = days.filter { $0.meters > 0 }
        var summary = "Ran on \(runDays.count) of the last \(days.count) days"
        if let longest = runDays.max(by: { $0.meters < $1.meters }) {
            let distance = CadenceWidgetFormat.distanceValue(longest.meters, unitRaw: unitRaw)
            summary += ", longest \(distance) \(CadenceWidgetFormat.distanceUnit(unitRaw))"
        }
        return summary
    }
}

/// One bar per day, tallest day full height. Days without a run show as a short track mark.
struct CadenceDayBars: View {
    struct Day: Identifiable {
        var start: Date
        var meters: Double
        var id: Date { start }
    }

    let days: [Day]
    let period: WidgetSnapshotStore.RunStats.Period
    let date: Date
    let palette: SkinPalette

    var body: some View {
        let peak = max(days.map(\.meters).max() ?? 0, 1)
        let spacing: CGFloat = period == .week ? 10 : 3
        VStack(spacing: 5) {
            GeometryReader { proxy in
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(days) { day in
                        let ran = day.meters > 0
                        RoundedRectangle(cornerRadius: period == .week ? 4 : 1.5, style: .continuous)
                            .fill(ran ? Color.white.opacity(0.9) : Color.white.opacity(0.14))
                            .frame(height: ran ? max(6, proxy.size.height * day.meters / peak) : 3)
                            // Week bars stay slim, centered over their day, so a lone run reads as a bar.
                            .frame(maxWidth: period == .week ? 22 : .infinity)
                            .frame(maxWidth: .infinity)
                            .widgetAccentable(ran)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
            }
            labels
        }
    }

    @ViewBuilder
    private var labels: some View {
        let calendar = Calendar.current
        switch period {
        case .week:
            HStack(spacing: 10) {
                ForEach(days) { day in
                    let isToday = calendar.isDate(day.start, inSameDayAs: date)
                    Text(isToday ? "Today" : Self.weekdayLetter.string(from: day.start))
                        .font(.system(size: 9, weight: isToday ? .bold : .semibold))
                        .foregroundStyle(isToday ? palette.rank : Color.white.opacity(0.55))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
        case .month:
            HStack {
                if let first = days.first {
                    Text(Self.monthDay.string(from: first.start))
                }
                Spacer()
                Text("Today")
                    .foregroundStyle(palette.rank)
                    .fontWeight(.bold)
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.55))
        }
    }

    private static let weekdayLetter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEEE")
        return formatter
    }()

    private static let monthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()
}
