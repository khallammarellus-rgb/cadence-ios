import SwiftUI
import UIKit

struct DeviceStatusBarView: View {
    @State private var batteryLevel: Float = 1

    var body: some View {
        HStack(spacing: 7) {
            // The system redraws the clock on the minute; no polling timer.
            TimelineView(.everyMinute) { context in
                Text(context.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
            }

            Spacer()

            Image(systemName: "cellularbars")
            Image(systemName: "wifi")
            Image(systemName: batterySymbol)
        }
        .foregroundStyle(.white)
        .font(.system(size: 14, weight: .semibold))
        .padding(.horizontal, 24)
        .padding(.top, 2)
        .padding(.bottom, 2)
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            refreshBattery()
        }
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            refreshBattery()
        }
    }

    private var batterySymbol: String {
        let level = batteryLevel < 0 ? 1.0 : batteryLevel
        switch level {
        case ..<0.1: return "battery.0"
        case ..<0.35: return "battery.25"
        case ..<0.65: return "battery.50"
        case ..<0.9: return "battery.75"
        default: return "battery.100"
        }
    }

    private func refreshBattery() {
        batteryLevel = UIDevice.current.batteryLevel
    }
}
