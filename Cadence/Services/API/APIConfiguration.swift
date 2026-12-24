import Foundation

/// Community / cloud API configuration.
///
/// Off: the community features run on CloudKit. `CLOUD_BACKEND_ENABLED` turns this HTTP path on.
enum APIConfiguration {
    private static let config: [String: Any] = {
        guard
            let url = Bundle.main.url(forResource: "CommunityConfig", withExtension: "plist"),
            let data = try? Data(contentsOf: url),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
            let dict = plist as? [String: Any]
        else {
            return [:]
        }
        return dict
    }()

    /// Master switch for the commercial AWS community backend (archived by default).
    static var isCloudBackendEnabled: Bool {
        boolFlag("CLOUD_BACKEND_ENABLED")
    }

    static var apiBaseURL: URL {
        if let string = config["API_BASE_URL"] as? String, let url = URL(string: string) {
            return url
        }
        return URL(string: "https://api.example.com")!
    }

    static var cognitoUserPoolId: String {
        config["COGNITO_USER_POOL_ID"] as? String ?? ""
    }

    static var cognitoClientId: String {
        config["COGNITO_CLIENT_ID"] as? String ?? ""
    }

    static var cognitoDomain: String {
        config["COGNITO_DOMAIN"] as? String ?? ""
    }

    /// Federated IdPs via Cognito Hosted UI — only relevant after AWS re-plug.
    static var isAppleIdPEnabled: Bool {
        // Native Sign in with Apple is always the product path; Cognito Apple IdP is optional cloud federation.
        true
    }

    static var isGoogleIdPEnabled: Bool {
        isCloudBackendEnabled && boolFlag("COGNITO_GOOGLE_IDP_ENABLED")
    }

    static var isMicrosoftIdPEnabled: Bool {
        isCloudBackendEnabled && boolFlag("COGNITO_MICROSOFT_IDP_ENABLED")
    }

    /// True only when cloud backend is intentionally re-enabled and configured.
    static var isConfigured: Bool {
        guard isCloudBackendEnabled else { return false }
        return !cognitoUserPoolId.isEmpty
            && !cognitoClientId.isEmpty
            && apiBaseURL.absoluteString != "https://api.example.com"
    }

    private static func boolFlag(_ key: String) -> Bool {
        if let b = config[key] as? Bool { return b }
        if let n = config[key] as? NSNumber { return n.boolValue }
        if let s = config[key] as? String {
            return s == "1" || s.lowercased() == "true" || s.lowercased() == "yes"
        }
        return false
    }
}
