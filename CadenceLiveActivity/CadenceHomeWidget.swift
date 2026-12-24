import AppIntents
import SwiftUI
import WidgetKit

// Home Screen widget ("Cadence"). The intents and enums below live ONLY in this extension —
// duplicate intent symbols across targets have blanked the Live Activity lock-screen UI.
// The app talks to this widget through `WidgetSnapshotStore` (App Group), never through these types.

// MARK: - Configuration

enum CadenceWidgetContent: String, AppEnum {
    case news
    case runStats
    case unit

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Widget Content"
    static var caseDisplayRepresentations: [CadenceWidgetContent: DisplayRepresentation] = [
        .news: "News",
        .runStats: "Run Stats",
        .unit: "Unit"
    ]
}

/// Raw values match `WidgetNewsCatalog` shelf raws (= `NewsFeedRow` raws); renaming one drops
/// users' saved picks. `myService` resolves at render time to the active skin's service messages
/// (the first News row: MARADMINS, NAVADMINS, ALARACTS, AF/SF policy updates, ALCOAST).
enum CadenceWidgetShelf: String, AppEnum {
    case myService
    // Marine Corps
    case maradmins
    case marineCorpsNews
    case marinePressReleases
    // Navy
    case navadmins
    case navyNews
    case navyStatements
    // Army
    case armyAlaracts
    case armyReleases
    case armyNews
    case armyQualityOfLife
    // Air Force
    case airForcePolicy
    case airForceNews
    case airForceTopStories
    // Space Force
    case spaceForcePolicy
    case spaceForceNews
    case spaceForceFieldNews
    // Coast Guard
    case coastGuardAlcoast
    case coastGuardMaritimeCommons
    case coastGuardPressReleases
    // Joint
    case dowDirectives
    case dow
    case veteransAffairs

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "News Shelf"
    static var caseDisplayRepresentations: [CadenceWidgetShelf: DisplayRepresentation] = [
        .myService: "My Service Messages",
        .maradmins: "MARADMINS",
        .marineCorpsNews: "Marine Corps: News",
        .marinePressReleases: "Marine Corps: Press Releases",
        .navadmins: "NAVADMINS",
        .navyNews: "Navy: News",
        .navyStatements: "Navy: Statements",
        .armyAlaracts: "Army: ALARACTS",
        .armyReleases: "Army: Releases",
        .armyNews: "Army: News",
        .armyQualityOfLife: "Army: Quality of Life",
        .airForcePolicy: "Air Force: Policy Updates",
        .airForceNews: "Air Force: News",
        .airForceTopStories: "Air Force: Top Stories",
        .spaceForcePolicy: "Space Force: Policy Updates",
        .spaceForceNews: "Space Force: News",
        .spaceForceFieldNews: "Space Force: Field News",
        .coastGuardAlcoast: "Coast Guard: ALCOAST",
        .coastGuardMaritimeCommons: "Coast Guard: Maritime Commons",
        .coastGuardPressReleases: "Coast Guard: Press Releases",
        .dowDirectives: "Directives Updates",
        .dow: "News: DOW",
        .veteransAffairs: "Veterans Affairs"
    ]
}

enum CadenceWidgetStatsPeriod: String, AppEnum {
    case week
    case month

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Stats Period"
    static var caseDisplayRepresentations: [CadenceWidgetStatsPeriod: DisplayRepresentation] = [
        .week: "Past 7 Days",
        .month: "Past Month"
    ]

    var snapshotPeriod: WidgetSnapshotStore.RunStats.Period {
        switch self {
        case .week: return .week
        case .month: return .month
        }
    }
}

struct CadenceWidgetConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Cadence Widget"
    static var description: IntentDescription = IntentDescription("Choose what the Cadence widget shows.")

    @Parameter(title: "Show", default: .news)
    var content: CadenceWidgetContent

    @Parameter(title: "News Shelves", default: [.myService])
    var shelves: [CadenceWidgetShelf]

    @Parameter(title: "Run Stats Period", default: .week)
    var statsPeriod: CadenceWidgetStatsPeriod

    /// Edit Widget shows only the parameters that matter for the chosen content.
    /// News is the default branch so shelves stay editable if the conditional isn't applied.
    static var parameterSummary: some ParameterSummary {
        Switch(\.$content) {
            Case(.runStats) {
                Summary("Show \(\.$content)") {
                    \.$statsPeriod
                }
            }
            Case(.unit) {
                Summary("Show \(\.$content)")
            }
            DefaultCase() {
                Summary("Show \(\.$content)") {
                    \.$shelves
                }
            }
        }
    }
}

/// "Next" button on the widget. Runs in this extension's process; WidgetKit reloads the
/// timeline after `perform()` returns, and the provider reads the moved cursor.
struct CadenceWidgetNextCardIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Card"
    static var description: IntentDescription = IntentDescription("Shows the next card on the Cadence widget.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    @Parameter(title: "Card Set")
    var contextKey: String

    @Parameter(title: "Card Count")
    var count: Int

    /// Position of the card on screen when the button was drawn.
    @Parameter(title: "Shown Card")
    var shownPosition: Int

    /// `CardCursor.anchor` (seconds since reference date) the shown entry was computed from.
    /// A Double, not a Date, so the equality check doesn't depend on Date round-tripping.
    @Parameter(title: "Cursor Anchor")
    var cursorAnchor: Double

    init() {}

    init(contextKey: String, count: Int, shownPosition: Int, cursorAnchor: Double) {
        self.contextKey = contextKey
        self.count = count
        self.shownPosition = shownPosition
        self.cursorAnchor = cursorAnchor
    }

    func perform() async throws -> some IntentResult {
        let now = Date()
        let saved = WidgetSnapshotStore.cardCursor(for: contextKey)
        let current: Int
        if let saved, abs(saved.anchor.timeIntervalSinceReferenceDate - cursorAnchor) < 0.5 {
            // Same cursor the shown card came from: step from what is actually on screen, even
            // when WidgetKit reloaded late and the timeline ran out on an older entry.
            current = shownPosition
        } else {
            // The cursor moved since this entry was drawn (a quick second tap, another widget).
            current = (saved ?? WidgetSnapshotStore.CardCursor(index: 0, anchor: now))
                .position(at: now, count: max(count, 1))
        }
        WidgetSnapshotStore.setCardCursor(
            WidgetSnapshotStore.CardCursor(index: current + 1, anchor: now, leadID: saved?.leadID),
            for: contextKey
        )
        return .result()
    }
}

// MARK: - Widget

struct CadenceHomeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: WidgetSnapshotStore.homeWidgetKind,
            intent: CadenceWidgetConfigIntent.self,
            provider: CadenceHomeProvider()
        ) { entry in
            CadenceHomeWidgetView(entry: entry)
        }
        .configurationDisplayName("Cadence")
        .description("News you pick, your run stats, or your unit's latest activity.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - Entry

struct CadenceHomeEntry: TimelineEntry {
    let date: Date
    let appearance: WidgetSnapshotStore.Appearance
    let page: Page

    /// Cursor key shared by every widget instance set to Unit.
    static let unitContextKey = "unit"

    enum Page {
        case news(NewsPage)
        case runStats(RunStatsPage)
        case unit(UnitPage)
    }

    struct NewsPage {
        /// Card on screen; nil when nothing is cached for the selected shelves.
        var card: WidgetSnapshotStore.NewsCard?
        /// Every card in the rotation, newest first; the large widget lists them.
        var cards: [WidgetSnapshotStore.NewsCard] = []
        /// First resolved shelf; labels the empty state.
        var emptyShelfRaw: String
        var emptyMessage: String
        var position: Int
        var count: Int
        var contextKey: String
        /// Anchor of the cursor `position` came from, for the "next" button.
        var cursorAnchor: Double
    }

    struct RunStatsPage {
        /// Nil until the app has published run stats.
        var stats: WidgetSnapshotStore.RunStats?
        var period: WidgetSnapshotStore.RunStats.Period
    }

    struct UnitPage {
        /// False until the app has published a unit snapshot.
        var hasSnapshot: Bool
        var organizationNames: [String]
        /// Activity card on screen; nil when there is no recent activity.
        var card: WidgetSnapshotStore.ActivityCard?
        /// Recent activity, newest first; the large widget lists it.
        var activity: [WidgetSnapshotStore.ActivityCard] = []
        var bulletinTitle: String?
        var bulletinBody: String?
        var position: Int
        var count: Int
        /// Anchor of the cursor `position` came from, for the "next" button.
        var cursorAnchor: Double
    }
}

// MARK: - Timeline

struct CadenceHomeProvider: AppIntentTimelineProvider {
    /// Entries past the first land on the cursor's one-minute rotation boundaries: 3 hours of
    /// entries against a 30-minute reload. If a reload comes later still, the last card stays up
    /// and the "next" button steps from it (it carries the shown position).
    private static let rotationSteps = 180
    private static let rotatingRefresh: TimeInterval = 30 * 60
    private static let runStatsRefresh: TimeInterval = 60 * 60
    /// The rotation cycles through the latest five items, then starts over at the newest.
    private static let maxNewsCards = 5
    /// A cursor anchored this recently means the "next card" intent just ran. Cursors created by
    /// `rotatingEntries` are anchored further back than this, so only a tap lands inside it.
    private static let nextTapWindow: TimeInterval = 15
    /// Org activity older than this stays off the Unit card. Same window as the app-only
    /// `WidgetSnapshotPublisher.unitActivityWindowDays`, which applies it only when publishing.
    private static let unitActivityWindowDays = 14

    func placeholder(in context: Context) -> CadenceHomeEntry {
        CadenceHomeEntry.sample(for: .news, appearance: WidgetSnapshotStore.loadAppearance(), date: Date())
    }

    func snapshot(for configuration: CadenceWidgetConfigIntent, in context: Context) async -> CadenceHomeEntry {
        let now = Date()
        let appearance = WidgetSnapshotStore.loadAppearance()
        if context.isPreview {
            return CadenceHomeEntry.sample(
                for: configuration.content,
                period: configuration.statsPeriod,
                appearance: appearance,
                date: now
            )
        }
        // Same as the timeline's first entry, from cached data only so it returns quickly.
        let plan = await makePlan(for: configuration, appearance: appearance, now: now, allowNetwork: false)
        return plan.entries.first
            ?? CadenceHomeEntry.sample(for: configuration.content, appearance: appearance, date: now)
    }

    func timeline(for configuration: CadenceWidgetConfigIntent, in context: Context) async -> Timeline<CadenceHomeEntry> {
        let now = Date()
        let appearance = WidgetSnapshotStore.loadAppearance()
        let plan = await makePlan(for: configuration, appearance: appearance, now: now, allowNetwork: true)
        return Timeline(entries: plan.entries, policy: .after(plan.refreshDate))
    }

    // MARK: Plans

    private struct Plan {
        var entries: [CadenceHomeEntry]
        var refreshDate: Date
    }

    private func makePlan(
        for configuration: CadenceWidgetConfigIntent,
        appearance: WidgetSnapshotStore.Appearance,
        now: Date,
        allowNetwork: Bool
    ) async -> Plan {
        switch configuration.content {
        case .news:
            return await newsPlan(
                selection: configuration.shelves,
                appearance: appearance,
                now: now,
                allowNetwork: allowNetwork
            )
        case .runStats:
            return runStatsPlan(period: configuration.statsPeriod, appearance: appearance, now: now)
        case .unit:
            return unitPlan(appearance: appearance, now: now)
        }
    }

    private func newsPlan(
        selection: [CadenceWidgetShelf],
        appearance: WidgetSnapshotStore.Appearance,
        now: Date,
        allowNetwork: Bool
    ) async -> Plan {
        let resolved = Self.resolveShelves(selection, branchRaw: appearance.branchRaw)
        let contextKey = "news|" + resolved.raws.joined(separator: ",")
        // Lets the app's foreground/background refresh poll these shelves too.
        WidgetSnapshotStore.noteRequestedShelves(resolved.raws, now: now)

        // A "next card" tap re-anchors the cursor right before this reload. Build that reload from
        // cache so the card moves at once and a fetch can't reorder the cards under the cursor.
        var shouldFetch = allowNetwork
        if let cursor = WidgetSnapshotStore.cardCursor(for: contextKey),
           abs(now.timeIntervalSince(cursor.anchor)) < Self.nextTapWindow {
            shouldFetch = false
        }
        if shouldFetch {
            await refreshWidgetFetchedNews(shelfRaws: resolved.raws, now: now)
        }

        let firstRaw = resolved.raws.first ?? "maradmins"
        let shortTitle = WidgetNewsCatalog.shelf(firstRaw)?.shortTitle ?? "news"
        let display = displayCards(for: resolved)
        let cards = display.cards
        let emptyMessage = "Open Cadence to load \(shortTitle)"

        let entries = rotatingEntries(
            contextKey: contextKey,
            count: cards.count,
            leadID: display.leadID,
            now: now
        ) { date, position, anchor in
            let page = CadenceHomeEntry.NewsPage(
                card: cards.isEmpty ? nil : cards[position],
                cards: cards,
                emptyShelfRaw: firstRaw,
                emptyMessage: emptyMessage,
                position: position,
                count: cards.count,
                contextKey: contextKey,
                cursorAnchor: anchor
            )
            return CadenceHomeEntry(date: date, appearance: appearance, page: .news(page))
        }
        return Plan(entries: entries, refreshDate: now.addingTimeInterval(Self.rotatingRefresh))
    }

    private func runStatsPlan(
        period: CadenceWidgetStatsPeriod,
        appearance: WidgetSnapshotStore.Appearance,
        now: Date
    ) -> Plan {
        let page = CadenceHomeEntry.RunStatsPage(
            stats: WidgetSnapshotStore.loadRunStats(),
            period: period.snapshotPeriod
        )
        // Streaks change at local midnight; rolling totals change when a run ages out
        // (endedAt + period, at the time of day it ended). Views recompute both from the entry date.
        let calendar = Calendar.current
        let nextMidnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            ?? now.addingTimeInterval(24 * 60 * 60)
        let horizon = now.addingTimeInterval(24 * 60 * 60)
        var changeDates: Set<Date> = [nextMidnight]
        for run in page.stats?.recentRuns ?? [] {
            let dropOff: Date?
            switch page.period {
            case .week: dropOff = calendar.date(byAdding: .day, value: 7, to: run.endedAt)
            case .month: dropOff = calendar.date(byAdding: .month, value: 1, to: run.endedAt)
            }
            // +1s so the entry lands just past the `endedAt >= start` boundary.
            if let date = dropOff?.addingTimeInterval(1), date > now, date <= horizon {
                changeDates.insert(date)
            }
        }
        var entries = [CadenceHomeEntry(date: now, appearance: appearance, page: .runStats(page))]
        for date in changeDates.sorted() {
            entries.append(CadenceHomeEntry(date: date, appearance: appearance, page: .runStats(page)))
        }
        let refresh = min(now.addingTimeInterval(Self.runStatsRefresh), nextMidnight.addingTimeInterval(60))
        return Plan(entries: entries, refreshDate: refresh)
    }

    private func unitPlan(appearance: WidgetSnapshotStore.Appearance, now: Date) -> Plan {
        let snapshot = WidgetSnapshotStore.loadUnit()
        // The publisher applies the activity window only when it publishes; apply it again here so
        // weeks-old activity doesn't keep rotating while the app goes unopened (the bulletin or
        // "All quiet" fallback shows instead).
        let since = Calendar.current.date(byAdding: .day, value: -Self.unitActivityWindowDays, to: now) ?? now
        let activity = Array(
            (snapshot?.activity ?? [])
                .filter { $0.occurredAt >= since }
                .prefix(WidgetSnapshotStore.UnitSnapshot.maxActivity)
        )

        let entries = rotatingEntries(
            contextKey: CadenceHomeEntry.unitContextKey,
            count: activity.count,
            leadID: nil,
            now: now
        ) { date, position, anchor in
            let page = CadenceHomeEntry.UnitPage(
                hasSnapshot: snapshot != nil,
                organizationNames: snapshot?.organizationNames ?? [],
                card: activity.isEmpty ? nil : activity[position],
                activity: activity,
                bulletinTitle: snapshot?.bulletinTitle,
                bulletinBody: snapshot?.bulletinBody,
                position: position,
                count: activity.count,
                cursorAnchor: anchor
            )
            return CadenceHomeEntry(date: date, appearance: appearance, page: .unit(page))
        }
        return Plan(entries: entries, refreshDate: now.addingTimeInterval(Self.rotatingRefresh))
    }

    // MARK: Rotation

    /// One entry now, then one per cursor rotation boundary (at most `rotationSteps`), each
    /// showing `cursor.position(at:count:)` — the same math the "next" intent falls back to.
    /// `makeEntry` gets the entry date, the card position and the cursor anchor.
    /// `leadID` is each news shelf's newest card id joined with "|" (for one shelf, the newest
    /// card's id): when it changes (a shelf got a newer item) the rotation restarts at card 1.
    /// Re-stamping an undated HTML card doesn't change it. A multi-shelf cursor saved before this
    /// format (a single id) resets once.
    private func rotatingEntries(
        contextKey: String,
        count: Int,
        leadID: String?,
        now: Date,
        makeEntry: (Date, Int, Double) -> CadenceHomeEntry
    ) -> [CadenceHomeEntry] {
        guard count > 1 else { return [makeEntry(now, 0, now.timeIntervalSinceReferenceDate)] }

        var cursor: WidgetSnapshotStore.CardCursor
        if let saved = WidgetSnapshotStore.cardCursor(for: contextKey),
           leadID == nil || saved.leadID == nil || saved.leadID == leadID {
            cursor = saved
            if cursor.leadID == nil, leadID != nil {
                // Older cursor: start tracking the lead without restarting the rotation.
                cursor.leadID = leadID
                WidgetSnapshotStore.setCardCursor(cursor, for: contextKey)
            }
        } else {
            // New card set, or a newer item was published: restart at the newest card. Saved so
            // rotation continues across reloads. Anchored outside `nextTapWindow` so the next
            // build doesn't take it for a "next" tap and skip its fetch; only the intent anchors
            // at "now".
            cursor = WidgetSnapshotStore.CardCursor(
                index: 0,
                anchor: now.addingTimeInterval(-2 * Self.nextTapWindow),
                leadID: leadID
            )
            WidgetSnapshotStore.setCardCursor(cursor, for: contextKey)
        }

        let anchor = cursor.anchor.timeIntervalSinceReferenceDate
        let interval = WidgetSnapshotStore.CardCursor.rotationInterval
        let elapsedSteps = max(0, Int(now.timeIntervalSince(cursor.anchor) / interval))
        var entries = [makeEntry(now, cursor.position(at: now, count: count), anchor)]
        for step in 1...Self.rotationSteps {
            // +1s keeps floating-point error from landing just before the boundary.
            let date = cursor.anchor.addingTimeInterval(Double(elapsedSteps + step) * interval + 1)
            entries.append(makeEntry(date, cursor.position(at: date, count: count), anchor))
        }
        return entries
    }

    // MARK: News data

    struct ResolvedShelves {
        /// Catalog shelf raws in selection order, deduped.
        var raws: [String]
    }

    static func resolveShelves(_ selection: [CadenceWidgetShelf], branchRaw: String) -> ResolvedShelves {
        let picked: [CadenceWidgetShelf] = selection.isEmpty ? [.myService] : selection
        var raws: [String] = []
        for option in picked {
            let optionRaws = option == .myService
                ? WidgetNewsCatalog.policyShelfRaws(forBranchRaw: branchRaw)
                : [option.rawValue]
            for raw in optionRaws where !raws.contains(raw) {
                raws.append(raw)
            }
        }
        raws = raws.filter { WidgetNewsCatalog.shelf($0) != nil }
        if raws.isEmpty {
            raws = WidgetNewsCatalog.policyShelfRaws(forBranchRaw: branchRaw)
        }
        return ResolvedShelves(raws: raws)
    }

    /// Fetches the RSS shelves among `shelfRaws` and merges them into the widget-fetched
    /// snapshot. Never reloads the widget from here (that would loop).
    private func refreshWidgetFetchedNews(shelfRaws: [String], now: Date) async {
        // Shelves in a recent app publish are skipped: the app just fetched them (this is
        // usually the reload that publish triggered).
        var appFreshRaws: Set<String> = []
        if let appNews = WidgetSnapshotStore.loadNews() {
            let age = now.timeIntervalSince(appNews.updatedAt)
            if age >= 0, age < WidgetNewsFetcher.minimumRefetchInterval {
                appFreshRaws = Set(appNews.cards.map(\.shelfRaw))
            }
        }
        let shelves = shelfRaws
            .compactMap { WidgetNewsCatalog.shelf($0) }
            .filter { $0.rssURL != nil && !appFreshRaws.contains($0.raw) }
        guard !shelves.isEmpty else { return }
        // The fetcher merges and saves each loaded shelf (serialized in its actor) before returning.
        _ = await WidgetNewsFetcher.fetch(shelves, now: now)
    }

    /// The latest items across the resolved shelves, newest first, at most `maxNewsCards`:
    /// one shelf gives its latest five; several give the latest five across all of them.
    /// App cards and widget-fetched cards are deduped by id (the app's copy wins). A shelf without
    /// real publish dates (HTML scrapes stamp undated items at fetch time) adds only its newest
    /// card when mixed with others while dated cards can fill the slots, so it can't take every
    /// slot; its older items only top up slots the dated shelves leave empty.
    /// `leadID` is each resolved shelf's newest card id joined with "|" (see `rotatingEntries`).
    private func displayCards(for resolved: ResolvedShelves) -> (cards: [WidgetSnapshotStore.NewsCard], leadID: String?) {
        let wanted = Set(resolved.raws)
        let appCards = WidgetSnapshotStore.loadNews()?.cards ?? []
        let widgetCards = WidgetSnapshotStore.loadWidgetFetchedNews()?.cards ?? []

        var seen: Set<String> = []
        var pool: [WidgetSnapshotStore.NewsCard] = []
        for card in appCards + widgetCards {
            guard wanted.contains(card.shelfRaw), !seen.contains(card.id) else { continue }
            seen.insert(card.id)
            pool.append(card)
        }
        pool.sort(by: Self.newestFirst)
        // Each shelf's newest card. Changes only when a shelf gets a newer item; an app refetch that
        // re-stamps an undated HTML card (moving it to the front) leaves it unchanged.
        let shelfLeads: [String] = resolved.raws.compactMap { raw in
            pool.first(where: { $0.shelfRaw == raw })?.id
        }
        let leadID: String? = shelfLeads.isEmpty ? nil : shelfLeads.joined(separator: "|")

        let mixingShelves = resolved.raws.count > 1
        var undatedShelvesUsed: Set<String> = []
        var deferred: [WidgetSnapshotStore.NewsCard] = []
        var cards: [WidgetSnapshotStore.NewsCard] = []
        for card in pool {
            if mixingShelves, !card.hasReliableDate {
                guard !undatedShelvesUsed.contains(card.shelfRaw) else {
                    deferred.append(card)
                    continue
                }
                undatedShelvesUsed.insert(card.shelfRaw)
            }
            cards.append(card)
            if cards.count >= Self.maxNewsCards { break }
        }
        // Not enough dated cards to fill the slots: top up with the undated shelves' older items
        // so the widget still rotates through the latest five.
        for card in deferred where cards.count < Self.maxNewsCards {
            cards.append(card)
        }
        return (cards, leadID)
    }

    /// Id breaks ties so the order (and the cursor's position in it) is stable across reloads.
    private static func newestFirst(_ lhs: WidgetSnapshotStore.NewsCard, _ rhs: WidgetSnapshotStore.NewsCard) -> Bool {
        lhs.publishedAt != rhs.publishedAt ? lhs.publishedAt > rhs.publishedAt : lhs.id < rhs.id
    }
}

// MARK: - Sample data (placeholder + widget gallery)

extension CadenceHomeEntry {
    static func sample(
        for content: CadenceWidgetContent,
        period: CadenceWidgetStatsPeriod = .week,
        appearance: WidgetSnapshotStore.Appearance,
        date: Date
    ) -> CadenceHomeEntry {
        let hour: TimeInterval = 60 * 60
        let day: TimeInterval = 24 * hour

        switch content {
        case .news:
            let samples: [(String, TimeInterval)] = [
                ("Cold-weather training wraps up ahead of spring exercises", 2 * hour),
                ("New fitness test scoring tables take effect next quarter", 5 * hour),
                ("Base gym extends weekend hours through the holidays", 9 * hour),
                ("Unit 10K raises funds for the family readiness program", 26 * hour)
            ]
            let cards = samples.enumerated().map { index, sample in
                WidgetSnapshotStore.NewsCard(
                    id: "sample-news-\(index)",
                    shelfRaw: "marineCorpsNews",
                    title: sample.0,
                    summary: nil,
                    publishedAt: date.addingTimeInterval(-sample.1),
                    hasReliableDate: true,
                    sourceURL: nil,
                    messageID: nil
                )
            }
            let card = cards[0]
            let page = NewsPage(
                card: card,
                cards: cards,
                emptyShelfRaw: card.shelfRaw,
                emptyMessage: "",
                position: 0,
                count: 5,
                contextKey: "sample",
                cursorAnchor: 0
            )
            return CadenceHomeEntry(date: date, appearance: appearance, page: .news(page))

        case .runStats:
            let runs = [
                WidgetSnapshotStore.RunEntry(endedAt: date.addingTimeInterval(-1 * day), distanceMeters: 5_200, durationSeconds: 1_680),
                WidgetSnapshotStore.RunEntry(endedAt: date.addingTimeInterval(-2 * day), distanceMeters: 8_050, durationSeconds: 2_700),
                WidgetSnapshotStore.RunEntry(endedAt: date.addingTimeInterval(-3 * day), distanceMeters: 4_830, durationSeconds: 1_500)
            ]
            let stats = WidgetSnapshotStore.RunStats(
                updatedAt: date,
                recentRuns: runs,
                allTimeDistanceMeters: 250_000,
                allTimeRunCount: 48,
                lastRun: WidgetSnapshotStore.LastRun(
                    endedAt: date.addingTimeInterval(-1 * day),
                    distanceMeters: 5_200,
                    durationSeconds: 1_680,
                    modeTitle: "Distance",
                    modeSymbol: "figure.run",
                    effortScore: nil
                )
            )
            let page = RunStatsPage(stats: stats, period: period.snapshotPeriod)
            return CadenceHomeEntry(date: date, appearance: appearance, page: .runStats(page))

        case .unit:
            let activity = [
                ("Sgt. Rivera", "Ran 4.2 mi", 25 * 60.0),
                ("You", "Ran 3.1 mi", 3 * hour),
                ("Cpl. Okafor", "Finished a HIIT workout", 7 * hour),
                ("Lt. Chen", "Set a new 5K best", 27 * hour)
            ].enumerated().map { index, sample in
                WidgetSnapshotStore.ActivityCard(
                    id: "sample-activity-\(index)",
                    organizationName: "Alpha Company",
                    actorName: sample.0,
                    summary: sample.1,
                    occurredAt: date.addingTimeInterval(-sample.2)
                )
            }
            let card = activity[0]
            let page = UnitPage(
                hasSnapshot: true,
                organizationNames: ["Alpha Company"],
                card: card,
                activity: activity,
                bulletinTitle: nil,
                bulletinBody: nil,
                position: 0,
                count: 4,
                cursorAnchor: 0
            )
            return CadenceHomeEntry(date: date, appearance: appearance, page: .unit(page))
        }
    }
}
