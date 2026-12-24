import SwiftData
import SwiftUI

// MARK: - How to use (organizer tooltip / popover)

struct OrganizationStrainHelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Using exertion patterns")
                    .font(.cadencePageTitle)
                    .foregroundStyle(CadenceTheme.primaryText)

                Text("This tool is decision support for organizers and co-organizers — not a medical diagnosis.")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)

                helpBlock(
                    title: "What you’re looking at",
                    body: "Each member’s recent workouts feed a pattern of effort vs output, adjusted for heat when available. Glance labels: No data, Normal, Elevated, or Risk. Flame badges on roster and org leaderboard avatars match those terms."
                )
                helpBlock(
                    title: "How to use it",
                    body: "Use Generate Exertion Report for the full ordered list. Patterns are for who might need a check-in or a lighter day — not to label anyone with an illness. Leave clinical judgment to medics/corpsmen."
                )
                helpBlock(
                    title: "Pulling a report",
                    body: "Generate Exertion Report freezes a snapshot ordered highest → lowest concern for this organization on this device at pull time. Share or screenshot as needed for your unit process."
                )
                helpBlock(
                    title: "Detail numbers",
                    body: "The report includes technical monitors (EWMA residual, z, CUSUM, days on pattern) when that member has logged exertion on this device. Members without local data show as No data."
                )
                helpBlock(
                    title: "Heat",
                    body: "Heat shows a member's most serious heat level in the last week: Heads-up, Strain or High, judged against that member's own heat adaptation and habits. Strain or High in the last 72 hours moves the member up the list; High comes first. Members who turn on Share heat alerts send their level to the organizer sealed, so only the organizer's phone can read it, never their answers, ratings or heart rate."
                )
                helpBlock(
                    title: "Limits",
                    body: "Patterns need enough logged sessions. Data is strongest for people who complete Exertion Logs on devices you can see. Absence of a flag is not a clean bill of health."
                )
            }
            .padding(20)
        }
        .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
    }

    private func helpBlock(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
            Text(body)
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
        }
    }
}

// MARK: - Roster strip (organizer page)

struct OrganizationStrainSection: View {
    let organization: Organization
    let memberships: [OrganizationMembership]
    let profiles: [UserProfile]
    let sessions: [RunSession]
    let currentProfile: UserProfile?

    @State private var showHelp = false
    @State private var showReport = false
    @Environment(\.cadenceOverMap) private var overMap
    @ObservedObject private var heatService = OrgHeatAlertService.shared

    /// Members who share heat alerts with organizers (sealed; opened on this phone only).
    private var memberHeat: [OrgHeatAlert] {
        heatService.alerts(for: organization.id)
    }

    private var rows: [OrgMemberStrainRow] {
        OrganizationStrainAnalytics.reportRows(
            organizationID: organization.id,
            memberships: memberships,
            profiles: profiles,
            sessions: sessions,
            currentProfile: currentProfile
        )
    }

    /// Glance counts: No data / Normal / Elevated / Risk
    private var glanceCounts: (risk: Int, elevated: Int, normal: Int, unknown: Int) {
        var risk = 0, elevated = 0, normal = 0, unknown = 0
        for row in rows {
            switch CompoundingStrainEngine.flameKind(for: row.tier, hasData: row.hasData) {
            case .empty: unknown += 1
            case .normal: normal += 1
            case .elevated: elevated += 1
            case .risk: risk += 1
            }
        }
        return (risk, elevated, normal, unknown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                RecordsSectionHeader(
                    title: "Exertion Patterns",
                    subtitle: "Organizer glance · open report for detail"
                )
                Spacer(minLength: 8)
                Button {
                    showHelp = true
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(CadenceLightSkin.labelColor(overMap: overMap))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("How to use exertion pattern data")
            }

            let c = glanceCounts
            Text("Risk \(c.risk) · Elevated \(c.elevated) · Normal \(c.normal) · No data \(c.unknown)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(CadenceLightSkin.subtitleColor(overMap: overMap))

            if !memberHeat.isEmpty {
                OrgHeatAlertRows(alerts: Array(memberHeat.prefix(5)))
            }

            Button {
                showReport = true
            } label: {
                Label("Generate Exertion Report", systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadencePrimaryButtonStyle())
        }
        .sheet(isPresented: $showHelp) {
            NavigationStack {
                OrganizationStrainHelpView()
                    .navigationTitle("How to use")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showHelp = false }
                                .foregroundStyle(CadenceTheme.gold)
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showReport) {
            OrganizationStrainReportSheet(
                organizationName: organization.name,
                rows: rows,
                generatedAt: .now,
                heatAlerts: memberHeat
            )
        }
    }
}

// MARK: - Full report sheet

struct OrganizationStrainReportSheet: View {
    let organizationName: String
    let rows: [OrgMemberStrainRow]
    let generatedAt: Date
    var heatAlerts: [OrgHeatAlert] = []

    @Environment(\.dismiss) private var dismiss

    private var reportText: String {
        var lines: [String] = []
        lines.append("CADENCE EXERTION REPORT")
        lines.append(organizationName)
        lines.append("Generated \(generatedAt.formatted(date: .abbreviated, time: .shortened))")
        lines.append("Ordered highest → lowest concern. Decision support only — not medical diagnoses.")
        lines.append("")
        if !heatAlerts.isEmpty {
            lines.append("HEAT ALERTS (members sharing with organizers, last 7 days)")
            for alert in heatAlerts {
                lines.append("- \(alert.name): \(alert.level.label) (\(alert.occurredAt.formatted(date: .abbreviated, time: .shortened)))")
            }
            lines.append("")
        }
        for (i, row) in rows.enumerated() {
            let label = CompoundingStrainEngine.glanceLabel(for: row.tier, hasData: row.hasData)
            lines.append("\(i + 1). [\(label)] \(row.name) (\(row.roleLabel))")
            lines.append("   \(row.actionLine)")
            if let score = row.lastScore {
                lines.append(String(format: "   Last Exertion Rating: %.0f", score))
            }
            if let heat = row.heatLevel, let at = row.heatAt, heat >= .headsUp {
                lines.append("   Heat: \(heat.label) (\(at.formatted(date: .abbreviated, time: .shortened)))")
            }
            if let e = row.costResidualEWMA, let z = row.costResidualZ, let c = row.costCUSUM {
                lines.append(String(format: "   EWMA %.2f · z %.2f · CUSUM %.2f", e, z, c))
            }
            lines.append("")
        }
        lines.append("End of report.")
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(organizationName)
                        .font(.cadencePageTitle)
                        .foregroundStyle(CadenceTheme.primaryText)
                    Text("Generated \(generatedAt.formatted(date: .abbreviated, time: .shortened)) · highest concern first")
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                    Text("For organizers and co-organizers. Pattern-level only — not a diagnosis.")
                        .font(.caption2)
                        .foregroundStyle(CadenceTheme.mutedText)

                    if !heatAlerts.isEmpty {
                        OrgHeatAlertRows(alerts: heatAlerts)
                            .padding(12)
                            .cadenceCard()
                    }

                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(index + 1).")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(CadenceTheme.gold)
                                Text(row.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(CadenceTheme.primaryText)
                                Spacer()
                                Text(CompoundingStrainEngine.glanceLabel(for: row.tier, hasData: row.hasData))
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(CadenceTheme.gold)
                            }
                            Text(row.actionLine)
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.mutedText)
                            if let heat = row.heatLevel, let at = row.heatAt, heat >= .headsUp {
                                Text("Heat: \(heat.label) · \(at.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(heat == .high ? CadenceTheme.danger : CadenceTheme.gold)
                            }
                            if let e = row.costResidualEWMA, let z = row.costResidualZ, let c = row.costCUSUM {
                                Text(String(format: "EWMA %.2f · z %.2f · CUSUM %.2f", e, z, c))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(CadenceTheme.mutedText.opacity(0.9))
                            }
                        }
                        .padding(12)
                        .cadenceCard()
                    }
                }
                .padding(20)
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Exertion Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(CadenceTheme.mutedText)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: reportText) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .foregroundStyle(CadenceTheme.gold)
                }
            }
        }
    }
}

// MARK: - Heat alerts (members sharing with organizers)

struct OrgHeatAlertRows: View {
    let alerts: [OrgHeatAlert]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Heat alerts")
                .font(.caption.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
            ForEach(alerts) { alert in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(alert.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CadenceTheme.primaryText)
                        Spacer(minLength: 8)
                        Text("\(alert.level.label) · \(alert.occurredAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(alert.level == .high ? CadenceTheme.danger : CadenceTheme.gold)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
