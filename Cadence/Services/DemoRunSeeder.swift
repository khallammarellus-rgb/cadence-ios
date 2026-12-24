import Foundation
import SwiftData

enum DemoRunSeeder {
    /// Canonical key; legacy `semperRun.*` still honored once for migration.
    private static let seedKey = "cadence.demoPaceRunsSeeded"
    private static let legacySeedKey = "semperRun.demoPaceRunsSeeded"
    private static let mileMeters = 1609.34

    private struct DemoSpec {
        let miles: Double
        let paceMinutes: Double
        let daysAgo: Int
    }

    private static let specs: [DemoSpec] = [
        DemoSpec(miles: 3.0, paceMinutes: 8.4, daysAgo: 1),
        DemoSpec(miles: 4.4, paceMinutes: 9.1, daysAgo: 3),
        DemoSpec(miles: 7.0, paceMinutes: 8.75, daysAgo: 5),
        DemoSpec(miles: 3.1, paceMinutes: 10.2, daysAgo: 7),
        DemoSpec(miles: 4.9, paceMinutes: 9.55, daysAgo: 9)
    ]

    static func seedIfNeeded(context: ModelContext, existingCompletedCount: Int) {
        if UserDefaults.standard.bool(forKey: seedKey)
            || UserDefaults.standard.bool(forKey: legacySeedKey) {
            // Migrate legacy flag so we do not re-seed after rename.
            UserDefaults.standard.set(true, forKey: seedKey)
            return
        }
        guard existingCompletedCount < 5 else { return }

        for spec in specs {
            let session = makeSession(for: spec)
            context.insert(session)
        }

        try? context.save()
        UserDefaults.standard.set(true, forKey: seedKey)
    }

    private static func makeSession(for spec: DemoSpec) -> RunSession {
        let distanceMeters = spec.miles * mileMeters
        let paceSeconds = spec.paceMinutes * 60
        let durationSeconds = paceSeconds * spec.miles
        let endedAt = Calendar.current.date(byAdding: .day, value: -spec.daysAgo, to: .now) ?? .now
        let startedAt = endedAt.addingTimeInterval(-durationSeconds)
        let route = syntheticRoute(
            distanceMeters: distanceMeters,
            durationSeconds: durationSeconds,
            startedAt: startedAt,
            basePaceSeconds: paceSeconds
        )

        return RunSession(
            startedAt: startedAt,
            endedAt: endedAt,
            distanceMeters: distanceMeters,
            durationSeconds: durationSeconds,
            averagePaceSecondsPerMile: paceSeconds,
            runMode: .distance,
            gpsEnabled: true,
            treadmillMode: false,
            route: route
        )
    }

    private static func syntheticRoute(
        distanceMeters: Double,
        durationSeconds: TimeInterval,
        startedAt: Date,
        basePaceSeconds: TimeInterval
    ) -> [RouteCoordinate] {
        let pointCount = 80
        var route: [RouteCoordinate] = []
        var lat = 38.5431
        var lon = -77.3197

        for index in 0..<pointCount {
            let progress = Double(index) / Double(pointCount - 1)
            let wobble = sin(progress * .pi * 4) * 0.08
            let paceFactor = 1 + wobble
            let pace = basePaceSeconds * paceFactor
            let speed = mileMeters / pace

            lat += 0.00012 * cos(progress * .pi * 2)
            lon += 0.00018 * sin(progress * .pi * 2)

            let timestamp = startedAt.addingTimeInterval(durationSeconds * progress)
            route.append(RouteCoordinate(
                latitude: lat,
                longitude: lon,
                timestamp: timestamp,
                speedMetersPerSecond: speed
            ))
        }

        return route
    }
}