import Foundation

/// User-facing community / iCloud preferences (local; mirrored to CloudKit profile when online).
enum CommunityPreferences {
    private static let shareAllKey = "community.shareAllSummariesWithFriends"
    private static let iCloudEnabledKey = "community.preferICloudSync"
    /// Also read by `@AppStorage` in Profile.
    static let shareRunsWithOrganizationsKey = "community.shareRunsWithOrganizations"

    /// Default **on**: after friendship, all new run **summaries** (never GPS) are shared with friends.
    static var shareAllSummariesWithFriends: Bool {
        get {
            if UserDefaults.standard.object(forKey: shareAllKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: shareAllKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: shareAllKey) }
    }

    /// Default **on**: completed runs post to the user's organizations' activity — name, distance,
    /// time and run type only (never GPS).
    static var shareRunsWithOrganizations: Bool {
        get {
            if UserDefaults.standard.object(forKey: shareRunsWithOrganizationsKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: shareRunsWithOrganizationsKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: shareRunsWithOrganizationsKey) }
    }

    /// Also read by `@AppStorage` in Profile.
    static let shareHeatAlertsWithOrganizersKey = "community.shareHeatAlertsWithOrganizers"

    /// Default **off** (opt-in): after each Exertion log, the run's heat level is sealed to the
    /// user's organizers (organizers only; level, time and condition factors). See OrgHeatAlertService.
    static var shareHeatAlertsWithOrganizers: Bool {
        get { UserDefaults.standard.bool(forKey: shareHeatAlertsWithOrganizersKey) }
        set { UserDefaults.standard.set(newValue, forKey: shareHeatAlertsWithOrganizersKey) }
    }

    /// Master switch for CloudKit private sync (aligned with onboarding `preferICloudSync`).
    static var preferICloudSync: Bool {
        get {
            if UserDefaults.standard.object(forKey: iCloudEnabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: iCloudEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: iCloudEnabledKey) }
    }
}
