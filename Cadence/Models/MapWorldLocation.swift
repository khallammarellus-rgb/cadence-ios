import CoreLocation
import MapKit

/// Curated Apple Maps places used as the shared News + Landing world.
/// Location is chosen at signed-in session start — not on page visits.
struct MapWorldLocation: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let coordinate: CLLocationCoordinate2D
    let span: MKCoordinateSpan

    static func == (lhs: MapWorldLocation, rhs: MapWorldLocation) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// Eye distance so the existing catalog span fills a looking-down camera.
    var lookingDistance: CLLocationDistance {
        let metersPerDegree = 111_320.0
        let groundHeight = span.latitudeDelta * metersPerDegree
        let halfFOV = 15.0 * Double.pi / 180.0
        return max(800, (groundHeight / 2.0) / tan(halfFOV))
    }

    static let lookingPitch: Double = 18

    static let catalog: [MapWorldLocation] = [
        MapWorldLocation(
            id: "campPendleton",
            name: "Camp Pendleton",
            coordinate: CLLocationCoordinate2D(latitude: 33.3042, longitude: -117.3047),
            span: MKCoordinateSpan(latitudeDelta: 0.14, longitudeDelta: 0.14)
        ),
        MapWorldLocation(
            id: "parrisIsland",
            name: "Parris Island",
            coordinate: CLLocationCoordinate2D(latitude: 32.3616, longitude: -80.6874),
            span: MKCoordinateSpan(latitudeDelta: 0.14, longitudeDelta: 0.14)
        ),
        MapWorldLocation(
            id: "okinawa",
            name: "Okinawa",
            coordinate: CLLocationCoordinate2D(latitude: 26.3344, longitude: 127.8056),
            span: MKCoordinateSpan(latitudeDelta: 0.45, longitudeDelta: 0.45)
        ),
        MapWorldLocation(
            id: "belleau-wood",
            name: "Belleau Wood",
            coordinate: CLLocationCoordinate2D(latitude: 49.0770, longitude: 3.2940),
            span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
        ),
        MapWorldLocation(
            id: "hue-city",
            name: "Hue City",
            coordinate: CLLocationCoordinate2D(latitude: 16.4637, longitude: 107.5909),
            span: MKCoordinateSpan(latitudeDelta: 0.18, longitudeDelta: 0.18)
        ),
        MapWorldLocation(
            id: "fallujah",
            name: "Fallujah",
            coordinate: CLLocationCoordinate2D(latitude: 33.3533, longitude: 43.7833),
            span: MKCoordinateSpan(latitudeDelta: 0.15, longitudeDelta: 0.15)
        ),
        MapWorldLocation(
            id: "sangin",
            name: "Sangin Province",
            coordinate: CLLocationCoordinate2D(latitude: 32.0731, longitude: 64.8362),
            span: MKCoordinateSpan(latitudeDelta: 0.35, longitudeDelta: 0.35)
        ),
    ]

    /// Next catalog entry after `lastID`, wrapping. Unknown / nil → first item.
    static func next(after lastID: String?) -> MapWorldLocation {
        let items = catalog
        guard let lastID, let index = items.firstIndex(where: { $0.id == lastID }) else {
            return items[0]
        }
        return items[(index + 1) % items.count]
    }
}
