import Foundation
import SwiftData

/// Organizer-only CSV pack. Summaries only — never GPS / route coordinates.
enum OrganizationExportService {
    struct Pack {
        var urls: [URL]
        var directory: URL
    }

    static func glanceLabel(for row: OrgMemberStrainRow) -> String {
        switch CompoundingStrainEngine.flameKind(for: row.tier, hasData: row.hasData) {
        case .empty: return "No data"
        case .normal: return "Normal"
        case .elevated: return "Elevated"
        case .risk: return "Risk"
        }
    }

    static func writePack(
        organization: Organization,
        memberships: [OrganizationMembership],
        profiles: [UserProfile],
        sessions: [RunSession],
        activity: [OrganizationActivityEvent],
        currentProfile: UserProfile?
    ) throws -> Pack {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let stamp = iso.string(from: .now).replacingOccurrences(of: ":", with: "")
        let slug = slugify(organization.name)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cadence-org-export-\(slug)-\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let orgMems = memberships.filter { $0.organizationID == organization.id }
        let strainRows = OrganizationStrainAnalytics.reportRows(
            organizationID: organization.id,
            memberships: memberships,
            profiles: profiles,
            sessions: sessions,
            currentProfile: currentProfile
        )

        let roster = rosterCSV(
            memberships: orgMems,
            profiles: profiles,
            currentProfile: currentProfile,
            iso: iso
        )
        let workouts = workoutsCSV(
            memberships: orgMems,
            profiles: profiles,
            sessions: sessions,
            currentProfile: currentProfile,
            strainRows: strainRows,
            iso: iso
        )
        let strain = strainCSV(rows: strainRows, iso: iso)
        let activityCSV = activityCSVFile(
            events: activity.filter { $0.organizationID == organization.id },
            iso: iso
        )
        let readme = """
        Cadence organization export
        Organization: \(organization.name)
        Invite code: \(organization.inviteCode)
        Generated: \(iso.string(from: .now))
        Scope: on-device data visible to this organizer. No GPS maps or coordinate arrays.
        Glance labels: No data, Normal, Elevated, Risk.
        Not medical diagnosis. Prototype / demo reporting only.
        """

        let files: [(String, String)] = [
            ("roster.csv", roster),
            ("workouts.csv", workouts),
            ("strain.csv", strain),
            ("activity.csv", activityCSV),
            ("README.txt", readme)
        ]
        var urls: [URL] = []
        for (name, body) in files {
            let url = dir.appendingPathComponent(name)
            try body.data(using: .utf8)?.write(to: url)
            urls.append(url)
        }
        return Pack(urls: urls, directory: dir)
    }

    // MARK: - Files

    private static func rosterCSV(
        memberships: [OrganizationMembership],
        profiles: [UserProfile],
        currentProfile: UserProfile?,
        iso: ISO8601DateFormatter
    ) -> String {
        var lines = ["name,username,role,joined_at,is_you"]
        for mem in memberships.sorted(by: { $0.joinedAt < $1.joinedAt }) {
            let isYou = mem.userID == nil
                || mem.userID == currentProfile?.id
                || mem.userID == currentProfile?.remoteUserID
            let matched = profiles.first(where: { $0.id == mem.userID })
            let name = isYou
                ? (currentProfile?.name.isEmpty == false ? currentProfile?.name ?? "You" : "You")
                : (matched?.name.isEmpty == false ? matched?.name ?? "Member" : "Member")
            let username = isYou ? (currentProfile?.username ?? "") : (matched?.username ?? "")
            lines.append(csvRow([
                name,
                username,
                mem.role.rawValue,
                iso.string(from: mem.joinedAt),
                isYou ? "true" : "false"
            ]))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func workoutsCSV(
        memberships: [OrganizationMembership],
        profiles: [UserProfile],
        sessions: [RunSession],
        currentProfile: UserProfile?,
        strainRows: [OrgMemberStrainRow],
        iso: ISO8601DateFormatter
    ) -> String {
        var memberIDs = Set(memberships.compactMap(\.userID))
        if let me = currentProfile?.id { memberIDs.insert(me) }

        var lines = ["member_name,started_at,ended_at,mode,distance_mi,duration_sec,pace_sec_per_mi,exertion_rating,strain_glance,is_recovery,heat_level"]
        let owned = sessions.filter { session in
            if let owner = session.ownerUserID {
                return memberIDs.contains(owner)
            }
            // Legacy sessions without owner: only the current user's log.
            return currentProfile != nil
        }
        .sorted { $0.startedAt > $1.startedAt }

        for session in owned {
            let owner = session.ownerUserID
            let isYou = owner == nil || owner == currentProfile?.id
            if owner == nil && !isYou { continue }
            let matched = profiles.first(where: { $0.id == owner })
            let name = isYou
                ? (currentProfile?.name.isEmpty == false ? currentProfile?.name ?? "You" : "You")
                : (matched?.name.isEmpty == false ? matched?.name ?? "Member" : "Member")
            let glanceRow = strainRows.first { $0.isYou == isYou && (isYou || $0.name == name) }
            let glance = glanceRow.map { glanceLabel(for: $0) } ?? ""
            let miles = session.distanceMeters / 1609.34
            let pace = session.averagePaceSecondsPerMile.map { String(format: "%.1f", $0) } ?? ""
            let score = session.effortRating?.computedScore.map { String(format: "%.1f", $0) } ?? ""
            let recovery = session.effortRating?.isRecoverySession == true ? "true" : "false"
            lines.append(csvRow([
                name,
                iso.string(from: session.startedAt),
                session.endedAt.map { iso.string(from: $0) } ?? "",
                session.runModeRaw,
                String(format: "%.2f", miles),
                String(format: "%.1f", session.durationSeconds),
                pace,
                score,
                glance,
                recovery,
                heatLabel(session.effortRating?.heatHorizonLevel)
            ]))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func strainCSV(rows: [OrgMemberStrainRow], iso: ISO8601DateFormatter) -> String {
        var lines = ["member_name,role,glance,has_data,last_rating,last_logged_at,session_count,plain_language,heat_level,heat_at"]
        let ordered = rows.sorted { $0.sortSeverity > $1.sortSeverity }
        for row in ordered {
            lines.append(csvRow([
                row.name,
                row.roleLabel,
                glanceLabel(for: row),
                row.hasData ? "true" : "false",
                row.lastScore.map { String(format: "%.1f", $0) } ?? "",
                row.lastLoggedAt.map { iso.string(from: $0) } ?? "",
                row.sessionCount.map { String($0) } ?? "",
                row.plainLanguage,
                row.heatLevel?.label ?? "",
                isoText(row.heatAt, iso)
            ]))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func heatLabel(_ raw: Int?) -> String {
        guard let raw, let level = HeatHorizonLevel(rawValue: raw) else { return "" }
        return level.label
    }

    private static func isoText(_ date: Date?, _ iso: ISO8601DateFormatter) -> String {
        guard let date else { return "" }
        return iso.string(from: date)
    }

    private static func activityCSVFile(events: [OrganizationActivityEvent], iso: ISO8601DateFormatter) -> String {
        var lines = ["occurred_at,actor,summary"]
        for event in events.sorted(by: { $0.occurredAt > $1.occurredAt }) {
            lines.append(csvRow([
                iso.string(from: event.occurredAt),
                event.actorDisplayName,
                event.summary
            ]))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Helpers

    private static func csvRow(_ fields: [String]) -> String {
        fields.map(escape).joined(separator: ",")
    }

    private static func escape(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r") {
            return "\"\(raw.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return raw
    }

    private static func slugify(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scaled = name.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(scaled)
            .replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "organization" : String(collapsed.prefix(32))
    }
}
