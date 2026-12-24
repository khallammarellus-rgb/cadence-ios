import Foundation
import OSLog

/// In-memory friends cache + API access for Sprint 2.
@MainActor
final class FriendsRepository: ObservableObject {
    static let shared = FriendsRepository()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Community")

    @Published private(set) var friends: [RemoteFriend] = []
    @Published private(set) var requests: [RemoteFriendRequest] = []
    @Published private(set) var leaderboard: [RemoteLeaderboardEntry] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?

    private let client = CadenceAPIClient.shared

    private init() {}

    func refreshFriendsAndRequests(
        username: String? = nil,
        displayName: String? = nil,
        userType: String? = nil
    ) async {
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        #if !CADENCE_DELTA
        if !APIConfiguration.isConfigured {
            try? await CloudKitShareService.shared.publishFriendCard(
                username: username,
                displayName: displayName,
                userType: userType
            )
            friends = await CloudKitShareService.shared.listFriends()
            requests = []
            return
        }
        #endif

        guard APIConfiguration.isConfigured, AuthSessionManager.shared.isAuthenticated else { return }
        do {
            try await ensureBootstrapped(
                username: username,
                displayName: displayName,
                userType: userType
            )
            async let f = client.listFriends()
            async let r = client.listFriendRequests()
            friends = try await f
            requests = try await r
        } catch {
            lastError = error.localizedDescription
            Self.log.error("refresh: \(String(describing: error), privacy: .public)")
        }
    }

    func refreshLeaderboard(scope: String) async {
        #if !CADENCE_DELTA
        if !APIConfiguration.isConfigured {
            let defaults = UserDefaults.standard
            let name = defaults.string(forKey: "lastCommunityDisplayName") ?? "You"
            let username = defaults.string(forKey: "lastCommunityUsername") ?? "you"
            leaderboard = await CloudKitShareService.shared.friendsLeaderboard(
                youName: name,
                youUsername: username,
                scope: scope
            )
            return
        }
        #endif
        guard APIConfiguration.isConfigured, AuthSessionManager.shared.isAuthenticated else {
            leaderboard = []
            return
        }
        do {
            try await ensureBootstrapped()
            leaderboard = try await client.friendsLeaderboard(scope: scope)
        } catch {
            lastError = error.localizedDescription
            leaderboard = []
        }
    }

    func search(
        query: String,
        username: String? = nil,
        displayName: String? = nil,
        userType: String? = nil
    ) async -> [RemoteUserSearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 1 else { return [] }
        do {
            try await ensureBootstrapped(
                username: username,
                displayName: displayName,
                userType: userType
            )
            return try await client.searchUsers(query: q)
        } catch {
            lastError = error.localizedDescription
            Self.log.error("search: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    func sendRequest(username: String) async throws {
        try await ensureBootstrapped()
        try await client.sendFriendRequest(username: username.lowercased())
        await refreshFriendsAndRequests()
    }

    func respond(requestId: UUID, accept: Bool) async throws {
        try await ensureBootstrapped()
        try await client.respondToFriendRequest(id: requestId, accept: accept)
        await refreshFriendsAndRequests()
    }

    func createInviteLink() async throws -> FriendInviteResponse {
        try await ensureBootstrapped()
        return try await client.createFriendInviteLink()
    }

    /// Server requires a users row for this Cognito sub. Creates or reclaims username after re-signup.
    func ensureBootstrapped(
        username: String? = nil,
        displayName: String? = nil,
        userType: String? = nil
    ) async throws {
        _ = try await AuthSessionManager.shared.validIDToken()

        // Always POST bootstrap — server is idempotent and reclaims username if needed.
        try await bootstrapFromLocalHints(
            username: username,
            displayName: displayName,
            userType: userType
        )
    }

    private func bootstrapFromLocalHints(
        username: String?,
        displayName: String?,
        userType: String?
    ) async throws {
        let defaults = UserDefaults.standard
        let rawUser = (username
            ?? defaults.string(forKey: "lastCommunityUsername")
            ?? "marine")
            .lowercased()
            .filter { $0.isLetter || $0.isNumber || $0 == "_" }
        let safeUser = rawUser.isEmpty ? "user\(Int.random(in: 1000...9999))" : String(rawUser.prefix(32))
        let display = displayName
            ?? defaults.string(forKey: "lastCommunityDisplayName")
            ?? safeUser
        let type = userType ?? "civilian"

        _ = try await client.bootstrapProfile(
            BootstrapProfileRequest(
                username: safeUser,
                displayName: display,
                userType: type,
                discoverable: true,
                notifyFriendsActivity: true
            )
        )
        UserDefaults.standard.set(safeUser, forKey: "lastCommunityUsername")
        UserDefaults.standard.set(display, forKey: "lastCommunityDisplayName")
    }
}
