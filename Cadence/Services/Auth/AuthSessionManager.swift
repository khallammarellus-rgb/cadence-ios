import AuthenticationServices
import Foundation
import OSLog
import Security
import UIKit

struct AuthSession: Equatable {
    /// Stable subject: Apple `user` identifier (local-first), or legacy JWT `sub` if cloud returns.
    let userIdentifier: String
    let idToken: String
    let accessToken: String
    let refreshToken: String?
    let email: String?
    let provider: SignInProvider
    /// When true, tokens are local Apple credentials — do not treat JWT expiry as forced logout.
    let isLocalOnly: Bool
}

enum AuthSessionError: LocalizedError, Equatable {
    case notConfigured
    case cancelled
    case failed(String)
    case needsReauthentication
    case cloudAuthRetired

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            "Cloud sign-in is not configured. Use Sign in with Apple."
        case .cancelled:
            "Sign in was cancelled."
        case .failed(let message):
            message
        case .needsReauthentication:
            "Your session expired. Sign in again with Apple."
        case .cloudAuthRetired:
            "Email/password and Cognito OAuth were retired when the AWS free-trial backend was archived. Use Sign in with Apple."
        }
    }
}

/// Local-first auth: **Sign in with Apple** only.
@MainActor
final class AuthSessionManager: NSObject, ObservableObject {
    static let shared = AuthSessionManager()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Auth")
    /// Set by Delete Account, cleared by the next sign-in: the sign-in screen shows `AccountDeletedNotice`.
    nonisolated static let accountDeletedNoticeKey = "cadence.accountDeletedNotice"

    @Published private(set) var session: AuthSession?
    @Published private(set) var isSigningIn = false

    /// Bumped when Cognito-era keychain payloads must not load after regression.
    private let keychainService = "com.cadence.auth.v2"
    private var appleContinuation: CheckedContinuation<AuthSession, Error>?

    override private init() {
        super.init()
        session = loadStoredSession()
        #if targetEnvironment(simulator)
        // Simulators can't complete Sign in with Apple without an Apple ID; this launch
        // argument fakes a local session for UI review. Compiled out of device builds.
        if session == nil, ProcessInfo.processInfo.arguments.contains("-CadenceSimulatorSession") {
            session = AuthSession(
                userIdentifier: "simulator-review",
                idToken: "",
                accessToken: "",
                refreshToken: nil,
                email: nil,
                provider: .apple,
                isLocalOnly: true
            )
        }
        #endif
        CadenceAPIClient.shared.setAccessTokenProvider { [weak self] in
            try await self?.validIDToken()
        }
    }

    var isAuthenticated: Bool {
        session != nil
    }

    // MARK: - Tokens

    /// Returns a bearer token for cloud API calls when a backend is configured.
    /// Local-only Apple sessions return the last identity token (may be expired); callers must
    /// also gate on `APIConfiguration.isConfigured`.
    func validIDToken() async throws -> String {
        try await tokenWithRefresh(forceRefresh: false)
    }

    func forceRefreshIDToken() async throws -> String {
        try await tokenWithRefresh(forceRefresh: true)
    }

    private func tokenWithRefresh(forceRefresh: Bool) async throws -> String {
        guard let current = session else {
            throw AuthSessionError.needsReauthentication
        }

        // Local-first: no Cognito refresh. Cloud re-plug restores Cognito path from archive.
        if current.isLocalOnly {
            if forceRefresh {
                // Prompt re-auth only when cloud actually needs a fresh Apple JWT.
                throw AuthSessionError.needsReauthentication
            }
            return current.idToken
        }

        if !forceRefresh, !Self.isJWTExpired(current.idToken, skewSeconds: 120) {
            return current.idToken
        }

        // No cloud refresh path active after AWS archive.
        signOut()
        throw AuthSessionError.needsReauthentication
    }

    /// Primary entry for social providers. Only `.apple` is supported post-regression.
    func signIn(with provider: SignInProvider) async throws -> AuthSession {
        isSigningIn = true
        defer { isSigningIn = false }

        switch provider {
        case .apple:
            let session = try await performNativeAppleSignIn()
            persist(session)
            UserDefaults.standard.removeObject(forKey: Self.accountDeletedNoticeKey)
            self.session = session
            return session
        case .google, .microsoft:
            throw AuthSessionError.failed(
                "\(provider.displayName) OAuth was part of the AWS Cognito PoC and is archived. Use Sign in with Apple."
            )
        case .email:
            throw AuthSessionError.cloudAuthRetired
        }
    }

    func signOut() {
        appleContinuation = nil
        session = nil
        clearKeychain()
        // Keep `cadence.didCompleteOnboarding` + lastCommunity* so returning users can restore.
    }

    func currentIDToken() -> String? {
        session?.idToken
    }

    /// Stable account subject (Apple user id). Named for historical Cognito `sub` field on profiles.
    func currentCognitoSub() -> String? {
        session?.userIdentifier
    }

    func currentUserSub() -> String? {
        session?.userIdentifier
    }

    // MARK: - Retired Cognito email API (stubs so call sites fail clearly)

    func signUp(email: String, password: String) async throws {
        throw AuthSessionError.cloudAuthRetired
    }

    func signInWithEmail(email: String, password: String) async throws -> AuthSession {
        throw AuthSessionError.cloudAuthRetired
    }

    func confirmSignUp(email: String, confirmationCode: String) async throws {
        throw AuthSessionError.cloudAuthRetired
    }

    func forgotPassword(email: String) async throws {
        throw AuthSessionError.cloudAuthRetired
    }

    func confirmForgotPassword(email: String, confirmationCode: String, newPassword: String) async throws {
        throw AuthSessionError.cloudAuthRetired
    }

    func resendConfirmationCode(email: String) async throws {
        throw AuthSessionError.cloudAuthRetired
    }

    func changePassword(currentPassword: String, newPassword: String) async throws {
        throw AuthSessionError.cloudAuthRetired
    }

    /// Delete Account: deletes **this user’s** CloudKit community data. False if any of it failed, so the
    /// caller can offer a retry. Signing out and the local wipe are the caller’s job.
    func deleteCloudAccountData() async -> Bool {
        #if CADENCE_DELTA
        return true
        #else
        // Not `CommunityBackendProvider.current`: with "Sync community data with iCloud" off that is the
        // no-op backend, and anything uploaded earlier would stay.
        let result = await CloudKitCommunityBackend.shared.deleteUserCommunityData()
        if !result.succeeded {
            Self.log.error("deleteAccount CloudKit: \(result.errors.joined(separator: "; "), privacy: .public)")
        }
        return result.succeeded
        #endif
    }

    /// Signs out if the user removed Cadence from their Apple Account. Runs stay on this iPhone.
    /// Only `.revoked` counts: `.notFound` and errors also happen offline or without an Apple ID.
    func signOutIfAppleAccessRevoked() async {
        guard let user = session?.userIdentifier else { return }
        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: user)
        guard state == .revoked, session?.userIdentifier == user else { return }
        signOut()
    }

    // MARK: - Native Sign in with Apple

    private func performNativeAppleSignIn() async throws -> AuthSession {
        try await withCheckedThrowingContinuation { continuation in
            self.appleContinuation = continuation

            let provider = ASAuthorizationAppleIDProvider()
            let request = provider.createRequest()
            request.requestedScopes = [.fullName, .email]

            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    // MARK: - JWT helpers (used if cloud JWTs return later)

    static func isJWTExpired(_ token: String, skewSeconds: TimeInterval) -> Bool {
        guard let exp = jwtPayload(token)?["exp"] as? TimeInterval
                ?? (jwtPayload(token)?["exp"] as? Int).map({ TimeInterval($0) }) else {
            return true
        }
        return Date().timeIntervalSince1970 >= (exp - skewSeconds)
    }

    static func jwtPayload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
        payload = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    // MARK: - Keychain

    private func persist(_ session: AuthSession) {
        var payload: [String: String] = [
            "userIdentifier": session.userIdentifier,
            "idToken": session.idToken,
            "accessToken": session.accessToken,
            "refreshToken": session.refreshToken ?? "",
            "provider": session.provider.rawValue,
            "isLocalOnly": session.isLocalOnly ? "1" : "0",
        ]
        if let email = session.email {
            payload["email"] = email
        }
        guard let data = try? JSONEncoder().encode(payload) else { return }
        saveKeychain(data: data, account: "session")
    }

    private func loadStoredSession() -> AuthSession? {
        guard
            let data = loadKeychain(account: "session"),
            let payload = try? JSONDecoder().decode([String: String].self, from: data),
            let userIdentifier = payload["userIdentifier"], !userIdentifier.isEmpty,
            let idToken = payload["idToken"],
            let accessToken = payload["accessToken"],
            let providerRaw = payload["provider"],
            let provider = SignInProvider(rawValue: providerRaw)
        else {
            return nil
        }

        // Only Apple local sessions are valid after AWS regression.
        guard provider == .apple else { return nil }

        let isLocalOnly = (payload["isLocalOnly"] ?? "1") == "1"
        return AuthSession(
            userIdentifier: userIdentifier,
            idToken: idToken,
            accessToken: accessToken,
            refreshToken: payload["refreshToken"].flatMap { $0.isEmpty ? nil : $0 },
            email: payload["email"],
            provider: provider,
            isLocalOnly: isLocalOnly
        )
    }

    private func saveKeychain(data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private func loadKeychain(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return data
    }

    private func clearKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
        ]
        SecItemDelete(query as CFDictionary)
        // Also clear legacy Cognito keychain service so stale sessions do not resurface if code paths change.
        let legacy: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.cadence.auth",
        ]
        SecItemDelete(legacy as CFDictionary)
    }
}

// MARK: - ASAuthorizationController

extension AuthSessionManager: ASAuthorizationControllerDelegate {
    nonisolated func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        Task { @MainActor in
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                appleContinuation?.resume(throwing: AuthSessionError.failed("Invalid Apple credential."))
                appleContinuation = nil
                return
            }

            let userIdentifier = credential.user
            guard !userIdentifier.isEmpty else {
                appleContinuation?.resume(throwing: AuthSessionError.failed("Apple user identifier missing."))
                appleContinuation = nil
                return
            }

            // identityToken is short-lived; we key local sessions on `user` (stable).
            let idToken: String
            if let tokenData = credential.identityToken,
               let token = String(data: tokenData, encoding: .utf8) {
                idToken = token
            } else {
                // Still allow local session without JWT (rare); use opaque marker.
                idToken = "local.apple.\(userIdentifier)"
            }

            var email = credential.email
            if email == nil {
                email = Self.jwtPayload(idToken)?["email"] as? String
            }

            if let given = credential.fullName?.givenName, !given.isEmpty {
                let family = credential.fullName?.familyName ?? ""
                let display = [given, family].filter { !$0.isEmpty }.joined(separator: " ")
                if !display.isEmpty {
                    UserDefaults.standard.set(display, forKey: "lastCommunityDisplayName")
                }
            }
            if let email, !email.isEmpty {
                UserDefaults.standard.set(email, forKey: "lastAppleEmail")
            }

            let session = AuthSession(
                userIdentifier: userIdentifier,
                idToken: idToken,
                accessToken: idToken,
                refreshToken: nil,
                email: email,
                provider: .apple,
                isLocalOnly: true
            )
            appleContinuation?.resume(returning: session)
            appleContinuation = nil
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        Task { @MainActor in
            if (error as NSError).code == ASAuthorizationError.canceled.rawValue {
                appleContinuation?.resume(throwing: AuthSessionError.cancelled)
            } else {
                appleContinuation?.resume(throwing: AuthSessionError.failed(error.localizedDescription))
            }
            appleContinuation = nil
        }
    }
}

extension AuthSessionManager: ASAuthorizationControllerPresentationContextProviding {
    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        Self.keyWindowAnchor()
    }
}

extension AuthSessionManager {
    nonisolated private static func keyWindowAnchor() -> ASPresentationAnchor {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { resolveKeyWindow() }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated { resolveKeyWindow() }
        }
    }

    @MainActor
    private static func resolveKeyWindow() -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let key = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return key
        }
        if let any = scenes.flatMap(\.windows).first {
            return any
        }
        return ASPresentationAnchor()
    }
}
