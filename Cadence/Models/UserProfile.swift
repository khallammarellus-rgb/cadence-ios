import Foundation
import SwiftData

@Model
final class UserProfile: Identifiable {
    var id: UUID = UUID()
    var name: String
    var username: String = ""
    var birthYear: Int
    var heightCm: Double
    var weightKg: Double
    var genderRaw: String
    var userTypeRaw: String
    var interestedInRecruiter: Bool?
    var estimatedFastestMileSeconds: TimeInterval?
    var estimatedMaxDistanceMeters: Double?
    var estimatedMaxDistancePaceSecondsPerMile: TimeInterval?
    var profileImageData: Data?
    var discoverableToNonFriends: Bool = true
    var preferICloudSync: Bool = true
    var linkedSignInProviderRaw: String?
    var remoteUserID: UUID?
    var cognitoSub: String?
    var avatarURL: String?
    var phoneNumber: String?  // optional for address book matching and password login
    var emailForLogin: String?  // optional for address book matching and password login
    var isAccountValidated: Bool = false
    var hasCompletedOrganizerTutorial: Bool = false
    var lastSyncedAt: Date?
    var activitySummaryFrequencyRaw: String = ActivitySummaryFrequency.smart.rawValue
    var notifyMARADMIN: Bool = true
    var notifyNewPodcasts: Bool = true
    var notifyFriendsActivity: Bool = true
    /// Service branch for theme / news / content filters. Defaults to Marine Corps.
    var serviceBranchRaw: String = ServiceBranch.marineCorps.rawValue
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        username: String = "",
        birthYear: Int,
        heightCm: Double,
        weightKg: Double,
        gender: Gender,
        userType: UserType,
        serviceBranch: ServiceBranch = .marineCorps,
        interestedInRecruiter: Bool? = nil,
        estimatedFastestMileSeconds: TimeInterval? = nil,
        estimatedMaxDistanceMeters: Double? = nil,
        estimatedMaxDistancePaceSecondsPerMile: TimeInterval? = nil,
        profileImageData: Data? = nil,
        discoverableToNonFriends: Bool = true,
        preferICloudSync: Bool = true,
        linkedSignInProvider: SignInProvider? = nil,
        remoteUserID: UUID? = nil,
        cognitoSub: String? = nil,
        avatarURL: String? = nil,
        lastSyncedAt: Date? = nil,
        activitySummaryFrequency: ActivitySummaryFrequency = .smart,
        notifyMARADMIN: Bool = true,
        notifyNewPodcasts: Bool = true,
        notifyFriendsActivity: Bool = true,
        createdAt: Date = .now,
        phoneNumber: String? = nil,
        emailForLogin: String? = nil,
        isAccountValidated: Bool = false,
        hasCompletedOrganizerTutorial: Bool = false
    ) {
        self.id = id
        self.name = name
        self.username = username
        self.birthYear = birthYear
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.genderRaw = gender.rawValue
        self.userTypeRaw = userType.rawValue
        self.serviceBranchRaw = serviceBranch.rawValue
        self.interestedInRecruiter = interestedInRecruiter
        self.estimatedFastestMileSeconds = estimatedFastestMileSeconds
        self.estimatedMaxDistanceMeters = estimatedMaxDistanceMeters
        self.estimatedMaxDistancePaceSecondsPerMile = estimatedMaxDistancePaceSecondsPerMile
        self.profileImageData = profileImageData
        self.discoverableToNonFriends = discoverableToNonFriends
        self.preferICloudSync = preferICloudSync
        self.linkedSignInProviderRaw = linkedSignInProvider?.rawValue
        self.remoteUserID = remoteUserID
        self.cognitoSub = cognitoSub
        self.avatarURL = avatarURL
        self.lastSyncedAt = lastSyncedAt
        self.activitySummaryFrequencyRaw = activitySummaryFrequency.rawValue
        self.notifyMARADMIN = notifyMARADMIN
        self.notifyNewPodcasts = notifyNewPodcasts
        self.notifyFriendsActivity = notifyFriendsActivity
        self.createdAt = createdAt
        self.phoneNumber = phoneNumber
        self.emailForLogin = emailForLogin
        self.isAccountValidated = isAccountValidated
        self.hasCompletedOrganizerTutorial = hasCompletedOrganizerTutorial
    }

    var serviceBranch: ServiceBranch {
        get { ServiceBranch(rawValue: serviceBranchRaw) ?? .marineCorps }
        set { serviceBranchRaw = newValue.rawValue }
    }

    /// Demo-mode persona shells (not the signed-in user). Username prefix or cognito sub tag.
    var isDemoPersona: Bool {
        username.hasPrefix("demo_") || (cognitoSub?.hasPrefix("demo:") == true)
    }

    var gender: Gender {
        get { Gender(rawValue: genderRaw) ?? .male }
        set { genderRaw = newValue.rawValue }
    }

    var userType: UserType {
        get { UserType(rawValue: userTypeRaw) ?? .civilian }
        set { userTypeRaw = newValue.rawValue }
    }

    var activitySummaryFrequency: ActivitySummaryFrequency {
        get { ActivitySummaryFrequency(rawValue: activitySummaryFrequencyRaw) ?? .smart }
        set { activitySummaryFrequencyRaw = newValue.rawValue }
    }

    var linkedSignInProvider: SignInProvider? {
        get {
            guard let linkedSignInProviderRaw else { return nil }
            return SignInProvider(rawValue: linkedSignInProviderRaw)
        }
        set { linkedSignInProviderRaw = newValue?.rawValue }
    }

    /// Approximate age from birth year (used for HRmax / effort intensity).
    var ageYears: Int {
        max(0, Calendar.current.component(.year, from: .now) - birthYear)
    }

    var isAdult: Bool {
        ageYears >= 18
    }
}