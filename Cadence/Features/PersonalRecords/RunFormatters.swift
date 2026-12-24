import Foundation

enum RunFormatters {
    static func distance(_ meters: Double, unit: DistanceUnit) -> String {
        switch unit {
        case .miles: String(format: "%.2f mi", meters / 1609.34)
        case .kilometers: String(format: "%.2f km", meters / 1000)
        }
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds) / 3600
        let minutes = (Int(seconds) % 3600) / 60
        let secs = Int(seconds) % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    static func pace(_ secondsPerMile: TimeInterval) -> String {
        String(format: "%d:%02d /mi", Int(secondsPerMile) / 60, Int(secondsPerMile) % 60)
    }

    static func shortDateTime(_ date: Date) -> String {
        shortDateTimeFormatter.string(from: date)
    }

    static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date)
    }

    // Built once: these run for every row on every render.
    private static let shortDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter
    }()
}