import SwiftUI

/// Explains Health before the system sheet, then pre-fills the next (profile) step from it.
struct HealthConnectStep: View {
    /// Called with whatever Health returned so the flow can pre-fill the profile.
    let onFilled: (HealthKitWorkoutService.ProfileFill) -> Void

    @ObservedObject private var health = HealthKitWorkoutService.shared
    @State private var isConnecting = false
    @State private var filledSummary: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                OnboardingTitle(title: "Connect Apple Health")

                if health.connectionStatus == .authorized || filledSummary != nil {
                    Label(filledSummary ?? "Apple Health connected", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(OnboardingTheme.sand)
                } else {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack(spacing: 8) {
                            if isConnecting { ProgressView().tint(OnboardingTheme.spaceWhite) }
                            Text(isConnecting ? "Connecting…" : "Connect Apple Health")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                    .disabled(isConnecting)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private func connect() async {
        isConnecting = true
        defer { isConnecting = false }
        await health.requestAuthorizationFromSettings()
        let fill = await health.readProfileFill()
        onFilled(fill)
        var parts: [String] = []
        if fill.birthYear != nil { parts.append("birth year") }
        if fill.heightCm != nil { parts.append("height") }
        if fill.weightKg != nil { parts.append("weight") }
        filledSummary = parts.isEmpty
            ? "Apple Health connected"
            : "Connected — filled in your \(parts.joined(separator: ", "))"
    }
}
