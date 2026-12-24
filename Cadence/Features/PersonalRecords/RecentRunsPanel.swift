import Charts
import MapKit
import SwiftUI

/// Runner Analysis overlay: Stats (carousel + last 5 runs) and Charts (pace over period).
struct RecentRunsPanel: View {
    let sessions: [RunSession]
    let weightKg: Double
    let onDismiss: () -> Void
    let onDelete: (RunSession) -> Void

    @EnvironmentObject private var runSettings: RunSettings
    @State private var selectedSession: RunSession?
    @State private var tab: AnalysisTab = .stats
    @State private var period: StatsPeriod = .allTime
    @State private var chartAxis: ChartXAxis = .date
    /// The period's pace as Run Analysis colors use it (walks, HIIT and treadmill left out). Loaded in `.task`.
    @State private var averagePace: TimeInterval?

    private enum AnalysisTab: String, CaseIterable, Identifiable {
        case stats = "Stats"
        case charts = "Charts"
        case effort = "Exertion"
        var id: String { rawValue }
    }

    private enum ChartXAxis: String, CaseIterable, Identifiable {
        case date = "Date"
        case miles = "Miles"
        var id: String { rawValue }
    }

    private var periodSessions: [RunSession] {
        RunStatsCalculator.completedSessions(in: period, from: sessions)
    }

    private var stats: RunStatsSnapshot {
        RunStatsCalculator.snapshot(for: period, sessions: sessions, weightKg: weightKg)
    }

    private var lastFive: [RunSession] {
        Array(periodSessions.prefix(5))
    }

    private var effortSessions: [RunSession] {
        periodSessions.filter { $0.effortRating != nil }
    }

    var body: some View {
        HorizontalPanelStack(showsDetail: selectedSession != nil) {
            SlideUpPanel(
                title: "Runner Analysis",
                subtitle: nil,
                dismissStyle: .vertical,
                onBack: onDismiss
            ) {
                VStack(spacing: 0) {
                    Picker("Tab", selection: $tab) {
                        ForEach(AnalysisTab.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)

                    periodMenu
                        .padding(.horizontal, 24)
                        .padding(.bottom, 10)

                    ScrollView {
                        Group {
                            switch tab {
                            case .stats:
                                statsTab
                            case .charts:
                                chartsTab
                            case .effort:
                                effortAnalysisTab
                            }
                        }
                        .padding(.bottom, 28)
                    }
                }
            }
        } detail: {
            if let selectedSession {
                SlideUpPanel(
                    title: selectedSession.analysisTitle,
                    subtitle: nil,
                    dismissStyle: .horizontal,
                    onBack: {
                        withAnimation(.easeInOut(duration: 0.32)) {
                            self.selectedSession = nil
                        }
                    }
                ) {
                    RunAnalysisContent(
                        session: selectedSession,
                        allowsDelete: true,
                        onDelete: { onDelete(selectedSession) },
                        onDismiss: { self.selectedSession = nil }
                    )
                }
            }
        }
        .task(id: periodSessions.map(\.id)) {
            let pace = await RunAnalysisLoader.averagePace(over: periodSessions)
            guard !Task.isCancelled else { return }
            averagePace = pace
        }
    }

    private var periodMenu: some View {
        Menu {
            ForEach(StatsPeriod.allCases) { p in
                Button(p.title) { period = p }
            }
        } label: {
            HStack {
                Text(period.title)
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(CadenceTheme.onPrimaryActionText)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(CadenceTheme.scarlet.opacity(0.85)))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Stats tab

    private var statsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            statCarousel
            // Surface Effort on Stats too so it is not only on the Effort tab.
            if stats.averageEffortScore != nil || !effortSessions.isEmpty {
                effortSection(showsInfo: true)
            }
            lastFiveStrip
        }
    }

    private var effortAnalysisTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 6) {
                Text("Exertion Analysis")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                ExertionInfoButton()
            }
            .padding(.horizontal, 24)


            if let avg = stats.averageEffortScore {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Average Exertion Rating")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(CadenceTheme.gold)
                    Text(String(format: "%.1f", avg))
                        .font(.largeTitle.weight(.bold).monospacedDigit())
                        .foregroundStyle(effortColor(avg))
                }
                .padding(.horizontal, 24)
            } else {
                Text("No exertion logs in this period. Finish a workout and submit the Exertion Log.")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .padding(.horizontal, 24)
            }

            if !effortSessions.isEmpty {
                effortTrendChart
                // ⓘ already sits by the tab title here.
                effortSection(showsInfo: false)
            }
        }
    }

    @ViewBuilder
    private var effortTrendChart: some View {
        let points: [(Date, Double)] = effortSessions.compactMap { session in
            guard let score = session.effortRating?.computedScore else { return nil }
            return (session.endedAt ?? session.startedAt, ExertionScoreCalculator.normalizeScore(score))
        }
        .sorted { $0.0 < $1.0 }

        if points.count >= 2 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Exertion Over Time")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        LineMark(
                            x: .value("Date", point.0),
                            y: .value("Exertion Rating", point.1)
                        )
                        .foregroundStyle(CadenceTheme.tint)
                        .interpolationMethod(.catmullRom)
                        PointMark(
                            x: .value("Date", point.0),
                            y: .value("Exertion Rating", point.1)
                        )
                        .foregroundStyle(effortColor(point.1))
                    }
                }
                .chartYScale(domain: 0...ExertionScoreCalculator.displayTotal)
                .chartXScale(range: .plotDimension(startPadding: 8, endPadding: 24))
                .chartXAxis { AxisMarks(preset: .aligned) }
                .frame(height: 160)
            }
            .padding(16)
            .cadenceCard()
            .padding(.horizontal, 24)
        }
    }

    /// Higher effort → more red (0…100 scale).
    private func effortColor(_ score: Double) -> Color {
        let normalized = ExertionScoreCalculator.normalizeScore(score)
        let t = min(1, max(0, normalized / ExertionScoreCalculator.displayTotal))
        return Color(
            red: 0.25 + t * (0.86 - 0.25),
            green: 0.72 + t * (0.15 - 0.72),
            blue: 0.38 + t * (0.15 - 0.38)
        )
    }

    private var statCarousel: some View {
        let cards: [(String, String)] = [
            ("Avg Pace", averagePace.map(RunFormatters.pace) ?? "—"),
            ("Avg 5K", averagePace.map { RunFormatters.elapsed(RunStatsCalculator.fiveKSeconds(atPace: $0)) } ?? "—"),
            ("Total Distance", RunFormatters.distance(stats.milesRun * 1609.34, unit: runSettings.distanceUnit)),
            ("Total Time", RunFormatters.elapsed(stats.totalDurationSeconds)),
            ("Calories", String(format: "%.0f", stats.caloriesEstimate)),
            ("Fastest .25 mi", stats.fastestQuarterMileSeconds.map(RunFormatters.elapsed) ?? "—"),
            ("Fastest Mile", stats.fastestMileSeconds.map(RunFormatters.pace) ?? "—"),
            ("Fastest 5K", stats.fastest5kSeconds.map(RunFormatters.elapsed) ?? "—")
        ]

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(card.0)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CadenceTheme.mutedText)
                        Text(card.1)
                            .font(.title2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(width: 160, alignment: .leading)
                    .padding(16)
                    .cadenceCard()
                }
            }
            .padding(.horizontal, 24)
        }
    }

    private var lastFiveStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("LAST RUNS")
                .font(.caption.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
                .tracking(0.8)
                .padding(.horizontal, 24)

            if lastFive.isEmpty {
                Text("No runs in this period.")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .padding(.horizontal, 24)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(lastFive) { session in
                            Button {
                                selectedSession = session
                            } label: {
                                runMiniCard(session)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
        }
    }

    private func runMiniCard(_ session: RunSession) -> some View {
        let pace = session.averagePaceSecondsPerMile.map(RunFormatters.pace) ?? "—"
        return VStack(alignment: .leading, spacing: 8) {
            RunPreviewThumbnail(session: session)
                .frame(width: 140, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(compactDate(session.endedAt ?? session.startedAt))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(CadenceTheme.mutedText)

            HStack(spacing: 8) {
                Text(RunFormatters.distance(session.distanceMeters, unit: runSettings.distanceUnit))
                Text(RunFormatters.elapsed(session.durationSeconds))
                Text(pace)
            }
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .frame(width: 148, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// DD/MM/YY and 24hr without colon, e.g. 12/07/26 1430
    private func compactDate(_ date: Date) -> String {
        let cal = Calendar.current
        let d = cal.component(.day, from: date)
        let m = cal.component(.month, from: date)
        let y = cal.component(.year, from: date) % 100
        let h = cal.component(.hour, from: date)
        let min = cal.component(.minute, from: date)
        return String(format: "%02d/%02d/%02d %02d%02d", d, m, y, h, min)
    }

    private func effortSection(showsInfo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("EFFORT")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
                    .tracking(0.8)
                if showsInfo {
                    ExertionInfoButton()
                }
            }
            .padding(.horizontal, 24)

            if let avg = stats.averageEffortScore {
                Text(String(format: "Avg Rating  %.1f", avg))
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(effortSessions.prefix(8)) { session in
                        if let rawScore = session.effortRating?.computedScore {
                            let score = ExertionScoreCalculator.normalizeScore(rawScore)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(String(format: "%.0f", score))
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(CadenceTheme.tint)
                                Text(compactDate(session.endedAt ?? session.startedAt))
                                    .font(.caption2)
                                    .foregroundStyle(CadenceTheme.mutedText)
                            }
                            .padding(12)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }

    // MARK: - Charts tab

    private var chartsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Page control for axis: Date vs Miles
            HStack(spacing: 10) {
                ForEach(ChartXAxis.allCases) { axis in
                    Button {
                        chartAxis = axis
                    } label: {
                        Circle()
                            .fill(chartAxis == axis ? CadenceTheme.tint : Color.white.opacity(0.25))
                            .frame(width: 10, height: 10)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(axis.rawValue)
                }
                Text(chartAxis == .date ? "by Date" : "by Miles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .padding(.horizontal, 24)

            paceChart
                .frame(height: 260)
                .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var paceChart: some View {
        let points = chartPoints
        let paces = points.map(\.pace).filter { $0.isFinite && $0 > 0 }

        if points.isEmpty || paces.isEmpty {
            Text("No pace data for this period.")
                .font(.subheadline)
                .foregroundStyle(CadenceTheme.mutedText)
                .frame(maxWidth: .infinity, minHeight: 200)
                .padding(12)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            // ClosedRange requires lowerBound <= upperBound. Plot negated pace so
            // faster (lower sec/mi) appears higher on screen without invalid ranges.
            let fastest = max(60.0, (paces.min() ?? 300) - 15)
            let slowest = max(fastest + 30, (paces.max() ?? 600) + 15)
            // Domain: -slowest ... -fastest  (e.g. -615 ... -285)
            let yLow = -slowest
            let yHigh = -fastest
            // A label every minute, or every few minutes when an outlier stretches the range,
            // so the axis keeps to about six labels instead of stacking one per minute.
            let labelStep = 60 * max(1, Int(((slowest - fastest) / 60 / 6).rounded(.up)))

            Chart {
                ForEach(Array(points.enumerated()), id: \.offset) { _, pt in
                    paceMarks(pt)
                }
            }
            .chartYScale(domain: yLow...yHigh)
            // Keeps the first and last points (and the last date label) off the plot edges.
            .chartXScale(range: .plotDimension(startPadding: 8, endPadding: 24))
            .chartYAxis {
                AxisMarks(values: .stride(by: Double(labelStep) / 2)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
                        .foregroundStyle(Color.white.opacity(0.12))
                    if let plotted = value.as(Double.self) {
                        let pace = abs(plotted)
                        if Int(pace.rounded()) % labelStep == 0 {
                            AxisValueLabel {
                                Text(RunFormatters.pace(pace))
                                    .font(.caption2)
                            }
                        }
                    }
                }
            }
            .chartXAxis {
                // .aligned keeps the first and last labels inside the chart instead of truncating them.
                AxisMarks(preset: .aligned) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel()
                        .font(.caption2)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private struct ChartPoint {
        var date: Date
        /// Miles run up to and including this session (the Miles axis).
        var cumulativeMiles: Double
        var pace: Double
    }

    private var chartPoints: [ChartPoint] {
        let list = periodSessions.sorted { ($0.endedAt ?? $0.startedAt) < ($1.endedAt ?? $1.startedAt) }
        var cumulativeMiles = 0.0
        return list.compactMap { session -> ChartPoint? in
            guard let pace = session.averagePaceSecondsPerMile, pace > 0 else { return nil }
            cumulativeMiles += session.distanceMeters / 1609.34
            return ChartPoint(
                date: session.endedAt ?? session.startedAt,
                cumulativeMiles: cumulativeMiles,
                pace: pace
            )
        }
    }

    /// Plotting dates as `Date` (not epoch seconds) lets Charts fit the axis to the period and
    /// label it with days; a Double axis started at zero and printed "1.5E9".
    @ChartContentBuilder
    private func paceMarks(_ pt: ChartPoint) -> some ChartContent {
        switch chartAxis {
        case .date:
            LineMark(x: .value("Date", pt.date), y: .value("Pace", -pt.pace))
                .foregroundStyle(CadenceTheme.tint)
                .interpolationMethod(.catmullRom)
            PointMark(x: .value("Date", pt.date), y: .value("Pace", -pt.pace))
                .foregroundStyle(CadenceTheme.gold)
                .symbolSize(30)
        case .miles:
            LineMark(x: .value("Miles", pt.cumulativeMiles), y: .value("Pace", -pt.pace))
                .foregroundStyle(CadenceTheme.tint)
                .interpolationMethod(.catmullRom)
            PointMark(x: .value("Miles", pt.cumulativeMiles), y: .value("Pace", -pt.pace))
                .foregroundStyle(CadenceTheme.gold)
                .symbolSize(30)
        }
    }
}
