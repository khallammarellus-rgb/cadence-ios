import Foundation
import Network
import OSLog

/// Retries failed community uploads (run summaries only — never GPS).
/// Sprint 5 hardening: local queue + drain on network / auth / app active.
@MainActor
final class OfflineUploadQueue {
    static let shared = OfflineUploadQueue()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Community")

    private let defaultsKey = "cadence.offline.pendingRunSummaries"
    private let client = CadenceAPIClient.shared
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.cadence.offlineUpload")
    private var isDraining = false

    private init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                await self?.drain()
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    // MARK: - Public

    /// Enqueue a fully built summary request for later retry.
    func enqueue(_ request: RunSummaryUploadRequest) {
        var items = load()
        // Dedupe by local run id
        items.removeAll { $0.localRunId == request.localRunId }
        items.append(request)
        save(items)
        Self.log.info("enqueued \(request.localRunId, privacy: .public) (pending \(items.count))")
    }

    /// Attempt all pending uploads when authenticated and configured.
    func drain() async {
        guard !isDraining else { return }
        guard APIConfiguration.isConfigured else { return }
        guard AuthSessionManager.shared.isAuthenticated else { return }

        isDraining = true
        defer { isDraining = false }

        var remaining: [RunSummaryUploadRequest] = []
        let pending = load()
        guard !pending.isEmpty else { return }

        Self.log.info("draining \(pending.count) item(s)")
        for request in pending {
            do {
                _ = try await client.uploadRunSummary(request)
                Self.log.info("uploaded \(request.localRunId, privacy: .public)")
            } catch {
                Self.log.error("still failing \(request.localRunId, privacy: .public) — \(error.localizedDescription, privacy: .public)")
                remaining.append(request)
            }
        }
        save(remaining)
    }

    var pendingCount: Int { load().count }

    // MARK: - Persistence

    private func load() -> [RunSummaryUploadRequest] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return [] }
        return (try? JSONDecoder().decode([RunSummaryUploadRequest].self, from: data)) ?? []
    }

    private func save(_ items: [RunSummaryUploadRequest]) {
        if items.isEmpty {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
            return
        }
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
