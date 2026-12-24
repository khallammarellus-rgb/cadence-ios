import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// Home Screen widget views. Colors come from `SkinPalette` (RunLiveActivityWidget.swift), so the
// widget wears the same skin as the app and the Live Activity: a service's colors or CADENCE.
// No service emblems here. Meaning never rides on color alone (tinted, clear and StandBy modes
// strip it): numbers carry labels, states carry words.

struct CadenceHomeWidgetView: View {
    let entry: CadenceHomeEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let palette = SkinPalette.resolve(branchRaw: entry.appearance.branchRaw, skinRaw: entry.appearance.skinRaw)
        Group {
            switch entry.page {
            case .news(let page):
                if family == .systemLarge, !page.cards.isEmpty {
                    CadenceNewsBriefingView(page: page, date: entry.date, palette: palette)
                } else {
                    CadenceNewsCardView(page: page, date: entry.date, palette: palette)
                }
            case .runStats(let page):
                if family == .systemLarge, let stats = page.stats, CadenceRunStatsView.hasAnyRuns(stats) {
                    CadenceRunLogView(stats: stats, period: page.period, date: entry.date, unitRaw: entry.appearance.unitRaw, palette: palette)
                } else {
                    CadenceRunStatsView(page: page, date: entry.date, unitRaw: entry.appearance.unitRaw, palette: palette)
                }
            case .unit(let page):
                if family == .systemLarge, !page.activity.isEmpty {
                    CadenceUnitFeedView(page: page, date: entry.date, palette: palette)
                } else {
                    CadenceUnitView(page: page, date: entry.date, palette: palette)
                }
            }
        }
        .padding(family == .systemLarge ? 16 : 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            SkinGround(palette: palette)
        }
        .widgetURL(deepLink)
    }

    private var deepLink: URL {
        switch entry.page {
        case .news(let page):
            // The large briefing links each story itself; a tap elsewhere opens News.
            if family != .systemLarge, let card = page.card { return WidgetDeepLink.newsItem(card) }
            return WidgetDeepLink.news
        case .runStats:
            return WidgetDeepLink.records
        case .unit:
            return WidgetDeepLink.organization
        }
    }
}

// MARK: - Header

/// Caps label, plus a "next" button on the medium widget.
struct CadenceWidgetHeader: View {
    let label: String
    let palette: SkinPalette
    var position: Int = 0
    var count: Int = 0
    /// Cursor key for the "next" button; no button without one.
    var contextKey: String? = nil
    /// Anchor of the cursor `position` came from (see `CadenceWidgetNextCardIntent`).
    var cursorAnchor: Double = 0
    @Environment(\.widgetFamily) private var family

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            // Shrinks rather than truncates, so "MARADMIN 123/26" always reads in full.
            Text(label.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(palette.rank)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .allowsTightening(true)
                .layoutPriority(1)
                .widgetAccentable()

            Spacer(minLength: 4)

            // Small rotates on its own and its whole face opens the item; only Medium has room
            // for a "next" button.
            if family == .systemMedium, count > 1, let contextKey {
                Button(intent: CadenceWidgetNextCardIntent(
                    contextKey: contextKey,
                    count: count,
                    shownPosition: position,
                    cursorAnchor: cursorAnchor
                )) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.rank)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next card")
            }
        }
        .frame(height: family == .systemMedium ? 26 : 14)
    }
}

/// Hairline between list rows.
struct CadenceWidgetHairline: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(height: 0.5)
    }
}

// MARK: - Formatting

enum CadenceWidgetFormat {
    private static let metersPerMile = 1609.344

    /// Header label, headline and preview line for a news card.
    struct NewsText {
        /// Message number ("MARADMIN 123/26", "NAVADMIN 165/26", "ALCOAST 223/26"); nil for
        /// regular stories, which use the shelf name.
        var label: String?
        var headline: String
        var detail: String?
    }

    /// "MARADMIN 123/26", "NAVADMIN 165/26", "ALCOAST 223/26" or "ALARACT 045/2026" at the start
    /// of a title, plus the separator after it.
    private static let messageNumberPrefix = try? NSRegularExpression(
        pattern: #"^\s*((?:MARADMIN|NAVADMIN|ALCOAST|ALARACT)\s+\d+\s*/\s*\d+)[\s:\-–—]*"#,
        options: [.caseInsensitive]
    )

    static func newsText(for card: WidgetSnapshotStore.NewsCard) -> NewsText {
        var label: String?
        var headline = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var strippedPrefix = false

        // The message number moves to the header; the rest of the title is the headline.
        let fullRange = NSRange(headline.startIndex..<headline.endIndex, in: headline)
        if let regex = messageNumberPrefix,
           let match = regex.firstMatch(in: headline, range: fullRange),
           let numberRange = Range(match.range(at: 1), in: headline),
           let prefixRange = Range(match.range, in: headline) {
            label = String(headline[numberRange])
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s*/\s*"#, with: "/", options: .regularExpression)
                .uppercased()
            headline = String(headline[prefixRange.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            strippedPrefix = true
        }
        if card.shelfRaw == "maradmins", let messageID = card.messageID, !messageID.isEmpty {
            label = "MARADMIN \(messageID)"
        }

        let summary = card.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = (summary?.isEmpty ?? true) ? nil : summary

        // Title was only the message number (older cached cards), or empty: the subject is the headline.
        if (strippedPrefix && headline.count < 12) || headline.isEmpty, let preview {
            return NewsText(label: label, headline: preview, detail: nil)
        }
        if headline.isEmpty {
            headline = card.title
        }
        // Skip a preview that just repeats the headline (MARADMIN subjects often do).
        var detail = preview
        if let text = preview,
           text.localizedCaseInsensitiveContains(headline) || headline.localizedCaseInsensitiveContains(text) {
            detail = nil
        }
        return NewsText(label: label, headline: headline, detail: detail)
    }

    /// "Just now", "5m ago", "3h ago", "Yesterday", then "Oct 9" — relative to the entry date.
    static func age(of date: Date, at now: Date, calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        if seconds < 60 * 60 { return "\(Int(seconds / 60))m ago" }
        if seconds < 24 * 60 * 60 { return "\(Int(seconds / 3600))h ago" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return monthDayFormatter.string(from: date)
    }

    /// "Today", "Yesterday", the short weekday ("Tue") within the past week, otherwise "Sep 15".
    static func dayLabel(for date: Date, at now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        ).day ?? Int.max
        if (2...6).contains(days) {
            return weekdayFormatter.string(from: date)
        }
        return monthDayFormatter.string(from: date)
    }

    static func distanceValue(_ meters: Double, unitRaw: String) -> String {
        let value = unitRaw == "kilometers" ? meters / 1000 : meters / metersPerMile
        return value >= 100 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }

    static func distanceUnit(_ unitRaw: String) -> String {
        unitRaw == "kilometers" ? "km" : "mi"
    }

    /// "42 min" under an hour, then "1h 23m".
    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes) min"
    }

    /// Average pace in the viewer's unit, e.g. "8:45 /mi"; "--" without distance or time.
    static func pace(distanceMeters: Double, durationSeconds: Double, unitRaw: String) -> String {
        let metersPerUnit = unitRaw == "kilometers" ? 1000 : metersPerMile
        guard distanceMeters > 0, durationSeconds > 0 else { return "--" }
        let secondsPerUnit = Int((durationSeconds / (distanceMeters / metersPerUnit)).rounded())
        return String(format: "%d:%02d /%@", secondsPerUnit / 60, secondsPerUnit % 60, distanceUnit(unitRaw))
    }

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter
    }()
}
