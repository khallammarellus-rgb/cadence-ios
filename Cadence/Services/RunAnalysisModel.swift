import CoreLocation
import Foundation

// MARK: - Run Analysis model

/// Everything Run Analysis draws, built once per opened run off the main actor. Before R1 the view re-derived
/// all of it from JSON on every read (~10× per render, and again on every scrubber drag frame).
struct RunAnalysisModel {
    /// Full-resolution samples: scrubber selection and the readout line. Ordered by time.
    let samples: [RouteSample]
    /// ~120 averaged points for the pace line and its spread band, split into segments at stops.
    let paceLine: [PaceChartPoint]
    /// Standing stops (the line breaks) and auto-pauses (a marker only), in moving time.
    let stops: [RunStop]
    /// Banded, simplified pace-gradient polylines.
    let segments: [ColoredRouteSegment]
    /// Simplified single line (start/finish markers, single-color fallback).
    let mapLine: [CLLocationCoordinate2D]
    /// Full-resolution path (walking directions, Open in Maps).
    let coordinates: [CLLocationCoordinate2D]
    /// Heart rate averaged into ≤ 120 equal-time points (chart, overlay and readout).
    let heartRate: [HeartRateSample]
    let intervalEvents: [IntervalEvent]
    /// This run's average pace: the dashed reference line.
    let averagePace: TimeInterval
    /// Pace the split bars are colored against (same baseline as the map).
    let colorBaseline: TimeInterval
    /// Pace chart y range, faster on top. Nil when there's no route to chart.
    let paceAxis: ChartAxisRange?
    /// Heart-rate overlay range, mapped onto the pace axis. Nil without heart-rate samples.
    let heartRateAxis: ChartAxisRange?
    let mileMarkers: [RouteDistanceMarker]
    /// Splits for each length this run is long enough for, shortest first.
    let splits: [(length: RunSplitLength, splits: [RunSplit])]

    /// The standing stop covering `moving` seconds, if any.
    func stop(atMoving moving: TimeInterval) -> RunStop? {
        stops.first { !$0.isPause && $0.start <= moving && moving <= $0.end }
    }

    /// Index into `samples` nearest to `moving` seconds (the chart's x axis). O(log n).
    func sampleIndex(nearestMoving moving: TimeInterval) -> Int? {
        Self.nearestIndex(in: samples, to: moving, key: \.movingSeconds)
    }

    /// Heart rate nearest to `moving` seconds, if a sample is within 30 s. O(log n).
    func heartRate(nearMoving moving: TimeInterval) -> Double? {
        guard let index = Self.nearestIndex(in: heartRate, to: moving, key: \.offsetSeconds),
              abs(heartRate[index].offsetSeconds - moving) <= 30 else { return nil }
        return heartRate[index].bpm
    }

    /// Binary search over items already ordered by `key`.
    private static func nearestIndex<T>(in items: [T], to target: Double, key: (T) -> Double) -> Int? {
        guard !items.isEmpty else { return nil }
        var low = 0
        var high = items.count - 1
        while low < high {
            let mid = (low + high) / 2
            if key(items[mid]) < target { low = mid + 1 } else { high = mid }
        }
        if low > 0, abs(key(items[low - 1]) - target) <= abs(key(items[low]) - target) {
            return low - 1
        }
        return low
    }

    /// Pace-axis position for a heart rate, so the overlay shares the chart without a second scale.
    func paceAxisPosition(forBPM bpm: Double) -> Double? {
        guard let paceAxis, let heartRateAxis, heartRateAxis.span > 0 else { return nil }
        let fraction = min(1, max(0, (bpm - heartRateAxis.lower) / heartRateAxis.span))
        // Higher heart rate sits higher — toward the fast end of the pace axis.
        return paceAxis.upper - fraction * paceAxis.span
    }
}

/// A padded value range with round tick marks.
struct ChartAxisRange {
    let lower: Double
    let upper: Double
    let ticks: [Double]

    var span: Double { upper - lower }

    /// Covers the 5th–95th percentile of `values` (plus `include`), so a stop or a GPS glitch can't flatten the
    /// rest of the line; outliers are pinned to the edge when drawn.
    static func fitting(_ values: [Double], include: [Double] = [], minimumSpan: Double, step: (Double) -> Double) -> ChartAxisRange? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let p05 = sorted[Int(Double(sorted.count - 1) * 0.05)]
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        var lower = ([p05] + include).min() ?? p05
        var upper = ([p95] + include).max() ?? p95
        if upper - lower < minimumSpan {
            let mid = (upper + lower) / 2
            lower = mid - minimumSpan / 2
            upper = mid + minimumSpan / 2
        }
        let pad = (upper - lower) * 0.12
        let stride = step(upper - lower + 2 * pad)
        lower = ((lower - pad) / stride).rounded(.down) * stride
        upper = ((upper + pad) / stride).rounded(.up) * stride
        let ticks = Swift.stride(from: lower, through: upper, by: stride).map { $0 }
        return ChartAxisRange(lower: lower, upper: upper, ticks: ticks)
    }
}

enum RunAnalysisLoader {
    private struct PeerToCheck {
        let id: UUID
        let treadmillMode: Bool
        let isHIIT: Bool
        let ended: Bool
        let distanceMeters: Double
        let durationSeconds: TimeInterval
        let routeJSON: String?
    }

    private struct Input {
        let routeJSON: String?
        let heartRateJSON: String?
        let intervalEventsJSON: String?
        let startedAt: Date
        let durationSeconds: TimeInterval
        let distanceMeters: Double
        let averagePaceSecondsPerMile: TimeInterval?
        let treadmillMode: Bool
        let isHIIT: Bool
        /// Peers already known to count toward the pace baseline: (distance, duration).
        let qualifyingPeers: [(distanceMeters: Double, durationSeconds: TimeInterval)]
        let peersToCheck: [PeerToCheck]
    }

    /// Does this run count toward the all-time pace baseline? Needs its route, and a run's route never changes
    /// after it's saved, so each one is decoded for this at most once per launch.
    @MainActor private static var baselineQualifiers: [UUID: Bool] = [:]

    /// Copies plain values out of SwiftData here, builds the model detached, and remembers new baseline flags.
    @MainActor
    static func load(session: RunSession, peers: [RunSession]) async -> RunAnalysisModel {
        let (qualifying, toCheck) = partition(peers.filter { $0.id != session.id })
        let input = Input(
            routeJSON: session.routeJSON,
            heartRateJSON: session.heartRateSamplesJSON,
            intervalEventsJSON: session.intervalEventsJSON,
            startedAt: session.startedAt,
            durationSeconds: session.durationSeconds,
            distanceMeters: session.distanceMeters,
            averagePaceSecondsPerMile: session.averagePaceSecondsPerMile,
            treadmillMode: session.treadmillMode,
            isHIIT: session.runMode == .hiit,
            qualifyingPeers: qualifying,
            peersToCheck: toCheck
        )
        let (model, checked) = await Task.detached(priority: .userInitiated) { build(input) }.value
        for (id, qualifies) in checked {
            baselineQualifiers[id] = qualifies
        }
        return model
    }

    /// The Records / Runner Analysis "Avg Pace" over `runs` (a period's, or all of them), by the rule Run
    /// Analysis colors against: total time over total distance, walks, HIIT and treadmill left out. Nil when
    /// none count. Call from a `.task`; routes not seen yet this launch are decoded off the main actor.
    @MainActor
    static func averagePace(over runs: [RunSession]) async -> TimeInterval? {
        let (known, toCheck) = partition(runs)
        var qualifying = known
        if !toCheck.isEmpty {
            let (counted, checked) = await Task.detached(priority: .userInitiated) {
                var counted: [(distanceMeters: Double, durationSeconds: TimeInterval)] = []
                let checked = check(toCheck, into: &counted)
                return (counted, checked)
            }.value
            qualifying += counted
            for (id, qualifies) in checked {
                baselineQualifiers[id] = qualifies
            }
        }
        return RunRouteAnalyzer.historicalAveragePace(qualifying: qualifying, minimumRuns: 1)
    }

    /// Runs already known to count toward the baseline, and the rest, whose routes still need a look.
    @MainActor
    private static func partition(
        _ runs: [RunSession]
    ) -> ([(distanceMeters: Double, durationSeconds: TimeInterval)], [PeerToCheck]) {
        var qualifying: [(distanceMeters: Double, durationSeconds: TimeInterval)] = []
        var toCheck: [PeerToCheck] = []
        for run in runs {
            if let known = baselineQualifiers[run.id] {
                if known { qualifying.append((run.distanceMeters, run.durationSeconds)) }
            } else {
                toCheck.append(PeerToCheck(
                    id: run.id,
                    treadmillMode: run.treadmillMode,
                    isHIIT: run.runMode == .hiit,
                    ended: run.endedAt != nil,
                    distanceMeters: run.distanceMeters,
                    durationSeconds: run.durationSeconds,
                    routeJSON: run.routeJSON
                ))
            }
        }
        return (qualifying, toCheck)
    }

    /// Settles the runs `partition` couldn't, adding the ones that count to `qualifying`. Decodes routes.
    private static func check(
        _ peers: [PeerToCheck],
        into qualifying: inout [(distanceMeters: Double, durationSeconds: TimeInterval)]
    ) -> [(UUID, Bool)] {
        peers.map { peer in
            let qualifies = RunRouteAnalyzer.qualifiesForHistoricalBaseline(
                treadmillMode: peer.treadmillMode,
                isHIIT: peer.isHIIT,
                ended: peer.ended,
                distanceMeters: peer.distanceMeters,
                durationSeconds: peer.durationSeconds,
                route: { RunSession.decodeRoute(peer.routeJSON) }
            )
            if qualifies { qualifying.append((peer.distanceMeters, peer.durationSeconds)) }
            return (peer.id, qualifies)
        }
    }

    private static func build(_ input: Input) -> (RunAnalysisModel, [(UUID, Bool)]) {
        var qualifying = input.qualifyingPeers
        let checked = check(input.peersToCheck, into: &qualifying)

        let route = RunSession.decodeRoute(input.routeJSON)
        let averagePace = RunRouteAnalyzer.ownAveragePace(
            averagePaceSecondsPerMile: input.averagePaceSecondsPerMile,
            distanceMeters: input.distanceMeters,
            durationSeconds: input.durationSeconds
        )
        // Colors compare against the runner's all-time pace (author 2026-10-14): every qualifying outdoor run,
        // this one included, with no minimum count. This run's own average only when nothing qualifies.
        let thisRunQualifies = RunRouteAnalyzer.qualifiesForHistoricalBaseline(
            treadmillMode: input.treadmillMode,
            isHIIT: input.isHIIT,
            ended: true,
            distanceMeters: input.distanceMeters,
            durationSeconds: input.durationSeconds,
            route: { route }
        )
        if thisRunQualifies { qualifying.append((input.distanceMeters, input.durationSeconds)) }
        let baseline = RunRouteAnalyzer.historicalAveragePace(qualifying: qualifying, minimumRuns: 1) ?? averagePace
        let samples = RunRouteAnalyzer.samples(
            route: route,
            startedAt: input.startedAt,
            durationSeconds: input.durationSeconds,
            distanceMeters: input.distanceMeters,
            baseline: baseline
        )
        let coordinates = route.clCoordinates
        let heartRate = PaceChartBuilder.heartRatePoints(from: RunSession.decodeJSON(input.heartRateJSON) ?? [])
        let totalMeters = samples.last?.distanceMeters ?? 0
        let stops = PaceChartBuilder.stops(in: samples)
        let model = RunAnalysisModel(
            samples: samples,
            paceLine: PaceChartBuilder.points(from: samples, stops: stops),
            stops: stops,
            segments: RunRouteAnalyzer.stretchSegments(from: samples, baseline: baseline),
            mapLine: RouteGeometry.simplified(coordinates, toleranceMeters: 5),
            coordinates: coordinates,
            heartRate: heartRate,
            intervalEvents: RunSession.decodeJSON(input.intervalEventsJSON) ?? [],
            averagePace: averagePace,
            colorBaseline: baseline,
            paceAxis: ChartAxisRange.fitting(
                samples.map(\.currentPaceSecondsPerMile),
                include: [averagePace],
                minimumSpan: 60,
                step: { $0 <= 150 ? 30 : $0 <= 360 ? 60 : 120 }
            ),
            heartRateAxis: ChartAxisRange.fitting(
                heartRate.map(\.bpm),
                minimumSpan: 20,
                step: { $0 <= 40 ? 10 : 20 }
            ),
            mileMarkers: RunRouteAnalyzer.distanceMarkers(in: samples, every: RunSplitLength.mile.meters),
            splits: RunRouteAnalyzer.availableSplitLengths(totalMeters: totalMeters).map {
                (length: $0, splits: RunRouteAnalyzer.splits(from: samples, length: $0))
            }
        )
        return (model, checked)
    }
}

// MARK: - Pace chart line

/// A stretch where the runner stood still, or an auto-pause (zero length in moving time).
struct RunStop: Identifiable {
    let id: Int
    let start: TimeInterval
    let end: TimeInterval
    let isPause: Bool
}

/// One averaged point on the pace line.
struct PaceChartPoint: Identifiable {
    let id: Int
    let movingSeconds: TimeInterval
    let pace: TimeInterval
    /// Mean ± 1 SD of the few-second pace inside this point's bucket: how steady the running was.
    let spreadFast: TimeInterval
    let spreadSlow: TimeInterval
    /// Increments after each stop, so the line breaks there instead of diving to the slowest pace.
    let segment: Int
}

enum PaceChartBuilder {
    /// Standing for at least this long counts as a stop.
    private static let minStopSeconds: TimeInterval = 8
    private static let mileMeters = 1609.34
    private static let paceRange: ClosedRange<TimeInterval> = (4 * 60)...(20 * 60)

    static func stops(in samples: [RouteSample]) -> [RunStop] {
        var stops: [RunStop] = []
        var stopStart: TimeInterval?
        func close(at end: TimeInterval) {
            if let start = stopStart, end - start >= minStopSeconds {
                stops.append(RunStop(id: stops.count, start: start, end: end, isPause: false))
            }
            stopStart = nil
        }
        for index in samples.indices {
            let sample = samples[index]
            // Auto-pause: nothing was logged while paused, so wall-clock time jumps and moving time doesn't.
            if index > 0,
               (sample.elapsedSeconds - samples[index - 1].elapsedSeconds)
                - (sample.movingSeconds - samples[index - 1].movingSeconds) > 5 {
                close(at: sample.movingSeconds)
                stops.append(RunStop(id: stops.count, start: sample.movingSeconds, end: sample.movingSeconds, isPause: true))
            }
            if sample.rawSpeedMetersPerSecond < RunRouteAnalyzer.standingSpeedMetersPerSecond {
                if stopStart == nil { stopStart = sample.movingSeconds }
            } else {
                close(at: sample.movingSeconds)
            }
        }
        close(at: samples.last?.movingSeconds ?? 0)
        return stops
    }

    /// Averages samples into `count` equal-time buckets. Plain means (not peak-keeping LTTB), so GPS noise
    /// doesn't turn into spikes; the full-resolution samples still drive the readout, splits and averages.
    static func points(from samples: [RouteSample], stops: [RunStop], count: Int = 120) -> [PaceChartPoint] {
        guard let end = samples.last?.movingSeconds, end > 0, count > 0 else { return [] }
        let bucketSeconds = end / Double(count)
        let standing = stops.filter { !$0.isPause }
        var points: [PaceChartPoint] = []
        var bucket = Bucket()
        var bucketEnd = bucketSeconds
        var segment = 0
        var stopIndex = 0
        var wasStopped = false

        for sample in samples {
            let time = sample.movingSeconds
            if stopIndex < standing.count, time > standing[stopIndex].end { stopIndex += 1 }
            let stopped = stopIndex < standing.count && standing[stopIndex].start <= time
            if stopped || time > bucketEnd {
                bucket.flush(into: &points, segment: segment)
                bucketEnd = ((time / bucketSeconds).rounded(.down) + 1) * bucketSeconds
            }
            if stopped {
                wasStopped = true
                continue
            }
            if wasStopped {
                segment += 1
                wasStopped = false
            }
            bucket.add(sample)
        }
        bucket.flush(into: &points, segment: segment)
        return smoothedSpread(points)
    }

    /// Averages each point's band width with two neighbors either side: the band reads as how steady the
    /// running was, without per-bucket GPS jitter making it hairy.
    private static func smoothedSpread(_ points: [PaceChartPoint]) -> [PaceChartPoint] {
        var prefix = [Double](repeating: 0, count: points.count + 1)
        for index in points.indices {
            prefix[index + 1] = prefix[index] + (points[index].spreadSlow - points[index].spreadFast) / 2
        }
        return points.indices.map { index in
            let low = max(0, index - 2)
            let high = min(points.count - 1, index + 2)
            let half = (prefix[high + 1] - prefix[low]) / Double(high - low + 1)
            let point = points[index]
            return PaceChartPoint(
                id: point.id,
                movingSeconds: point.movingSeconds,
                pace: point.pace,
                spreadFast: max(paceRange.lowerBound, point.pace - half),
                spreadSlow: min(paceRange.upperBound, point.pace + half),
                segment: point.segment
            )
        }
    }

    private struct Bucket {
        var count = 0
        var seconds: TimeInterval = 0
        var pace: TimeInterval = 0
        var rawCount = 0
        var rawPace: TimeInterval = 0
        var rawPaceSquared: TimeInterval = 0

        mutating func add(_ sample: RouteSample) {
            count += 1
            seconds += sample.movingSeconds
            pace += sample.currentPaceSecondsPerMile
            guard sample.rawSpeedMetersPerSecond > 0.3 else { return }
            let raw = min(paceRange.upperBound, max(paceRange.lowerBound, mileMeters / sample.rawSpeedMetersPerSecond))
            rawCount += 1
            rawPace += raw
            rawPaceSquared += raw * raw
        }

        mutating func flush(into points: inout [PaceChartPoint], segment: Int) {
            guard count > 0 else { return }
            let mean = pace / Double(count)
            var fast = mean
            var slow = mean
            if rawCount > 1 {
                let rawMean = rawPace / Double(rawCount)
                let spread = max(0, rawPaceSquared / Double(rawCount) - rawMean * rawMean).squareRoot()
                // Centered on the smoothed line so the band never sits off it.
                fast = max(paceRange.lowerBound, mean - spread)
                slow = min(paceRange.upperBound, mean + spread)
            }
            points.append(PaceChartPoint(
                id: points.count,
                movingSeconds: seconds / Double(count),
                pace: mean,
                spreadFast: fast,
                spreadSlow: slow,
                segment: segment
            ))
            self = Bucket()
        }
    }

    /// Averages heart rate into `count` equal-time buckets, the same way as the pace line. Peak-keeping
    /// LTTB kept every sample-to-sample swing, which filled the overlay with a solid band of noise.
    static func heartRatePoints(from samples: [HeartRateSample], count: Int = 120) -> [HeartRateSample] {
        guard count > 0, samples.count > count,
              let start = samples.first?.offsetSeconds, let end = samples.last?.offsetSeconds, end > start
        else { return samples }
        let bucketSeconds = (end - start) / Double(count)
        var seconds = [Double](repeating: 0, count: count)
        var bpm = [Double](repeating: 0, count: count)
        var counts = [Int](repeating: 0, count: count)
        for sample in samples {
            let bucket = min(count - 1, Int((sample.offsetSeconds - start) / bucketSeconds))
            seconds[bucket] += sample.offsetSeconds
            bpm[bucket] += sample.bpm
            counts[bucket] += 1
        }
        return (0..<count).compactMap { bucket in
            guard counts[bucket] > 0 else { return nil }
            let n = Double(counts[bucket])
            return HeartRateSample(offsetSeconds: seconds[bucket] / n, bpm: bpm[bucket] / n)
        }
    }
}

// MARK: - Route geometry

/// Drawing helpers for recorded routes. Pure functions, safe off the main actor.
enum RouteGeometry {
    /// Douglas–Peucker in local meters. Keeps both endpoints, so adjacent polylines still meet.
    /// At 5 m a 1-hour run (~3,600 GPS points) keeps ~50–100 points and looks the same at the zoom levels Cadence uses.
    static func simplified(_ points: [CLLocationCoordinate2D], toleranceMeters: Double) -> [CLLocationCoordinate2D] {
        guard points.count > 2, toleranceMeters > 0 else { return points }
        let origin = points[0]
        let metersPerDegreeLat = 111_320.0
        let metersPerDegreeLon = 111_320.0 * cos(origin.latitude * .pi / 180)
        let xy = points.map {
            (($0.longitude - origin.longitude) * metersPerDegreeLon, ($0.latitude - origin.latitude) * metersPerDegreeLat)
        }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let (ax, ay) = xy[a]
            let dx = xy[b].0 - ax
            let dy = xy[b].1 - ay
            let lengthSquared = dx * dx + dy * dy
            var farthest = -1.0
            var farthestIndex = a
            // metrics: bounded-nesting — each pass scans one span; O(n log n) on real routes.
            for k in (a + 1)..<b {
                let (px, py) = xy[k]
                // Distance to the segment (not the infinite line): loop routes start and end at the same spot.
                let t = lengthSquared > 0 ? max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / lengthSquared)) : 0
                let d = ((px - (ax + t * dx)) * (px - (ax + t * dx)) + (py - (ay + t * dy)) * (py - (ay + t * dy))).squareRoot()
                if d > farthest {
                    farthest = d
                    farthestIndex = k
                }
            }
            if farthest > toleranceMeters {
                keep[farthestIndex] = true
                stack.append((a, farthestIndex))
                stack.append((farthestIndex, b))
            }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }
}
