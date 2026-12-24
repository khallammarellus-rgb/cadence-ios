import SafariServices
import SwiftData
import SwiftUI
import UIKit

struct NewsView: View {
    @Query private var profiles: [UserProfile]
    @StateObject private var library = MediaLibraryStore.shared
    @StateObject private var newsStore = NewsFeedStore.shared
    @ObservedObject private var deepLinks = DeepLinkRouter.shared
    @State private var section: MediaFeedSection = .news
    @State private var selectedItem: MediaItem?
    /// Widget card whose item never loaded: its source page, shown like MediaDetailView's link.
    @State private var deepLinkSafariURL: URL?
    @State private var showCoachingFilters = false
    @State private var showPodcastFilters = false
    @State private var coachingFilters: Set<CoachingFilterTag> = []
    @State private var podcastFilters: Set<PodcastFilterTag> = []
    @State private var searchText = ""
    /// false = active service only; true = all branches (joint catalog).
    @AppStorage("mediaShowAllServiceContent") private var showAllServiceContent = false
    @FocusState private var searchFocused: Bool

    private var profile: UserProfile? { profiles.first }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var feedService: MediaFeedService {
        MediaFeedService(
            userType: profile?.userType ?? .civilian,
            isAdult: profile?.isAdult ?? false,
            serviceBranch: ServiceBranchStore.current,
            showAllServiceContent: showAllServiceContent
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if showsMap {
                    SharedMapBackgroundView(page: .news)
                        .ignoresSafeArea()
                    // Map stays, but dimmed so labels don't compete with the feed and controls.
                    CadenceLightSkin.feedDim
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                } else {
                    CadenceTheme.backgroundGradient.ignoresSafeArea()
                }

                VStack(spacing: 0) {
                    headerBar
                    sectionContent
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedItem) { item in
                MediaDetailView(
                    item: item,
                    isAdult: profile?.isAdult ?? false,
                    library: library
                )
            }
            .fullScreenCover(isPresented: Binding(
                get: { deepLinkSafariURL != nil },
                set: { if !$0 { deepLinkSafariURL = nil } }
            )) {
                if let deepLinkSafariURL {
                    SafariView(url: deepLinkSafariURL)
                        .ignoresSafeArea()
                }
            }
            .sheet(isPresented: $showCoachingFilters) {
                FilterSheet(
                    title: "Filter Coaching",
                    showAllServices: $showAllServiceContent,
                    tags: CoachingFilterTag.allCases.map { ($0.id, $0.title) },
                    selected: Set(coachingFilters.map(\.id)),
                    onApply: { ids in
                        coachingFilters = Set(ids.compactMap { CoachingFilterTag(rawValue: $0) })
                    }
                )
            }
            .sheet(isPresented: $showPodcastFilters) {
                FilterSheet(
                    title: "Filter Podcasts",
                    showAllServices: $showAllServiceContent,
                    tags: PodcastFilterTag.allCases.map { ($0.id, $0.title) },
                    selected: Set(podcastFilters.map(\.id)),
                    onApply: { ids in
                        podcastFilters = Set(ids.compactMap { PodcastFilterTag(rawValue: $0) })
                    }
                )
            }
            .onChange(of: section) { _, newSection in
                coachingFilters = []
                podcastFilters = []
                searchText = ""
                searchFocused = false
                if newSection == .news {
                    Task { await newsStore.refreshIfNeeded() }
                }
            }
            .task {
                if section == .news {
                    await newsStore.refreshIfNeeded()
                }
            }
            // Widget news card: runs on appear (cold launch) and again for each new link.
            .task(id: deepLinks.pendingNewsItem) {
                await openPendingNewsItem()
            }
            .onReceive(NotificationCenter.default.publisher(for: .serviceBranchDidChange)) { _ in
                // New service skin → reload the three service shelves + DOW/VA.
                Task { await newsStore.refresh() }
            }
        }
    }

    // MARK: - Widget deep link

    /// Opens the card a widget tap asked for (`cadence://news/item`). After a cold launch the feeds
    /// are still loading, so wait up to ~15 s for the item; if it never arrives, open its source
    /// page instead. A sheet from another screen holds either back, but only within those 15 s.
    /// Backgrounding the app or passing the router's lifetime drops the link without presenting.
    /// Every exit clears the router's pending item so it can't reopen later.
    @MainActor
    private func openPendingNewsItem() async {
        guard let link = deepLinks.pendingNewsItem else { return }
        guard !deepLinks.isExpired(link) else {
            deepLinks.clearPendingNewsItem(link)
            return
        }
        section = .news

        // Anything already presented here would block the sheet or cover this link opens.
        if selectedItem != nil || deepLinkSafariURL != nil || showCoachingFilters || showPodcastFilters {
            selectedItem = nil
            deepLinkSafariURL = nil
            showCoachingFilters = false
            showPodcastFilters = false
            guard await pauseForDeepLink(nanoseconds: 700_000_000) else {
                deepLinks.clearPendingNewsItem(link)
                return
            }
        }

        let deadline = Date().addingTimeInterval(15)
        var askedForRefresh = false
        var itemIsComing = true
        while true {
            // Left the app mid-wait, or resumed after a suspension: a stale link must never pop
            // open later. This runs after every pause and right before any presentation.
            if deepLinks.isExpired(link) || UIApplication.shared.applicationState == .background {
                deepLinks.clearPendingNewsItem(link)
                return
            }
            let item = newsStore.items.first(where: {
                $0.id.uuidString.caseInsensitiveCompare(link.id) == .orderedSame
            })
            if item == nil, itemIsComing, !newsStore.isLoading {
                // The item only arrives with a feed refresh. Ask once (a no-op while feeds are
                // fresh); idle again after that means it isn't coming.
                if askedForRefresh {
                    itemIsComing = false
                } else {
                    askedForRefresh = true
                    Task { await newsStore.refreshIfNeeded() }
                }
            }
            let timedOut = Date() >= deadline
            if item != nil || !itemIsComing || timedOut {
                // Another screen's sheet, cover or alert (Landing's sheets, the active run,
                // RootView's alert) makes a presentation from here fail and replay later. Wait for
                // it to close; still up at the deadline, drop the link without presenting.
                if !isAnotherScreenPresenting() {
                    if let item {
                        selectedItem = item
                    } else if let url = link.url {
                        deepLinkSafariURL = url
                    }
                    break
                }
                if timedOut { break }
            }
            guard await pauseForDeepLink(nanoseconds: 250_000_000) else {
                deepLinks.clearPendingNewsItem(link)
                return
            }
            // The user opened something else meanwhile; don't pull it out from under them.
            if selectedItem != nil || section != .news {
                deepLinks.clearPendingNewsItem(link)
                return
            }
        }
        deepLinks.clearPendingNewsItem(link)
    }

    /// True while the window shows a presentation. Runs after NewsView's own are dismissed, so
    /// whatever is up belongs to another screen.
    @MainActor
    private func isAnotherScreenPresenting() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        return window?.rootViewController?.presentedViewController != nil
    }

    /// False when cancelled: a newer link replaced this one, or News went off screen.
    private func pauseForDeepLink(nanoseconds: UInt64) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: nanoseconds)
            return true
        } catch {
            return false
        }
    }

    private var headerBar: some View {
        VStack(spacing: CadenceTheme.standardSpacing) {
            HStack {
                Picker("Section", selection: $section) {
                    ForEach(MediaFeedSection.allCases) { feedSection in
                        Text(feedSection.displayName).tag(feedSection)
                    }
                }
                .pickerStyle(.segmented)

                // Slot is always laid out so the section picker never changes width between tabs.
                filterButton
                    .opacity(section == .news ? 0 : 1)
                    .disabled(section == .news)
                    .accessibilityHidden(section == .news)
            }

            searchBar
        }
        .padding(.horizontal, CadenceTheme.standardSpacing)
        .padding(.top, 52)
        .padding(.bottom, CadenceTheme.smallSpacing)
        .cadenceOverMapChrome(showsMap)
    }

    /// News keeps the map; Coaching and Podcasts get the dark ground, except under Default, where
    /// every section keeps the light map so the black status bar stays readable.
    private var showsMap: Bool {
        section == .news || CadenceLightSkin.isOn
    }

    private var searchPlaceholder: String {
        switch section {
        case .news: "Search news, MARADMINs…"
        case .coaching: "Search guided runs…"
        case .podcasts: "Search podcasts…"
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(CadenceTheme.mutedText)

            TextField(searchPlaceholder, text: $searchText)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)
                .submitLabel(.search)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    searchFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(CadenceTheme.mutedText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, CadenceTheme.smallSpacing)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(searchFocused ? CadenceTheme.tint.opacity(0.5) : Color.white.opacity(0.1), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var filterButton: some View {
        let activeCount = (section == .coaching ? coachingFilters.count : podcastFilters.count)
            + (showAllServiceContent ? 1 : 0)
        Button {
            if section == .coaching {
                showCoachingFilters = true
            } else {
                showPodcastFilters = true
            }
        } label: {
            Image(systemName: activeCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 22))
                .foregroundStyle(activeCount > 0 ? CadenceTheme.tint : CadenceLightSkin.onMapSecondaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filter")
    }

    @ViewBuilder
    private var sectionContent: some View {
        if isSearching {
            searchResultsView
        } else {
            switch section {
            case .news:
                newsSections
            case .coaching:
                coachingSections
            case .podcasts:
                podcastSections
            }
        }
    }

    private var searchableItems: [MediaItem] {
        switch section {
        case .news:
            return feedService.allNewsItems(liveNews: newsStore.items)
        case .coaching:
            return feedService.allCoachingItems(filters: coachingFilters, library: library)
        case .podcasts:
            return feedService.allPodcastItems(filters: podcastFilters)
        }
    }

    private var filteredSearchResults: [MediaItem] {
        feedService.search(searchableItems, query: searchText)
    }

    private var searchResultsView: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if filteredSearchResults.isEmpty {
                    VStack(spacing: CadenceTheme.standardSpacing) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 32))
                            .foregroundStyle(CadenceTheme.gold.opacity(0.6))
                        Text("No results for \"\(searchText)\"")
                            .font(.subheadline)
                            .foregroundStyle(CadenceTheme.mutedText)
                        Text("Try different keywords or check another tab.")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText.opacity(0.8))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                    .padding(.horizontal, 32)
                } else {
                    Text("\(filteredSearchResults.count) result\(filteredSearchResults.count == 1 ? "" : "s")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CadenceTheme.mutedText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)

                    ForEach(filteredSearchResults) { item in
                        MediaSearchResultRow(
                            item: item,
                            isFavorited: library.isFavorited(item),
                            isCompleted: library.isCompleted(item)
                        ) {
                            selectedItem = item
                        }
                    }
                }
            }
            .padding(.top, 8)
            // Clears the floating page-dot capsule.
            .padding(.bottom, 80)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
    }

    private var newsSections: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if newsStore.isLoading && newsStore.items.isEmpty {
                    loadingRow
                } else if let error = newsStore.loadError, newsStore.items.isEmpty {
                    errorRow(error)
                }

                // Service shelves, then Directives Updates, DOW, VA.
                let newsRows = NewsFeedRow.rows(for: ServiceBranchStore.current)
                ForEach(Array(newsRows.enumerated()), id: \.element.id) { index, row in
                    FeedSectionRow(title: row.title) {
                        let items = feedService.newsItems(for: row, liveNews: newsStore.items)
                        if items.isEmpty {
                            emptyRowPlaceholder
                        } else {
                            ForEach(items) { item in
                                MediaPreviewCard(item: item, isRead: library.isRead(item)) { selectedItem = item }
                            }
                        }
                    }

                    if index < newsRows.count - 1 {
                        FeedSectionDivider()
                    }
                }
            }
            .padding(.top, 8)
            // Clears the floating page-dot capsule.
            .padding(.bottom, 80)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .refreshable {
            await newsStore.refresh()
        }
    }

    private var coachingSections: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(CoachingFeedRow.allCases.enumerated()), id: \.element.id) { index, row in
                    FeedSectionRow(title: row.title) {
                        let items = feedService.coachingItems(for: row, filters: coachingFilters, library: library)
                        if items.isEmpty {
                            emptyRowPlaceholder
                        } else {
                            ForEach(items) { item in
                                MediaPreviewCard(
                                    item: item,
                                    isFavorited: library.isFavorited(item),
                                    isCompleted: library.isCompleted(item),
                                    isRead: library.isRead(item)
                                ) { selectedItem = item }
                            }
                        }
                    }

                    if index < CoachingFeedRow.allCases.count - 1 {
                        FeedSectionDivider()
                    }
                }
            }
            .padding(.top, 8)
            // Clears the floating page-dot capsule.
            .padding(.bottom, 80)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
    }

    private var podcastSections: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(PodcastFeedRow.allCases.enumerated()), id: \.element.id) { index, row in
                    FeedSectionRow(title: row.title(for: profile?.userType ?? .civilian)) {
                        let items = feedService.podcastItems(for: row, filters: podcastFilters)
                        if items.isEmpty {
                            emptyRowPlaceholder
                        } else {
                            ForEach(items) { item in
                                MediaPreviewCard(item: item, isRead: library.isRead(item)) { selectedItem = item }
                            }
                        }
                    }

                    if index < PodcastFeedRow.allCases.count - 1 {
                        FeedSectionDivider()
                    }
                }
            }
            .padding(.top, 8)
            // Clears the floating page-dot capsule.
            .padding(.bottom, 80)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
    }

    private var loadingRow: some View {
        HStack(spacing: 10) {
            ProgressView().tint(CadenceTheme.tint)
            Text("Loading latest feeds…")
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private func errorRow(_ message: String) -> some View {
        VStack(spacing: 8) {
            Text(message)
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
                .multilineTextAlignment(.center)
            Text("Pull down to retry")
                .font(.caption2)
                .foregroundStyle(CadenceTheme.gold.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var emptyRowPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "newspaper")
                .foregroundStyle(CadenceTheme.tint.opacity(0.6))
            Text("Nothing here yet")
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
        }
        .frame(width: 160, height: 100)
        .cadenceCard()
    }
}

// MARK: - Section divider

/// Plain hairline between feed rows. No service marks here (marks are watermarks only).
private struct FeedSectionDivider: View {
    var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [.clear, CadenceTheme.scarlet.opacity(0.35), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 1)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
    }
}

// MARK: - Section row

private struct FeedSectionRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CadenceLightSkin.onMapText)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    content()
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Search result row

private struct MediaSearchResultRow: View {
    let item: MediaItem
    var isFavorited: Bool = false
    var isCompleted: Bool = false
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                thumbnail
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(item.summary)
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        Text(relativeDate(item.publishedAt))
                            .font(.caption2)
                            .foregroundStyle(CadenceTheme.mutedText)

                        if let series = item.seriesName {
                            Text("· \(series)")
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.gold.opacity(0.75))
                                .lineLimit(1)
                        }

                        if isFavorited {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.gold)
                        }
                        if isCompleted {
                            Text("DONE")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(CadenceTheme.gold)
                        }
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText.opacity(0.6))
            }
            .padding(12)
            .cadenceCard()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if item.isMaradmin {
            MaradminTitleThumbnail(title: item.maradminCardTitle, compact: true)
        } else if let url = item.thumbnailURL {
            ZStack {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        symbolThumbnail
                    }
                }
            }
        } else {
            symbolThumbnail
        }
    }

    private var symbolThumbnail: some View {
        ZStack {
            LinearGradient(
                colors: [washColor.opacity(0.35), CadenceTheme.navy.opacity(0.9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: item.thumbnailSymbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(tintColor.opacity(0.85))
        }
    }

    private var tintColor: Color {
        item.thumbnailTint == "scarlet" ? CadenceTheme.tint : CadenceTheme.gold
    }

    /// The card keeps the skin's own color; only the symbol takes the accent so it reads.
    private var washColor: Color {
        item.thumbnailTint == "scarlet" ? CadenceTheme.scarlet : CadenceTheme.gold
    }

    private func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}

// MARK: - Preview card

private struct MediaPreviewCard: View {
    let item: MediaItem
    var isFavorited: Bool = false
    var isCompleted: Bool = false
    var isRead: Bool = false
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                thumbnail
                    .frame(width: 200, height: 112)
                    .clipped()

                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        // Reserve two lines so every card in a shelf is the same height.
                        .lineLimit(2, reservesSpace: !item.isMaradmin)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        // Workouts: what matters is length and level, not when it was posted.
                        if item.type == .guidedRun || item.type == .trainingPlan {
                            if let level = workoutLevel {
                                Text(level)
                                    .font(.caption2)
                                    .foregroundStyle(CadenceTheme.mutedText)
                            }
                        } else {
                            Text(relativeDate(item.publishedAt))
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }

                        if let duration = item.durationSeconds {
                            Text("· \(formatDuration(duration))")
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.gold.opacity(0.85))
                        }

                        // "New" = fresh and not opened yet, so it disappears once read.
                        if item.isNew && !isRead {
                            badge("NEW", color: CadenceTheme.tint)
                        }
                        if isCompleted {
                            badge("DONE", color: CadenceTheme.tint)
                        }
                        if isFavorited {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.gold)
                        }
                    }
                }
                .padding(10)
            }
            .frame(width: 200)
            .cadenceCard()
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var thumbnail: some View {
        ZStack {
            if item.isMaradmin {
                MaradminTitleThumbnail(title: item.maradminCardTitle, compact: false)
            } else if let url = item.thumbnailURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        symbolThumbnail
                    }
                }
            } else {
                symbolThumbnail
            }

            if item.isMature {
                VStack {
                    HStack {
                        Spacer()
                        Text("18+")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(CadenceTheme.onPrimaryActionText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(CadenceTheme.scarlet.opacity(0.9))
                            .clipShape(Capsule())
                            .padding(6)
                    }
                    Spacer()
                }
            }
        }
    }

    private var symbolThumbnail: some View {
        ZStack {
            LinearGradient(
                colors: [washColor.opacity(0.35), CadenceTheme.navy.opacity(0.9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: item.thumbnailSymbol)
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(tintColor.opacity(0.85))
        }
    }

    private var tintColor: Color {
        switch item.thumbnailTint {
        case "scarlet": CadenceTheme.tint
        case "gold": CadenceTheme.gold
        default: CadenceTheme.gold
        }
    }

    /// The card keeps the skin's own color; only the symbol takes the accent so it reads.
    private var washColor: Color {
        item.thumbnailTint == "scarlet" ? CadenceTheme.scarlet : CadenceTheme.gold
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(color)
    }

    private var workoutLevel: String? {
        if item.type == .trainingPlan, let days = item.trainingPlanDays {
            return "\(days.count) workouts"
        }
        if item.isBeginnerFriendly { return "Beginner" }
        switch item.runLength {
        case .short: return "Short"
        case .medium: return "Medium"
        case .long: return "Long"
        case nil: return nil
        }
    }

    private func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: .now)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        "\(Int(seconds / 60)) min"
    }
}

// MARK: - Filter sheet

private struct FilterSheet: View {
    let title: String
    @Binding var showAllServices: Bool
    let tags: [(String, String)]
    let selected: Set<String>
    let onApply: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var workingSelection: Set<String> = []
    @State private var workingShowAll = false

    var body: some View {
        NavigationStack {
            ScrollView {
                Toggle("Include all services", isOn: $workingShowAll)
                    .tint(CadenceTheme.tint)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    ForEach(tags, id: \.0) { id, label in
                        let isOn = workingSelection.contains(id)
                        Button {
                            if isOn { workingSelection.remove(id) } else { workingSelection.insert(id) }
                        } label: {
                            filterChipLabel(label: label, isOn: isOn)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(
                ZStack {
                    CadenceTheme.backgroundGradient
                    CadenceTheme.subtleVignette(width: 400, opacity: 0.3)
                }
                .ignoresSafeArea()
            )
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.body.weight(.semibold))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Apply") {
                        showAllServices = workingShowAll
                        onApply(Array(workingSelection))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Button("Clear Filters") {
                        workingSelection = []
                        workingShowAll = false
                    }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CadenceTheme.tint)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .onAppear {
                workingSelection = selected
                workingShowAll = showAllServices
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func filterChipLabel(label: String, isOn: Bool) -> some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(isOn ? CadenceTheme.onPrimaryActionText : CadenceTheme.mutedText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .background(
                Capsule()
                    .fill(isOn ? CadenceTheme.scarlet.opacity(0.9) : Color.white.opacity(0.06))
            )
            .overlay(
                Capsule()
                    .stroke(
                        isOn ? CadenceTheme.gold.opacity(0.4) : Color.white.opacity(0.12),
                        lineWidth: 1
                    )
            )
    }
}

// MARK: - Detail view

struct MediaDetailView: View {
    let item: MediaItem
    let isAdult: Bool
    @ObservedObject var library: MediaLibraryStore
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    @Environment(\.dismiss) private var dismiss

    @State private var fullBodyText: String?
    @State private var isLoadingBody = false
    @State private var bodyLoadFailed = false
    @State private var safariURL: URL?
    @State private var calendarMessage: String?
    @State private var workoutStartError: String?
    @State private var isAddingToCalendar = false

    private var feedService: MediaFeedService {
        MediaFeedService(userType: .marine, isAdult: isAdult)
    }

    private var planWorkouts: [MediaItem] {
        guard let days = item.trainingPlanDays else { return [] }
        let ids = days.compactMap(\.workoutID)
        return ids.compactMap { feedService.workout(for: $0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if item.isMature && !isAdult {
                        matureGate
                    } else {
                        detailThumbnail
                        content
                    }
                }
                .padding(20)
            }
            .background(
                ZStack {
                    CadenceTheme.backgroundGradient
                    CadenceTheme.subtleVignette(width: 400, opacity: 0.3)
                }
                .ignoresSafeArea()
            )
            .navigationTitle(shortTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if item.type == .guidedRun || item.type == .trainingPlan {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            library.toggleFavorited(item)
                        } label: {
                            Image(systemName: library.isFavorited(item) ? "star.fill" : "star")
                                .foregroundStyle(CadenceTheme.gold)
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let url = item.sourceURL {
                        ShareLink(item: url, subject: Text(item.title)) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share")
                    }
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("Close")
                }
            }
            .alert("Calendar", isPresented: Binding(
                get: { calendarMessage != nil },
                set: { if !$0 { calendarMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(calendarMessage ?? "")
            }
            .alert("Workout", isPresented: Binding(
                get: { workoutStartError != nil },
                set: { if !$0 { workoutStartError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(workoutStartError ?? "")
            }
            .task {
                library.markRead(item)
                await loadFullContentIfNeeded()
            }
            .fullScreenCover(isPresented: Binding(
                get: { safariURL != nil },
                set: { if !$0 { safariURL = nil } }
            )) {
                if let safariURL {
                    SafariView(url: safariURL)
                        .ignoresSafeArea()
                }
            }
        }
    }

    private func loadFullContentIfNeeded() async {
        guard item.isMaradmin else { return }

        isLoadingBody = true
        bodyLoadFailed = false
        defer { isLoadingBody = false }

        if let url = item.sourceURL,
           let fetched = await ArticleContentFetcher.fetchFullText(from: url),
           !fetched.isEmpty {
            fullBodyText = fetched
        } else if !item.body.isEmpty {
            fullBodyText = item.body
        } else {
            bodyLoadFailed = true
        }
    }

    @ViewBuilder
    private var detailThumbnail: some View {
        if item.isMaradmin {
            MaradminTitleThumbnail(title: item.maradminCardTitle, compact: false)
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(CadenceTheme.navy.opacity(0.6))
                    .frame(height: 180)

                if let url = item.thumbnailURL {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Image(systemName: item.thumbnailSymbol)
                                .font(.system(size: 48))
                                .foregroundStyle(CadenceTheme.gold)
                        }
                    }
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
                } else {
                    Image(systemName: item.thumbnailSymbol)
                        .font(.system(size: 48))
                        .foregroundStyle(CadenceTheme.gold)
                }
            }
        }
    }

    private var matureGate: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(CadenceTheme.tint)
            Text("Mature Content")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
            Text("This item is available to adult profiles only.")
                .font(.subheadline)
                .foregroundStyle(CadenceTheme.mutedText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    @ViewBuilder
    private var content: some View {
        // Full headline up top — the nav bar title truncates long ones.
        Text(item.title)
            .font(.title2.weight(.bold))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)

        Text(metaLine)
            .font(.caption)
            .foregroundStyle(CadenceTheme.mutedText)

        if showsSummaryLead {
            Text(item.summary.feedPlainText)
                .font(.headline)
                .foregroundStyle(.white)
        }

        if isLoadingBody {
            HStack(spacing: 8) {
                ProgressView().tint(CadenceTheme.tint)
                Text("Loading full message…")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
        } else {
            Text(displayBody)
                .font(item.isMaradmin ? .body.monospaced() : .body)
                .foregroundStyle(CadenceTheme.mutedText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }

        if bodyLoadFailed && item.isMaradmin {
            Text("Full text could not be loaded. Use the link below to read on \(officialSourceHost).")
                .font(.caption)
                .foregroundStyle(CadenceTheme.tint.opacity(0.85))
        }

        if let url = item.sourceURL {
            Button {
                safariURL = url
            } label: {
                Label(linkButtonTitle, systemImage: "safari")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadencePrimaryButtonStyle())
        }

        if item.isTrainingPlan {
            trainingPlanSection
        }

        if item.type == .podcast {
            let isSelected = runConfiguration.configuration.runWithPodcast
                && runConfiguration.configuration.selectedPodcastID == item.id
            Button {
                runConfiguration.configuration.runWithPodcast = true
                runConfiguration.configuration.selectedPodcastID = item.id
                runConfiguration.configuration.coachedWorkoutID = nil
                runConfiguration.configuration.workoutTitle = item.title
                CadenceHaptics.lightTap()
            } label: {
                Label(
                    isSelected ? "Set for Your Next Run" : "Run with This Episode",
                    systemImage: isSelected ? "checkmark.circle.fill" : "figure.run"
                )
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
            .disabled(isSelected)
        }

        if item.type == .guidedRun {
            Button {
                startCoachedWorkout(item)
            } label: {
                Label("Start Coached Workout", systemImage: "figure.run.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadencePrimaryButtonStyle())

            Button {
                library.toggleDownloaded(item)
            } label: {
                Label(
                    library.isDownloaded(item) ? "Downloaded for Offline" : "Download for Offline",
                    systemImage: library.isDownloaded(item) ? "checkmark.icloud.fill" : "icloud.and.arrow.down"
                )
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())

        }
    }

    @ViewBuilder
    private var trainingPlanSection: some View {
        Button {
            Task { await addPlanToCalendar() }
        } label: {
            Label(
                isAddingToCalendar ? "Adding to Calendar…" : "Add Workouts to Phone Calendar",
                systemImage: "calendar.badge.plus"
            )
            .font(.headline)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CadencePrimaryButtonStyle())
        .disabled(isAddingToCalendar)


        if let days = item.trainingPlanDays {
            VStack(spacing: 8) {
                ForEach(days) { day in
                    planDayRow(day)
                }
            }
        }
    }

    @ViewBuilder
    private func planDayRow(_ day: TrainingPlanDay) -> some View {
        if day.isRestDay {
            HStack {
                Text(day.label)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CadenceTheme.tint)
                Text("Rest Day")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                if let notes = day.notes {
                    Text(notes)
                        .font(.caption2)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }
            .padding(12)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else if let workoutID = day.workoutID,
                  let workout = feedService.workout(for: workoutID) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(day.label)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(CadenceTheme.tint)
                    Text(workout.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                }

                HStack(spacing: 8) {
                    Button {
                        startCoachedWorkout(workout)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(CadencePrimaryButtonStyle())

                    Button {
                        library.toggleDownloaded(workout)
                    } label: {
                        Label(
                            library.isDownloaded(workout) ? "Saved" : "Download",
                            systemImage: library.isDownloaded(workout) ? "checkmark.icloud.fill" : "icloud.and.arrow.down"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(CadenceSecondaryButtonStyle())
                }
            }
            .padding(12)
            .cadenceCard()
        }
    }

    private func startCoachedWorkout(_ workout: MediaItem) {
        WorkoutStartCoordinator.shared.queueCoachedWorkout(workout)
        dismiss()
    }

    private func addPlanToCalendar() async {
        isAddingToCalendar = true
        defer { isAddingToCalendar = false }
        do {
            let count = try await TrainingPlanCalendarExporter.addPlanToCalendar(
                plan: item,
                workouts: planWorkouts
            )
            calendarMessage = "Added \(count) events to your calendar."
        } catch {
            calendarMessage = error.localizedDescription
        }
    }

    private var displayBody: String {
        if let fullBodyText, !fullBodyText.isEmpty { return fullBodyText.feedPlainText }
        return item.body.feedPlainText
    }

    /// Feeds often repeat the summary as the body — show it once.
    private var showsSummaryLead: Bool {
        // MARADMIN subject already shows on the title card and the SUBJ/ line.
        if item.isMaradmin { return false }
        let summary = item.summary.feedPlainText
        let body = displayBody.trimmingCharacters(in: .whitespacesAndNewlines)
        return !summary.isEmpty && !body.hasPrefix(summary)
    }

    /// Source · date (· duration), the byline Apple News shows under a headline.
    private var metaLine: String {
        var parts: [String] = []
        // MARADMIN series is just the number, already the headline — name the channel instead.
        let source = item.isMaradmin
            ? item.newsRow?.title
            : (item.seriesName ?? item.newsRow?.title ?? item.sourceURL?.host())
        if let source, source.caseInsensitiveCompare(item.title) != .orderedSame {
            parts.append(source)
        }
        parts.append(item.publishedAt.formatted(date: .abbreviated, time: .omitted))
        if let duration = item.durationSeconds {
            parts.append("\(Int(duration / 60)) min")
        }
        if !item.categories.isEmpty {
            parts.append(item.categories.map(\.displayName).joined(separator: ", "))
        }
        return parts.joined(separator: " · ")
    }

    private var shortTitle: String {
        if item.isMaradmin, let row = item.newsRow { return row.title }
        switch item.type {
        case .podcast: return "Podcast"
        case .guidedRun: return "Coached Run"
        case .trainingPlan: return "Training Plan"
        default: return "News"
        }
    }

    private var linkButtonTitle: String {
        if item.isMaradmin || item.newsRow != nil {
            return "View on \(officialSourceHost)"
        }
        return "Read Full Article"
    }

    /// Host label for official-source CTA (branch-aware).
    private var officialSourceHost: String {
        if let host = item.sourceURL?.host?.lowercased() {
            if host.contains("uscg.mil") || host.contains("news.uscg") { return "uscg.mil" }
            if host.contains("marines.mil") { return "marines.mil" }
            if host.contains("navy.mil") { return "navy.mil" }
            if host.contains("armypubs.army.mil") { return "armypubs.army.mil" }
            if host.contains("army.mil") { return "army.mil" }
            if host.contains("af.mil") || host.contains("airforce") { return "af.mil" }
            if host.contains("spaceforce") { return "spaceforce.mil" }
            if host.contains("defense.gov") || host.contains("war.gov") { return "war.gov" }
            if host.contains("esd.whs.mil") { return "esd.whs.mil" }
            if host.contains("va.gov") { return "va.gov" }
        }
        switch item.newsRow {
        case .maradmins, .marineCorps, .marineCorpsNews, .marinePressReleases:
            return "marines.mil"
        case .navadmins, .navy, .navyNews, .navyStatements:
            return "navy.mil"
        case .armyAlaracts:
            return "armypubs.army.mil"
        case .armyReleases, .armyNews, .armyQualityOfLife:
            return "army.mil"
        case .airForcePolicy, .airForceNews, .airForceTopStories:
            return "af.mil"
        case .spaceForcePolicy, .spaceForceNews, .spaceForceFieldNews:
            return "spaceforce.mil"
        case .coastGuardAlcoast, .coastGuardMaritimeCommons, .coastGuardPressReleases:
            return "uscg.mil"
        case .dowDirectives:
            return "esd.whs.mil"
        case .dow:
            return "war.gov"
        case .veteransAffairs:
            return "va.gov"
        case .none:
            return ServiceBranchStore.current == .coastGuard ? "uscg.mil" : "marines.mil"
        }
    }

}

// MARK: - MARADMIN title thumbnail

private struct MaradminTitleThumbnail: View {
    let title: String
    let compact: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [CadenceTheme.scarlet.opacity(0.22), CadenceTheme.navy.opacity(0.96)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Text(title)
                .font(.system(size: compact ? 8 : 11, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(compact ? 5 : 8)
                .minimumScaleFactor(0.65)
                .padding(compact ? 6 : 14)
        }
    }
}

// MARK: - Branch marks (section dividers)

struct BranchMarkSilhouette: View {
    var imageName: String
    var systemImage: String

    var body: some View {
        Group {
            if UIImage(named: imageName) != nil {
                Image(imageName)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: systemImage)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(CadenceTheme.gold.opacity(0.85))
            }
        }
        .opacity(0.9)
    }
}

// MARK: - Safari

struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        // Safari's bars follow light/dark: the accent reads on dark bars, the action color on light ones.
        controller.preferredControlTintColor = UIColor { traits in
            UIColor(traits.userInterfaceStyle == .dark ? CadenceTheme.tint : CadenceTheme.scarlet)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
private extension String {
    /// RSS bodies arrive with stray HTML (`<br/>`, `&amp;`); show them as plain text.
    var feedPlainText: String {
        var text = self
        for tag in ["<br/>", "<br />", "<br>", "</p>"] {
            text = text.replacingOccurrences(of: tag, with: "\n", options: .caseInsensitive)
        }
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " ", "&lt;": "<", "&gt;": ">"]
        for (entity, value) in entities {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
