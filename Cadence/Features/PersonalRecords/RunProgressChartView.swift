import Charts
import SwiftUI

struct RunProgressChartView: View {
    let lines: [RunSeriesLine]
    let maxDistanceMeters: Double
    @Binding var showTrendLine: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pace by Distance")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                Toggle("Trend", isOn: $showTrendLine)
                    .labelsHidden()
                    .tint(CadenceTheme.tint)
                Text("Trend")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            }


            Chart {
                ForEach(lines) { line in
                    ForEach(line.points) { point in
                        LineMark(
                            x: .value("Distance", point.distanceMeters),
                            y: .value("Pace", point.paceSecondsPerMile)
                        )
                        .foregroundStyle(line.color)
                        .interpolationMethod(.linear)
                    }
                }

                if showTrendLine, let trend = trendPoints {
                    ForEach(trend) { point in
                        LineMark(
                            x: .value("Distance", point.distanceMeters),
                            y: .value("Pace", point.paceSecondsPerMile)
                        )
                        .foregroundStyle(Color.white.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    }
                }
            }
            .chartXScale(domain: 0...maxDistanceMeters)
            .chartXAxis {
                AxisMarks(values: .automatic) { value in
                    if let meters = value.as(Double.self) {
                        AxisValueLabel {
                            Text(String(format: "%.1f mi", meters / 1609.34))
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic) { value in
                    if let pace = value.as(Double.self) {
                        AxisValueLabel {
                            Text(RunFormatters.pace(pace))
                                .font(.caption2)
                        }
                    }
                }
            }
            .frame(height: 240)

            HStack(spacing: 12) {
                ForEach(lines) { line in
                    HStack(spacing: 4) {
                        Circle().fill(line.color).frame(width: 8, height: 8)
                        Text(line.title)
                            .font(.caption2)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                }
            }
        }
        .padding(14)
        .cadenceCard()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var trendPoints: [DistancePacePoint]? {
        guard let line = lines.first, lines.count == 1, line.points.count >= 2 else {
            let endPoints = lines.compactMap { $0.points.last }
            guard endPoints.count >= 2 else { return nil }
            return linearTrend(endPoints.map { ($0.distanceMeters, $0.paceSecondsPerMile) }, maxX: maxDistanceMeters)
        }
        return linearTrend(line.points.map { ($0.distanceMeters, $0.paceSecondsPerMile) }, maxX: maxDistanceMeters)
    }

    private func linearTrend(_ points: [(Double, Double)], maxX: Double) -> [DistancePacePoint] {
        guard points.count >= 2 else { return [] }
        let n = Double(points.count)
        let sumX = points.reduce(0) { $0 + $1.0 }
        let sumY = points.reduce(0) { $0 + $1.1 }
        let sumXY = points.reduce(0) { $0 + $1.0 * $1.1 }
        let sumX2 = points.reduce(0) { $0 + $1.0 * $1.0 }
        let denom = n * sumX2 - sumX * sumX
        guard abs(denom) > 0.001 else { return [] }

        let slope = (n * sumXY - sumX * sumY) / denom
        let intercept = (sumY - slope * sumX) / n

        return [
            DistancePacePoint(id: 0, distanceMeters: 0, paceSecondsPerMile: max(0, intercept)),
            DistancePacePoint(id: 1, distanceMeters: maxX, paceSecondsPerMile: max(0, slope * maxX + intercept))
        ]
    }
}