import Foundation
import SwiftData
import CoreLocation

/// On-device walk/run plan. Never uploaded. No GPS in CloudKit.
@Model
final class PlannedRoute {
    var id: UUID
    var name: String
    var createdAt: Date
    /// `planned` (MapKit walking directions) or `recorded` (finished GPS run).
    var sourceRaw: String
    var distanceMeters: Double
    var expectedTravelSeconds: Double
    /// JSON array of `{lat, lon}`.
    var coordinatesJSON: String
    /// Local run this recorded plan came from. Nil for MapKit plans.
    var sourceRunId: UUID? = nil

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = .now,
        sourceRaw: String,
        distanceMeters: Double,
        expectedTravelSeconds: Double,
        coordinatesJSON: String,
        sourceRunId: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.sourceRaw = sourceRaw
        self.distanceMeters = distanceMeters
        self.expectedTravelSeconds = expectedTravelSeconds
        self.coordinatesJSON = coordinatesJSON
        self.sourceRunId = sourceRunId
    }

    var coordinates: [CLLocationCoordinate2D] {
        Self.decode(coordinatesJSON)
    }

    static func encode(_ coords: [CLLocationCoordinate2D]) -> String {
        let rows = coords.map { ["lat": $0.latitude, "lon": $0.longitude] }
        guard let data = try? JSONSerialization.data(withJSONObject: rows),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    static func decode(_ json: String) -> [CLLocationCoordinate2D] {
        guard let data = json.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Double]] else {
            return []
        }
        return rows.compactMap { row in
            guard let lat = row["lat"], let lon = row["lon"] else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
    }

    static func existingRecorded(for sessionID: UUID, in context: ModelContext) -> PlannedRoute? {
        let rows = (try? context.fetch(FetchDescriptor<PlannedRoute>())) ?? []
        return rows.first { $0.sourceRunId == sessionID }
    }

    static func saveRecordedRun(
        session: RunSession,
        in context: ModelContext
    ) -> PlannedRoute? {
        if let existing = existingRecorded(for: session.id, in: context) {
            return existing
        }
        let coords = session.route.clCoordinates
        guard coords.count >= 2 else { return nil }
        let miles = session.distanceMeters / 1609.34
        let name = String(format: "Run · %.2f mi", miles)
        let row = PlannedRoute(
            name: name,
            sourceRaw: "recorded",
            distanceMeters: session.distanceMeters,
            expectedTravelSeconds: session.durationSeconds,
            coordinatesJSON: encode(coords),
            sourceRunId: session.id
        )
        context.insert(row)
        try? context.save()
        return row
    }

    /// Start→finish walking directions. Not the recorded GPS polyline.
    static func walkingMapsURL(from coords: [CLLocationCoordinate2D]) -> URL? {
        guard let start = coords.first, let end = coords.last, coords.count >= 2 else { return nil }
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "saddr", value: "\(start.latitude),\(start.longitude)"),
            URLQueryItem(name: "daddr", value: "\(end.latitude),\(end.longitude)"),
            URLQueryItem(name: "dirflg", value: "w")
        ]
        return components?.url
    }

    var walkingMapsURL: URL? {
        Self.walkingMapsURL(from: coordinates)
    }

    var sharePlanText: String {
        let miles = distanceMeters / 1609.34
        var lines = [
            "Cadence route: \(name)",
            String(format: "%.2f mi · walking directions", miles)
        ]
        if let url = walkingMapsURL {
            lines.append(url.absoluteString)
        }
        return lines.joined(separator: "\n")
    }
}
