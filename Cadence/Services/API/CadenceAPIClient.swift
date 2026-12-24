import Foundation

enum CadenceAPIError: LocalizedError, Equatable {
    case notConfigured
    case unauthorized
    case serverError(Int, String?)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            "Community API is not configured. Add CommunityConfig.plist from CDK outputs."
        case .unauthorized:
            "Your session expired. Sign in again."
        case .serverError(let code, let message):
            message ?? "Server error (\(code))."
        case .decodingFailed:
            "Unexpected response from server."
        }
    }
}

struct RemoteUserProfile: Codable, Equatable {
    let id: UUID
    let username: String
    let displayName: String
    let avatarUrl: String?
    let discoverable: Bool
    let userType: String
    let notifyFriendsActivity: Bool
    let createdAt: String
    let updatedAt: String
}

struct BootstrapProfileRequest: Encodable {
    let username: String
    let displayName: String
    let userType: String
    let discoverable: Bool
    let notifyFriendsActivity: Bool
}

struct PatchProfileRequest: Encodable {
    var username: String?
    var displayName: String?
    var discoverable: Bool?
    var notifyFriendsActivity: Bool?
    var avatarUrl: String?   // added for post-upload avatar sync
}

struct AvatarPresignResponse: Decodable {
    let uploadUrl: String
    let avatarUrl: String
    let key: String

    var uploadURL: URL? { URL(string: uploadUrl) }
}

// MARK: - Sprint 2 DTOs

struct RemoteFriend: Codable, Identifiable, Equatable {
    let userId: UUID
    let username: String
    let displayName: String
    let avatarUrl: String?
    let userType: String
    let friendshipId: UUID
    let status: String
    let since: String

    var id: UUID { userId }
}

struct RemoteUserSearchResult: Codable, Identifiable, Equatable {
    let userId: UUID
    let username: String
    let displayName: String
    let avatarUrl: String?

    var id: UUID { userId }
}

struct RemoteFriendRequest: Codable, Identifiable, Equatable {
    let id: UUID
    let fromUserId: UUID
    let fromUsername: String
    let fromDisplayName: String
    let fromAvatarUrl: String?
    let status: String
    let createdAt: String
    let direction: String
}

struct RemoteFriendship: Codable, Equatable {
    let id: UUID
    let requester_id: UUID?
    let addressee_id: UUID?
    let status: String?
}

struct FriendInviteResponse: Codable, Equatable {
    let code: String
    let expiresAt: String
    let deepLink: String
}

struct RemoteLeaderboardEntry: Codable, Identifiable, Equatable {
    let userId: UUID
    let username: String
    let displayName: String
    let avatarUrl: String?
    let distanceMeters: Double
    let durationSeconds: Double
    let averagePaceSecondsPerMile: Double?
    let runCount: Int
    let isYou: Bool?

    var id: UUID { userId }

    var you: Bool { isYou ?? false }
}

struct RunSummaryUploadRequest: Codable, Equatable {
    let localRunId: UUID
    let distanceMeters: Double
    let durationSeconds: Double
    let paceSecondsPerMile: Double?
    let runMode: String
    let startedAt: String
    /// Optional exertion / strain (no GPS).
    var exertionScore: Double? = nil
    var costIndex: Double? = nil
    var outputIndex: Double? = nil
    var heatMultiplier: Double? = nil
    var objectiveBaseline: Double? = nil
    var strainTier: String? = nil
    var isRecovery: Bool? = nil
    var countsTowardHistory: Bool? = nil
    var strainPlainLanguage: String? = nil
    var costResidual: Double? = nil
}

struct RemoteRunSummary: Codable, Equatable {
    let id: UUID
    let localRunId: UUID
    let distanceMeters: Double
    let durationSeconds: Double
    let paceSecondsPerMile: Double?
    let runMode: String
    let startedAt: String
    let createdAt: String
}

struct RemoteNotification: Codable, Identifiable, Equatable {
    let id: UUID
    let kind: String
    let title: String
    let body: String
    let readAt: String?
    let createdAt: String
}

struct RemoteOrganization: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let inviteCode: String
    let visibility: String
    let bannerStyle: String?
    let bannerUrl: String?
    let myRole: String?
    let createdAt: String?
}

struct RemoteOrgMember: Codable, Identifiable, Equatable {
    let userId: UUID
    let username: String
    let displayName: String
    let avatarUrl: String?
    let userType: String?
    let role: String
    let joinedAt: String?

    var id: UUID { userId }
}

struct RemoteOrgChallenge: Codable, Identifiable, Equatable {
    let id: UUID
    let organizationId: UUID?
    let title: String
    let details: String?
    let kind: String?
    let author: String?
    let createdAt: String?
    let dueAt: String?
}

struct RemoteOrgBulletin: Codable, Identifiable, Equatable {
    let id: UUID
    let organizationId: UUID?
    let title: String
    let body: String
    let author: String?
    let postedAt: String?
}

struct RemoteOrgActivity: Codable, Identifiable, Equatable {
    let id: UUID
    let organizationId: UUID?
    let actorDisplayName: String
    let summary: String
    let occurredAt: String
    let eventType: String?
}

@MainActor
final class CadenceAPIClient {
    static let shared = CadenceAPIClient()

    private let session: URLSession
    private var accessTokenProvider: (() async throws -> String?)?
    /// Prevents recursive refresh storms when a 401 itself fails after re-auth.
    private var isRetryingAfterRefresh = false

    init(session: URLSession = .shared) {
        self.session = session
    }

    func setAccessTokenProvider(_ provider: @escaping () async throws -> String?) {
        accessTokenProvider = provider
    }

    func bootstrapProfile(_ request: BootstrapProfileRequest) async throws -> RemoteUserProfile {
        let envelope: RemoteUserEnvelope = try await send(
            method: "POST",
            path: "/v1/me/bootstrap",
            body: request
        )
        return envelope.user
    }

    func fetchProfile() async throws -> RemoteUserProfile {
        let envelope: RemoteUserEnvelope = try await send(method: "GET", path: "/v1/me")
        return envelope.user
    }

    func patchProfile(_ request: PatchProfileRequest) async throws -> RemoteUserProfile {
        let envelope: RemoteUserEnvelope = try await send(
            method: "PATCH",
            path: "/v1/me",
            body: request
        )
        return envelope.user
    }

    func presignAvatarUpload(contentType: String = "image/jpeg") async throws -> AvatarPresignResponse {
        struct Body: Encodable { let contentType: String }
        return try await send(method: "POST", path: "/v1/me/avatar", body: Body(contentType: contentType))
    }

    func uploadAvatar(data: Data, to uploadURL: URL, contentType: String = "image/jpeg") async throws {
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw CadenceAPIError.serverError(code, "Avatar upload to storage failed")
        }
    }

    /// Optional: update server profile avatarUrl after successful S3 PUT (call PATCH /v1/me)
    func updateAvatarURL(_ avatarUrl: String) async throws -> RemoteUserProfile {
        return try await patchProfile(PatchProfileRequest(avatarUrl: avatarUrl))
    }

    // MARK: - Friends (Sprint 2)

    func listFriends() async throws -> [RemoteFriend] {
        let envelope: FriendsEnvelope = try await send(method: "GET", path: "/v1/friends")
        return envelope.friends
    }

    func searchUsers(query: String) async throws -> [RemoteUserSearchResult] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let envelope: SearchEnvelope = try await send(
            method: "GET",
            path: "/v1/friends/search?q=\(encoded)"
        )
        return envelope.results
    }

    func listFriendRequests() async throws -> [RemoteFriendRequest] {
        let envelope: RequestsEnvelope = try await send(method: "GET", path: "/v1/friends/requests")
        return envelope.requests
    }

    func sendFriendRequest(username: String) async throws {
        struct Body: Encodable { let username: String }
        let _: FriendshipEnvelope = try await send(
            method: "POST",
            path: "/v1/friends/requests",
            body: Body(username: username)
        )
    }

    func respondToFriendRequest(id: UUID, accept: Bool) async throws {
        struct Body: Encodable { let action: String }
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(
            method: "PATCH",
            path: "/v1/friends/requests/\(id.uuidString)",
            body: Body(action: accept ? "accept" : "decline")
        )
    }

    func createFriendInviteLink() async throws -> FriendInviteResponse {
        try await send(method: "POST", path: "/v1/friends/invite-link")
    }

    func joinFriendInvite(code: String) async throws {
        struct Ok: Decodable { let friendship: RemoteFriendship? }
        let _: Ok = try await send(method: "POST", path: "/v1/friends/join/\(code)")
    }

    func friendsLeaderboard(scope: String) async throws -> [RemoteLeaderboardEntry] {
        let envelope: LeaderboardEnvelope = try await send(
            method: "GET",
            path: "/v1/friends/leaderboard?scope=\(scope)"
        )
        return envelope.entries
    }

    // MARK: - Run summaries

    func uploadRunSummary(_ request: RunSummaryUploadRequest) async throws -> RemoteRunSummary {
        let envelope: RunSummaryEnvelope = try await send(
            method: "POST",
            path: "/v1/runs/summary",
            body: request
        )
        return envelope.summary
    }

    func registerDeviceToken(_ token: String) async throws {
        struct Body: Encodable {
            let token: String
            let platform: String
        }
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(
            method: "POST",
            path: "/v1/me/device-token",
            body: Body(token: token, platform: "ios")
        )
    }

    /// Delete server community profile (does not delete Cognito user by itself).
    func deleteRemoteProfile() async throws {
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(method: "DELETE", path: "/v1/me")
    }

    // MARK: - Notifications

    func fetchNotifications() async throws -> [RemoteNotification] {
        let envelope: NotificationsEnvelope = try await send(method: "GET", path: "/v1/me/notifications")
        return envelope.notifications
    }

    func markNotificationRead(id: UUID) async throws {
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(method: "POST", path: "/v1/me/notifications/\(id.uuidString)/read")
    }

    func markAllNotificationsRead() async throws {
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(method: "POST", path: "/v1/me/notifications/read-all")
    }

    // MARK: - Organizations

    func listOrganizations() async throws -> [RemoteOrganization] {
        let envelope: OrgsEnvelope = try await send(method: "GET", path: "/v1/orgs")
        return envelope.organizations
    }

    func createOrganization(name: String, visibility: String = "private") async throws -> RemoteOrganization {
        struct Body: Encodable {
            let name: String
            let visibility: String
        }
        struct Env: Decodable { let organization: RemoteOrganization }
        let env: Env = try await send(
            method: "POST",
            path: "/v1/orgs",
            body: Body(name: name, visibility: visibility)
        )
        return env.organization
    }

    func joinOrganization(inviteCode: String) async throws -> RemoteOrganization {
        struct Env: Decodable { let organization: RemoteOrganization }
        let env: Env = try await send(method: "POST", path: "/v1/orgs/join/\(inviteCode)")
        return env.organization
    }

    func orgRoster(orgId: UUID) async throws -> [RemoteOrgMember] {
        struct Env: Decodable { let roster: [RemoteOrgMember] }
        let env: Env = try await send(method: "GET", path: "/v1/orgs/\(orgId.uuidString)/roster")
        return env.roster
    }

    func orgChallenges(orgId: UUID) async throws -> [RemoteOrgChallenge] {
        struct Env: Decodable { let challenges: [RemoteOrgChallenge] }
        let env: Env = try await send(method: "GET", path: "/v1/orgs/\(orgId.uuidString)/challenges")
        return env.challenges
    }

    func createOrgChallenge(orgId: UUID, title: String, details: String, kind: String = "custom") async throws {
        struct Body: Encodable {
            let title: String
            let details: String
            let kind: String
        }
        struct Env: Decodable { let challenge: RemoteOrgChallenge? }
        let _: Env = try await send(
            method: "POST",
            path: "/v1/orgs/\(orgId.uuidString)/challenges",
            body: Body(title: title, details: details, kind: kind)
        )
    }

    func rogerUp(challengeId: UUID) async throws {
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(method: "POST", path: "/v1/challenges/\(challengeId.uuidString)/roger-up")
    }

    func orgBulletins(orgId: UUID) async throws -> [RemoteOrgBulletin] {
        struct Env: Decodable { let bulletins: [RemoteOrgBulletin] }
        let env: Env = try await send(method: "GET", path: "/v1/orgs/\(orgId.uuidString)/bulletins")
        return env.bulletins
    }

    func createOrgBulletin(orgId: UUID, title: String, body: String) async throws {
        struct Body: Encodable {
            let title: String
            let body: String
        }
        struct Env: Decodable { let bulletin: RemoteOrgBulletin? }
        let _: Env = try await send(
            method: "POST",
            path: "/v1/orgs/\(orgId.uuidString)/bulletins",
            body: Body(title: title, body: body)
        )
    }

    func orgActivity(orgId: UUID) async throws -> [RemoteOrgActivity] {
        struct Env: Decodable { let activity: [RemoteOrgActivity] }
        let env: Env = try await send(method: "GET", path: "/v1/orgs/\(orgId.uuidString)/activity")
        return env.activity
    }

    func orgLeaderboard(orgId: UUID, scope: String) async throws -> [RemoteLeaderboardEntry] {
        struct Env: Decodable {
            let entries: [RemoteLeaderboardEntry]
        }
        // Reuse leaderboard DTO shape (isYou optional — may be missing)
        let env: Env = try await send(
            method: "GET",
            path: "/v1/orgs/\(orgId.uuidString)/leaderboard?scope=\(scope)"
        )
        return env.entries
    }

    func setOrgNotifications(orgId: UUID, enabled: Bool) async throws {
        struct Body: Encodable { let enabled: Bool }
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(
            method: "PATCH",
            path: "/v1/orgs/\(orgId.uuidString)/notifications",
            body: Body(enabled: enabled)
        )
    }

    func rotateOrgInvite(orgId: UUID) async throws -> String {
        struct Env: Decodable { let inviteCode: String }
        let env: Env = try await send(method: "POST", path: "/v1/orgs/\(orgId.uuidString)/invite-link/rotate")
        return env.inviteCode
    }

    func setOrgMemberRole(orgId: UUID, userId: UUID, role: String) async throws {
        struct Body: Encodable { let role: String }
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(
            method: "POST",
            path: "/v1/orgs/\(orgId.uuidString)/members/\(userId.uuidString)/role",
            body: Body(role: role)
        )
    }

    func transferOrganizer(orgId: UUID, targetUserId: UUID) async throws {
        struct Body: Encodable { let targetUserId: UUID }
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(
            method: "POST",
            path: "/v1/orgs/\(orgId.uuidString)/transfer-organizer",
            body: Body(targetUserId: targetUserId)
        )
    }

    func removeOrgMember(orgId: UUID, userId: UUID) async throws {
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok = try await send(
            method: "DELETE",
            path: "/v1/orgs/\(orgId.uuidString)/members/\(userId.uuidString)"
        )
    }

    private struct RemoteUserEnvelope: Decodable {
        let user: RemoteUserProfile
    }

    private struct FriendsEnvelope: Decodable { let friends: [RemoteFriend] }
    private struct SearchEnvelope: Decodable { let results: [RemoteUserSearchResult] }
    private struct RequestsEnvelope: Decodable { let requests: [RemoteFriendRequest] }
    private struct FriendshipEnvelope: Decodable { let friendship: RemoteFriendship }
    private struct LeaderboardEnvelope: Decodable {
        let scope: String?
        let entries: [RemoteLeaderboardEntry]
    }
    private struct RunSummaryEnvelope: Decodable { let summary: RemoteRunSummary }
    private struct NotificationsEnvelope: Decodable { let notifications: [RemoteNotification] }
    private struct OrgsEnvelope: Decodable { let organizations: [RemoteOrganization] }

    private struct APIErrorEnvelope: Decodable {
        let error: String?
    }

    private func send<Response: Decodable>(
        method: String,
        path: String,
        body: (any Encodable)? = nil,
        isRetry: Bool = false
    ) async throws -> Response {
        guard APIConfiguration.isConfigured else {
            throw CadenceAPIError.notConfigured
        }

        guard let url = URL(string: path, relativeTo: APIConfiguration.apiBaseURL)?.absoluteURL else {
            throw CadenceAPIError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            if let accessTokenProvider, let token = try await accessTokenProvider() {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
        } catch {
            throw CadenceAPIError.unauthorized
        }

        if let body {
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CadenceAPIError.decodingFailed
        }

        if http.statusCode == 401 {
            // One silent refresh + retry before signing the user out.
            if !isRetry, !isRetryingAfterRefresh {
                isRetryingAfterRefresh = true
                defer { isRetryingAfterRefresh = false }
                do {
                    // Always exchange refresh_token — local JWT exp may still look valid.
                    _ = try await AuthSessionManager.shared.forceRefreshIDToken()
                    return try await send(method: method, path: path, body: body, isRetry: true)
                } catch {
                    AuthSessionManager.shared.signOut()
                    throw CadenceAPIError.unauthorized
                }
            }
            AuthSessionManager.shared.signOut()
            throw CadenceAPIError.unauthorized
        }

        guard (200...299).contains(http.statusCode) else {
            let message = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data).error
            throw CadenceAPIError.serverError(http.statusCode, message)
        }

        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw CadenceAPIError.decodingFailed
        }
    }
}

private struct AnyEncodable: Encodable {
    private let encode: (Encoder) throws -> Void

    init(_ wrapped: any Encodable) {
        encode = wrapped.encode
    }

    func encode(to encoder: Encoder) throws {
        try encode(encoder)
    }
}