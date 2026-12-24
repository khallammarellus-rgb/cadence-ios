import SwiftUI

/// "Default" in Choose Service: the CADENCE brand skin. The service stays set underneath it,
/// because news, fitness tests and quotes still follow a service. Same store as App Settings → Colors.
struct DefaultSkinRow: View {
    let isSelected: Bool
    /// The service whose information shows while Default is on.
    let serviceName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Circle()
                    .fill(OnboardingTheme.sand)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                Text("Default")
                    .foregroundStyle(.primary)
                Spacer()
                if isSelected {
                    Text(serviceName)
                        .foregroundStyle(.secondary)
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CadenceTheme.gold)
                }
            }
        }
    }
}

/// Pop-up after choosing Default: a wheel of services for the information the app shows.
struct DefaultSkinServiceSheet: View {
    let onChoose: (ServiceBranch) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: ServiceBranch

    init(initial: ServiceBranch, onChoose: @escaping (ServiceBranch) -> Void) {
        _selection = State(initialValue: initial)
        self.onChoose = onChoose
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 4) {
                Text("What service branch information do you prefer to see?")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                Picker("Service", selection: $selection) {
                    ForEach(ServiceBranch.allCases) { branch in
                        Text(branch.displayName).tag(branch)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                        onChoose(selection)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(CadenceTheme.tint)
        .presentationDetents([.height(340)])
    }
}

extension CadenceSkinStore {
    /// Profile's Service row: "Default" while the CADENCE skin is on, otherwise the service.
    static func serviceRowTitle(for branch: ServiceBranch) -> String {
        current == .cadence ? "Default" : branch.displayName
    }
}
