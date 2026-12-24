import CloudKit
import Foundation
import UIKit
import UserNotifications

/// Registers for remote notifications (APNs device token).
/// POSTs the token to `/v1/me/device-token` **only** when the commercial AWS community API is configured.
/// With CloudKit-local community, we still accept APNs tokens for future use but do not call the archived API.
@MainActor
final class PushRegistration: NSObject {
    static let shared = PushRegistration()

    private var lastTokenHex: String?

    private override init() {
        super.init()
    }

    /// Register for a device token when the user is authenticated and notifications are allowed.
    /// Does **not** prompt for permission — call after `NotificationService` grants access.
    func registerIfAppropriate() {
        guard AuthSessionManager.shared.isAuthenticated else {
            #if DEBUG
            print("PushRegistration: skip — not authenticated")
            #endif
            return
        }

        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                UIApplication.shared.registerForRemoteNotifications()
                #if DEBUG
                print("PushRegistration: registerForRemoteNotifications (authorized)")
                #endif
                if let lastTokenHex {
                    await postTokenIfCloudEnabled(lastTokenHex)
                }
            case .notDetermined:
                #if DEBUG
                print("PushRegistration: skip — permission not determined")
                #endif
            case .denied:
                #if DEBUG
                print("PushRegistration: notifications denied in Settings")
                #endif
            @unknown default:
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    func didRegister(deviceToken data: Data) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        lastTokenHex = hex
        #if DEBUG
        print("PushRegistration: got APNs token prefix=\(hex.prefix(12))…")
        #endif
        Task {
            await postTokenIfCloudEnabled(hex)
        }
    }

    func didFail(error: Error) {
        #if DEBUG
        print("PushRegistration: APNs registration failed — \(error.localizedDescription)")
        #endif
    }

    private func postTokenIfCloudEnabled(_ hex: String) async {
        guard AuthSessionManager.shared.isAuthenticated else { return }
        // AWS community stack archived — do not spam “API not configured”.
        guard APIConfiguration.isConfigured else {
            #if DEBUG
            print("PushRegistration: token kept locally (community HTTP API off; CloudKit path)")
            #endif
            return
        }
        do {
            try await CadenceAPIClient.shared.registerDeviceToken(hex)
            #if DEBUG
            print("PushRegistration: device token registered with API")
            #endif
        } catch {
            #if DEBUG
            print("PushRegistration: API register failed — \(error.localizedDescription)")
            #endif
        }
    }
}

/// Thin UIApplicationDelegate for APNs device token callbacks.
final class CadenceAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            PushRegistration.shared.didRegister(deviceToken: deviceToken)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Task { @MainActor in
            PushRegistration.shared.didFail(error: error)
        }
    }

    func application(
        _ application: UIApplication,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        Task { @MainActor in
            do {
                try await CloudKitShareService.shared.acceptShare(metadata: cloudKitShareMetadata)
                await FriendsRepository.shared.refreshFriendsAndRequests()
                DeepLinkRouter.shared.lastMessage = "Share accepted."
            } catch {
                DeepLinkRouter.shared.lastMessage = error.localizedDescription
            }
        }
    }
}
