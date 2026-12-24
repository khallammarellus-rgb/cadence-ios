import Foundation

/// Pluggable community transport. Live path: CloudKit. AWS HTTP remains optional via archive re-plug.
@MainActor
protocol CommunityBackend: AnyObject {
    var isAvailable: Bool { get }
    var transportName: String { get }

    /// Account / iCloud readiness for community features.
    func refreshAvailability() async

    /// Upsert Cadence profile card in private store (user's data in app CloudKit container).
    func upsertProfile(
        appleUserId: String,
        username: String,
        displayName: String,
        userType: String,
        serviceBranch: String?,
        discoverable: Bool
    ) async throws

    /// Upload a run **summary only** (no GPS). Private DB always when iCloud on; friend share later.
    func uploadRunSummary(_ summary: CommunityRunSummary) async throws

    /// Best-effort wipe of **this user's** community cloud data. Must not throw in a way that bricks the app.
    /// Local SwiftData cleanup is the caller's responsibility.
    func deleteUserCommunityData() async -> CommunityDeleteResult
}

struct CommunityRunSummary: Equatable, Sendable {
    let localRunId: UUID
    let distanceMeters: Double
    let durationSeconds: Double
    let paceSecondsPerMile: Double?
    let runMode: String
    let startedAt: Date
    let exertionScore: Double?
    let costIndex: Double?
    let outputIndex: Double?
    let heatMultiplier: Double?
    let objectiveBaseline: Double?
    let strainTier: String?
    let isRecovery: Bool?
    let countsTowardHistory: Bool?
    let strainPlainLanguage: String?
    let costResidual: Double?
}

struct CommunityDeleteResult: Equatable {
    var deletedPrivateRecords: Int
    var errors: [String]

    var succeeded: Bool { errors.isEmpty }
}

/// No network community features (AWS off, CloudKit unavailable, or user disabled sync).
@MainActor
final class NoOpCommunityBackend: CommunityBackend {
    static let shared = NoOpCommunityBackend()
    let transportName = "none"
    var isAvailable: Bool { false }
    func refreshAvailability() async {}
    func upsertProfile(
        appleUserId: String,
        username: String,
        displayName: String,
        userType: String,
        serviceBranch: String?,
        discoverable: Bool
    ) async throws {}
    func uploadRunSummary(_ summary: CommunityRunSummary) async throws {}
    func deleteUserCommunityData() async -> CommunityDeleteResult {
        CommunityDeleteResult(deletedPrivateRecords: 0, errors: [])
    }
}

/// Selects active backend: CloudKit when available and preferred; else no-op.
/// HTTP/AWS is intentionally not selected while `CLOUD_BACKEND_ENABLED` is false.
@MainActor
enum CommunityBackendProvider {
    static var current: CommunityBackend {
        if CommunityPreferences.preferICloudSync, CloudKitCommunityBackend.shared.isAvailable {
            return CloudKitCommunityBackend.shared
        }
        return NoOpCommunityBackend.shared
    }

    static func prepare() async {
        await CloudKitCommunityBackend.shared.refreshAvailability()
    }
}
