import Foundation

/// Horizontal news shelves on the News tab. Rows shown depend on active `ServiceBranch`.
enum NewsFeedRow: String, CaseIterable, Identifiable {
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
    // Joint (every branch)
    case dowDirectives
    case dow
    case veteransAffairs

    /// Legacy raw values still decoded from older cached items / notifications.
    case marineCorps // maps display to marine news
    case navy // maps display to navy news

    var id: String { rawValue }

    /// Display titles — service shelves, then Directives Updates, DOW, VA.
    var title: String {
        switch self {
        case .maradmins: "MARADMINS"
        case .marineCorps, .marineCorpsNews: "Marine Corps: News"
        case .marinePressReleases: "Marine Corps: Press Releases"
        case .navadmins: "NAVADMINS"
        case .navy, .navyNews: "Navy: News"
        case .navyStatements: "Navy: Statements"
        case .armyAlaracts: "Army: ALARACTS"
        case .armyReleases: "Army: Releases"
        case .armyNews: "Army: News"
        case .armyQualityOfLife: "Army: Quality of Life"
        case .airForcePolicy: "Air Force: Policy Updates"
        case .airForceNews: "Air Force: News"
        case .airForceTopStories: "Air Force: Top Stories"
        case .spaceForcePolicy: "Space Force: Policy Updates"
        case .spaceForceNews: "Space Force: News"
        case .spaceForceFieldNews: "Space Force: Field News"
        case .coastGuardAlcoast: "Coast Guard: ALCOAST"
        case .coastGuardMaritimeCommons: "Coast Guard: Maritime Commons"
        case .coastGuardPressReleases: "Coast Guard: Press Releases"
        case .dowDirectives: "Directives Updates"
        case .dow: "News: DOW"
        case .veteransAffairs: "Veterans Affairs"
        }
    }

    /// Service shelves, then joint Directives Updates · DOW · VA.
    static func rows(for branch: ServiceBranch) -> [NewsFeedRow] {
        let service: [NewsFeedRow]
        switch branch {
        case .marineCorps:
            service = [.maradmins, .marineCorpsNews, .marinePressReleases]
        case .navy:
            service = [.navadmins, .navyNews, .navyStatements]
        case .army:
            service = [.armyAlaracts, .armyReleases, .armyNews, .armyQualityOfLife]
        case .airForce:
            service = [.airForcePolicy, .airForceNews, .airForceTopStories]
        case .spaceForce:
            service = [.spaceForcePolicy, .spaceForceNews, .spaceForceFieldNews]
        case .coastGuard:
            service = [.coastGuardAlcoast, .coastGuardMaritimeCommons, .coastGuardPressReleases]
        }
        return service + [.dowDirectives, .dow, .veteransAffairs]
    }

    var serviceBranches: [ServiceBranch] {
        switch self {
        case .maradmins, .marineCorps, .marineCorpsNews, .marinePressReleases:
            return [.marineCorps]
        case .navadmins, .navy, .navyNews, .navyStatements:
            return [.navy]
        case .armyAlaracts, .armyReleases, .armyNews, .armyQualityOfLife:
            return [.army]
        case .airForcePolicy, .airForceNews, .airForceTopStories:
            return [.airForce]
        case .spaceForcePolicy, .spaceForceNews, .spaceForceFieldNews:
            return [.spaceForce]
        case .coastGuardAlcoast, .coastGuardMaritimeCommons, .coastGuardPressReleases:
            return [.coastGuard]
        case .dowDirectives, .dow, .veteransAffairs:
            return [] // joint / all branches
        }
    }
}

enum CoachingFeedRow: String, CaseIterable, Identifiable {
    case popular
    case plans
    case goalOriented
    case shortRuns
    case longRuns
    case gettingStarted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popular: "Popular"
        case .plans: "Plans"
        case .goalOriented: "Goal Oriented"
        case .shortRuns: "Short Runs"
        case .longRuns: "Long Runs"
        case .gettingStarted: "Getting Started"
        }
    }
}

enum PodcastFeedRow: String, CaseIterable, Identifiable {
    case popular
    case demographic
    case lifestyle
    case pme
    case history

    var id: String { rawValue }

    func title(for userType: UserType) -> String {
        switch self {
        case .popular: return "Popular"
        case .demographic:
            switch userType {
            case .marine: return "Current Events"
            case .civilian: return "Lifestyle"
            case .recruit: return "Recruit"
            }
        case .lifestyle: return "Lifestyle"
        case .pme: return "PME"
        case .history: return "History"
        }
    }
}

enum CoachingFilterTag: String, CaseIterable, Identifiable {
    case completed, notCompleted, favorited, newItem, popular, longRuns, shortRuns, beginnerRuns

    var id: String { rawValue }

    var title: String {
        switch self {
        case .completed: "Completed"
        case .notCompleted: "Not Completed"
        case .favorited: "Favorited"
        case .newItem: "New"
        case .popular: "Popular"
        case .longRuns: "Long Runs"
        case .shortRuns: "Short Runs"
        case .beginnerRuns: "Beginner"
        }
    }
}

enum RunLengthTag: String, CaseIterable, Codable {
    case short
    case medium
    case long
}

/// Top-level News / Coaching / Podcasts chrome on the News tab.
enum MediaFeedSection: String, CaseIterable, Identifiable {
    case news
    case coaching
    case podcasts

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .news: "News"
        case .coaching: "Coaching"
        case .podcasts: "Podcasts"
        }
    }

    var systemImage: String {
        switch self {
        case .news: "newspaper.fill"
        case .coaching: "figure.run.circle.fill"
        case .podcasts: "mic.fill"
        }
    }
}

enum PodcastFilterTag: String, CaseIterable, Identifiable, Codable {
    case recruit
    case fitness
    case history
    case pme
    case currentEvents
    case lifestyle
    case finance
    
    // User requested additional tags
    case USAF
    case USMC
    case Army
    case Navy
    case USSPF
    case USCG
    case candidate
    case religious
    case dependent
    case veteran
    case kids

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recruit: "Recruit"
        case .fitness: "Fitness"
        case .history: "History"
        case .pme: "PME"
        case .currentEvents: "Current Events"
        case .lifestyle: "Lifestyle"
        case .finance: "Finance"
        case .USAF: "USAF"
        case .USMC: "USMC"
        case .Army: "Army"
        case .Navy: "Navy"
        case .USSPF: "USSPF"
        case .USCG: "USCG"
        case .candidate: "Candidate"
        case .religious: "Religious"
        case .dependent: "Dependent"
        case .veteran: "Veteran"
        case .kids: "Kids"
        }
    }
    
    var category: ContentCategory {
        switch self {
        case .recruit, .candidate: return .recruiting
        case .fitness: return .fitness
        case .history: return .history
        case .pme: return .pme
        case .currentEvents: return .currentEvents
        case .lifestyle: return .civilian
        case .finance: return .financial
        case .dependent, .kids: return .dependent
        case .veteran: return .veteranBenefits
        case .religious: return .spiritual
        case .USMC, .Navy, .Army, .USAF, .USSPF, .USCG: return .activeDuty
        }
    }
}

struct MediaItem: Identifiable, Hashable {
    let id: UUID
    let title: String
    let summary: String
    let body: String
    let type: MediaType
    let categories: [ContentCategory]
    let audience: [UserType]
    let isMature: Bool
    let publishedAt: Date
    let durationSeconds: TimeInterval?
    let seriesName: String?
    let sourceURL: URL?
    let thumbnailURL: URL?
    let thumbnailSymbol: String
    let thumbnailTint: String
    let newsRow: NewsFeedRow?
    let coachingRow: CoachingFeedRow?
    let podcastRow: PodcastFeedRow?
    let coachingTags: [CoachingFilterTag]
    let podcastTags: [PodcastFilterTag]
    let runLength: RunLengthTag?
    let isPopular: Bool
    let isNew: Bool
    let isBeginnerFriendly: Bool
    let maradminContentID: String?
    let maradminThumbnailTitle: String?
    let trainingPlanDays: [TrainingPlanDay]?
    let coachedDistanceMeters: Double?
    let coachedDurationSeconds: TimeInterval?
    let coachedRunMode: RunMode?
    let serviceBranches: [ServiceBranch]

    var isMaradmin: Bool {
        newsRow == .maradmins || newsRow == .navadmins || newsRow == .coastGuardAlcoast
    }

    /// Title used on MARADMIN-style card thumbnails.
    var maradminCardTitle: String {
        if let maradminThumbnailTitle, !maradminThumbnailTitle.isEmpty {
            return maradminThumbnailTitle
        }
        return title
    }

    var isPodcast: Bool { type == .podcast }

    var isTrainingPlan: Bool { type == .trainingPlan }

    var isCoaching: Bool {
        type == .guidedRun || type == .trainingPlan || categories.contains(.fitness) || categories.contains(.pme)
    }

    func matchesServiceBranch(_ branch: ServiceBranch, showAll: Bool) -> Bool {
        if showAll { return true }
        if serviceBranches.isEmpty { return true }
        return serviceBranches.contains(branch)
    }

    func matchesSearch(_ query: String) -> Bool {
        searchHaystack.contains(query.lowercased())
    }

    private var searchHaystack: String {
        var parts: [String] = [title, summary, body]
        if let seriesName { parts.append(seriesName) }
        parts.append(contentsOf: categories.map(\.displayName))
        parts.append(contentsOf: coachingTags.map(\.title))
        parts.append(contentsOf: podcastTags.map(\.title))
        if let newsRow { parts.append(newsRow.title) }
        if let coachingRow { parts.append(coachingRow.title) }
        if let podcastRow { parts.append(podcastRow.title(for: .marine)) }
        return parts.joined(separator: " ").lowercased()
    }
}

