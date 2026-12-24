import Foundation

enum PagerPage: Int, CaseIterable, Identifiable {
    case news = 0
    case landingPage = 1
    case personalRecords = 2
    case organization = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .news: "News"
        case .landingPage: "Run"
        case .personalRecords: "Records"
        case .organization: "Organization"
        }
    }

    static func visiblePages(hasOrganization: Bool) -> [PagerPage] {
        var pages: [PagerPage] = [.news, .landingPage, .personalRecords]
        if hasOrganization {
            pages.append(.organization)
        }
        return pages
    }
}

enum UserType: String, Codable, CaseIterable, Identifiable {
    case civilian
    case recruit
    case marine

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .civilian: "Civilian"
        case .recruit: "Recruit / Candidate"
        case .marine: "Servicemember"
        }
    }

    var subtitle: String {
        switch self {
        case .civilian: "Supporter, family, or interested civilian"
        case .recruit: "Poolee, officer candidate, or recruiting applicant"
        case .marine: "Active duty or active reserves — any service"
        }
    }
}

enum Gender: String, Codable, CaseIterable, Identifiable {
    case male
    case female

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .male: "Male"
        case .female: "Female"
        }
    }
}

enum RunMode: String, Codable, CaseIterable, Identifiable {
    case distance
    case time
    case lap
    case hiit
    case fartlek

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .distance: "Distance Run"
        case .time: "Timed Run"
        case .lap: "Lap Run"
        case .hiit: "HIIT"
        case .fartlek: "Fartlek"
        }
    }

    var subtitle: String {
        switch self {
        case .distance: "Target a set distance"
        case .time: "Run for a set duration"
        case .lap: "Track laps on a loop"
        case .hiit: "Alternate run and rest"
        case .fartlek: "Speed play — pace & recovery intervals"
        }
    }

    var systemImage: String {
        switch self {
        case .distance: "figure.run"
        case .time: "timer"
        case .lap: "arrow.triangle.2.circlepath"
        case .hiit: "bolt.heart.fill"
        case .fartlek: "waveform.path"
        }
    }

    var usesIntervalSegments: Bool {
        self == .hiit || self == .fartlek
    }
}

enum DistanceUnit: String, Codable, CaseIterable, Identifiable {
    case miles
    case kilometers

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .miles: "Miles"
        case .kilometers: "Kilometers"
        }
    }

    var shortLabel: String {
        switch self {
        case .miles: "mi"
        case .kilometers: "km"
        }
    }
}

enum MusicPlayer: String, Codable, CaseIterable, Identifiable {
    case appleMusic
    case spotify

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        }
    }
}

/// Distance milestone spacing for mid-run Distance / Time / Pace callouts.
enum CoachingMilestone: String, CaseIterable, Identifiable {
    case quarterMile
    case halfMile
    case oneMile
    /// Legacy: kept for stored settings; maps to half-mile behavior for distance.
    case threeQuarterMile
    case halfwayOnly

    var id: String { rawValue }

    /// Primary UI options (0.25 / 0.5 / 1.0 mi).
    static var selectableCases: [CoachingMilestone] { [.quarterMile, .halfMile, .oneMile] }

    var displayName: String {
        switch self {
        case .quarterMile: "0.25 mi"
        case .halfMile: "0.50 mi"
        case .threeQuarterMile: "0.75 mi"
        case .oneMile: "1 mi"
        case .halfwayOnly: "Half Way Only"
        }
    }

    var sliderIndex: Int {
        switch self {
        case .quarterMile: 0
        case .halfMile: 1
        case .oneMile: 2
        case .threeQuarterMile: 1
        case .halfwayOnly: 2
        }
    }

    var intervalMeters: Double {
        switch self {
        case .quarterMile: 402.336
        case .halfMile, .threeQuarterMile: 804.67
        case .oneMile: 1609.34
        case .halfwayOnly: 0
        }
    }

    static func from(sliderIndex: Int) -> CoachingMilestone {
        switch sliderIndex {
        case 0: .quarterMile
        case 1: .halfMile
        default: .oneMile
        }
    }
}

enum AnnouncementType: String, CaseIterable, Identifiable, Codable {
    case distance
    case time
    case pace

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .distance: "Distance"
        case .time: "Time"
        case .pace: "Pace"
        }
    }
}

enum ActivitySummaryFrequency: String, CaseIterable, Identifiable, Codable {
    case daily
    case weekly
    case smart
    case off

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .daily: "Daily"
        case .weekly: "Weekly"
        case .smart: "Smart"
        case .off: "Off"
        }
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case dark
    case light

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dark: "Dark Mode"
        case .light: "Light Mode"
        }
    }
}

enum PaceTargetUnit: String, Codable, CaseIterable, Identifiable {
    case perMile
    case fiveK
    case tenK

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .perMile: "Per Mile"
        case .fiveK: "5K Pace"
        case .tenK: "10K Pace"
        }
    }
}

enum LapDetection: String, Codable, CaseIterable, Identifiable {
    case geoFence
    case manualButton

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .geoFence: "Auto (GPS)"
        case .manualButton: "Manual Lap Button"
        }
    }

    var detailDescription: String {
        // Intentionally empty — picker label is enough; long FYI cluttered Set Workout.
        ""
    }
}

enum WorkoutCountdown: Int, CaseIterable, Identifiable, Codable {
    case none = 0
    case three = 3
    case five = 5
    case ten = 10

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .none: "Off"
        case .three, .five, .ten: "\(rawValue) seconds"
        }
    }
}

enum HIITSegmentKind: String, Codable, CaseIterable, Identifiable {
    case interval
    case reps

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .interval: "Interval"
        case .reps: "Rep"
        }
    }
}

enum ContentCategory: String, CaseIterable, Identifiable, Codable {
    case civilian, dependent, activeDuty, political
    case currentEvents, history, pme, recruiting
    case veteranBenefits, financial, spiritual, fitness, other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .civilian: "Civilian"
        case .dependent: "Dependent"
        case .activeDuty: "Active Duty"
        case .political: "Political"
        case .currentEvents: "Current Events"
        case .history: "History"
        case .pme: "PME"
        case .recruiting: "Recruiting"
        case .veteranBenefits: "Veteran Benefits"
        case .financial: "Financial"
        case .spiritual: "Spiritual"
        case .fitness: "Fitness"
        case .other: "Other"
        }
    }
}

enum MediaType: String, Codable {
    case news
    case podcast
    case guidedRun
    case trainingPlan
}

enum MilestoneInterval: String, CaseIterable, Identifiable {
    case halfMile
    case oneMile
    case fiveK

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .halfMile: "Every 0.5 mi"
        case .oneMile: "Every 1 mi"
        case .fiveK: "Every 5K"
        }
    }

    var meters: Double {
        switch self {
        case .halfMile: 804.67
        case .oneMile: 1609.34
        case .fiveK: 5000
        }
    }
}

enum RecruiterInterest: String, CaseIterable, Identifiable {
    case yes
    case no
    case maybeLater

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .yes: "Yes"
        case .no: "No"
        case .maybeLater: "Maybe Later"
        }
    }
}