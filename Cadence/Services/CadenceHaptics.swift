import UIKit

/// Lightweight haptic helpers (shallow press = light impact).
enum CadenceHaptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let notify = UINotificationFeedbackGenerator()

    /// Skip track / soft chrome taps.
    static func skip() {
        light.prepare()
        light.impactOccurred(intensity: 0.65)
    }

    /// Destructive delete confirmation or irreversible actions.
    static func delete() {
        heavy.prepare()
        heavy.impactOccurred(intensity: 0.9)
        notify.notificationOccurred(.warning)
    }

    static func lightTap() {
        light.prepare()
        light.impactOccurred(intensity: 0.5)
    }

    static func mediumTap() {
        medium.prepare()
        medium.impactOccurred(intensity: 0.75)
    }
}
