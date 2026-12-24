import SwiftUI

struct RunModePicker: View {
    @Binding var mode: RunMode
    @Binding var configuration: RunConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(RunMode.allCases) { runMode in
                    RunModeCard(
                        runMode: runMode,
                        isSelected: mode == runMode,
                        isDisabled: runMode == .lap && !configuration.gpsEnabled
                    ) {
                        mode = runMode
                        configuration.mode = runMode
                    }
                }
            }

            modeSpecificControls
        }
    }

    @ViewBuilder
    private var modeSpecificControls: some View {
        switch mode {
        case .distance:
            distanceControls
        case .time:
            timeControls
        case .lap:
            lapControls
        case .hiit, .fartlek:
            EmptyView()
        }
    }

    private var distanceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Target Distance")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CadenceTheme.mutedText)

            HStack(spacing: 8) {
                DistancePresetButton(label: "3 mi", meters: 4828, configuration: $configuration)
                DistancePresetButton(label: "5K", meters: 5000, configuration: $configuration)
                DistancePresetButton(label: "10K", meters: 10000, configuration: $configuration)
            }

            if let meters = configuration.targetDistanceMeters {
                Text(String(format: "Selected: %.2f mi", meters / 1609.34))
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.gold)
            }
        }
        .cadenceCard()
    }

    private var timeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Target Duration")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CadenceTheme.mutedText)

            HStack(spacing: 8) {
                DurationPresetButton(label: "20 min", seconds: 1200, configuration: $configuration)
                DurationPresetButton(label: "30 min", seconds: 1800, configuration: $configuration)
                DurationPresetButton(label: "45 min", seconds: 2700, configuration: $configuration)
            }
        }
        .cadenceCard()
    }

    private var lapControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Lap Detection")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CadenceTheme.mutedText)

            Picker("Lap Detection", selection: $configuration.lapDetection) {
                ForEach(LapDetection.allCases) { detection in
                    Text(detection.displayName).tag(detection)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!configuration.gpsEnabled)
            .onChange(of: configuration.gpsEnabled) { _, enabled in
                if !enabled {
                    configuration.lapDetection = .manualButton
                }
            }

            if !configuration.gpsEnabled {
                Text("GPS off — manual lap button only")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.gold)
            }
        }
        .cadenceCard()
    }
}

struct RunModeCard: View {
    let runMode: RunMode
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: runMode.systemImage)
                    .font(.title2)
                    .foregroundStyle(isSelected ? CadenceTheme.tint : CadenceTheme.gold)

                Text(runMode.displayName)
                    .font(.headline)
                    .foregroundStyle(.white)

                Text(runMode.subtitle)
                    .font(.caption2)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                } else {
                    Color.clear
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? CadenceTheme.tint : Color.white.opacity(0.08), lineWidth: isSelected ? 2 : 1)
            )
            .opacity(isDisabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

struct DistancePresetButton: View {
    let label: String
    let meters: Double
    @Binding var configuration: RunConfiguration

    var body: some View {
        Button(label) {
            configuration.targetDistanceMeters = meters
        }
        .buttonStyle(CadenceSecondaryButtonStyle())
    }
}

struct DurationPresetButton: View {
    let label: String
    let seconds: TimeInterval
    @Binding var configuration: RunConfiguration

    var body: some View {
        Button(label) {
            configuration.targetDurationSeconds = seconds
        }
        .buttonStyle(CadenceSecondaryButtonStyle())
    }
}