import Charts
import SwiftUI

/// Pace and Splits for a GPS run. Owns the tab and preferences only; the scrubbable pace chart is its own
/// subview so dragging re-renders just the chart and map, never the splits.
struct PaceScrubberCard: View {
    let model: RunAnalysisModel
    let selection: ScrubSelection
    let distanceUnit: DistanceUnit

    private enum Tab: String, CaseIterable, Identifiable {
        case pace = "Pace"
        case splits = "Splits"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .pace
    @AppStorage("runAnalysis.showHeartRate") private var showHeartRate = false

    var body: some View {
        let hasHeartRate = model.heartRate.count > 1 && model.heartRateAxis != nil
        VStack(alignment: .leading, spacing: 10) {
            if model.splits.isEmpty {
                Text("Pace")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
            } else {
                Picker("View", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            switch tab {
            case .pace:
                HStack(spacing: 8) {
                    averageLegend
                    Spacer(minLength: 0)
                    if hasHeartRate {
                        heartRateToggle
                    }
                }
                PaceChart(
                    model: model,
                    selection: selection,
                    showsHeartRate: hasHeartRate && showHeartRate,
                    distanceUnit: distanceUnit
                )
            case .splits:
                SplitsChart(model: model)
            }
        }
        .padding(14)
        .cadenceCard()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var averageLegend: some View {
        HStack(spacing: 6) {
            Rectangle()
                .stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                .frame(width: 14, height: 1)
                .foregroundStyle(.white.opacity(0.5))
            Text("Avg \(RunFormatters.pace(model.averagePace))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(CadenceTheme.mutedText)
        }
    }

    private var heartRateToggle: some View {
        let gold = CadenceTheme.gold
        return Button {
            showHeartRate.toggle()
        } label: {
            Label("Heart Rate", systemImage: showHeartRate ? "heart.fill" : "heart")
                .font(.caption.weight(.semibold))
                .foregroundStyle(showHeartRate ? gold : CadenceTheme.mutedText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().stroke(showHeartRate ? gold.opacity(0.7) : .white.opacity(0.2), lineWidth: 1))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showHeartRate ? "On" : "Off")
    }
}

/// Current pace over moving time, faster at the top, with the run's average, mile markers and an optional
/// heart-rate line. Dragging moves the map marker.
private struct PaceChart: View {
    let model: RunAnalysisModel
    @ObservedObject var selection: ScrubSelection
    let showsHeartRate: Bool
    let distanceUnit: DistanceUnit

    /// Colors read once per render: theme colors are rebuilt on every read.
    private struct Palette {
        let accent = CadenceTheme.tint
        let gold = CadenceTheme.gold
        let muted = CadenceTheme.mutedText
    }

    var body: some View {
        if let axis = model.paceAxis {
            let palette = Palette()
            VStack(alignment: .leading, spacing: 8) {
                chart(axis: axis, palette: palette)
                if selection.index < model.samples.count {
                    Text(readout(for: model.samples[selection.index]))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.muted)
                }
            }
        }
    }

    private func chart(axis: ChartAxisRange, palette: Palette) -> some View {
        let heartRateTicks = showsHeartRate ? (model.heartRateAxis?.ticks ?? []) : []
        let heartRateTickPositions = heartRateTicks.compactMap { model.paceAxisPosition(forBPM: $0).map { -$0 } }
        return Chart {
            referenceMarks(axis: axis, palette: palette)
            if showsHeartRate {
                heartRateLine(palette: palette)
            }
            paceLine(axis: axis, palette: palette)
            if selection.index < model.samples.count {
                RuleMark(x: .value("Selected", model.samples[selection.index].movingSeconds))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .chartXScale(domain: 0...max(model.samples.last?.movingSeconds ?? 1, 1))
        .chartYScale(domain: -axis.upper ... -axis.lower)
        .chartYAxis {
            AxisMarks(position: .leading, values: axis.ticks.map { -$0 }) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel {
                    if let position = value.as(Double.self) {
                        Text(Self.paceTick(-position)).font(.caption2.monospacedDigit())
                    }
                }
            }
            AxisMarks(position: .trailing, values: heartRateTickPositions) { value in
                AxisValueLabel {
                    if let position = value.as(Double.self),
                       let index = heartRateTickPositions.firstIndex(of: position) {
                        Text("\(Int(heartRateTicks[index]))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.gold)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: Self.timeTicks(through: model.samples.last?.movingSeconds ?? 0)) { value in
                AxisTick().foregroundStyle(.white.opacity(0.3))
                if let seconds = value.as(Double.self) {
                    AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                        Text(RunFormatters.elapsed(seconds)).font(.caption2.monospacedDigit())
                    }
                }
            }
        }
        .frame(height: 170)
        .padding(.top, 6)
        .chartScrubbing { proxy, x, ended in
            guard let seconds: Double = proxy.value(atX: x),
                  let index = model.sampleIndex(nearestMoving: seconds) else { return }
            selection.select(index, dragEnded: ended)
        }
    }

    /// Average pace, mile markers and interval starts.
    @ChartContentBuilder
    private func referenceMarks(axis: ChartAxisRange, palette: Palette) -> some ChartContent {
        RuleMark(y: .value("Average", Self.plotted(model.averagePace, axis: axis)))
            .foregroundStyle(.white.opacity(0.45))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))

        ForEach(model.mileMarkers) { marker in
            RuleMark(x: .value("Mile", marker.movingSeconds))
                .foregroundStyle(.white.opacity(0.16))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .annotation(position: .top, spacing: 2) {
                    Text(marker.id == 1 ? "1 mi" : "\(marker.id)")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(palette.muted)
                }
        }

        ForEach(model.intervalEvents, id: \.segmentIndex) { event in
            RuleMark(x: .value("Phase", event.startedAtOffset))
                .foregroundStyle(
                    event.title == "Pace" || event.title == "Run" || event.title == "At Pace"
                        ? palette.accent.opacity(0.7)
                        : palette.gold.opacity(0.55)
                )
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    /// Spread band behind a smooth line. Monotone curves never overshoot, so the curve never shows a pace that
    /// wasn't run. Each stop starts a new series, which breaks the line instead of diving to the slowest pace.
    @ChartContentBuilder
    private func paceLine(axis: ChartAxisRange, palette: Palette) -> some ChartContent {
        ForEach(model.paceLine) { point in
            AreaMark(
                x: .value("Time", point.movingSeconds),
                yStart: .value("Fast", Self.plotted(point.spreadFast, axis: axis)),
                yEnd: .value("Slow", Self.plotted(point.spreadSlow, axis: axis)),
                series: .value("Series", "Spread \(point.segment)")
            )
            .foregroundStyle(palette.accent.opacity(0.14))
            .interpolationMethod(.monotone)
        }
        ForEach(model.paceLine) { point in
            LineMark(
                x: .value("Time", point.movingSeconds),
                y: .value("Pace", Self.plotted(point.pace, axis: axis)),
                series: .value("Series", "Pace \(point.segment)")
            )
            .foregroundStyle(palette.accent)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)
        }
        ForEach(model.stops) { stop in
            if !stop.isPause {
                RectangleMark(xStart: .value("Stop", stop.start), xEnd: .value("Stop", stop.end))
                    .foregroundStyle(.white.opacity(0.06))
            }
            PointMark(
                x: .value("Stop", (stop.start + stop.end) / 2),
                y: .value("Stop", -axis.upper)
            )
            .symbol {
                Image(systemName: "pause.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(palette.muted)
            }
            .accessibilityLabel(stop.isPause ? "Paused" : "Stopped")
        }
    }

    /// Heart rate drawn on the pace axis (higher BPM sits higher); its own scale is labeled on the right.
    @ChartContentBuilder
    private func heartRateLine(palette: Palette) -> some ChartContent {
        ForEach(model.heartRate) { sample in
            if let position = model.paceAxisPosition(forBPM: sample.bpm) {
                LineMark(
                    x: .value("Time", sample.offsetSeconds),
                    y: .value("Heart Rate", -position),
                    series: .value("Series", "Heart Rate")
                )
                .foregroundStyle(palette.gold.opacity(0.85))
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }
        }
    }

    private func readout(for sample: RouteSample) -> String {
        var parts = [
            RunFormatters.elapsed(sample.movingSeconds),
            RunFormatters.distance(sample.distanceMeters, unit: distanceUnit),
            model.stop(atMoving: sample.movingSeconds) == nil ? RunFormatters.pace(sample.currentPaceSecondsPerMile) : "Stopped"
        ]
        if showsHeartRate, let bpm = model.heartRate(nearMoving: sample.movingSeconds) {
            parts.append("\(Int(bpm.rounded())) BPM")
        }
        return parts.joined(separator: " · ")
    }

    /// Pace is plotted negated so faster (smaller) paces sit higher; outliers are pinned to the edge.
    private static func plotted(_ pace: TimeInterval, axis: ChartAxisRange) -> Double {
        -min(max(pace, axis.lower), axis.upper)
    }

    /// Round minute marks, 3–5 across, none so close to the end that the label gets clipped.
    private static func timeTicks(through end: TimeInterval) -> [Double] {
        let step = [60.0, 120, 300, 600, 900, 1200, 1800, 3600].first { end / $0 <= 5 } ?? 3600
        return Array(stride(from: 0, through: end - step * 0.4, by: step))
    }

    /// "9:30": the axis has no room for " /mi" on every tick.
    private static func paceTick(_ seconds: TimeInterval) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

/// Split times as bars, one split length at a time. Bars use the route map's colors, so a green bar is a
/// stretch that's green on the map.
private struct SplitsChart: View {
    let model: RunAnalysisModel

    @AppStorage("runAnalysis.splitLength") private var splitLengthRaw = RunSplitLength.mile.rawValue
    @State private var selectedSplitID: Int?

    private var options: [RunSplitLength] {
        model.splits.map(\.length)
    }

    /// The saved choice when this run is long enough for it; otherwise 1 mi, or the longest available.
    private var length: RunSplitLength {
        if let saved = RunSplitLength(rawValue: splitLengthRaw), options.contains(saved) { return saved }
        return options.contains(.mile) ? .mile : (options.last ?? .mile)
    }

    var body: some View {
        let length = length
        let splits = model.splits.first { $0.length == length }?.splits ?? []
        VStack(alignment: .leading, spacing: 10) {
            Picker("Split length", selection: Binding(
                get: { length },
                set: { newValue in
                    splitLengthRaw = newValue.rawValue
                    selectedSplitID = nil
                }
            )) {
                ForEach(options) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            chart(splits: splits, length: length)

            Text(readout(splits: splits, length: length))
                .font(.caption.monospacedDigit())
                .foregroundStyle(CadenceTheme.mutedText)
        }
    }

    private func chart(splits: [RunSplit], length: RunSplitLength) -> some View {
        // Thin the axis to ~8 labels; times only fit above the bars when there are few of them.
        let labelStride = max(1, Int((Double(splits.count) / 8).rounded(.up)))
        let axisLabels = splits.enumerated().compactMap { index, split in
            index % labelStride == 0 || split.isPartial ? Self.label(for: split) : nil
        }
        let showsTimes = splits.count <= 8
        let longest = splits.map(\.seconds).max() ?? 60
        let step = [15.0, 30, 60, 120, 300, 600, 1200].first { longest / $0 <= 3 } ?? 1200
        return Chart {
            ForEach(splits) { split in
                BarMark(
                    x: .value("Split", Self.label(for: split)),
                    y: .value("Time", split.seconds),
                    width: .ratio(0.72)
                )
                .cornerRadius(3)
                .foregroundStyle(
                    RunRouteAnalyzer.gradientColor(pace: split.paceSecondsPerMile, baseline: model.colorBaseline)
                        .opacity(barOpacity(split))
                )
                .annotation(position: .top, spacing: 2) {
                    if showsTimes {
                        Text(RunFormatters.elapsed(split.seconds))
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(split.isPartial ? 0.55 : 0.85))
                    }
                }
            }
            RuleMark(y: .value("Average", model.averagePace * length.meters / RunSplitLength.mile.meters))
                .foregroundStyle(.white.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        .chartXAxis {
            AxisMarks(values: axisLabels) { _ in
                AxisValueLabel(collisionResolution: .disabled).font(.caption2.monospacedDigit())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: 0, through: longest, by: step))) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel {
                    if let seconds = value.as(Double.self) {
                        Text(RunFormatters.elapsed(seconds)).font(.caption2.monospacedDigit())
                    }
                }
            }
        }
        // Headroom so the times above the tallest bars aren't clipped.
        .chartYScale(domain: 0...(longest * 1.15))
        .frame(height: 170)
        .chartScrubbing { proxy, x, _ in
            guard let label: String = proxy.value(atX: x),
                  let split = splits.first(where: { Self.label(for: $0) == label }),
                  selectedSplitID != split.id else { return }
            selectedSplitID = split.id
        }
    }

    private func barOpacity(_ split: RunSplit) -> Double {
        if let selectedSplitID {
            return split.id == selectedSplitID ? 1 : 0.4
        }
        return split.isPartial ? 0.5 : 1
    }

    /// Selected split, or the fastest full one when nothing's selected.
    private func readout(splits: [RunSplit], length: RunSplitLength) -> String {
        if let selectedSplitID, let split = splits.first(where: { $0.id == selectedSplitID }) {
            let name = split.isPartial
                ? "Last \(String(format: "%.2f mi", split.distanceMeters / RunSplitLength.mile.meters))"
                : "Split \(split.id)"
            return "\(name) · \(RunFormatters.elapsed(split.seconds)) · \(RunFormatters.pace(split.paceSecondsPerMile))"
        }
        guard let fastest = splits.filter({ !$0.isPartial }).min(by: { $0.seconds < $1.seconds }) else { return " " }
        return "Fastest \(length.label) · split \(fastest.id) · \(RunFormatters.elapsed(fastest.seconds))"
    }

    /// Split number, or the leftover distance in miles for a final partial split.
    private static func label(for split: RunSplit) -> String {
        split.isPartial
            ? String(format: "%.2f", split.distanceMeters / RunSplitLength.mile.meters)
            : "\(split.id)"
    }
}

private extension View {
    /// Touch-and-drag across a chart's plot area. `onChange` gets the x offset inside the plot, and whether
    /// the drag just ended.
    func chartScrubbing(_ onChange: @escaping (ChartProxy, CGFloat, Bool) -> Void) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard let plotFrame = proxy.plotFrame else { return }
                                onChange(proxy, value.location.x - geo[plotFrame].origin.x, false)
                            }
                            .onEnded { value in
                                guard let plotFrame = proxy.plotFrame else { return }
                                onChange(proxy, value.location.x - geo[plotFrame].origin.x, true)
                            }
                    )
            }
        }
    }
}
