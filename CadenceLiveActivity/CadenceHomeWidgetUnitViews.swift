import SwiftUI
import WidgetKit

// Home Screen widget, unit pages: the activity card and the large unit feed. Shared pieces
// (header, hairline, formatting) are in CadenceHomeWidgetViews.swift.

// MARK: - Unit

struct CadenceUnitView: View {
    let page: CadenceHomeEntry.UnitPage
    let date: Date
    let palette: SkinPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CadenceWidgetHeader(
                label: headerLabel,
                palette: palette,
                position: page.position,
                count: page.count,
                contextKey: CadenceHomeEntry.unitContextKey,
                cursorAnchor: page.cursorAnchor
            )

            Spacer(minLength: 0)

            if let card = page.card {
                // Members' names and activity are redacted while the device is locked (StandBy).
                // Each activity slides up into view like the news cards (clipped to this area).
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.actorName)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .privacySensitive()
                        Text(card.summary)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .lineLimit(3)
                            .minimumScaleFactor(0.85)
                            .privacySensitive()
                    }
                    .invalidatableContent()
                    .accessibilityElement(children: .combine)
                    .id(card.id)
                    .transition(.push(from: .bottom))
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .clipped()
                .animation(.smooth(duration: 0.6), value: card.id)

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    Image(systemName: "person.3.fill")
                        .foregroundStyle(palette.rank.opacity(0.85))
                        .accessibilityHidden(true)
                    Text(footerText(for: card))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .privacySensitive()
                }
                .font(.system(size: 9, weight: .semibold))
                .lineLimit(1)
            } else {
                fallback
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private var fallback: some View {
        if !page.hasSnapshot {
            message(symbol: "person.3.fill", title: "Your unit", detail: "Open Cadence to load your unit's activity")
        } else if page.organizationNames.isEmpty {
            message(symbol: "person.badge.plus", title: "No unit yet", detail: "Join a unit in Cadence")
        } else if page.bulletinTitle != nil || page.bulletinBody != nil {
            message(symbol: "megaphone.fill", title: page.bulletinTitle ?? "Bulletin", detail: page.bulletinBody ?? "")
                .privacySensitive()
        } else {
            message(symbol: "person.3.fill", title: "All quiet", detail: "No recent unit activity")
        }
    }

    private func message(symbol: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.rank)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var headerLabel: String {
        if page.organizationNames.count == 1, let name = page.organizationNames.first {
            return name
        }
        return page.organizationNames.isEmpty ? "Unit" : "Your Units"
    }

    private func footerText(for card: WidgetSnapshotStore.ActivityCard) -> String {
        let age = CadenceWidgetFormat.age(of: card.occurredAt, at: date)
        return page.organizationNames.count > 1 ? "\(card.organizationName) · \(age)" : age
    }
}

// MARK: - Large: unit feed

/// The unit's latest activity as a list, plus the current bulletin when there is one.
/// Names and activity are redacted while the device is locked.
struct CadenceUnitFeedView: View {
    let page: CadenceHomeEntry.UnitPage
    let date: Date
    let palette: SkinPalette

    private var hasBulletin: Bool {
        page.bulletinTitle != nil || page.bulletinBody != nil
    }

    var body: some View {
        // As many people as fit above the bulletin: six with none, fewer with a long one.
        ViewThatFits(in: .vertical) {
            feed(rows: 6)
            feed(rows: 5)
            feed(rows: 4)
            feed(rows: 3)
        }
    }

    private func feed(rows: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CadenceWidgetHeader(label: headerLabel, palette: palette)
                .padding(.bottom, 4)

            ForEach(Array(page.activity.prefix(rows).enumerated()), id: \.element.id) { index, card in
                if index > 0 { CadenceWidgetHairline() }
                row(card)
            }

            Spacer(minLength: 8)

            if hasBulletin {
                bulletin
            }
        }
    }

    private func row(_ card: WidgetSnapshotStore.ActivityCard) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: card.actorName == "You" ? "person.crop.circle.fill" : "person.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.rank)
                .frame(width: 26, height: 26)
                .background(Circle().fill(palette.panel))
                .widgetAccentable()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(card.actorName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .privacySensitive()
                    Spacer(minLength: 6)
                    Text(meta(card))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }
                Text(card.summary)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .lineLimit(1)
                    .privacySensitive()
            }
        }
        .padding(.vertical, 6)
        .invalidatableContent()
        .accessibilityElement(children: .combine)
    }

    private var bulletin: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "megaphone.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.rank)
                .widgetAccentable()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(page.bulletinTitle ?? "Bulletin")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let body = page.bulletinBody, !body.isEmpty {
                    Text(body)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.panel)
        )
        .privacySensitive()
        .accessibilityElement(children: .combine)
    }

    /// Age, with the unit's name when the member belongs to more than one.
    private func meta(_ card: WidgetSnapshotStore.ActivityCard) -> String {
        let age = CadenceWidgetFormat.age(of: card.occurredAt, at: date)
        return page.organizationNames.count > 1 ? "\(card.organizationName) · \(age)" : age
    }

    private var headerLabel: String {
        if page.organizationNames.count == 1, let name = page.organizationNames.first {
            return name
        }
        return page.organizationNames.isEmpty ? "Unit" : "Your Units"
    }
}
