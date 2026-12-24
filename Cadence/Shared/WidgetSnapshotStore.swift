import Foundation
import WidgetKit

/// App Group bridge for the Cadence Home Screen widget (`CadenceHomeWidget`).
/// The app publishes snapshots; the widget extension reads them. Offline = last successful write.
///
/// Compiled into **both** the app and the widget extension. Keep it plain Foundation/WidgetKit:
/// no AppIntent / AppEnum types here — duplicate intent symbols across targets have blanked the
/// Live Activity lock-screen UI on device.
enum WidgetSnapshotStore {
    static let appGroupID = "group.com.semperrun.app"

    /// Widget kind registered by the extension's `CadenceHomeWidget`.
    static let homeWidgetKind = "CadenceHomeWidget"

    /// Cadence Delta shares the App Group with live Cadence; separate keys keep demo data off a
    /// live widget when both apps are installed.
    #if CADENCE_DELTA
    private static let keyPrefix = "cadence.delta.widget.v2."
    #else
    private static let keyPrefix = "cadence.widget.v2."
    #endif

    private enum Key {
        static let appearance = "appearance"
        static let news = "news"
        static let widgetFetchedNews = "news.widgetFetched"
        static let requestedShelves = "news.requestedShelves"
        static let runStats = "runStats"
        static let unit = "unit"
        static let cardCursors = "cardCursors"
    }

    /// Retired briefing widget snapshot key; cleared on publish and account wipe.
    private static let legacyBriefingKey = "cadence.briefing.snapshot.v1"

    private static var suite: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    // MARK: - Appearance

    struct Appearance: Codable, Equatable {
        /// `ServiceBranch` raw value ("marineCorps", "navy", "army", "airForce", "spaceForce", "coastGuard").
        var branchRaw: String
        /// "miles" | "kilometers" (copied from the app's `distanceUnitRaw` setting).
        var unitRaw: String
        /// "cadence" while the app wears the CADENCE brand skin; nil for the service's colors.
        /// The skin is colors only: `branchRaw` still picks the "My service" news shelves.
        var skinRaw: String? = nil

        /// Before the app's first publish the widget wears CADENCE, not one service's colors.
        static let fallback = Appearance(branchRaw: "marineCorps", unitRaw: "miles", skinRaw: "cadence")
    }

    // MARK: - News

    struct NewsCard: Codable, Equatable, Identifiable {
        /// Same value as the app's `MediaItem.id.uuidString`, so app and widget fetches dedupe.
        var id: String
        /// `NewsFeedRow` raw value (never the legacy aliases `marineCorps` / `navy`).
        var shelfRaw: String
        var title: String
        var summary: String?
        var publishedAt: Date
        /// False for HTML-scraped shelves, whose `publishedAt` may be synthesized from page order.
        var hasReliableDate: Bool
        var sourceURL: String?
        /// Message number such as "123/26" for MARADMINs, when known.
        var messageID: String?
    }

    struct NewsSnapshot: Codable, Equatable {
        var updatedAt: Date
        /// Newest first; at most `maxCardsPerShelf` per shelf.
        var cards: [NewsCard]

        static let maxCardsPerShelf = 10
    }

    // MARK: - Run stats

    struct RunEntry: Codable, Equatable {
        var endedAt: Date
        var distanceMeters: Double
        var durationSeconds: Double
    }

    struct LastRun: Codable, Equatable {
        var endedAt: Date
        var distanceMeters: Double
        var durationSeconds: Double
        /// Display name of the run mode ("Distance", "HIIT", …).
        var modeTitle: String
        /// SF Symbol for the run mode.
        var modeSymbol: String
        /// Normalized 0…100 exertion score, when rated.
        var effortScore: Double?
    }

    struct RunStats: Codable, Equatable {
        var updatedAt: Date
        /// Completed runs (endedAt != nil), newest first, ended within the last
        /// `recentWindowDays` days, capped at `maxRecentRuns`. The widget recomputes period totals
        /// and streaks from this at render time so they don't go stale between publishes.
        var recentRuns: [RunEntry]
        var allTimeDistanceMeters: Double
        var allTimeRunCount: Int
        var lastRun: LastRun?
        /// Start-of-day of the first and last day of the unbroken run-day streak ending on the
        /// newest run day, computed in the app from ALL completed runs (not capped by
        /// `recentWindowDays` / `maxRecentRuns`). Nil for older snapshots and previews.
        var streakStartDay: Date? = nil
        var streakEndDay: Date? = nil

        static let recentWindowDays = 45
        static let maxRecentRuns = 150

        enum Period: String, Codable {
            /// Rolling 7 days by `endedAt` (matches `RunStatsCalculator` `.week`).
            case week
            /// Rolling 1 month by `endedAt` (matches `RunStatsCalculator` `.month`).
            case month
        }

        struct Totals: Equatable {
            var distanceMeters: Double
            var durationSeconds: Double
            var runCount: Int
        }

        func totals(for period: Period, now: Date, calendar: Calendar = .current) -> Totals {
            let start: Date?
            switch period {
            case .week: start = calendar.date(byAdding: .day, value: -7, to: now)
            case .month: start = calendar.date(byAdding: .month, value: -1, to: now)
            }
            guard let start else { return Totals(distanceMeters: 0, durationSeconds: 0, runCount: 0) }
            let inPeriod = recentRuns.filter { $0.endedAt >= start && $0.endedAt <= now }
            return Totals(
                distanceMeters: inPeriod.reduce(0) { $0 + $1.distanceMeters },
                durationSeconds: inPeriod.reduce(0) { $0 + $1.durationSeconds },
                runCount: inPeriod.count
            )
        }

        /// Consecutive calendar days with at least one run, ending today — or yesterday when
        /// there is no run yet today (the streak is still alive until the day ends).
        func streakDays(now: Date, calendar: Calendar = .current) -> Int {
            let today = calendar.startOfDay(for: now)
            if let start = streakStartDay, let end = streakEndDay {
                let endDay = calendar.startOfDay(for: end)
                guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
                      endDay == today || endDay == yesterday else { return 0 }
                let span = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: endDay).day ?? 0
                return max(0, span) + 1
            }
            // Fallback (old snapshots / previews): walk recentRuns.
            let runDays = Set(recentRuns.map { calendar.startOfDay(for: $0.endedAt) })
            var day = today
            if !runDays.contains(day) {
                guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day),
                      runDays.contains(yesterday) else { return 0 }
                day = yesterday
            }
            var count = 0
            while runDays.contains(day) {
                count += 1
                guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
                day = previous
            }
            return count
        }
    }

    // MARK: - Unit (organization activity)

    struct ActivityCard: Codable, Equatable, Identifiable {
        /// `OrganizationActivityEvent.id.uuidString`.
        var id: String
        var organizationName: String
        /// "You" for the local user's own activity.
        var actorName: String
        /// e.g. "Ran 3.1 mi" — already in the viewer's unit.
        var summary: String
        var occurredAt: Date
    }

    struct UnitSnapshot: Codable, Equatable {
        var updatedAt: Date
        /// Organizations the user belongs to, by name. Empty = not in a unit.
        var organizationNames: [String]
        /// Newest first, at most `maxActivity`, across all of the user's organizations.
        var activity: [ActivityCard]
        /// Latest bulletin or challenge, shown when there is no recent activity.
        var bulletinTitle: String?
        var bulletinBody: String?

        static let maxActivity = 10
    }

    // MARK: - Card cursor (rotation + "next" button)

    /// Which card a widget instance shows. Cards rotate every `rotationInterval` (each one slides
    /// up into view); the "next" button moves the anchor so `position(at:count:)` lands one past
    /// what was on screen.
    struct CardCursor: Codable, Equatable {
        var index: Int
        var anchor: Date
        /// Id of the newest card when this cursor was set. When a newer item is published the
        /// rotation restarts at it (card 1) instead of continuing mid-cycle. Nil for Unit cards.
        var leadID: String? = nil

        /// WidgetKit only animates between timeline entries, and about a minute is the practical
        /// floor for entry spacing.
        static let rotationInterval: TimeInterval = 60

        func position(at date: Date, count: Int) -> Int {
            guard count > 0 else { return 0 }
            let steps = max(0, Int(date.timeIntervalSince(anchor) / Self.rotationInterval))
            return ((index + steps) % count + count) % count
        }
    }

    // MARK: - Read / write

    static func loadAppearance() -> Appearance { load(Appearance.self, Key.appearance) ?? .fallback }
    static func saveAppearance(_ value: Appearance) { save(value, Key.appearance) }

    static func loadNews() -> NewsSnapshot? { load(NewsSnapshot.self, Key.news) }
    static func saveNews(_ value: NewsSnapshot) { save(value, Key.news) }

    /// Cards the widget extension fetched itself (RSS shelves); kept apart from the app's
    /// snapshot so neither side clobbers the other.
    static func loadWidgetFetchedNews() -> NewsSnapshot? { load(NewsSnapshot.self, Key.widgetFetchedNews) }
    static func saveWidgetFetchedNews(_ value: NewsSnapshot) { save(value, Key.widgetFetchedNews) }

    static func loadRunStats() -> RunStats? { load(RunStats.self, Key.runStats) }
    static func saveRunStats(_ value: RunStats) { save(value, Key.runStats) }

    static func loadUnit() -> UnitSnapshot? { load(UnitSnapshot.self, Key.unit) }
    static func saveUnit(_ value: UnitSnapshot) { save(value, Key.unit) }

    // MARK: Requested shelves (widget → app)

    /// How long a shelf stays requested after a widget last asked for it.
    static let requestedShelfLifetime: TimeInterval = 3 * 24 * 60 * 60

    /// Called by the widget for the shelves it is configured to show, so the app's foreground
    /// and background refreshes fetch them even when they are not News-tab or alert shelves.
    static func noteRequestedShelves(_ shelfRaws: [String], now: Date = Date()) {
        guard !shelfRaws.isEmpty else { return }
        var map = load([String: Date].self, Key.requestedShelves) ?? [:]
        for raw in shelfRaws { map[raw] = now }
        map = map.filter { now.timeIntervalSince($0.value) < requestedShelfLifetime }
        save(map, Key.requestedShelves)
    }

    /// Shelf raw values requested by any widget instance within `requestedShelfLifetime`.
    static func requestedShelfRaws(now: Date = Date()) -> Set<String> {
        let map = load([String: Date].self, Key.requestedShelves) ?? [:]
        return Set(map.filter { now.timeIntervalSince($0.value) < requestedShelfLifetime }.keys)
    }

    // MARK: Card cursors

    static func cardCursor(for contextKey: String) -> CardCursor? {
        (load([String: CardCursor].self, Key.cardCursors) ?? [:])[contextKey]
    }

    static func setCardCursor(_ cursor: CardCursor, for contextKey: String) {
        var map = load([String: CardCursor].self, Key.cardCursors) ?? [:]
        map[contextKey] = cursor
        // Bound growth from reconfigured widgets: keep the 20 most recently anchored.
        if map.count > 20 {
            let keep = map.sorted { $0.value.anchor > $1.value.anchor }.prefix(20)
            map = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        save(map, Key.cardCursors)
    }

    // MARK: Reload / wipe

    /// App side only. The extension must never call this while building a timeline (reload loop).
    static func reloadWidget() {
        WidgetCenter.shared.reloadTimelines(ofKind: homeWidgetKind)
    }

    /// Delete Account: drop every widget snapshot so the Home Screen shows no prior user's data.
    static func clearAll() {
        let keys = [
            Key.appearance, Key.news, Key.widgetFetchedNews, Key.requestedShelves,
            Key.runStats, Key.unit, Key.cardCursors
        ]
        for key in keys {
            suite?.removeObject(forKey: keyPrefix + key)
        }
        suite?.removeObject(forKey: legacyBriefingKey)
        reloadWidget()
    }

    /// One-time cleanup of the retired briefing widget's snapshot.
    static func removeLegacyBriefingSnapshot() {
        suite?.removeObject(forKey: legacyBriefingKey)
    }

    // MARK: Private

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = suite?.data(forKey: keyPrefix + key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        suite?.set(data, forKey: keyPrefix + key)
    }
}
