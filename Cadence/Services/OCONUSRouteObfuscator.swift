import CoreLocation
import Foundation

/// Scrambles on-device GPS routes for OCONUS privacy. Summaries uploaded to cloud (when enabled)
/// never contain coordinates — this only affects local `routeJSON` storage.
enum OCONUSRouteObfuscator {

    /// Continental US bounding box (approx), excluding Alaska/Hawaii.
    private static let conusLat = 24.5...49.5
    private static let conusLon = -125.0...(-66.0)

    enum Mode: String, CaseIterable, Identifiable {
        case auto
        case on
        case off

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .auto: "Auto"
            case .on: "Always on"
            case .off: "Off"
            }
        }
    }

    /// Whether obfuscation should apply for this user + first fix + settings.
    static func shouldObfuscate(
        userType: UserType,
        firstCoordinate: CLLocationCoordinate2D?,
        mode: Mode
    ) -> Bool {
        switch mode {
        case .off: return false
        case .on: return true
        case .auto:
            let qualifies = userType == .marine // dependent type reserved for later
            guard qualifies else { return false }
            guard let c = firstCoordinate else { return false }
            return !isCONUS(c)
        }
    }

    static func isCONUS(_ c: CLLocationCoordinate2D) -> Bool {
        conusLat.contains(c.latitude) && conusLon.contains(c.longitude)
    }

    /// Translate + light snap so distance shape is roughly preserved but location is useless.
    static func obfuscate(_ route: [RouteCoordinate]) -> [RouteCoordinate] {
        guard !route.isEmpty else { return route }

        let offsetLat = Double.random(in: 0.002...0.018) * (Bool.random() ? 1 : -1) // ~200m–2km
        let offsetLon = Double.random(in: 0.002...0.018) * (Bool.random() ? 1 : -1)
        // ~500 m grid at mid latitudes (~0.0045 deg)
        let grid = 0.0045

        return route.map { point in
            var lat = point.latitude + offsetLat
            var lon = point.longitude + offsetLon
            lat = (lat / grid).rounded() * grid
            lon = (lon / grid).rounded() * grid
            return RouteCoordinate(
                latitude: lat,
                longitude: lon,
                timestamp: point.timestamp,
                speedMetersPerSecond: point.speedMetersPerSecond
            )
        }
    }
}
