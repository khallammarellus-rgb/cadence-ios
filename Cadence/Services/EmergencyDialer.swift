import UIKit

@MainActor
enum EmergencyDialer {
    static let darwinNotificationName = "com.cadence.emergency.dial"

    private static var isObserverRegistered = false

    static func registerObserverIfNeeded() {
        guard !isObserverRegistered else { return }
        isObserverRegistered = true

        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            nil,
            emergencyDialCallback,
            darwinNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    static func openPhoneDialer() {
        guard let url = URL(string: "tel:911") else { return }
        UIApplication.shared.open(url)
    }
}

private func emergencyDialCallback(
    _: CFNotificationCenter?,
    _: UnsafeMutableRawPointer?,
    _: CFNotificationName?,
    _: UnsafeRawPointer?,
    _: CFDictionary?
) {
    Task { @MainActor in
        EmergencyDialer.openPhoneDialer()
    }
}