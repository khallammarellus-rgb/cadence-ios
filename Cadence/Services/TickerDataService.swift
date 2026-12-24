import CoreLocation
import Foundation
import OSLog
import WeatherKit

struct TickerSnapshot {
    var feelsLikeF: Double = 72
    var humidity: Int = 50
    var city: String = "—"
    var flagCondition: HeatFlagCondition = .green
    var quote: String = ""
    var timeString: String = ""
    var dateString: String = ""
    /// True after a successful WeatherKit reading this session.
    var hasWeatherReading: Bool = false
    /// "Apple Weather" | nil
    var weatherSource: String? = nil
    /// Apple Weather UV index and daylight at the reading (heat horizon: sun outside habit).
    var uvIndex: Int? = nil
    var isDaylight: Bool? = nil
    /// When the current reading arrived (nil before the first one).
    var readingDate: Date? = nil
}

@MainActor
final class TickerDataService: NSObject, ObservableObject {
    @Published var snapshot = TickerSnapshot()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Weather")

    private let manager = CLLocationManager()
    private var lastLocation: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        refreshClock()
        snapshot.quote = quoteOfTheDay()
    }

    func start() {
        // Never ask from the ticker: location is requested in context when a run starts.
        // Until then weather uses the fallback climate.
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
        Task { await refreshWeatherIfPossible() }
    }

    func refreshClock() {
        let now = Date()
        snapshot.timeString = Self.timeFormatter.string(from: now)
        snapshot.dateString = Self.dateFormatter.string(from: now)
    }

    /// Today's line from the skin's pool (the service's own, or every line for CADENCE).
    private func quoteOfTheDay() -> String {
        ServiceQuotesProvider.quoteOfTheDay().tickerLine
    }

    /// Re-fetch weather when a coordinate is known (e.g. after a long run before Exertion log).
    func refreshWeather() {
        Task { await refreshWeatherIfPossible() }
    }

    /// Apple WeatherKit only. Coordinates stay with Apple. No third-party weather URL.
    private func refreshWeatherIfPossible() async {
        guard let location = lastLocation else { return }
        _ = await fetchWeatherKit(for: location)
    }

    @discardableResult
    private func fetchWeatherKit(for location: CLLocation) async -> Bool {
        do {
            let weather = try await WeatherService.shared.weather(for: location)
            let current = weather.currentWeather
            let feelsLike = current.apparentTemperature.converted(to: .fahrenheit).value
            let humidityPct = Int((current.humidity * 100).rounded())
            let prevF = Int(snapshot.feelsLikeF.rounded())
            let prevH = snapshot.humidity
            let wasUnread = !snapshot.hasWeatherReading
            snapshot.feelsLikeF = feelsLike
            snapshot.humidity = max(0, min(100, humidityPct))
            snapshot.flagCondition = HeatFlagCondition.from(feelsLikeFahrenheit: feelsLike)
            snapshot.uvIndex = current.uvIndex.value
            snapshot.isDaylight = current.isDaylight
            snapshot.readingDate = Date()
            snapshot.hasWeatherReading = true
            snapshot.weatherSource = "Apple Weather"
            let newF = Int(feelsLike.rounded())
            if wasUnread || prevF != newF || prevH != humidityPct {
                Self.log.notice("WeatherKit OK feels=\(newF)°F humidity=\(humidityPct)%")
            }
            return true
        } catch {
            Self.log.notice("WeatherKit failed — \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func resolveCity(for location: CLLocation) async {
        let geocoder = CLGeocoder()
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            if let city = placemarks.first?.locality {
                snapshot.city = city
            }
        } catch {
            snapshot.city = "—"
        }
    }

    var tickerText: String {
        let flag = snapshot.flagCondition.displayName
        return [
            "Feels \(Int(snapshot.feelsLikeF))°F",
            "Humidity \(snapshot.humidity)%",
            snapshot.timeString,
            snapshot.dateString,
            snapshot.city,
            "Flag Condition: \(flag)",
            snapshot.quote
        ].joined(separator: "   ·   ")
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE MMM d"
        return f
    }()
}

extension TickerDataService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if manager.authorizationStatus == .authorizedWhenInUse ||
                manager.authorizationStatus == .authorizedAlways {
                manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            lastLocation = location
            await resolveCity(for: location)
            await refreshWeatherIfPossible()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
