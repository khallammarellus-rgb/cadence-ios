import Foundation
import SwiftData

/// Builds the App Group snapshots for the Home Screen widget (`CadenceHomeWidget`) from live app
/// state. Each `publish…` saves its snapshot and reloads the widget; `publishAll` reloads once for
/// the whole batch. A snapshot that matches the stored one (ignoring `updatedAt`) skips the reload —
/// reloads made while the app is in the background count against WidgetKit's daily budget.
@MainActor
enum WidgetSnapshotPublisher {
    /// Org activity older than this stays off the Unit card.
    private static let unitActivityWindowDays = 14
    /// Keeps the shared snapshot small; the small widget shows a few lines at most.
    private static let maxSummaryLength = 280

    // MARK: - News shelves

    /// The branch's service-message shelf, the first News row (rules live in `WidgetNewsCatalog`).
    static func policyRows(for branch: ServiceBranch) -> [NewsFeedRow] {
        WidgetNewsCatalog.policyShelfRaws(forBranchRaw: branch.rawValue)
            .compactMap { NewsFeedRow(rawValue: $0) }
    }

    /// Shelves a Home Screen widget is set to show, so foreground and background refreshes keep
    /// fetching them even when they are not News-tab or alert shelves.
    static func requestedWidgetRows() -> Set<NewsFeedRow> {
        Set(WidgetSnapshotStore.requestedShelfRaws().compactMap { NewsFeedRow(rawValue: $0) })
    }

    // MARK: - Publish

    static func publishAppearance() {
        reloadIfChanged(storeAppearance())
    }

    /// Shelves missing from `items` keep their last published cards (offline / failed fetch).
    static func publishNews(items: [MediaItem]) {
        reloadIfChanged(storeNews(items: items))
    }

    static func publishRunStats(context: ModelContext) {
        guard let sessions = try? context.fetch(RunSession.summariesNewestFirst) else { return }
        reloadIfChanged(storeRunStats(sessions: sessions))
    }

    static func publishUnit(context: ModelContext) {
        reloadIfChanged(storeUnit(context: context))
    }

    /// Launch and leaving the app. Empty `newsItems` leaves the news snapshot alone. Run stats come
    /// from `context` when given (fresher than a view's `@Query`), else from `sessions`.
    static func publishAll(newsItems: [MediaItem], sessions: [RunSession], context: ModelContext?) {
        var changed = storeAppearance()
        if !newsItems.isEmpty {
            changed = storeNews(items: newsItems) || changed
        }
        var runs = sessions
        if let context, let fetched = try? context.fetch(RunSession.summariesNewestFirst) {
            runs = fetched
        }
        changed = storeRunStats(sessions: runs) || changed
        if let context {
            changed = storeUnit(context: context) || changed
        }
        reloadIfChanged(changed)
    }

    // MARK: - Appearance

    /// Posted when the CADENCE brand skin is switched on or off.
    static let skinDidChange = Notification.Name("com.cadence.skinDidChange")

    /// "cadence" while the app wears the CADENCE brand skin, else nil (the service's colors).
    /// Same keys and rule as the app's skin store: a Settings choice wins, otherwise civilians
    /// start in CADENCE. Phone-only UserDefaults, never CloudKit.
    static var skinRaw: String? {
        let defaults = UserDefaults.standard
        if let choice = defaults.string(forKey: "cadenceSkinChoice") {
            return choice == "cadence" ? "cadence" : nil
        }
        return defaults.bool(forKey: "cadenceSkinProfileIsCivilian") ? "cadence" : nil
    }

    /// Each `store…` saves its snapshot and returns true when the content changed.
    private static func storeAppearance() -> Bool {
        let appearance = WidgetSnapshotStore.Appearance(
            branchRaw: ServiceBranchStore.current.rawValue,
            unitRaw: UserDefaults.standard.string(forKey: "distanceUnitRaw") ?? DistanceUnit.miles.rawValue,
            skinRaw: skinRaw
        )
        let changed = appearance != WidgetSnapshotStore.loadAppearance()
        WidgetSnapshotStore.saveAppearance(appearance)
        return changed
    }

    // MARK: - News

    private static func storeNews(items: [MediaItem]) -> Bool {
        let freshCards = items.compactMap { newsCard(from: $0) }
        let freshShelves = Set(freshCards.map(\.shelfRaw))
        let previous = WidgetSnapshotStore.loadNews()
        let retained = (previous?.cards ?? []).filter {
            !freshShelves.contains($0.shelfRaw) && WidgetNewsCatalog.shelf($0.shelfRaw) != nil
        }
        // Newest first; id breaks ties so an unchanged feed produces an identical snapshot.
        let ordered = (freshCards + retained).sorted { lhs, rhs in
            lhs.publishedAt != rhs.publishedAt ? lhs.publishedAt > rhs.publishedAt : lhs.id < rhs.id
        }

        var seenIDs = Set<String>()
        var countByShelf: [String: Int] = [:]
        var cards: [WidgetSnapshotStore.NewsCard] = []
        for card in ordered {
            guard seenIDs.insert(card.id).inserted else { continue }
            let count = countByShelf[card.shelfRaw, default: 0]
            guard count < WidgetSnapshotStore.NewsSnapshot.maxCardsPerShelf else { continue }
            countByShelf[card.shelfRaw] = count + 1
            cards.append(card)
        }

        let snapshot = WidgetSnapshotStore.NewsSnapshot(updatedAt: Date(), cards: cards)
        let changed = differs(snapshot, from: previous, timestamp: \.updatedAt)
        WidgetSnapshotStore.saveNews(snapshot)
        WidgetSnapshotStore.removeLegacyBriefingSnapshot()
        return changed
    }

    private static func newsCard(from item: MediaItem) -> WidgetSnapshotStore.NewsCard? {
        guard let row = item.newsRow else { return nil }
        let shelfRaw: String
        switch row {
        case .marineCorps: shelfRaw = NewsFeedRow.marineCorpsNews.rawValue
        case .navy: shelfRaw = NewsFeedRow.navyNews.rawValue
        default: shelfRaw = row.rawValue
        }
        guard let shelf = WidgetNewsCatalog.shelf(shelfRaw) else { return nil }

        // MARADMIN `title` is usually just "MARADMIN 123/26"; the News page shows the descriptive
        // title (`maradminCardTitle`), and so does the widget (the number goes in its header).
        let isMaradmin = shelf.raw == NewsFeedRow.maradmins.rawValue
        let title = (isMaradmin ? item.maradminCardTitle : item.title)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // The MARADMIN subject (`summary`) usually repeats the title; preview the remarks instead.
        let rawSummary = isMaradmin
            ? (MARADMINParser.remarksPreview(from: item.body) ?? item.summary)
            : item.summary
        let summary = rawSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        return WidgetSnapshotStore.NewsCard(
            id: item.id.uuidString,
            shelfRaw: shelf.raw,
            title: title,
            // HTML scrapes repeat the title as the summary.
            summary: summary.isEmpty || summary == title ? nil : String(summary.prefix(maxSummaryLength)),
            publishedAt: item.publishedAt,
            hasReliableDate: shelf.hasReliableDates,
            sourceURL: item.sourceURL?.absoluteString,
            messageID: isMaradmin ? item.seriesName : nil
        )
    }

    // MARK: - Run stats

    private static func storeRunStats(sessions: [RunSession]) -> Bool {
        let stats = makeRunStats(from: sessions, now: Date())
        let changed = differs(stats, from: WidgetSnapshotStore.loadRunStats(), timestamp: \.updatedAt)
        WidgetSnapshotStore.saveRunStats(stats)
        return changed
    }

    /// Completed runs only (`endedAt != nil`), as on the Records page.
    private static func makeRunStats(from sessions: [RunSession], now: Date) -> WidgetSnapshotStore.RunStats {
        let completed = sessions
            .filter { $0.endedAt != nil }
            .sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }
        let windowStart = Calendar.current.date(
            byAdding: .day,
            value: -WidgetSnapshotStore.RunStats.recentWindowDays,
            to: now
        ) ?? now
        let recentRuns = completed
            .compactMap { session -> WidgetSnapshotStore.RunEntry? in
                guard let endedAt = session.endedAt, endedAt >= windowStart else { return nil }
                return WidgetSnapshotStore.RunEntry(
                    endedAt: endedAt,
                    distanceMeters: session.distanceMeters,
                    durationSeconds: session.durationSeconds
                )
            }
            .prefix(WidgetSnapshotStore.RunStats.maxRecentRuns)

        var lastRun: WidgetSnapshotStore.LastRun?
        if let session = completed.first, let endedAt = session.endedAt {
            var effortScore: Double?
            if let score = session.effortRating?.computedScore {
                effortScore = ExertionScoreCalculator.normalizeScore(score)
            }
            lastRun = WidgetSnapshotStore.LastRun(
                endedAt: endedAt,
                distanceMeters: session.distanceMeters,
                durationSeconds: session.durationSeconds,
                modeTitle: session.runMode.displayName,
                modeSymbol: modeSymbol(for: session.runMode),
                effortScore: effortScore
            )
        }

        // Streak from ALL completed runs, so it isn't capped by the `recentRuns` window.
        let calendar = Calendar.current
        let allRunDays: Set<Date> = Set(completed.compactMap { session -> Date? in
            guard let endedAt = session.endedAt else { return nil }
            return calendar.startOfDay(for: endedAt)
        })
        let streakEnd: Date? = completed.first.flatMap { session -> Date? in
            guard let endedAt = session.endedAt else { return nil }
            return calendar.startOfDay(for: endedAt)
        }
        var streakStart: Date?
        if var day = streakEnd {
            while let previous = calendar.date(byAdding: .day, value: -1, to: day), allRunDays.contains(previous) {
                day = previous
            }
            streakStart = day
        }

        return WidgetSnapshotStore.RunStats(
            updatedAt: now,
            recentRuns: Array(recentRuns),
            allTimeDistanceMeters: completed.reduce(0) { $0 + $1.distanceMeters },
            allTimeRunCount: completed.count,
            lastRun: lastRun,
            streakStartDay: streakStart,
            streakEndDay: streakEnd
        )
    }

    private static func modeSymbol(for mode: RunMode) -> String {
        switch mode {
        case .distance: return "figure.run"
        case .time: return "timer"
        case .lap: return "arrow.triangle.2.circlepath"
        case .hiit: return "flame.fill"
        case .fartlek: return "waveform.path.ecg"
        }
    }

    // MARK: - Unit

    private static func storeUnit(context: ModelContext) -> Bool {
        let snapshot = makeUnitSnapshot(context: context, now: Date())
        let changed = differs(snapshot, from: WidgetSnapshotStore.loadUnit(), timestamp: \.updatedAt)
        WidgetSnapshotStore.saveUnit(snapshot)
        return changed
    }

    private static func makeUnitSnapshot(context: ModelContext, now: Date) -> WidgetSnapshotStore.UnitSnapshot {
        let orgIDs = myOrganizationIDs(context: context)
        guard !orgIDs.isEmpty else {
            return WidgetSnapshotStore.UnitSnapshot(
                updatedAt: now,
                organizationNames: [],
                activity: [],
                bulletinTitle: nil,
                bulletinBody: nil
            )
        }

        let organizations = ((try? context.fetch(FetchDescriptor<Organization>())) ?? [])
            .filter { orgIDs.contains($0.id) }
        var namesByID: [UUID: String] = [:]
        for organization in organizations {
            namesByID[organization.id] = organization.name
        }
        let organizationNames = organizations
            .map(\.name)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

        let since = Calendar.current.date(byAdding: .day, value: -unitActivityWindowDays, to: now) ?? now
        let eventDescriptor = FetchDescriptor<OrganizationActivityEvent>(
            predicate: #Predicate { $0.occurredAt >= since },
            sortBy: [SortDescriptor(\.occurredAt, order: .reverse)]
        )
        let activity = ((try? context.fetch(eventDescriptor)) ?? [])
            .filter { orgIDs.contains($0.organizationID) }
            .prefix(WidgetSnapshotStore.UnitSnapshot.maxActivity)
            .map { event in
                WidgetSnapshotStore.ActivityCard(
                    id: event.id.uuidString,
                    organizationName: namesByID[event.organizationID] ?? "Organization",
                    actorName: event.actorDisplayName,
                    summary: event.summary,
                    occurredAt: event.occurredAt
                )
            }

        // Shown when there is no recent activity: latest bulletin, else latest challenge.
        var bulletinTitle: String?
        var bulletinBody: String?
        let bulletins = (try? context.fetch(FetchDescriptor<OrganizationBulletin>(
            sortBy: [SortDescriptor(\.postedAt, order: .reverse)]
        ))) ?? []
        if let bulletin = bulletins.first(where: { orgIDs.contains($0.organizationID) }) {
            bulletinTitle = bulletin.title.isEmpty ? "Unit bulletin" : bulletin.title
            bulletinBody = bulletin.body.isEmpty ? nil : String(bulletin.body.prefix(120))
        } else {
            let challenges = (try? context.fetch(FetchDescriptor<OrganizationChallenge>(
                sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
            ))) ?? []
            if let challenge = challenges.first(where: { orgIDs.contains($0.organizationID) }) {
                bulletinTitle = challenge.title.isEmpty ? "Unit workout" : challenge.title
                bulletinBody = "Organization challenge"
            }
        }

        return WidgetSnapshotStore.UnitSnapshot(
            updatedAt: now,
            organizationNames: organizationNames,
            activity: activity,
            bulletinTitle: bulletinTitle,
            bulletinBody: bulletinBody
        )
    }

    /// Orgs the local user belongs to — same rule as `OrganizationView.myOrganizations`: synced
    /// rows use `userID == nil` for "me", legacy rows carry the profile id.
    private static func myOrganizationIDs(context: ModelContext) -> Set<UUID> {
        let memberships = (try? context.fetch(FetchDescriptor<OrganizationMembership>())) ?? []
        let profiles = (try? context.fetch(FetchDescriptor<UserProfile>())) ?? []
        guard let me = profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first else {
            return Set(memberships.map(\.organizationID))
        }
        let mine = memberships.filter {
            $0.userID == nil || $0.userID == me.id || $0.userID == me.remoteUserID
        }
        return Set((mine.isEmpty ? memberships : mine).map(\.organizationID))
    }

    // MARK: - Helpers

    /// True when `new` differs from `old` in anything other than its timestamp.
    private static func differs<T: Equatable>(_ new: T, from old: T?, timestamp: WritableKeyPath<T, Date>) -> Bool {
        guard var old = old else { return true }
        old[keyPath: timestamp] = new[keyPath: timestamp]
        return old != new
    }

    private static func reloadIfChanged(_ changed: Bool) {
        if changed {
            WidgetSnapshotStore.reloadWidget()
        }
    }
}
