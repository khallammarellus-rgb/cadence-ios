import SwiftUI

/// Landing's workout chip: names what the seal will start and opens Set Workout.
struct RunPlannerSection: View {
    @Binding var showConfigureRun: Bool
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    /// Same switch the seal reads (`LandingPageView.beginQuickRun`).
    @AppStorage("quickRunEnabled") private var quickRunEnabled = true

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.28)) {
                showConfigureRun = true
            }
        } label: {
            LandingChipLabel(systemImage: runConfiguration.configuration.mode.systemImage, title: title)
                .landingChip()
        }
        .buttonStyle(.plain)
        // Sized to its title first; a long custom title truncates instead of crowding the audio chip.
        .layoutPriority(1)
        .accessibilityLabel("Set workout, \(title)")
    }

    private var title: String {
        guard !quickRunEnabled else { return "Quick Run" }
        let configuration = runConfiguration.configuration
        // Custom titles (coached, builder) name the workout, as on the Live Activity.
        if let custom = configuration.workoutTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty, configuration.mode != .hiit, configuration.mode != .fartlek {
            return custom
        }
        return configuration.mode.displayName
    }
}
