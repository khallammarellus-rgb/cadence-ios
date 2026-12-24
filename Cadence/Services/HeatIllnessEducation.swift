import SwiftUI

/// Individual-facing **educational** heat / strain awareness content.
/// Explicitly **not** a diagnosis or clinical assessment — pattern-triggered FYI only.
enum HeatIllnessEducation {

    /// When to surface the full Signs & Symptoms panel: high heat strain for this runner today,
    /// a sustained overtraining pattern (rhabdo-type muscle injury is on the panel), or a check-in
    /// answer that needs care today.
    static func shouldShowSignsAndSymptoms(
        tier: CombinedStrainTier?,
        heatLevel: HeatHorizonLevel,
        symptoms: Set<CheckInSymptom> = []
    ) -> Bool {
        heatLevel == .high || tier == .safety || symptoms.contains { $0.severity >= .urgent }
    }

    /// Short check-in tips by heat level and pattern — never names a diagnosis as "you have X".
    static func checkInTips(tier: CombinedStrainTier?, heatLevel: HeatHorizonLevel) -> [String] {
        var tips: [String] = []
        switch heatLevel {
        case .clear:
            break
        case .headsUp:
            tips.append("Build heat runs up over 10 to 14 days: shorter and easier at first.")
            tips.append("Drink before you're thirsty and replace electrolytes on long or sweaty runs.")
        case .strain:
            tips.append("Cool down in shade, drink, and replace electrolytes.")
            tips.append("Keep the next hot run easy and shorter.")
        case .high:
            tips.append("Stop and cool down if you feel dizzy, sick or confused.")
            tips.append("Don't run hard in the heat again until you feel fully normal.")
            tips.append("Check in with a corpsman, medic, or medical professional if symptoms appear.")
        }
        switch tier {
        case .performance?:
            tips.append("Refuel after hard days and check whether sleep or schedule needs a lighter day.")
        case .rest?, .watch?:
            tips.append("Plan a lighter day or two and protect your sleep.")
        case .safety?:
            tips.append("Ease off for a few days: lighter runs, more sleep, fluids and food.")
            tips.append("Seek care for severe muscle pain or swelling, or dark urine, after hard training.")
        case .normal?, nil:
            break
        }
        return tips
    }
}

// MARK: - Individual S&S panel

struct HeatIllnessEducationPanel: View {
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Educational: warning signs to know", systemImage: "cross.case.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CadenceTheme.danger)

            Text("This is general training information — not a diagnosis that you have any of these conditions. If you are worried about yourself or someone else, seek medical care.")
                .font(.caption2)
                .foregroundStyle(CadenceTheme.mutedText)

            if !compact {
                symptomBlock(
                    title: "Heat exhaustion (examples)",
                    points: [
                        "Heavy sweating, weakness, dizziness, headache, or nausea",
                        "Cool, clammy skin; muscle cramps; rapid pulse",
                        "Response: stop activity, cool down, hydrate; get help if it worsens"
                    ]
                )
                symptomBlock(
                    title: "Heat stroke (examples — emergency)",
                    points: [
                        "Confusion, collapse, hot skin (may be dry or wet), very high body temp",
                        "Chills or vomiting; still sweating doesn't rule it out; can be life-threatening",
                        "Response: call 911 or a medic; cool fast with ice or cold water; do not leave alone"
                    ]
                )
                symptomBlock(
                    title: "Exertional rhabdomyolysis (examples)",
                    points: [
                        "Severe muscle pain/swelling after extreme effort; dark “cola” urine",
                        "Extreme weakness or inability to continue normal activity",
                        "Response: seek medical evaluation promptly — do not “push through”"
                    ]
                )
                symptomBlock(
                    title: "Other serious heat-related concerns",
                    points: [
                        "Fainting, persistent vomiting, chest pain, or altered mental status",
                        "Any sudden change that feels wrong after hard training in heat",
                        "When in doubt, stop and get a professional assessment"
                    ]
                )
            } else {
                Text("Tap for full signs & symptoms of heat exhaustion, heat stroke, rhabdo-type muscle injury, and when to get help — for awareness only.")
                    .font(.caption2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(CadenceTheme.danger.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(CadenceTheme.danger.opacity(0.35), lineWidth: 1)
        )
    }

    private func symptomBlock(title: String, points: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(CadenceTheme.primaryText)
            ForEach(points, id: \.self) { p in
                Text("· \(p)")
                    .font(.caption2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
        }
    }
}

struct HeatIllnessEducationSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                HeatIllnessEducationPanel(compact: false)
                    .padding()
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Warning Signs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(CadenceTheme.gold)
                }
            }
        }
    }
}
