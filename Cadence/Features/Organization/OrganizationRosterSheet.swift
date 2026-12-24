import SwiftData
import SwiftUI

/// Full-height roster list (Music-browser style sheet) — not an inline accordion.
struct OrganizationRosterSheet: View {
    let organization: Organization
    let memberships: [OrganizationMembership]
    let profiles: [UserProfile]
    let sessions: [RunSession]
    let currentProfile: UserProfile?
    var onSelectProfile: (UserProfile) -> Void

    @Environment(\.dismiss) private var dismiss

    private var strainByMembershipID: [UUID: StrainFlameKind] {
        let rows = OrganizationStrainAnalytics.reportRows(
            organizationID: organization.id,
            memberships: memberships,
            profiles: profiles,
            sessions: sessions,
            currentProfile: currentProfile
        )
        var map: [UUID: StrainFlameKind] = [:]
        for row in rows {
            map[row.id] = CompoundingStrainEngine.flameKind(for: row.tier, hasData: row.hasData)
        }
        return map
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(memberships) { mem in
                        let matched = profiles.first(where: { $0.id == mem.userID })
                        let isYou = mem.userID == nil
                            || mem.userID == currentProfile?.id
                            || mem.userID == currentProfile?.remoteUserID
                        let displayName: String = {
                            if isYou { return currentProfile?.name ?? "You" }
                            return matched?.name ?? "Member"
                        }()
                        let imageData = isYou ? currentProfile?.profileImageData : matched?.profileImageData
                        let flame = strainByMembershipID[mem.id] ?? .empty

                        Button {
                            if isYou, let currentProfile {
                                onSelectProfile(currentProfile)
                                dismiss()
                            } else if let matched {
                                onSelectProfile(matched)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                ProfileAvatarView(imageData: imageData, name: displayName, size: 44)
                                    .orgStrainFlameOverlay(flame, avatarSize: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayName)
                                        .font(.subheadline.weight(isYou ? .bold : .semibold))
                                        .foregroundStyle(isYou ? CadenceTheme.gold : .white)
                                    Text(mem.role.rawValue.capitalized)
                                        .font(.caption)
                                        .foregroundStyle(CadenceTheme.mutedText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(CadenceTheme.mutedText)
                            }
                            .padding(12)
                            .cadenceCard()
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Roster")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(CadenceTheme.gold)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(organization.name)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
            }
        }
    }
}
