import AuthenticationServices
import Foundation
import Security
import UIKit

// MARK: - StravaService
//
// Strava OAuth + run upload. Credentials come from Info.plist (`StravaClientID` /
// `StravaClientSecret`), filled from the git-ignored Config/Secrets.xcconfig. Without them the
// Settings row says "Not set up" and nothing touches the network.
//
// Route privacy: GPS tracks are only uploaded when the user opts in AND the route was not
// scrambled for OCONUS privacy. Otherwise Strava gets a manual activity (distance/time only).

@MainActor
final class StravaService: NSObject, ObservableObject {
    static let shared = StravaService()

    static let autoUploadKey = "stravaAutoUpload"
    static let includeRouteKey = "stravaIncludeRoute"
    private static let uploadedIDsKey = "cadence.strava.uploadedRunIDs"
    private static let keychainService = "com.cadence.strava"
    private static let redirectURI = "cadence://localhost/strava"

    struct Tokens: Codable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var athleteName: String?
    }

    @Published private(set) var tokens: Tokens?
    @Published private(set) var isWorking = false
    @Published private(set) var lastError: String?

    private var authSession: ASWebAuthenticationSession?

    var isConnected: Bool { tokens != nil }

    var isConfigured: Bool { clientID != nil && clientSecret != nil }

    private override init() {
        super.init()
        tokens = Self.loadTokens()
    }

    // MARK: Connect / disconnect

    /// Opens Strava's sign-in in a secure web sheet; only call from a user tap.
    func connect() async {
        guard let clientID else {
            lastError = "Strava isn't set up in this build."
            return
        }
        var components = URLComponents(string: "https://www.strava.com/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "read,activity:write")
        ]
        lastError = nil
        isWorking = true
        defer { isWorking = false }
        do {
            let callback = try await authenticate(url: components.url!)
            let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if query.contains(where: { $0.name == "error" }) {
                lastError = "Strava access was not granted."
                return
            }
            let scope = query.first(where: { $0.name == "scope" })?.value ?? ""
            guard scope.contains("activity:write") else {
                lastError = "Allow “Upload your activities” so Cadence can send runs."
                return
            }
            guard let code = query.first(where: { $0.name == "code" })?.value else {
                lastError = "Strava didn't return a sign-in code."
                return
            }
            let fresh = try await exchange(["code": code, "grant_type": "authorization_code"])
            store(fresh)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // User closed the sheet — not an error worth showing.
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Delete Account: remove the sign-in and return both upload settings to their defaults, so the
    /// next account on this phone starts with the GPS route off.
    func disconnectForAccountWipe() {
        disconnect()
        UserDefaults.standard.removeObject(forKey: Self.autoUploadKey)
        UserDefaults.standard.removeObject(forKey: Self.includeRouteKey)
    }

    func disconnect() {
        let old = tokens
        store(nil)
        UserDefaults.standard.removeObject(forKey: Self.uploadedIDsKey)
        guard let old else { return }
        Task {
            // Strava refuses an expired token, so get a fresh one (never stored) to end access there.
            var token = old.accessToken
            if old.expiresAt.timeIntervalSinceNow < 120,
               let fresh = try? await exchange(["grant_type": "refresh_token", "refresh_token": old.refreshToken]) {
                token = fresh.accessToken
            }
            var request = URLRequest(url: URL(string: "https://www.strava.com/oauth/deauthorize")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: request)
        }
    }

    // MARK: Upload

    func isUploaded(_ session: RunSession) -> Bool {
        uploadedIDs.contains(session.id.uuidString)
    }

    /// Called after a run is saved. Soft-fails into `lastError`; the run stays local either way.
    func autoUploadIfEnabled(_ session: RunSession) async {
        let defaults = UserDefaults.standard
        let auto = defaults.object(forKey: Self.autoUploadKey) as? Bool ?? true
        guard isConnected, auto, !isUploaded(session) else { return }
        await upload(session)
    }

    func upload(_ session: RunSession) async {
        guard isConnected, !isUploaded(session) else { return }
        lastError = nil
        isWorking = true
        defer { isWorking = false }
        do {
            let token = try await validAccessToken()
            let includeRoute = UserDefaults.standard.bool(forKey: Self.includeRouteKey)
            let route = session.route.filter { $0.timestamp != nil }
            if includeRoute, !session.routeObfuscated, route.count >= 2 {
                try await uploadGPX(session, route: route, token: token)
            } else {
                try await createManualActivity(session, token: token)
            }
            var ids = uploadedIDs
            ids.insert(session.id.uuidString)
            UserDefaults.standard.set(Array(ids), forKey: Self.uploadedIDsKey)
        } catch {
            lastError = "Strava upload failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Private

    private var clientID: String? { Self.infoValue("StravaClientID") }
    private var clientSecret: String? { Self.infoValue("StravaClientSecret") }

    private var uploadedIDs: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.uploadedIDsKey) ?? [])
    }

    private static func infoValue(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        // Unset build settings arrive empty (or unexpanded) — treat as "not configured".
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    private func activityName(for session: RunSession) -> String {
        session.analysisTitle.replacingOccurrences(of: " Analysis", with: "")
    }

    /// Strava's type for the workout a run followed, by the same rule as Apple Health. Nil without one: plain HIIT rounds and other runs keep the type they had.
    private static func workoutSportType(for session: RunSession) -> String? {
        switch WorkoutSpec.decode(from: session.workoutConfigJSON)?.mainStyle {
        case .running: return "Run"
        case .hiit: return "HighIntensityIntervalTraining"
        case .strength: return "WeightTraining"
        case nil: return nil
        }
    }

    private func createManualActivity(_ session: RunSession, token: String) async throws {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        var fields: [String: String] = [
            "name": activityName(for: session),
            "sport_type": Self.workoutSportType(for: session)
                ?? (session.runMode == .hiit ? "HighIntensityIntervalTraining" : "Run"),
            "start_date_local": formatter.string(from: session.startedAt),
            "elapsed_time": String(Int(session.durationSeconds.rounded())),
            "distance": String(format: "%.1f", session.distanceMeters),
            "description": "Recorded with Cadence"
        ]
        if session.treadmillMode { fields["trainer"] = "1" }
        var request = URLRequest(url: URL(string: "https://www.strava.com/api/v3/activities")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncoded(fields)
        try await send(request)
    }

    private func uploadGPX(_ session: RunSession, route: [RouteCoordinate], token: String) async throws {
        let boundary = "cadence-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("data_type", "gpx")
        // Overrides the GPX file's "running". Left out without a workout, so those upload as they always have.
        if let type = Self.workoutSportType(for: session) { field("sport_type", type) }
        field("name", activityName(for: session))
        field("description", "Recorded with Cadence")
        // Strava rejects a second upload with the same external_id, so retries can't duplicate.
        field("external_id", "cadence-\(session.id.uuidString)")
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"run.gpx\"\r\nContent-Type: application/gpx+xml\r\n\r\n".data(using: .utf8)!)
        body.append(Self.gpx(route: route, name: activityName(for: session)))
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: URL(string: "https://www.strava.com/api/v3/uploads")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        try await send(request)
    }

    private static func gpx(route: [RouteCoordinate], name: String) -> Data {
        let time = ISO8601DateFormatter()
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Cadence" xmlns="http://www.topografix.com/GPX/1/1">
        <trk><name>\(name)</name><type>running</type><trkseg>

        """
        for point in route {
            guard let stamp = point.timestamp else { continue }
            xml += "<trkpt lat=\"\(point.latitude)\" lon=\"\(point.longitude)\"><time>\(time.string(from: stamp))</time></trkpt>\n"
        }
        xml += "</trkseg></trk></gpx>\n"
        return Data(xml.utf8)
    }

    private func send(_ request: URLRequest) async throws {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { store(nil) }
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw StravaError.http(http.statusCode, message)
        }
    }

    private func validAccessToken() async throws -> String {
        guard let current = tokens else { throw StravaError.notConnected }
        if current.expiresAt.timeIntervalSinceNow > 120 { return current.accessToken }
        let refreshed = try await exchange([
            "grant_type": "refresh_token",
            "refresh_token": current.refreshToken
        ], athleteName: current.athleteName)
        store(refreshed)
        return refreshed.accessToken
    }

    private func exchange(_ params: [String: String], athleteName: String? = nil) async throws -> Tokens {
        guard let clientID, let clientSecret else { throw StravaError.notConfigured }
        var fields = params
        fields["client_id"] = clientID
        fields["client_secret"] = clientSecret
        var request = URLRequest(url: URL(string: "https://www.strava.com/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncoded(fields)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String,
              let expires = json["expires_at"] as? TimeInterval else {
            throw StravaError.http((response as? HTTPURLResponse)?.statusCode ?? 0, "Sign-in exchange failed")
        }
        var name = athleteName
        if let athlete = json["athlete"] as? [String: Any] {
            let parts = [athlete["firstname"] as? String, athlete["lastname"] as? String].compactMap { $0 }
            if !parts.isEmpty { name = parts.joined(separator: " ") }
        }
        return Tokens(accessToken: access, refreshToken: refresh, expiresAt: Date(timeIntervalSince1970: expires), athleteName: name)
    }

    private static func formEncoded(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        let body = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&")
        return Data(body.utf8)
    }

    private func authenticate(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "cadence") { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: error ?? StravaError.notConnected)
                }
            }
            session.presentationContextProvider = self
            authSession = session
            session.start()
        }
    }

    // MARK: Keychain

    private func store(_ new: Tokens?) {
        tokens = new
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: "tokens"
        ]
        SecItemDelete(query as CFDictionary)
        guard let new, let data = try? JSONEncoder().encode(new) else { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func loadTokens() -> Tokens? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: "tokens",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Tokens.self, from: data)
    }
}

extension StravaService: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        }
    }
}

enum StravaError: LocalizedError {
    case notConfigured
    case notConnected
    case http(Int, String?)

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Strava isn't set up in this build."
        case .notConnected: "Connect Strava first."
        case .http(let code, let message): message.map { "\($0) (\(code))" } ?? "Strava returned \(code)."
        }
    }
}
