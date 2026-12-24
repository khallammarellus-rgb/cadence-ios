import Foundation
import SwiftData

enum OrganizationVisibility: String, Codable, CaseIterable {
    case `private`
    case `public`
}

enum OrganizationBannerStyle: String, Codable, CaseIterable {
    case landscape
    case square
}

enum OrganizationRole: String, Codable, CaseIterable {
    case member
    case coOrganizer
    /// Full organizer. **Multiple organizers are allowed** per Organization (CloudKit + local).
    case organizer

    /// Roles that may manage roster, invites, bulletins, and strain reports.
    var isOrganizerLevel: Bool {
        switch self {
        case .organizer, .coOrganizer: true
        case .member: false
        }
    }
}

enum OrganizationChallengeKind: String, Codable, CaseIterable {
    case coachedWorkout
    case pftCFT
    case custom
}

@Model
final class Organization {
    var id: UUID
    var name: String
    var inviteCode: String
    var visibilityRaw: String
    var bannerStyleRaw: String
    var bannerImageData: Data?
    var notificationsEnabled: Bool
    /// Optional service affiliation for discovery filters. Empty = joint / untagged.
    var serviceBranchRaw: String = ""
    var createdAt: Date

    init(
        name: String,
        inviteCode: String = Organization.generateInviteCode(),
        visibility: OrganizationVisibility = .private,
        bannerStyle: OrganizationBannerStyle = .landscape,
        bannerImageData: Data? = nil,
        notificationsEnabled: Bool = true,
        serviceBranch: ServiceBranch? = nil,
        createdAt: Date = .now
    ) {
        self.id = UUID()
        self.name = name
        self.inviteCode = inviteCode
        self.visibilityRaw = visibility.rawValue
        self.bannerStyleRaw = bannerStyle.rawValue
        self.bannerImageData = bannerImageData
        self.notificationsEnabled = notificationsEnabled
        self.serviceBranchRaw = serviceBranch?.rawValue ?? ""
        self.createdAt = createdAt
    }

    var serviceBranch: ServiceBranch? {
        get {
            let raw = serviceBranchRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return nil }
            return ServiceBranch(rawValue: raw)
        }
        set { serviceBranchRaw = newValue?.rawValue ?? "" }
    }

    func matchesServiceFilter(_ branch: ServiceBranch, showAll: Bool) -> Bool {
        if showAll { return true }
        guard let tagged = serviceBranch else { return true }
        return tagged == branch
    }

    var visibility: OrganizationVisibility {
        get { OrganizationVisibility(rawValue: visibilityRaw) ?? .private }
        set { visibilityRaw = newValue.rawValue }
    }

    var bannerStyle: OrganizationBannerStyle {
        get { OrganizationBannerStyle(rawValue: bannerStyleRaw) ?? .landscape }
        set { bannerStyleRaw = newValue.rawValue }
    }

    static func generateInviteCode() -> String {
        String(UUID().uuidString.prefix(8)).uppercased()
    }
}

@Model
final class OrganizationMembership {
    var id: UUID
    var organizationID: UUID
    var userID: UUID?  // link to UserProfile.id for the member
    var roleRaw: String
    var joinedAt: Date

    init(organizationID: UUID, userID: UUID? = nil, role: OrganizationRole = .member, joinedAt: Date = .now) {
        self.id = UUID()
        self.organizationID = organizationID
        self.userID = userID
        self.roleRaw = role.rawValue
        self.joinedAt = joinedAt
    }

    var role: OrganizationRole {
        get { OrganizationRole(rawValue: roleRaw) ?? .member }
        set { roleRaw = newValue.rawValue }
    }
}

@Model
final class OrganizationBulletin {
    var id: UUID
    var organizationID: UUID
    var title: String
    var body: String
    var author: String
    var postedAt: Date

    init(organizationID: UUID, title: String, body: String, author: String = "Organizer", postedAt: Date = .now) {
        self.id = UUID()
        self.organizationID = organizationID
        self.title = title
        self.body = body
        self.author = author
        self.postedAt = postedAt
    }
}

@Model
final class OrganizationChallenge {
    var id: UUID
    var organizationID: UUID
    var title: String
    var details: String
    var author: String
    var kindRaw: String
    var coachedWorkoutTitle: String?
    var dueAt: Date?
    var createdAt: Date

    init(
        organizationID: UUID,
        title: String,
        details: String,
        author: String = "Organizer",
        kind: OrganizationChallengeKind,
        coachedWorkoutTitle: String? = nil,
        dueAt: Date? = nil,
        createdAt: Date = .now
    ) {
        self.id = UUID()
        self.organizationID = organizationID
        self.title = title
        self.details = details
        self.author = author
        self.kindRaw = kind.rawValue
        self.coachedWorkoutTitle = coachedWorkoutTitle
        self.dueAt = dueAt
        self.createdAt = createdAt
    }

    var kind: OrganizationChallengeKind {
        get { OrganizationChallengeKind(rawValue: kindRaw) ?? .custom }
        set { kindRaw = newValue.rawValue }
    }
}

@Model
final class OrganizationActivityEvent {
    var id: UUID
    var organizationID: UUID
    var actorDisplayName: String
    var summary: String
    var occurredAt: Date

    init(organizationID: UUID, actorDisplayName: String, summary: String, occurredAt: Date = .now) {
        self.id = UUID()
        self.organizationID = organizationID
        self.actorDisplayName = actorDisplayName
        self.summary = summary
        self.occurredAt = occurredAt
    }
}