import Foundation

@MainActor
struct MediaFeedService {
    let userType: UserType
    let isAdult: Bool
    /// Active service from profile / onboarding.
    var serviceBranch: ServiceBranch = ServiceBranchStore.current
    /// When true, ignore branch tags (user chose “All”).
    var showAllServiceContent: Bool = false

    func newsItems(for row: NewsFeedRow, liveNews: [MediaItem]) -> [MediaItem] {
        liveNews
            .filter { $0.type == .news && $0.newsRow == row }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func coachingItems(
        for row: CoachingFeedRow,
        filters: Set<CoachingFilterTag>,
        library: MediaLibraryStore
    ) -> [MediaItem] {
        filteredCatalog
            .filter { ($0.type == .guidedRun || $0.type == .trainingPlan) && $0.coachingRow == row }
            .filter { passesCoachingFilters($0, filters: filters, library: library) }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func workout(for id: UUID) -> MediaItem? {
        filteredCatalog.first { $0.id == id && $0.type == .guidedRun }
    }

    func allNewsItems(liveNews: [MediaItem]) -> [MediaItem] {
        liveNews
            .filter { $0.type == .news }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func allCoachingItems(
        filters: Set<CoachingFilterTag>,
        library: MediaLibraryStore
    ) -> [MediaItem] {
        filteredCatalog
            .filter { $0.type == .guidedRun || $0.type == .trainingPlan }
            .filter { passesCoachingFilters($0, filters: filters, library: library) }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func allPodcastItems(filters: Set<PodcastFilterTag>) -> [MediaItem] {
        filteredCatalog
            .filter { $0.type == .podcast }
            .filter { passesPodcastFilters($0, filters: filters) }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func search(_ items: [MediaItem], query: String) -> [MediaItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items
            .filter { $0.matchesSearch(trimmed) }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func podcastItems(
        for row: PodcastFeedRow,
        filters: Set<PodcastFilterTag>
    ) -> [MediaItem] {
        filteredCatalog
            .filter { item in
                guard item.type == .podcast, item.podcastRow == row else { return false }
                if row == .demographic, !item.audience.isEmpty {
                    return item.audience.contains(userType)
                }
                return true
            }
            .filter { passesPodcastFilters($0, filters: filters) }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    private var filteredCatalog: [MediaItem] {
        Self.catalog
            .filter { !$0.isMature || isAdult }
            .filter { $0.matchesServiceBranch(serviceBranch, showAll: showAllServiceContent) }
    }

    private func passesCoachingFilters(
        _ item: MediaItem,
        filters: Set<CoachingFilterTag>,
        library: MediaLibraryStore
    ) -> Bool {
        guard !filters.isEmpty else { return true }
        return filters.allSatisfy { tag in
            switch tag {
            case .completed: library.isCompleted(item)
            case .notCompleted: !library.isCompleted(item)
            case .favorited: library.isFavorited(item)
            case .newItem: item.isNew
            case .popular: item.isPopular
            case .longRuns: item.runLength == .long
            case .shortRuns: item.runLength == .short
            case .beginnerRuns: item.isBeginnerFriendly
            }
        }
    }

    private func passesPodcastFilters(_ item: MediaItem, filters: Set<PodcastFilterTag>) -> Bool {
        guard !filters.isEmpty else { return true }
        return filters.allSatisfy { item.podcastTags.contains($0) }
    }

    private static let catalog: [MediaItem] = coachingCatalog + podcastCatalog

    private static let coachingCatalog: [MediaItem] = [
        item(
            id: "22222222-2222-2222-2222-222222220001",
            title: "PFT 3-Mile Pace Builder",
            summary: "Structured intervals to improve your final PFT mile split.",
            body: "Coaching audio guides warm-up, threshold intervals, and cooldown while tracking effort by pace bands.",
            type: .guidedRun, categories: [.fitness, .activeDuty], audience: [.marine, .recruit],
            publishedAt: daysAgo(1), duration: 42 * 60, series: "Operational Fitness",
            coachingRow: .popular, coachingTags: [.popular, .longRuns],
            runLength: .long, thumbnailSymbol: "figure.run", thumbnailTint: "gold",
            isPopular: true, isNew: true,
            coachedDistanceMeters: 3 * 1609.34, coachedRunMode: .distance,
            serviceBranches: [.marineCorps]
        ),
        item(
            id: "22222222-2222-2222-2222-222222220002",
            title: "Boot Camp 5K Builder",
            summary: "Eight-week progressive plan from walk-run intervals to a confident 5K.",
            body: "Guided sessions combine pace discipline, form cues, and recovery for poolees preparing to ship.",
            type: .guidedRun, categories: [.fitness, .recruiting], audience: [.recruit, .civilian],
            publishedAt: daysAgo(2), duration: 28 * 60, series: "Boot Camp Prep",
            coachingRow: .popular, coachingTags: [.popular, .beginnerRuns, .shortRuns],
            runLength: .short, thumbnailSymbol: "figure.run.circle", thumbnailTint: "scarlet",
            isPopular: true, isBeginnerFriendly: true
        ),
        item(
            id: "22222222-2222-2222-2222-222222220003",
            title: "Sub-24 5K Goal Run",
            summary: "Tempo-focused session for Marines targeting a faster 5K.",
            body: "Goal-oriented pacing with mile splits, form reminders, and a strong finish push.",
            type: .guidedRun, categories: [.fitness], audience: [.marine],
            publishedAt: daysAgo(3), duration: 35 * 60, series: "Goal Oriented",
            coachingRow: .goalOriented, coachingTags: [.popular],
            runLength: .medium, thumbnailSymbol: "target", thumbnailTint: "gold", isPopular: true,
            serviceBranches: [.marineCorps]
        ),
        item(
            id: "22222222-2222-2222-2222-222222220004",
            title: "CFT 880-Yard Sprint Prep",
            summary: "Short bursts with active recovery for combat fitness test prep.",
            body: "High-intensity repeats with coaching on acceleration, turnover, and breathing under stress.",
            type: .guidedRun, categories: [.fitness, .activeDuty], audience: [.marine],
            publishedAt: daysAgo(4), duration: 22 * 60, series: "Goal Oriented",
            coachingRow: .goalOriented, coachingTags: [.shortRuns],
            runLength: .short, thumbnailSymbol: "bolt.fill", thumbnailTint: "scarlet",
            serviceBranches: [.marineCorps]
        ),
        item(
            id: "22222222-2222-2222-2222-222222220005",
            title: "20-Minute Recovery Jog",
            summary: "Easy effort run for active recovery days.",
            body: "Keep heart rate low, focus on posture, and rebuild after hard training weeks.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(1), duration: 20 * 60, series: "Short Runs",
            coachingRow: .shortRuns, coachingTags: [.shortRuns, .beginnerRuns],
            runLength: .short, thumbnailSymbol: "leaf.fill", thumbnailTint: "gold",
            isNew: true, isBeginnerFriendly: true
        ),
        item(
            id: "22222222-2222-2222-2222-222222220006",
            title: "Morning Motivation 15",
            summary: "Quick guided run before morning formation.",
            body: "Fifteen minutes of steady effort with accountability cues and breathing rhythm.",
            type: .guidedRun, categories: [.fitness], audience: [.marine, .recruit],
            publishedAt: daysAgo(5), duration: 15 * 60, series: "Short Runs",
            coachingRow: .shortRuns, coachingTags: [.shortRuns, .newItem],
            runLength: .short, thumbnailSymbol: "sunrise.fill", thumbnailTint: "scarlet", isNew: true,
            serviceBranches: [.marineCorps]
        ),
        item(
            id: "22222222-2222-2222-2222-222222220007",
            title: "Conversational Pace Long Run",
            summary: "Build aerobic base with controlled effort and posture cues.",
            body: "Steady-state guided run emphasizing breathing rhythm, arm carriage, and patience.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(2), duration: 55 * 60, series: "Base Building",
            coachingRow: .longRuns, coachingTags: [.longRuns, .popular],
            runLength: .long, thumbnailSymbol: "figure.run", thumbnailTint: "gold", isPopular: true
            // joint — empty serviceBranches
        ),
        item(
            id: "22222222-2222-2222-2222-222222220008",
            title: "90-Minute Endurance Builder",
            summary: "Extended aerobic session for marathon and ultra prep.",
            body: "Fuel timing, hydration reminders, and mental checkpoints for long-distance durability.",
            type: .guidedRun, categories: [.fitness], audience: [.marine],
            publishedAt: daysAgo(6), duration: 90 * 60, series: "Base Building",
            coachingRow: .longRuns, coachingTags: [.longRuns],
            runLength: .long, thumbnailSymbol: "mountain.2.fill", thumbnailTint: "scarlet",
            serviceBranches: [.marineCorps]
        ),
        item(
            id: "22222222-2222-2222-2222-222222220009",
            title: "First Guided Run: Walk-Run 20",
            summary: "Perfect for brand-new runners — no prior experience needed.",
            body: "Alternating walk and jog intervals with encouragement and form basics.",
            type: .guidedRun, categories: [.fitness, .recruiting], audience: [.recruit, .civilian],
            publishedAt: daysAgo(1), duration: 20 * 60, series: "Getting Started",
            coachingRow: .gettingStarted, coachingTags: [.beginnerRuns, .newItem, .shortRuns],
            runLength: .short, thumbnailSymbol: "figure.walk", thumbnailTint: "gold",
            isNew: true, isBeginnerFriendly: true
        ),
        item(
            id: "22222222-2222-2222-2222-222222220010",
            title: "Learn to Run: Week 1 Session",
            summary: "Build confidence with coached walk-run progressions.",
            body: "Introduction to pacing, warm-up discipline, and cooldown habits for sustainable training.",
            type: .guidedRun, categories: [.fitness], audience: [.recruit, .civilian],
            publishedAt: daysAgo(4), duration: 25 * 60, series: "Getting Started",
            coachingRow: .gettingStarted, coachingTags: [.beginnerRuns],
            runLength: .short, thumbnailSymbol: "star.fill", thumbnailTint: "scarlet", isBeginnerFriendly: true
        ),

        // Half Marathon plan workouts (Hal Higdon Novice-inspired structure)
        item(
            id: "22222222-2222-2222-2222-222222220101",
            title: "HM Easy 3 Miles",
            summary: "Conversational pace aerobic run.",
            body: "Keep effort easy and controlled. Focus on posture and breathing rhythm.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(8), duration: 30 * 60, series: "Half Marathon Plan",
            coachingRow: .plans, coachingTags: [.beginnerRuns],
            runLength: .medium, thumbnailSymbol: "figure.run", thumbnailTint: "gold",
            coachedDistanceMeters: 3 * 1609.34, coachedRunMode: .distance
        ),
        item(
            id: "22222222-2222-2222-2222-222222220102",
            title: "HM Easy 3 Miles (Day 3)",
            summary: "Second easy run of the week.",
            body: "Stay relaxed. This builds weekly volume without excess fatigue.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(8), duration: 30 * 60, series: "Half Marathon Plan",
            coachingRow: .plans, coachingTags: [.beginnerRuns],
            runLength: .medium, thumbnailSymbol: "figure.run", thumbnailTint: "gold",
            coachedDistanceMeters: 3 * 1609.34, coachedRunMode: .distance
        ),
        item(
            id: "22222222-2222-2222-2222-222222220103",
            title: "HM Easy 4 Miles",
            summary: "Steady aerobic endurance run.",
            body: "Maintain an easy, sustainable pace throughout all four miles.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(8), duration: 40 * 60, series: "Half Marathon Plan",
            coachingRow: .plans, coachingTags: [],
            runLength: .medium, thumbnailSymbol: "figure.run", thumbnailTint: "scarlet",
            coachedDistanceMeters: 4 * 1609.34, coachedRunMode: .distance
        ),
        item(
            id: "22222222-2222-2222-2222-222222220104",
            title: "HM Long 5 Miles",
            summary: "First long run of the plan.",
            body: "Run at easy effort. Long runs build the endurance base for 13.1.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(8), duration: 50 * 60, series: "Half Marathon Plan",
            coachingRow: .plans, coachingTags: [.longRuns],
            runLength: .long, thumbnailSymbol: "figure.run", thumbnailTint: "gold",
            coachedDistanceMeters: 5 * 1609.34, coachedRunMode: .distance
        ),
        item(
            id: "22222222-2222-2222-2222-222222220105",
            title: "HM Recovery 3 Miles",
            summary: "Shake-out run after the long effort.",
            body: "Light legs, easy breathing, and smooth form.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(8), duration: 30 * 60, series: "Half Marathon Plan",
            coachingRow: .plans, coachingTags: [.shortRuns],
            runLength: .medium, thumbnailSymbol: "leaf.fill", thumbnailTint: "gold",
            coachedDistanceMeters: 3 * 1609.34, coachedRunMode: .distance
        ),
        item(
            id: "22222222-2222-2222-2222-222222220106",
            title: "HM Tempo 4 Miles",
            summary: "Controlled tempo effort in the middle miles.",
            body: "Miles 2–3 should feel comfortably hard. Warm up and cool down easy.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(8), duration: 38 * 60, series: "Half Marathon Plan",
            coachingRow: .plans, coachingTags: [],
            runLength: .medium, thumbnailSymbol: "bolt.fill", thumbnailTint: "scarlet",
            coachedDistanceMeters: 4 * 1609.34, coachedRunMode: .distance
        ),
        item(
            id: "22222222-2222-2222-2222-222222220107",
            title: "HM Long 6 Miles",
            summary: "Progressive long run.",
            body: "Stay patient early. Finish the final mile steady and controlled.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(8), duration: 58 * 60, series: "Half Marathon Plan",
            coachingRow: .plans, coachingTags: [.longRuns],
            runLength: .long, thumbnailSymbol: "mountain.2.fill", thumbnailTint: "gold",
            coachedDistanceMeters: 6 * 1609.34, coachedRunMode: .distance
        ),
        item(
            id: "22222222-2222-2222-2222-222222220108",
            title: "HM Easy 3 Miles (Final Week)",
            summary: "Taper easy run before race week.",
            body: "Keep it short and smooth. Trust the work you have already done.",
            type: .guidedRun, categories: [.fitness], audience: [],
            publishedAt: daysAgo(8), duration: 28 * 60, series: "Half Marathon Plan",
            coachingRow: .plans, coachingTags: [.shortRuns],
            runLength: .medium, thumbnailSymbol: "figure.run", thumbnailTint: "scarlet",
            coachedDistanceMeters: 3 * 1609.34, coachedRunMode: .distance
        ),

        item(
            id: "22222222-2222-2222-2222-222222220100",
            title: "Half Marathon Plan (12 Weeks)",
            summary: "Novice-friendly 12-week build based on Hal Higdon-style progression.",
            body: "A structured plan with easy runs, one long run per week, rest days, and a taper. Download individual workouts for offline use or start any session directly.",
            type: .trainingPlan, categories: [.fitness], audience: [],
            publishedAt: daysAgo(1), duration: nil, series: "Race Plans",
            coachingRow: .plans, coachingTags: [.popular, .newItem],
            runLength: .long, thumbnailSymbol: "calendar", thumbnailTint: "gold",
            isPopular: true, isNew: true,
            trainingPlanDays: halfMarathonPlanDays
        ),
    ]

    private static let halfMarathonPlanDays: [TrainingPlanDay] = [
        TrainingPlanDay(dayNumber: 1, label: "Day 1", isRestDay: true, notes: "Rest or light mobility"),
        TrainingPlanDay(dayNumber: 2, label: "Day 2", workoutID: UUID(uuidString: "22222222-2222-2222-2222-222222220101")!),
        TrainingPlanDay(dayNumber: 3, label: "Day 3", workoutID: UUID(uuidString: "22222222-2222-2222-2222-222222220102")!),
        TrainingPlanDay(dayNumber: 4, label: "Day 4", isRestDay: true, notes: "Recovery day"),
        TrainingPlanDay(dayNumber: 5, label: "Day 5", workoutID: UUID(uuidString: "22222222-2222-2222-2222-222222220103")!),
        TrainingPlanDay(dayNumber: 6, label: "Day 6", isRestDay: true, notes: "Rest"),
        TrainingPlanDay(dayNumber: 7, label: "Day 7", workoutID: UUID(uuidString: "22222222-2222-2222-2222-222222220104")!),
        TrainingPlanDay(dayNumber: 8, label: "Day 8", isRestDay: true, notes: "Rest"),
        TrainingPlanDay(dayNumber: 9, label: "Day 9", workoutID: UUID(uuidString: "22222222-2222-2222-2222-222222220105")!),
        TrainingPlanDay(dayNumber: 10, label: "Day 10", workoutID: UUID(uuidString: "22222222-2222-2222-2222-222222220106")!),
        TrainingPlanDay(dayNumber: 11, label: "Day 11", isRestDay: true, notes: "Recovery"),
        TrainingPlanDay(dayNumber: 12, label: "Day 12", workoutID: UUID(uuidString: "22222222-2222-2222-2222-222222220107")!),
        TrainingPlanDay(dayNumber: 13, label: "Day 13", isRestDay: true, notes: "Rest before taper"),
        TrainingPlanDay(dayNumber: 14, label: "Day 14", workoutID: UUID(uuidString: "22222222-2222-2222-2222-222222220108")!),
    ]

    private static let podcastCatalog: [MediaItem] = [
        item(
            id: "33333333-3333-3333-3333-333333330001",
            title: "Earn the Title",
            summary: "Motivation and discipline for recruits preparing to ship.",
            body: "Mindset, daily accountability, and how to train when motivation is low.",
            type: .podcast, categories: [.recruiting, .fitness], audience: [.recruit],
            publishedAt: daysAgo(1), duration: 38 * 60, series: "Earn the Title",
            podcastRow: .popular, podcastTags: [.recruit, .fitness],
            thumbnailSymbol: "mic.fill", thumbnailTint: "gold", isPopular: true, isNew: true
        ),
        item(
            id: "33333333-3333-3333-3333-333333330002",
            title: "Corps History Hour: Belleau Wood",
            summary: "Legacy, sacrifice, and lessons for modern Marines.",
            body: "Historians and active-duty guests discuss institutional memory and individual resilience.",
            type: .podcast, categories: [.history, .pme], audience: [],
            publishedAt: daysAgo(2), duration: 52 * 60, series: "Corps History Hour",
            podcastRow: .popular, podcastTags: [.history, .pme],
            sourceURL: url("https://www.marines.mil/News/Podcasts/"),
            thumbnailSymbol: "book.fill", thumbnailTint: "scarlet", isPopular: true
        ),
        item(
            id: "33333333-3333-3333-3333-333333330003",
            title: "Current Ops Brief: Pacific Posture",
            summary: "Fleet updates and deployment tempo for active-duty Marines.",
            body: "Weekly current events roundup focused on Indo-Pacific operations and training.",
            type: .podcast, categories: [.currentEvents, .activeDuty], audience: [.marine],
            publishedAt: daysAgo(1), duration: 45 * 60, series: "Current Ops",
            podcastRow: .demographic, podcastTags: [.currentEvents, .pme],
            thumbnailSymbol: "globe.asia.australia.fill", thumbnailTint: "gold", isNew: true
        ),
        item(
            id: "33333333-3333-3333-3333-333333330004",
            title: "Dependent Voices: Life Between Orders",
            summary: "Families share routines that keep households steady during change.",
            body: "Fitness, community, and communication when schedules rarely stay predictable.",
            type: .podcast, categories: [.dependent], audience: [.civilian],
            publishedAt: daysAgo(3), duration: 44 * 60, series: "Dependent Voices",
            podcastRow: .demographic, podcastTags: [.lifestyle],
            thumbnailSymbol: "house.fill", thumbnailTint: "gold"
        ),
        item(
            id: "33333333-3333-3333-3333-333333330005",
            title: "Poolee Prep: Shipping Week",
            summary: "Final checklist before leaving for recruit training.",
            body: "What to pack, how to stay calm, and building the running base you need at the depot.",
            type: .podcast, categories: [.recruiting], audience: [.recruit],
            publishedAt: daysAgo(2), duration: 32 * 60, series: "Poolee Prep",
            podcastRow: .demographic, podcastTags: [.recruit, .fitness],
            thumbnailSymbol: "backpack.fill", thumbnailTint: "scarlet", isNew: true
        ),
        item(
            id: "33333333-3333-3333-3333-333333330006",
            title: "MilSpouse Fitness & Routine",
            summary: "Staying active through PCS moves and deployment cycles.",
            body: "Practical lifestyle tips for maintaining health when life is unpredictable.",
            type: .podcast, categories: [.dependent, .fitness], audience: [.civilian],
            publishedAt: daysAgo(4), duration: 40 * 60, series: "Lifestyle",
            podcastRow: .lifestyle, podcastTags: [.lifestyle, .fitness],
            thumbnailSymbol: "heart.fill", thumbnailTint: "gold"
        ),
        item(
            id: "33333333-3333-3333-3333-333333330007",
            title: "GI Bill & Transition Finance 101",
            summary: "Education benefits and smart money moves after the uniform.",
            body: "Financial planning for Marines approaching end of active service or reserve transition.",
            type: .podcast, categories: [.financial, .veteranBenefits], audience: [],
            publishedAt: daysAgo(5), duration: 48 * 60, series: "Finance Forward",
            podcastRow: .lifestyle, podcastTags: [.finance],
            thumbnailSymbol: "dollarsign.circle.fill", thumbnailTint: "scarlet"
        ),
        item(
            id: "33333333-3333-3333-3333-333333330008",
            title: "Small-Unit Leadership Under Stress",
            summary: "Decision-making frameworks for corporals and sergeants.",
            body: "Leaders discuss tempo, communication discipline, and physical readiness in field conditions.",
            type: .podcast, categories: [.pme, .activeDuty], audience: [.marine],
            publishedAt: daysAgo(3), duration: 55 * 60, series: "PME Brief",
            podcastRow: .pme, podcastTags: [.pme],
            thumbnailSymbol: "person.3.fill", thumbnailTint: "gold", isPopular: true
        ),
        item(
            id: "33333333-3333-3333-3333-333333330009",
            title: "NCO PME: Ethical Leadership",
            summary: "Professional military education for junior leaders.",
            body: "Case studies on judgment, accountability, and leading Marines in garrison and field.",
            type: .podcast, categories: [.pme], audience: [.marine],
            publishedAt: daysAgo(6), duration: 50 * 60, series: "PME Brief",
            podcastRow: .pme, podcastTags: [.pme],
            thumbnailSymbol: "graduationcap.fill", thumbnailTint: "scarlet"
        ),
        item(
            id: "33333333-3333-3333-3333-333333330010",
            title: "Hue City: Urban Warfare Lessons",
            summary: "History podcast on Tet Offensive urban combat.",
            body: "Tactical and leadership lessons from the battle for Hue City, 1968.",
            type: .podcast, categories: [.history], audience: [],
            publishedAt: daysAgo(2), duration: 58 * 60, series: "Corps History Hour",
            podcastRow: .history, podcastTags: [.history],
            sourceURL: url("https://www.marines.mil/News/Podcasts/"),
            thumbnailSymbol: "building.2.fill", thumbnailTint: "gold", isPopular: true
        ),
        item(
            id: "33333333-3333-3333-3333-333333330011",
            title: "Fallujah: House-to-House",
            summary: "First and Second Battles of Fallujah — lessons learned.",
            body: "Veterans and historians reflect on urban combat, unit cohesion, and leadership under fire.",
            type: .podcast, categories: [.history, .pme], audience: [.marine],
            isMature: true, publishedAt: daysAgo(4), duration: 62 * 60, series: "Corps History Hour",
            podcastRow: .history, podcastTags: [.history, .pme],
            thumbnailSymbol: "shield.fill", thumbnailTint: "scarlet"
        ),
        item(
            id: "33333333-3333-3333-3333-333333330012",
            title: "After Action: Combat Leadership Roundtable",
            summary: "Mature themes. Command climate and lessons from deployments.",
            body: "Unfiltered roundtable for adult Marines and veterans. Listener discretion advised.",
            type: .podcast, categories: [.pme, .activeDuty], audience: [.marine],
            isMature: true, publishedAt: daysAgo(7), duration: 61 * 60, series: "After Action",
            podcastRow: .history, podcastTags: [.pme, .currentEvents],
            thumbnailSymbol: "exclamationmark.triangle.fill", thumbnailTint: "scarlet"
        ),
    ]

    private static func item(
        id: String,
        title: String,
        summary: String,
        body: String,
        type: MediaType,
        categories: [ContentCategory],
        audience: [UserType],
        isMature: Bool = false,
        publishedAt: Date,
        duration: TimeInterval? = nil,
        series: String? = nil,
        newsRow: NewsFeedRow? = nil,
        coachingRow: CoachingFeedRow? = nil,
        podcastRow: PodcastFeedRow? = nil,
        coachingTags: [CoachingFilterTag] = [],
        podcastTags: [PodcastFilterTag] = [],
        runLength: RunLengthTag? = nil,
        sourceURL: URL? = nil,
        thumbnailURL: URL? = nil,
        thumbnailSymbol: String = "doc.text.fill",
        thumbnailTint: String = "gold",
        isPopular: Bool = false,
        isNew: Bool = false,
        isBeginnerFriendly: Bool = false,
        trainingPlanDays: [TrainingPlanDay]? = nil,
        coachedDistanceMeters: Double? = nil,
        coachedDurationSeconds: TimeInterval? = nil,
        coachedRunMode: RunMode? = nil,
        /// Empty = joint (visible to all services).
        serviceBranches: [ServiceBranch] = []
    ) -> MediaItem {
        MediaItem(
            id: UUID(uuidString: id)!,
            title: title,
            summary: summary,
            body: body,
            type: type,
            categories: categories,
            audience: audience,
            isMature: isMature,
            publishedAt: publishedAt,
            durationSeconds: duration,
            seriesName: series,
            sourceURL: sourceURL,
            thumbnailURL: thumbnailURL,
            thumbnailSymbol: thumbnailSymbol,
            thumbnailTint: thumbnailTint,
            newsRow: newsRow,
            coachingRow: coachingRow,
            podcastRow: podcastRow,
            coachingTags: coachingTags,
            podcastTags: podcastTags,
            runLength: runLength,
            isPopular: isPopular,
            isNew: isNew,
            isBeginnerFriendly: isBeginnerFriendly,
            maradminContentID: nil,
            maradminThumbnailTitle: nil,
            trainingPlanDays: trainingPlanDays,
            coachedDistanceMeters: coachedDistanceMeters,
            coachedDurationSeconds: coachedDurationSeconds,
            coachedRunMode: coachedRunMode,
            serviceBranches: serviceBranches
        )
    }

    private static func url(_ string: String) -> URL? {
        URL(string: string)
    }

    private static func daysAgo(_ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .now
    }
}