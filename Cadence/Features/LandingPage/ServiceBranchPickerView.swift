import SwiftData
import SwiftUI

/// Settings-style service list with checkmark (HIG) — replaces menu Picker + Restyle dialog.
struct ServiceBranchPickerView: View {
    var profile: UserProfile?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var showDefaultServiceSheet = false
    /// Observed so the checkmarks redraw; `CadenceSkinStore` owns the value and its default.
    @AppStorage(CadenceSkinStore.choiceKey) private var skinChoiceRaw: String?

    private var current: ServiceBranch {
        profile?.serviceBranch ?? ServiceBranchStore.current
    }

    /// True while the CADENCE skin ("Default") is on.
    private var wearsDefault: Bool {
        CadenceSkinStore.current == .cadence
    }

    var body: some View {
        List {
            Section {
                DefaultSkinRow(isSelected: wearsDefault, serviceName: current.displayName) {
                    showDefaultServiceSheet = true
                }
                ForEach(ServiceBranch.allCases) { branch in
                    Button {
                        apply(branch)
                    } label: {
                        HStack(spacing: 14) {
                            Circle()
                                .fill(branch.themePreviewColor)
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                            Text(branch.displayName)
                                .foregroundStyle(.primary)
                            Spacer()
                            if branch == current && !wearsDefault {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(CadenceTheme.gold)
                            }
                        }
                    }
                }
            } footer: {
            }
        }
        .navigationTitle("Choose Service")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showDefaultServiceSheet) {
            DefaultSkinServiceSheet(initial: current, onChoose: applyDefault)
        }
    }

    /// A service row: wear that service's colors (leaving Default) and use its information.
    private func apply(_ branch: ServiceBranch) {
        if wearsDefault { CadenceSkinStore.choose(.service) }
        applyService(branch)
    }

    /// Default: wear the CADENCE skin and show the chosen service's information.
    private func applyDefault(_ branch: ServiceBranch) {
        CadenceSkinStore.choose(.cadence)
        applyService(branch)
    }

    private func applyService(_ branch: ServiceBranch) {
        guard branch != current else {
            dismiss()
            return
        }
        ServiceBranchStore.apply(branch, to: profile)
        try? modelContext.save()
        Task { await NewsFeedStore.shared.refresh() }
        dismiss()
    }
}

private extension ServiceBranch {
    /// Small swatch for the picker row (glanceable, not a banner callout).
    var themePreviewColor: Color {
        switch self {
        case .marineCorps: return Color(cadenceHex: "C8102E")
        case .navy: return Color(cadenceHex: "003B5C")
        case .army: return Color(cadenceHex: "4B5320")
        case .airForce: return Color(cadenceHex: "00308F")
        case .spaceForce: return Color(cadenceHex: "1C2526")
        case .coastGuard: return Color(cadenceHex: "CF4E38")
        }
    }
}
