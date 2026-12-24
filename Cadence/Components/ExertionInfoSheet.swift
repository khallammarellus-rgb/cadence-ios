import SwiftUI

// MARK: - About Exertion (shared ⓘ sheet)
//
// One explanation of the Exertion model, opened from the ⓘ beside every exertion score so
// everyone reads the same thing. Weights and thresholds come from ExertionScoreCalculator,
// so the copy can't drift from the scoring code. Plain language only — no CUSUM / z / EWMA.

/// ⓘ that opens About Exertion. Place it beside an exertion score or heading, never inside
/// another Button (the outer button would swallow the tap).
struct ExertionInfoButton: View {
    /// True beside a header laid on the shared map rather than in a card.
    var overMap = false
    @State private var showInfo = false

    var body: some View {
        Button {
            showInfo = true
        } label: {
            Image(systemName: "info.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CadenceLightSkin.labelColor(overMap: overMap))
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About Exertion")
        .sheet(isPresented: $showInfo) {
            NavigationStack {
                ExertionInfoSheet()
                    .navigationTitle("About Exertion")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showInfo = false }
                                .foregroundStyle(CadenceTheme.gold)
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

struct ExertionInfoSheet: View {
    private typealias Calc = ExertionScoreCalculator

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Your Exertion Rating is one 0–100 rating for how much a workout took out of you. It's a training tool, not medical advice.")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .fixedSize(horizontal: false, vertical: true)

                purposeSection
                measurementSection
                readingSection
                metricsSection
            }
            .padding(20)
        }
        .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
    }

    // MARK: Sections

    private var purposeSection: some View {
        section("What it's for") {
            item(
                "Exertion analysis",
                "One number for how hard each session was. Compare it with your normal and with the standard for your age and sex, and follow it over time."
            )
            item(
                "Heat",
                "Each run is checked against the heat you're used to and adapted to, when you usually run, how your body handled it, and the last few days. Heads-up, Strain and High show how close you may be getting to a heat illness. One hard hot run is enough to raise it."
            )
            item(
                "Training load",
                "Cadence compares what each run cost you (how it felt and your heart rate) with what you got out of it (pace and distance), against your own earlier runs in similar conditions. When the same work keeps costing more, or lighter runs stop feeling lighter, it shows Watch and then Risk so you can ease off before it becomes an injury."
            )
        }
    }

    private var measurementSection: some View {
        let w = Calc.measuredHRWeights
        let est = Calc.estimatedHRWeights
        let temp = Int(Calc.objectiveReferenceFeelsLikeF.rounded())
        let humidity = Calc.objectiveReferenceHumidity

        return section("How it's measured") {
            item(
                "Your log",
                "After each workout, rate the exertion you gave, shortness of breath, and muscle fatigue from 1 to 5. Mark easy days as Recovery so they don't skew your baseline."
            )
            VStack(alignment: .leading, spacing: 8) {
                itemTitle("The blend")
                weightRow("How it felt", "Your three ratings", w.subjective)
                weightRow("Heart rate", "Where you worked between resting and max", w.heartRate)
                weightRow("Pace", "Compared with your usual pace", w.pace)
                weightRow("Distance", "Compared with your usual distance", w.distance)
                weightRow("Work density", "Time working vs resting in intervals", w.work)
                weightRow("Heat", "Feels-like temperature, which includes humidity", w.heat)
                paragraph(
                    "Without heart-rate data, heart rate is estimated (marked est.) and counts \(percent(est.heartRate)); how it felt rises to \(percent(est.subjective)) and pace to \(percent(est.pace)). Until you have three runs, pace and distance count as usual. Heat also scales the whole rating up."
                )
            }
            item(
                "Where the data comes from",
                "Heart rate, resting heart rate, active energy, and VO₂ max come from Apple Health, including Apple Watch and apps like Whoop or Oura that write to Health. Weather (feels-like temperature, UV index and daylight) comes from Apple Weather; without it, Cadence uses \(temp)°F and \(humidity)% humidity. When something is missing, Cadence uses averages from your recent logs, then averages for your age and sex."
            )
        }
    }

    private var readingSection: some View {
        section("Reading your rating") {
            item(
                ExertionCopy.todayScoreTitle,
                "Higher means the workout took more out of you. High isn't bad and low isn't good: a hard interval day should rate high and a recovery jog low. What matters is how it compares with your baselines and with what you planned."
            )
            item(
                ExertionCopy.yourBaselineTitle,
                "Your normal: the middle rating of your last \(Calc.personalBaselineWindow) training logs. It appears after \(Calc.personalBaselineMinSessions) logs. Recovery sessions and workouts you leave out of history don't count."
            )
            item(
                ExertionCopy.standardBaselineTitle,
                "What fit, acclimated servicemembers in your age and sex bracket rate on a hard standard session. "
                    + ExertionCopy.standardBaselineTooltip(for: ServiceBranchStore.current)
            )
            item(
                "Comparing them",
                "Above both baselines: a hard day by any measure. Below both: an easy or recovery day. In between: compare it with what you planned for the day."
            )
        }
    }

    private var metricsSection: some View {
        return section("The metrics") {
            item("Exertion you gave · Shortness of breath · Muscle fatigue", "Your 1–5 ratings after the workout.")
            item("Avg heart rate", "Average for the workout. “est.” means Health had no reading, so it was estimated.")
            item("Feels · Humidity · Flag", "The weather during the workout and its heat flag. A tag like ×1.12 heat shows how much the heat raised the rating.")
            item(
                ExertionCopy.efficiencyTitle,
                "What the session cost you (how it felt and your heart rate) compared with what the standard session costs. Higher cost means you paid more for the work; lower cost means less. Most meaningful on hard days, since easy days often look costly for normal reasons."
            )
            item(
                "Heat",
                "Heads-up: conditions beyond what you're used to or adapted to, such as hotter than usual, not heat-adapted yet, sun you don't usually run in, a longer or faster run than usual, or dangerous heat. Strain: your body worked harder than usual in that heat. High: strain on top of those conditions or recent hot days, or three strained hot runs in a row. High opens the warning signs. Your organizers see this level only if you turn on Share heat alerts with my organizers in Profile, and never your check-in answers, ratings or heart rate."
            )
            item(
                "Check-in",
                "Asked only after a run that was much harder than your normal, or after several harder-than-usual runs that haven't eased. Warning signs like dizziness or a headache raise your heat level. Emergency signs like confusion or passing out make it High in any weather and show what to do right away."
            )
            item(
                "Pattern",
                "Looks across runs, not just today, and only at runs in conditions you're used to. Learning your normal: your first \(StrainSettings.standard.provisionalSessions) runs. Watch: effort has run higher than usual for similar work several runs in a row, lighter runs haven't felt lighter, or two easy runs in two weeks felt much harder than usual. Risk: that has held. Lower output: pace and distance below your usual with normal effort. Patterns suggest rest, fluids, or a check-in; they never diagnose anything."
            )
            item("Session purpose", "Training or Recovery. Recovery still gets a rating but stays out of your baseline and patterns, unless it felt much harder than your usual easy runs.")
            item("Count in exertion history", "Turn off to skip logging this workout.")
            item("Average rating · Avg Rating", "The mean of your logged ratings for the period.")
            item("Latest", "Your most recent logged rating.")
        }
    }

    // MARK: Building blocks

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CadenceTheme.sectionLabel(title)
            content()
        }
    }

    private func item(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            itemTitle(title)
            paragraph(text)
        }
    }

    private func itemTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CadenceTheme.primaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(CadenceTheme.mutedText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func weightRow(_ name: String, _ detail: String, _ weight: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CadenceTheme.primaryText)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            Spacer(minLength: 8)
            Text(percent(weight))
                .font(.footnote.weight(.bold).monospacedDigit())
                .foregroundStyle(CadenceTheme.gold)
        }
    }

    private func percent(_ weight: Double) -> String {
        "\(Int((weight * 100).rounded()))%"
    }
}
