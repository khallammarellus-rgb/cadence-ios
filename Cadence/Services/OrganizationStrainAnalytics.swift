import Foundation
import SwiftData

/// One row in an organization exertion-risk report (organizer-level roles only).
///
/// **Scale note (~100 members):** Purely on-device over memberships + available
/// `RunSession` / shared summary projections. ~100 × recent logs is fine on modern
/// iPhones; no server required. When CloudKit friend/org shares land, feed shared
/// summary scalars into the same pipeline — still no GPS.
struct OrgMemberStrainRow: Identifiable, Equatable {
    var id: UUID
    var name: String
    var roleLabel: String
    var isYou: Bool
    var tier: CombinedStrainTier
    var hasData: Bool
    var plainLanguage: String
    var actionLine: String
    var lastScore: Double?
    var lastLoggedAt: Date?
    /// Medic-level detail when a PersonalDriftModel exists on this device.
    var costResidualEWMA: Double?
    var costResidualZ: Double?
    var costCUSUM: Double?
    var daysInTierA: Int?
    var sessionCount: Int?
    /// Heat horizon of the member's latest logged run in the last week (nil when none).
    var heatLevel: HeatHorizonLevel? = nil
    var heatAt: Date? = nil

    /// Heat strain on a run in the last 72 hours: acute, so it outranks a training pattern.
    var acuteHeat: HeatHorizonLevel? {
        guard let level = heatLevel, level >= .strain, let at = heatAt,
              Date().timeIntervalSince(at) < 72 * 3600 else { return nil }
        return level
    }

    var sortSeverity: Int {
        guard hasData else { return -1 }
        switch acuteHeat {
        case .high?: return 4
        case .strain?: return max(tier.sortSeverity, 2)
        default: return tier.sortSeverity
        }
    }
}

enum OrganizationStrainAnalytics {

    /// Build highest→lowest risk rows for an org from local memberships + on-device drift / logs.
    static func reportRows(
        organizationID: UUID,
        memberships: [OrganizationMembership],
        profiles: [UserProfile],
        sessions: [RunSession],
        currentProfile: UserProfile?
    ) -> [OrgMemberStrainRow] {
        let orgMems = memberships.filter { $0.organizationID == organizationID }
        var rows: [OrgMemberStrainRow] = []

        for mem in orgMems {
            let isYou = mem.userID == nil
                || mem.userID == currentProfile?.id
                || mem.userID == currentProfile?.remoteUserID
            let matched = profiles.first(where: { $0.id == mem.userID })
            let name: String = {
                if isYou { return currentProfile?.name.isEmpty == false ? (currentProfile?.name ?? "You") : "You" }
                return matched?.name.isEmpty == false ? (matched?.name ?? "Member") : "Member"
            }()
            let profileKey = isYou ? (currentProfile?.id.uuidString ?? "default") : (matched?.id.uuidString)
            let model = profileKey.flatMap { CompoundingStrainEngine.loadModel(userKey: $0) }

            // Latest exertion log owned by this member (ownerUserID) or current user fallback.
            let latestEffort: (EffortRatingInputs, Date)? = {
                let memberProfileID: UUID? = isYou ? currentProfile?.id : matched?.id
                let rated = sessions
                    .filter { s in
                        guard let e = s.effortRating, e.computedScore != nil else { return false }
                        if e.countsTowardExertionHistory == false { return false }
                        if let owner = s.ownerUserID, let mid = memberProfileID {
                            return owner == mid
                        }
                        // Legacy sessions without owner: only attribute to current user.
                        return isYou && s.ownerUserID == nil
                    }
                    .sorted { ($0.endedAt ?? $0.startedAt) > ($1.endedAt ?? $1.startedAt) }
                guard let s = rated.first, let e = s.effortRating else { return nil }
                return (e, s.endedAt ?? s.startedAt)
            }()

            let tier: CombinedStrainTier = {
                if let raw = latestEffort?.0.strainTierRaw, let t = CombinedStrainTier(rawValue: raw) {
                    return t
                }
                return model?.combinedTier ?? .normal
            }()

            let hasData = model != nil || latestEffort != nil
            let heat = latestHeat(sessions: sessions, memberProfileID: isYou ? currentProfile?.id : matched?.id, isYou: isYou)
            let plain: String = {
                if let p = latestEffort?.0.strainPlainLanguage, !p.isEmpty { return p }
                if let m = model {
                    return CompoundingStrainEngine.plainLanguage(
                        tier: m.combinedTier,
                        heatElevated: false,
                        daysInTierA: m.daysInCurrentTierA
                    )
                }
                return "No recent exertion pattern data on this device."
            }()

            let action = heatActionLine(name: name, heat: heat)
                ?? actionLine(name: name, tier: tier, hasData: hasData, days: model?.daysInCurrentTierA)

            var z: Double?
            if let m = model {
                let sigma = max(sqrt(m.costResidualVariance), CompoundingStrainConstants.minSigma)
                z = m.costResidualEWMA / sigma
            }

            rows.append(
                OrgMemberStrainRow(
                    id: mem.id,
                    name: name,
                    roleLabel: roleDisplay(mem.role),
                    isYou: isYou,
                    tier: tier,
                    hasData: hasData,
                    plainLanguage: plain,
                    actionLine: action,
                    lastScore: latestEffort?.0.computedScore.map { ExertionScoreCalculator.normalizeScore($0) },
                    lastLoggedAt: latestEffort?.1,
                    costResidualEWMA: model?.costResidualEWMA,
                    costResidualZ: z,
                    costCUSUM: model?.costCUSUM,
                    daysInTierA: model?.daysInCurrentTierA,
                    sessionCount: model?.sessionCount,
                    heatLevel: heat?.level,
                    heatAt: heat?.at
                )
            )
        }

        // Highest risk first; no-data last
        return rows.sorted { a, b in
            if a.sortSeverity != b.sortSeverity { return a.sortSeverity > b.sortSeverity }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// The member's most serious heat level in the last 7 days (same rule as shared heat alerts):
    /// Strain or High in the last 72 hours first, then the highest level, then the newest.
    private static func latestHeat(sessions: [RunSession], memberProfileID: UUID?, isYou: Bool) -> (level: HeatHorizonLevel, at: Date)? {
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        var best: (level: HeatHorizonLevel, at: Date)?
        for run in sessions where run.startedAt >= weekAgo {
            if let owner = run.ownerUserID, let mid = memberProfileID {
                guard owner == mid else { continue }
            } else if !(isYou && run.ownerUserID == nil) {
                continue
            }
            guard let raw = run.effortRating?.heatHorizonLevel, let level = HeatHorizonLevel(rawValue: raw),
                  level >= .headsUp else { continue }
            let candidate = (level: level, at: run.endedAt ?? run.startedAt)
            if let current = best, heatRank(current) >= heatRank(candidate) { continue }
            best = candidate
        }
        return best
    }

    private static func heatRank(_ heat: (level: HeatHorizonLevel, at: Date)) -> (Int, Int, Date) {
        let acute = heat.level >= .strain && Date().timeIntervalSince(heat.at) < 72 * 3600
        return (acute ? 1 : 0, heat.level.rawValue, heat.at)
    }

    private static func heatActionLine(name: String, heat: (level: HeatHorizonLevel, at: Date)?) -> String? {
        guard let heat, Date().timeIntervalSince(heat.at) < 72 * 3600 else { return nil }
        switch heat.level {
        case .high: return "\(name) — high heat strain on a recent run. Check in today."
        case .strain: return "\(name) — heat strain on a recent run. Worth a check-in."
        case .clear, .headsUp: return nil
        }
    }

    private static func roleDisplay(_ role: OrganizationRole) -> String {
        switch role {
        case .organizer: return "Organizer"
        case .coOrganizer: return "Co-Organizer"
        case .member: return "Member"
        }
    }

    private static func actionLine(name: String, tier: CombinedStrainTier, hasData: Bool, days: Int?) -> String {
        guard hasData else {
            return "\(name) — no exertion pattern on this device yet."
        }
        let dayBit: String = {
            guard let d = days, d > 0 else { return "" }
            return d == 1 ? " (~1 day on pattern)" : " (~\(d) days on pattern)"
        }()
        switch tier {
        case .safety:
            return "\(name) — sustained higher effort for less output\(dayBit). Worth a check-in or lighter day."
        case .rest, .watch:
            return "\(name) — effort trending up vs usual\(dayBit). Keep an eye on recovery and heat."
        case .performance:
            return "\(name) — output trending lower with effort-output still intact. Training conversation, not necessarily medical."
        case .normal:
            return "\(name) — pattern looks steady relative to recent history."
        }
    }
}
