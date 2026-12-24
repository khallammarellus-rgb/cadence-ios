import Foundation

/// A quote and its speaker are **always** stored and selected as one unit.
struct ServiceQuote: Identifiable, Equatable {
    /// Stable id: the quote text itself (never a random UUID per access).
    let id: String
    let text: String
    let attribution: String
    /// Optional line that fades in, in italics, under the attribution (who, where, why it matters).
    let context: String?
    /// A paraphrase written by the app, not someone's words: never wrapped in quotation marks.
    let isStoryLine: Bool

    init(_ text: String, _ attribution: String, context: String? = nil, isStoryLine: Bool = false) {
        self.id = text
        self.text = text
        self.attribution = attribution
        self.context = context
        self.isStoryLine = isStoryLine
    }

    /// For the news ticker: one line, quotation marks only on real quotes.
    var tickerLine: String {
        let body = isStoryLine ? text : "\"\(text)\""
        var line = "\(body) — \(attribution)"
        if let context { line += ". \(context)" }
        return line
    }
}

/// Loading-screen and ticker quotes. Each service skin draws only from its own service's lines;
/// the CADENCE skin draws from every line. The lists live in `ServiceQuotesLibrary.swift`.
enum ServiceQuotesProvider {
    // MARK: - Pools

    /// The service whose skin is showing; nil while the CADENCE skin is on.
    /// Same keys and rule as the app's skin store (`WidgetSnapshotPublisher.skinRaw`).
    @MainActor
    static var skinBranch: ServiceBranch? {
        WidgetSnapshotPublisher.skinRaw == "cadence" ? nil : ServiceBranchStore.current
    }

    /// A service's own lines, or every line (each once) for the CADENCE skin (`nil`).
    static func pool(for branch: ServiceBranch?) -> [ServiceQuote] {
        guard let branch else { return everyLine }
        switch branch {
        case .marineCorps: return marineCorps
        case .army: return army
        case .navy: return navy
        case .airForce: return airForce
        case .spaceForce: return spaceForce
        case .coastGuard: return coastGuard
        }
    }

    /// Every service's lines, a line shared by two services listed once.
    static let everyLine: [ServiceQuote] = {
        var seen = Set<String>()
        return (marineCorps + army + navy + airForce + spaceForce + coastGuard)
            .filter { seen.insert($0.id).inserted }
    }()

    // MARK: - Selection

    /// The next line for the launch screen, from the pool of the skin that is showing.
    @MainActor
    static func next() -> ServiceQuote { next(for: skinBranch) }

    /// Each pool is dealt like a shuffled deck, so every line shows once before any repeats.
    /// The deck is kept per pool in UserDefaults (phone only).
    static func next(for branch: ServiceBranch?) -> ServiceQuote {
        let pool = pool(for: branch)
        let key = "launchQuoteDeck." + (branch?.rawValue ?? "cadence")
        let lastKey = key + ".last"
        let defaults = UserDefaults.standard
        let byID = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Lines removed from the library since the deck was dealt drop out here.
        var deck = (defaults.stringArray(forKey: key) ?? []).filter { byID[$0] != nil }
        if deck.isEmpty {
            deck = pool.map(\.id).shuffled()
            // A fresh deck never opens with the line that closed the last one.
            if deck.count > 1, deck.first == defaults.string(forKey: lastKey) {
                deck.swapAt(0, deck.count - 1)
            }
        }
        let id = deck.removeFirst()
        defaults.set(deck, forKey: key)
        defaults.set(id, forKey: lastKey)
        return byID[id] ?? pool[0]
    }

    /// Deterministic "quote of the day" for the ticker (same line all day, per skin).
    @MainActor
    static func quoteOfTheDay() -> ServiceQuote { quoteOfTheDay(for: skinBranch) }

    static func quoteOfTheDay(for branch: ServiceBranch?, on date: Date = Date()) -> ServiceQuote {
        let pool = pool(for: branch)
        let day = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 0
        return pool[day % pool.count]
    }
}
