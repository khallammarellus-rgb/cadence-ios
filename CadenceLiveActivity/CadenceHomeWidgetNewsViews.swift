import SwiftUI
import WidgetKit

// Home Screen widget, news pages: the medium card and the large briefing. Shared pieces
// (header, hairline, formatting) are in CadenceHomeWidgetViews.swift.

// MARK: - News

struct CadenceNewsCardView: View {
    let page: CadenceHomeEntry.NewsPage
    let date: Date
    let palette: SkinPalette
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CadenceWidgetHeader(
                label: headerLabel,
                palette: palette,
                position: page.position,
                count: page.count,
                contextKey: page.contextKey,
                cursorAnchor: page.cursorAnchor
            )

            Spacer(minLength: 0)

            if let card = page.card {
                // Ticker feel: when the rotation reaches the next item it slides up into view and
                // the previous one slides out under the header (clipped to this area).
                ZStack(alignment: .bottomLeading) {
                    let text = CadenceWidgetFormat.newsText(for: card)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(text.headline)
                            .font(.system(size: family == .systemMedium ? 15 : 13, weight: .semibold))
                            .foregroundStyle(.white)
                            // No preview line (e.g. message subjects): give the headline the free space.
                            .lineLimit(family == .systemMedium ? 3 : (text.detail == nil ? 6 : 4))
                            .minimumScaleFactor(0.85)
                            // When space runs short the preview gives way first.
                            .layoutPriority(1)
                            .invalidatableContent()

                        // Preview of the story under the headline.
                        if let detail = text.detail {
                            Text(detail)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.7))
                                .lineLimit(family == .systemMedium ? 2 : 3)
                                .minimumScaleFactor(0.9)
                        }

                        HStack(spacing: 4) {
                            Image(systemName: shelf(card.shelfRaw)?.symbol ?? "newspaper.fill")
                                .foregroundStyle(palette.rank.opacity(0.85))
                                .accessibilityHidden(true)
                            Text(card.hasReliableDate ? CadenceWidgetFormat.age(of: card.publishedAt, at: date) : "Latest")
                                .foregroundStyle(Color.white.opacity(0.6))
                        }
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    .id(card.id)
                    .transition(.push(from: .bottom))
                }
                .frame(maxWidth: .infinity, alignment: .bottomLeading)
                .clipped()
                .animation(.smooth(duration: 0.6), value: card.id)
            } else {
                Text(page.emptyMessage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
        }
    }

    private var headerLabel: String {
        guard let card = page.card else {
            return shelf(page.emptyShelfRaw)?.shortTitle ?? "News"
        }
        return CadenceWidgetFormat.newsText(for: card).label
            ?? shelf(card.shelfRaw)?.shortTitle
            ?? "News"
    }

    private func shelf(_ raw: String) -> WidgetNewsCatalog.Shelf? {
        WidgetNewsCatalog.shelf(raw)
    }
}

// MARK: - Large: news briefing

/// The latest stories at a glance: the newest as the lead, then up to three more. Each story
/// opens on its own. The list stays put (newest first) instead of rotating.
struct CadenceNewsBriefingView: View {
    let page: CadenceHomeEntry.NewsPage
    let date: Date
    let palette: SkinPalette

    var body: some View {
        // A fourth row when it fits (a short lead, or one with no summary); otherwise three.
        ViewThatFits(in: .vertical) {
            briefing(rows: 4)
            briefing(rows: 3)
        }
    }

    private func briefing(rows: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CadenceWidgetHeader(label: headerLabel, palette: palette)

            if let lead = page.cards.first {
                Link(destination: WidgetDeepLink.newsItem(lead)) {
                    leadStory(lead)
                }
                .padding(.top, 10)

                Spacer(minLength: 8)

                // The list takes its two-line rows first; the lead story gets what is left.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(page.cards.dropFirst().prefix(rows))) { card in
                        CadenceWidgetHairline()
                        Link(destination: WidgetDeepLink.newsItem(card)) {
                            row(card)
                        }
                    }
                }
                .layoutPriority(1)
            }
        }
    }

    private func leadStory(_ card: WidgetSnapshotStore.NewsCard) -> some View {
        let text = CadenceWidgetFormat.newsText(for: card)
        return VStack(alignment: .leading, spacing: 5) {
            metaLine(card, label: text.label)
            Text(text.headline)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(4)
                .minimumScaleFactor(0.85)
                .invalidatableContent()
            if let detail = text.detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func row(_ card: WidgetSnapshotStore.NewsCard) -> some View {
        let text = CadenceWidgetFormat.newsText(for: card)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: shelf(card.shelfRaw)?.symbol ?? "newspaper.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.rank)
                .frame(width: 14)
                .widgetAccentable()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text.headline)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .invalidatableContent()
                metaLine(card, label: text.label)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    /// "MARADMIN 123/26 · 2h ago", or the shelf and age for regular stories.
    private func metaLine(_ card: WidgetSnapshotStore.NewsCard, label: String?) -> some View {
        let source = label ?? shelf(card.shelfRaw)?.shortTitle ?? "News"
        let age = card.hasReliableDate ? CadenceWidgetFormat.age(of: card.publishedAt, at: date) : "Latest"
        return Text("\(source) · \(age)")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.6))
            .lineLimit(1)
    }

    /// One shelf's title when every story comes from it, else "News".
    private var headerLabel: String {
        let shelves = Set(page.cards.map(\.shelfRaw))
        if shelves.count == 1, let raw = shelves.first, let title = shelf(raw)?.shortTitle {
            return title
        }
        return "News"
    }

    private func shelf(_ raw: String) -> WidgetNewsCatalog.Shelf? {
        WidgetNewsCatalog.shelf(raw)
    }
}
