import Charts
import SwiftUI

/// Full-screen Effort Analysis from Personal Records (after Runner Analysis section).
struct EffortAnalysisPanel: View {
    let sessions: [RunSession]
    let weightKg: Double
    let onDismiss: () -> Void

    @State private var period: StatsPeriod = .allTime

    private var periodSessions: [RunSession] {
        RunStatsCalculator.completedSessions(in: period, from: sessions)
    }

    private var effortSessions: [RunSession] {
        periodSessions
            .filter { $0.effortRating?.computedScore != nil }
            .sorted { ($0.endedAt ?? $0.startedAt) > ($1.endedAt ?? $1.startedAt) }
    }

    private var stats: RunStatsSnapshot {
        RunStatsCalculator.snapshot(for: period, sessions: sessions, weightKg: weightKg)
    }

    private var chartPoints: [(Date, Double)] {
        effortSessions.compactMap { session in
            guard let score = session.effortRating?.computedScore else { return nil }
            return (session.endedAt ?? session.startedAt, ExertionScoreCalculator.normalizeScore(score))
        }
        .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        SlideUpPanel(
            title: "Exertion Analysis",
            subtitle: nil,
            dismissStyle: .vertical,
            onBack: onDismiss
        ) {
            VStack(alignment: .leading, spacing: 0) {
                periodMenu
                    .padding(.horizontal, 24)
                    .padding(.bottom, 14)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        summaryBlock
                        if chartPoints.count >= 2 {
                            trendChart
                        }
                        historyList
                    }
                    .padding(.bottom, 32)
                }
            }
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

    private var summaryBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Exertion Log")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
                    .tracking(0.8)
                ExertionInfoButton()
            }

            if let avg = stats.averageEffortScore {
                Text(String(format: "%.1f", avg))
                    .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(effortColor(avg))
                Text("Average rating · \(effortSessions.count) log\(effortSessions.count == 1 ? "" : "s")")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
                if let avgBPM = averageBPMAcrossEffortLogs {
                    Text("Avg heart rate \(avgBPM) BPM")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(CadenceTheme.tint)
                }
                if let note = latestStrainNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                        .padding(.top, 4)
                }
            } else {
                Text("—")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(CadenceTheme.mutedText)
                Text("No exertion logs in this period. Finish a workout and submit the Exertion Log (or Skip for basic analysis only).")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 24)
    }

    /// Mean of per-session avg BPM across effort-logged HIIT sessions that have HR.
    private var averageBPMAcrossEffortLogs: Int? {
        let bpms = effortSessions.compactMap { session -> Int? in
            session.effortRating?.averageHeartRateBPM ?? session.averageHeartRateBPM
        }
        guard !bpms.isEmpty else { return nil }
        return Int((Double(bpms.reduce(0, +)) / Double(bpms.count)).rounded())
    }

    /// Most recent non-normal compounding pattern note (plain language).
    private var latestStrainNote: String? {
        for session in effortSessions {
            if let raw = session.effortRating?.strainTierRaw,
               let tier = CombinedStrainTier(rawValue: raw),
               tier != .normal,
               let note = session.effortRating?.strainPlainLanguage {
                return "Latest pattern (\(CompoundingStrainEngine.shortLabel(for: tier))): \(note)"
            }
        }
        return nil
    }

    private var trendChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Exertion Over Time")
                .font(.caption.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
            Chart {
                ForEach(Array(chartPoints.enumerated()), id: \.offset) { _, point in
                    LineMark(
                        x: .value("Date", point.0),
                        y: .value("Exertion", point.1)
                    )
                    .foregroundStyle(CadenceTheme.tint)
                    .interpolationMethod(.catmullRom)
                    PointMark(
                        x: .value("Date", point.0),
                        y: .value("Exertion", point.1)
                    )
                    .foregroundStyle(effortColor(point.1))
                }
            }
            .chartYScale(domain: 0...120)
            .frame(height: 180)
        }
        .padding(16)
        .cadenceCard()
        .padding(.horizontal, 24)
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("HISTORY")
                .font(.caption.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
                .tracking(0.8)
                .padding(.horizontal, 24)

            if effortSessions.isEmpty {
                Text("Nothing logged yet for \(period.title.lowercased()).")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .padding(.horizontal, 24)
            } else {
                VStack(spacing: 8) {
                    ForEach(effortSessions) { session in
                        if let rating = session.effortRating, let rawScore = rating.computedScore {
                            let score = ExertionScoreCalculator.normalizeScore(rawScore)
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(session.analysisTitle)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Text(RunFormatters.shortDateTime(session.endedAt ?? session.startedAt))
                                        .font(.caption2)
                                        .foregroundStyle(CadenceTheme.mutedText)
                                    Text("Given \(rating.effortGiven) · Breath \(rating.shortnessOfBreath) · Fatigue \(rating.muscleFatigue)")
                                        .font(.caption2)
                                        .foregroundStyle(CadenceTheme.mutedText)
                                    if let bpm = rating.averageHeartRateBPM ?? session.averageHeartRateBPM {
                                        Text("\(bpm) BPM")
                                            .font(.caption.weight(.bold).monospacedDigit())
                                            .foregroundStyle(CadenceTheme.tint)
                                    }
                                }
                                Spacer()
                                Text(String(format: "%.0f", score))
                                    .font(.title2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(effortColor(score))
                            }
                            .padding(14)
                            .cadenceCard()
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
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
}
