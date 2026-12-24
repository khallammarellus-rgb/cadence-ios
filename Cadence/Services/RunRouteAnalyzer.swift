import CoreLocation
import Foundation
import SwiftUI

enum PaceComparison {
    case faster, onTarget, slower

    var color: Color {
        switch self {
        case .faster: Color.green
        case .onTarget: Color.orange
        case .slower: Color.red
        }
    }
}

struct RouteSample: Identifiable {
    let id: Int
    let coordinate: RouteCoordinate
    let elapsedSeconds: TimeInterval
    /// Elapsed time with pauses removed — the same clock as heart-rate offsets and split times.
    let movingSeconds: TimeInterval
    let distanceMeters: Double
    /// Overall pace from run start to this point (sec/mi), lightly smoothed for charts.
    let paceSecondsPerMile: TimeInterval
    /// Pace around this point (smoothed, sec/mi): what the runner was actually doing here.
    let currentPaceSecondsPerMile: TimeInterval
    /// Speed over the few seconds around this point: stop detection and the chart's spread band.
    let rawSpeedMetersPerSecond: Double
    let paceComparison: PaceComparison
    /// 0 = much faster than baseline, 0.5 = baseline, 1 = much slower — continuous gradient.
    let paceGradientT: Double
}

struct ColoredRouteSegment: Identifiable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
    /// Continuous color for this short segment (NRC-style gradient).
    let color: Color
    let comparison: PaceComparison
}

struct RouteDistanceMarker: Identifiable {
    /// 1-based marker number (1 = first mile).
    let id: Int
    let movingSeconds: TimeInterval
}

enum RunSplitLength: String, CaseIterable, Identifiable {
    case quarterMile, halfMile, threeQuarterMile, mile, fiveK

    var id: String { rawValue }

    var meters: Double {
        switch self {
        case .quarterMile: 402.336
        case .halfMile: 804.672
        case .threeQuarterMile: 1207.008
        case .mile: 1609.34
        case .fiveK: 5000
        }
    }

    var label: String {
        switch self {
        case .quarterMile: "0.25 mi"
        case .halfMile: "0.5 mi"
        case .threeQuarterMile: "0.75 mi"
        case .mile: "1 mi"
        case .fiveK: "5K"
        }
    }
}

struct RunSplit: Identifiable {
    /// 1-based split number.
    let id: Int
    let distanceMeters: Double
    let seconds: TimeInterval
    /// Leftover distance at the end of the run, shorter than a full split.
    let isPartial: Bool

    var paceSecondsPerMile: TimeInterval {
        seconds / max(distanceMeters / 1609.34, 0.001)
    }
}

struct DistancePacePoint: Identifiable {
    let id: Int
    let distanceMeters: Double
    let paceSecondsPerMile: TimeInterval
}

struct RunSeriesLine: Identifiable {
    let id: UUID
    let title: String
    let color: Color
    let points: [DistancePacePoint]
}

/// Shared GPS plausibility gate: the live tracker uses it for saved distance, the analyzer
/// for splits / fastest segments from stored routes, so both drop the same jumps.
enum GPSSegmentFilter {
    /// ~3:50/mi. Faster segments are GPS settling or multipath, not running.
    static let maxPlausibleSpeedMetersPerSecond: Double = 7.0
    /// Time floor so back-to-back fixes (dt ≈ 0) don't read as teleports.
    private static let minSegmentSeconds: TimeInterval = 1

    static func isPlausible(distanceMeters: Double, seconds: TimeInterval) -> Bool {
        distanceMeters / max(seconds, minSegmentSeconds) <= maxPlausibleSpeedMetersPerSecond
    }

    /// Stored-route segment; legacy points without timestamps can't be judged, so they count.
    static func countedDistance(from a: RouteCoordinate, to b: RouteCoordinate, meters: Double) -> Double {
        guard let ta = a.timestamp, let tb = b.timestamp else { return meters }
        return isPlausible(distanceMeters: meters, seconds: tb.timeIntervalSince(ta)) ? meters : 0
    }
}

enum RunRouteAnalyzer {
    private static let mileMeters = 1609.34
    private static let minDisplacementMeters: Double = 30
    private static let minHistoricalRuns = 3
    /// Sessions averaging slower than 15:00/mi are walks, not runs, and stay out of "your usual pace".
    private static let slowestRunningPaceSecondsPerMile: TimeInterval = 15 * 60
    /// Below this smoothed speed the runner is standing, which reads as the slowest pace.
    private static let minMovingSpeedMetersPerSecond = 0.3
    /// Slower than a walk (~1.2 m/s): standing. Shared with stop detection in `PaceChartBuilder`.
    static let standingSpeedMetersPerSecond = 1.0
    /// The tracker stops logging points while paused, so a long gap with almost no ground covered is a pause.
    private static let pauseGapSeconds: TimeInterval = 10
    private static let pauseSpeedMetersPerSecond = 0.5
    /// Clamp overall pace for display (sec/mi).
    private static let minPace: TimeInterval = 4 * 60
    private static let maxPace: TimeInterval = 20 * 60

    // MARK: - Public API

    static func samples(for session: RunSession, historicalSessions: [RunSession] = []) -> [RouteSample] {
        let route = session.route
        guard !route.isEmpty else { return [] }
        return samples(
            route: route,
            startedAt: session.startedAt,
            durationSeconds: session.durationSeconds,
            distanceMeters: session.distanceMeters,
            baseline: paceBaseline(for: session, historicalSessions: historicalSessions)
        )
    }

    /// `samples(for:)` on already-decoded values, so Run Analysis can build it once, off the main actor.
    static func samples(
        route: [RouteCoordinate],
        startedAt: Date,
        durationSeconds: TimeInterval,
        distanceMeters: Double,
        baseline: TimeInterval
    ) -> [RouteSample] {
        guard !route.isEmpty else { return [] }
        var cumulative: [Double] = []
        var elapsed: [TimeInterval] = []
        cumulative.reserveCapacity(route.count)
        elapsed.reserveCapacity(route.count)
        var cumulativeDistance: Double = 0
        var elapsedAnchor = startedAt

        for index in route.indices {
            let point = route[index]
            if index > 0 {
                cumulativeDistance += plausibleDistance(from: route[index - 1], to: point)
            }

            if let timestamp = point.timestamp {
                elapsedAnchor = timestamp
            } else if durationSeconds > 0, distanceMeters > 0 {
                let ratio = min(1, cumulativeDistance / max(distanceMeters, 1))
                elapsedAnchor = startedAt.addingTimeInterval(durationSeconds * ratio)
            }

            cumulative.append(cumulativeDistance)
            elapsed.append(max(0, elapsedAnchor.timeIntervalSince(startedAt)))
        }

        let moving = movingTimeline(elapsed: elapsed, cumulative: cumulative)
        let (currentPaces, rawSpeeds) = paceSeries(moving: moving, cumulative: cumulative)

        var built: [RouteSample] = []
        built.reserveCapacity(route.count)
        for index in route.indices {
            // Overall average pace from start of run to this point
            let overallPace = overallPaceSecondsPerMile(
                distanceMeters: cumulative[index],
                elapsedSeconds: elapsed[index]
            )
            // The map follows current pace, so surges and fades show up where they happened.
            let currentPace = currentPaces[index]

            built.append(RouteSample(
                id: index,
                coordinate: route[index],
                elapsedSeconds: elapsed[index],
                movingSeconds: moving[index],
                distanceMeters: cumulative[index],
                paceSecondsPerMile: overallPace,
                currentPaceSecondsPerMile: currentPace,
                rawSpeedMetersPerSecond: rawSpeeds[index],
                paceComparison: comparePace(currentPace, to: baseline),
                paceGradientT: gradientT(pace: currentPace, baseline: baseline)
            ))
        }

        // Light smoothing of overall pace for chart (3-point moving average)
        return smoothPaceSeries(built)
    }

    /// The map's pace colors, one per `stretchMeters` of route (author 2026-10-14: 200 m). Each stretch is colored
    /// by its running pace — moving time with standing excluded, like the chart — against `baseline` (all-time
    /// pace), and neighbouring stretches that land on the same shade merge into one polyline.
    /// Bounded by design: at most distance / stretch polylines (~45 for 9 km). Coloring every point by its
    /// moment-to-moment pace produced ~440–1,500 overlays for a 9 km run: scrubbing ran 150–196% CPU and
    /// dismissing Run Analysis froze for 5 s while MapKit tore them down (device, 2026-10-14).
    static func stretchSegments(
        from samples: [RouteSample],
        baseline: TimeInterval,
        stretchMeters: Double = 200,
        bands: Int = 64,
        simplifyToleranceMeters: Double = 5
    ) -> [ColoredRouteSegment] {
        guard samples.count > 1, bands > 1, stretchMeters > 0 else { return [] }
        let steps = Double(bands - 1)
        var segments: [ColoredRouteSegment] = []
        var line: [CLLocationCoordinate2D] = [samples[0].coordinate.clCoordinate]
        var lineBand = -1
        var linePace = baseline

        // The stretch being measured: its points (starting where the previous stretch ended) and running totals.
        var stretch: [CLLocationCoordinate2D] = [samples[0].coordinate.clCoordinate]
        var stretchMetersCovered: Double = 0
        var runningMeters: Double = 0
        var runningSeconds: TimeInterval = 0

        func band(forPace pace: TimeInterval) -> Int {
            Int((gradientT(pace: pace, baseline: baseline) * steps).rounded())
        }

        func flushLine() {
            guard line.count >= 2, lineBand >= 0 else { return }
            segments.append(ColoredRouteSegment(
                id: segments.count,
                coordinates: RouteGeometry.simplified(line, toleranceMeters: simplifyToleranceMeters),
                color: colorForGradientT(Double(lineBand) / steps),
                comparison: comparePace(linePace, to: baseline)
            ))
        }

        func closeStretch(isLast: Bool) {
            guard stretch.count >= 2 else { return }
            let measured = runningMeters > 1 && runningSeconds > 0
            // A short tail (< 50 m) takes its neighbour's shade instead of a noisy one of its own.
            let stretchBand: Int
            if measured, !(isLast && stretchMetersCovered < 50 && lineBand >= 0) {
                linePace = runningSeconds / (runningMeters / mileMeters)
                stretchBand = band(forPace: linePace)
            } else {
                stretchBand = lineBand >= 0 ? lineBand : band(forPace: baseline)
            }
            if stretchBand != lineBand, lineBand >= 0 {
                flushLine()
                // The next polyline starts where this one ended so the route stays continuous.
                line = [stretch[0]]
            }
            lineBand = stretchBand
            line.append(contentsOf: stretch.dropFirst())
            stretch = [stretch[stretch.count - 1]]
            stretchMetersCovered = 0
            runningMeters = 0
            runningSeconds = 0
        }

        for index in 1..<samples.count {
            let a = samples[index - 1]
            let b = samples[index]
            let meters = max(0, b.distanceMeters - a.distanceMeters)
            let seconds = b.movingSeconds - a.movingSeconds
            stretch.append(b.coordinate.clCoordinate)
            stretchMetersCovered += meters
            if seconds > 0, meters / seconds >= standingSpeedMetersPerSecond {
                runningMeters += meters
                runningSeconds += seconds
            }
            if stretchMetersCovered >= stretchMeters {
                closeStretch(isLast: false)
            }
        }
        closeStretch(isLast: true)
        flushLine()
        return segments
    }

    // MARK: - Historical baseline

    /// All-time average pace from ≥3 outdoor, non-trivial runs (not HIIT); nil if not enough data.
    static func historicalAveragePace(from sessions: [RunSession]) -> TimeInterval? {
        historicalAveragePace(qualifying: sessions
            .filter { qualifiesForHistoricalBaseline($0) }
            .map { (distanceMeters: $0.distanceMeters, durationSeconds: $0.durationSeconds) })
    }

    /// Average pace over runs that already passed `qualifiesForHistoricalBaseline`; nil below `minimumRuns`.
    static func historicalAveragePace(
        qualifying runs: [(distanceMeters: Double, durationSeconds: TimeInterval)],
        minimumRuns: Int = minHistoricalRuns
    ) -> TimeInterval? {
        guard runs.count >= max(1, minimumRuns) else { return nil }
        var totalDist: Double = 0
        var totalTime: TimeInterval = 0
        for run in runs {
            guard run.distanceMeters > 0, run.durationSeconds > 0 else { continue }
            totalDist += run.distanceMeters
            totalTime += run.durationSeconds
        }
        guard totalDist > 50, totalTime > 0 else { return nil }
        return totalTime / (totalDist / mileMeters)
    }

    static func qualifiesForHistoricalBaseline(_ session: RunSession) -> Bool {
        qualifiesForHistoricalBaseline(
            treadmillMode: session.treadmillMode,
            isHIIT: session.runMode == .hiit,
            ended: session.endedAt != nil,
            distanceMeters: session.distanceMeters,
            durationSeconds: session.durationSeconds,
            route: { session.route }
        )
    }

    /// `route` is only decoded when the cheap checks pass. HIIT doesn't count: its GPS distance over mostly
    /// stationary work (e.g. 2.2 mi in 48 min ≈ 22 min/mi) drags "your usual pace" so slow that ordinary runs
    /// color all green. Walks recorded as runs do the same (three 19–22 min/mi walks moved the author's 9:40
    /// to 10:28, 2026-10-14), so whole-session paces slower than 15:00/mi don't count either.
    static func qualifiesForHistoricalBaseline(
        treadmillMode: Bool,
        isHIIT: Bool,
        ended: Bool,
        distanceMeters: Double,
        durationSeconds: TimeInterval,
        route: () -> [RouteCoordinate]
    ) -> Bool {
        guard !treadmillMode, !isHIIT, ended, distanceMeters >= minDisplacementMeters else { return false }
        guard durationSeconds / (distanceMeters / mileMeters) <= slowestRunningPaceSecondsPerMile else { return false }
        // Must leave start by > 30 m. Stops at the first point that does (usually within seconds of the start).
        let points = route()
        guard let first = points.first else { return true }
        let start = CLLocation(latitude: first.latitude, longitude: first.longitude)
        return points.contains {
            CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: start) > minDisplacementMeters
        }
    }

    private static func paceBaseline(for session: RunSession, historicalSessions: [RunSession]) -> TimeInterval {
        historicalAveragePace(from: historicalSessions)
            ?? ownAveragePace(
                averagePaceSecondsPerMile: session.averagePaceSecondsPerMile,
                distanceMeters: session.distanceMeters,
                durationSeconds: session.durationSeconds
            )
    }

    /// Fallback baseline when there isn't enough history: this run's own average. (The first minute used to
    /// anchor it, but a GPS fix jump at the start can read as 4:00/mi and turn the whole map red.)
    static func ownAveragePace(
        averagePaceSecondsPerMile: TimeInterval?,
        distanceMeters: Double,
        durationSeconds: TimeInterval
    ) -> TimeInterval {
        if let averagePaceSecondsPerMile, averagePaceSecondsPerMile > 0 { return averagePaceSecondsPerMile }
        guard distanceMeters > 0, durationSeconds > 0 else { return 600 }
        return durationSeconds / (distanceMeters / mileMeters)
    }

    /// Same green → yellow → red scale as the route map.
    static func gradientColor(pace: TimeInterval, baseline: TimeInterval) -> Color {
        colorForGradientT(gradientT(pace: pace, baseline: baseline))
    }

    // MARK: - Distance markers / splits

    /// Moving time at each whole multiple of `meters` (e.g. every mile) along the route.
    static func distanceMarkers(in samples: [RouteSample], every meters: Double) -> [RouteDistanceMarker] {
        guard meters > 0, samples.count > 1 else { return [] }
        var markers: [RouteDistanceMarker] = []
        var next = meters
        var index = 1
        // One step per pass: emit the marker this sample crosses, or move to the next sample.
        while index < samples.count {
            if samples[index].distanceMeters >= next {
                markers.append(RouteDistanceMarker(
                    id: markers.count + 1,
                    movingSeconds: movingSeconds(atDistance: next, between: samples[index - 1], and: samples[index])
                ))
                next += meters
            } else {
                index += 1
            }
        }
        return markers
    }

    /// Split lengths worth charting: at least two full splits, so a 1 mi run offers 0.25 and 0.5 mi.
    static func availableSplitLengths(totalMeters: Double) -> [RunSplitLength] {
        RunSplitLength.allCases.filter { totalMeters >= 2 * $0.meters }
    }

    /// Moving-time splits along the route, plus a trailing partial split when enough distance is left over.
    static func splits(from samples: [RouteSample], length: RunSplitLength) -> [RunSplit] {
        guard samples.count > 1, let last = samples.last else { return [] }
        var result: [RunSplit] = []
        var splitStartSeconds: TimeInterval = 0
        var splitStartMeters: Double = 0
        var boundary = length.meters
        var index = 1
        // One step per pass: close the split this sample crosses, or move to the next sample.
        while index < samples.count {
            guard samples[index].distanceMeters >= boundary else {
                index += 1
                continue
            }
            let crossedAt = movingSeconds(atDistance: boundary, between: samples[index - 1], and: samples[index])
            result.append(RunSplit(
                id: result.count + 1,
                distanceMeters: length.meters,
                seconds: crossedAt - splitStartSeconds,
                isPartial: false
            ))
            splitStartSeconds = crossedAt
            splitStartMeters = boundary
            boundary += length.meters
        }

        let leftover = last.distanceMeters - splitStartMeters
        if leftover >= max(30, length.meters * 0.05), last.movingSeconds > splitStartSeconds {
            result.append(RunSplit(
                id: result.count + 1,
                distanceMeters: leftover,
                seconds: last.movingSeconds - splitStartSeconds,
                isPartial: true
            ))
        }
        return result
    }

    private static func movingSeconds(atDistance meters: Double, between a: RouteSample, and b: RouteSample) -> TimeInterval {
        let span = b.distanceMeters - a.distanceMeters
        let fraction = span > 0 ? min(1, max(0, (meters - a.distanceMeters) / span)) : 1
        return a.movingSeconds + fraction * (b.movingSeconds - a.movingSeconds)
    }

    // MARK: - Private helpers

    /// Wall-clock offsets with pauses taken out. A long gap that still covered real ground is a GPS dropout
    /// mid-run, so it keeps its time.
    private static func movingTimeline(elapsed: [TimeInterval], cumulative: [Double]) -> [TimeInterval] {
        var moving = [TimeInterval](repeating: 0, count: elapsed.count)
        guard elapsed.count > 1 else { return moving }
        for index in 1..<elapsed.count {
            let dt = max(0, elapsed[index] - elapsed[index - 1])
            let dd = cumulative[index] - cumulative[index - 1]
            let paused = dt > pauseGapSeconds && dd / dt < pauseSpeedMetersPerSecond
            moving[index] = moving[index - 1] + (paused ? 0 : dt)
        }
        // "Pauses" covering most of the run mean the points were just logged sparsely (old or synthetic
        // routes), not that the runner stopped — keep wall-clock time.
        if let total = elapsed.last, total > 0, moving[moving.count - 1] < total * 0.25 {
            return elapsed
        }
        return moving
    }

    /// Current pace, Gaussian-weighted in time (three stacked box passes; σ ≈ the box half-width) so a GPS blip
    /// fades in and out instead of stepping the line. σ scales with run length — 15 s for a short run up to 60 s
    /// for a long one. Segments faster than any runner (GPS fix jumps, usually right at the start) are dropped
    /// from both distance and time, and so is standing time, so the line shows running pace into and out of a
    /// stop rather than smearing the stop across the minute around it (the chart marks stops separately).
    /// Also returns speed over ±6 s for stop detection and the spread band.
    private static func paceSeries(moving: [TimeInterval], cumulative: [Double]) -> (pace: [TimeInterval], rawSpeed: [Double]) {
        let count = moving.count
        var meters = [Double](repeating: 0, count: count)
        var seconds = [TimeInterval](repeating: 0, count: count)
        for index in 1..<max(count, 1) {
            let dt = moving[index] - moving[index - 1]
            let dd = cumulative[index] - cumulative[index - 1]
            guard dt > 0, GPSSegmentFilter.isPlausible(distanceMeters: dd, seconds: dt) else { continue }
            meters[index] = dd
            seconds[index] = dt
        }

        let near = windowEdges(moving, halfWidth: 6)
        let nearMeters = boxSums(meters, near)
        let nearSeconds = boxSums(seconds, near)
        var rawSpeeds = [Double](repeating: 0, count: count)
        var movingMeters = meters
        var movingSeconds = seconds
        for index in 0..<count where nearSeconds[index] > 0 {
            rawSpeeds[index] = nearMeters[index] / nearSeconds[index]
            if rawSpeeds[index] < standingSpeedMetersPerSecond {
                movingMeters[index] = 0
                movingSeconds[index] = 0
            }
        }

        let sigma = min(60, max(15, (moving.last ?? 0) / 130))
        let wide = windowEdges(moving, halfWidth: sigma)
        let smoothMeters = boxSums(boxSums(boxSums(movingMeters, wide), wide), wide)
        let smoothSeconds = boxSums(boxSums(boxSums(movingSeconds, wide), wide), wide)

        var paces = [TimeInterval](repeating: maxPace, count: count)
        for index in 0..<count {
            guard smoothSeconds[index] > 0 else { continue }
            let speed = smoothMeters[index] / smoothSeconds[index]
            if speed >= minMovingSpeedMetersPerSecond {
                paces[index] = min(maxPace, max(minPace, mileMeters / speed))
            }
        }
        return (paces, rawSpeeds)
    }

    /// First and last point within `halfWidth` seconds of each point. Times only increase, so each edge only
    /// moves one way: one pass apiece.
    private static func windowEdges(_ moving: [TimeInterval], halfWidth: TimeInterval) -> (start: [Int], end: [Int]) {
        let count = moving.count
        var start = [Int](repeating: 0, count: count)
        var point = 0
        var edge = 0
        while point < count {
            if moving[edge] < moving[point] - halfWidth {
                edge += 1
            } else {
                start[point] = edge
                point += 1
            }
        }
        var end = [Int](repeating: max(count - 1, 0), count: count)
        point = count - 1
        edge = count - 1
        while point >= 0 {
            if moving[edge] > moving[point] + halfWidth {
                edge -= 1
            } else {
                end[point] = edge
                point -= 1
            }
        }
        return (start, end)
    }

    /// Each point's sum of `values` over its window, via prefix sums.
    private static func boxSums(_ values: [Double], _ edges: (start: [Int], end: [Int])) -> [Double] {
        var prefix = [Double](repeating: 0, count: values.count + 1)
        for index in values.indices {
            prefix[index + 1] = prefix[index] + values[index]
        }
        return values.indices.map { prefix[edges.end[$0] + 1] - prefix[edges.start[$0]] }
    }

    private static func overallPaceSecondsPerMile(distanceMeters: Double, elapsedSeconds: TimeInterval) -> TimeInterval {
        guard distanceMeters > 5, elapsedSeconds > 1 else { return 600 }
        let pace = elapsedSeconds / (distanceMeters / mileMeters)
        return min(maxPace, max(minPace, pace))
    }

    /// 0 faster … 1 slower relative to baseline (±15% of baseline spans the full gradient; current pace
    /// within one run rarely swings wider, and ±25% left most routes the same yellow).
    private static func gradientT(pace: TimeInterval, baseline: TimeInterval) -> Double {
        guard baseline > 0, pace.isFinite else { return 0.5 }
        let span = baseline * 0.15
        let t = 0.5 + (pace - baseline) / (2 * span)
        return min(1, max(0, t))
    }

    static func colorForGradientT(_ t: Double) -> Color {
        // green (0) → yellow (0.5) → red (1)
        if t < 0.5 {
            let u = t / 0.5
            return Color(
                red: u,
                green: 0.75 + 0.1 * (1 - u),
                blue: 0.15
            )
        } else {
            let u = (t - 0.5) / 0.5
            return Color(
                red: 0.9 + 0.1 * u,
                green: 0.75 * (1 - u),
                blue: 0.12
            )
        }
    }

    private static func smoothPaceSeries(_ samples: [RouteSample]) -> [RouteSample] {
        guard samples.count > 2 else { return samples }
        return samples.enumerated().map { index, sample in
            let i0 = max(0, index - 1)
            let i1 = index
            let i2 = min(samples.count - 1, index + 1)
            let avg = (samples[i0].paceSecondsPerMile + samples[i1].paceSecondsPerMile + samples[i2].paceSecondsPerMile) / 3
            return RouteSample(
                id: sample.id,
                coordinate: sample.coordinate,
                elapsedSeconds: sample.elapsedSeconds,
                movingSeconds: sample.movingSeconds,
                distanceMeters: sample.distanceMeters,
                paceSecondsPerMile: avg,
                currentPaceSecondsPerMile: sample.currentPaceSecondsPerMile,
                rawSpeedMetersPerSecond: sample.rawSpeedMetersPerSecond,
                paceComparison: sample.paceComparison,
                paceGradientT: sample.paceGradientT
            )
        }
    }

    private static func comparePace(_ pace: TimeInterval, to average: TimeInterval) -> PaceComparison {
        let delta = pace - average
        let tolerance = average * 0.08
        if delta < -tolerance { return .faster }
        if delta > tolerance { return .slower }
        return .onTarget
    }

    /// Segment length, or 0 when it implies a pace no runner holds (route point still draws).
    private static func plausibleDistance(from: RouteCoordinate, to: RouteCoordinate) -> Double {
        GPSSegmentFilter.countedDistance(from: from, to: to, meters: distance(from: from, to: to))
    }

    private static func distance(from: RouteCoordinate, to: RouteCoordinate) -> Double {
        let a = CLLocation(latitude: from.latitude, longitude: from.longitude)
        let b = CLLocation(latitude: to.latitude, longitude: to.longitude)
        return a.distance(from: b)
    }
}
