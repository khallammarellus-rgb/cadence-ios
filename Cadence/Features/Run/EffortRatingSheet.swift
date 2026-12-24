import SwiftData
import SwiftUI

/// Post-workout **Exertion** log (injury-prevention / load awareness).
struct EffortRatingSheet: View {
    let session: RunSession
    /// Live weather when available; nil → calculator uses control climate (75°F / 50%).
    var feelsLikeF: Double? = nil
    var humidity: Int? = nil
    /// Apple Weather UV index and daylight (heat horizon: sun outside the runner's habit).
    var uvIndex: Int? = nil
    var isDaylight: Bool? = nil
    /// True when WeatherKit has returned a reading this session.
    var hasWeatherReading: Bool = false
    /// Optional label: "Apple Weather".
    var weatherSource: String? = nil
    /// Weather when the run started; the log keeps a pre-run heat reading (tracked, not shown).
    var preRunWeather: ExertionWeather? = nil
    let onFinished: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @Query(RunSession.summariesNewestFirst) private var allSessions: [RunSession]
    @State private var effortGiven = 3
    @State private var shortnessOfBreath = 3
    @State private var muscleFatigue = 3
    /// The runner's history, replayed once per sheet; rating changes re-evaluate only this run.
    @State private var memory: ExertionMemory?
    @State private var baseRecord: ExertionRunRecord?
    @State private var evaluation: ExertionEvaluation?
    /// HRV and sleep before this run, when the runner's tracker writes them (RecoverySignals).
    @State private var recovery = RecoveryContext.none
    @State private var showHeatEducation = false
    /// Training counts fully; Recovery scores but is excluded from personal baseline & drift.
    @State private var isRecoverySession = false
    @State private var countTowardHistory = true
    @State private var showExcludeConfirm = false
    /// Symptom check-in: a second step after Submit, only when the log warrants it.
    @State private var checkInReason: CheckInReason?
    @State private var showingCheckIn = false
    @State private var symptoms: Set<CheckInSymptom> = []
    @State private var noneOfThese = false
    @State private var checkInSkipped = false

    private var profile: UserProfile? {
        profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
    }

    private var driftUserKey: String {
        profile?.id.uuidString ?? "default"
    }

    private var exertionProfile: ExertionProfile { ExertionHistory.profile(profile) }

    private var weather: ExertionWeather {
        ExertionWeather(
            feelsLikeF: effectiveFeelsLikeF,
            uvIndex: hasWeatherReading ? uvIndex : nil,
            isDaylight: hasWeatherReading ? isDaylight : nil
        )
    }

    /// Only pass real weather into the calculator when we have a reading.
    private var effectiveFeelsLikeF: Double? {
        hasWeatherReading ? feelsLikeF : nil
    }

    private var effectiveHumidity: Int? {
        hasWeatherReading ? humidity : nil
    }

    private static let checkInResponseID = "checkInResponse"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if showingCheckIn {
                                checkInContent
                            } else {
                                ratingsContent
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 16)
                        .padding(.bottom, 8)
                    }
                    // A new or more serious answer brings its advice (and Call 911) into view.
                    .onChange(of: ExertionCheckIn.response(for: symptoms)?.severity) { old, new in
                        guard let new, new != old else { return }
                        withAnimation { proxy.scrollTo(Self.checkInResponseID, anchor: .bottom) }
                    }
                }

                // Sticky footer so Submit is always tappable above the home indicator.
                VStack(spacing: 10) {
                    Button {
                        submitTapped()
                    } label: {
                        Text(showingCheckIn ? "Submit" : (countTowardHistory ? "Submit Exertion" : "Continue Without Logging"))
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 50)
                    }
                    .buttonStyle(CadencePrimaryButtonStyle())
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .background(
                    CadenceTheme.backgroundGradient
                        .ignoresSafeArea(edges: .bottom)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: -4)
                )
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showingCheckIn {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back") {
                            // Changed ratings may no longer warrant the check-in: Submit decides again.
                            checkInReason = nil
                            withAnimation { showingCheckIn = false }
                        }
                            .font(.body.weight(.semibold))
                            .foregroundStyle(CadenceTheme.mutedText)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // On the check-in step, Skip still saves the log, just without answers.
                    Button("Skip") {
                        if showingCheckIn {
                            saveAndFinish(skippingCheckIn: true)
                        } else {
                            onFinished()
                        }
                    }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CadenceTheme.mutedText)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        // Prefer nearly full height so the survey is usable; allow drag to full large.
        .presentationDetents([.fraction(0.92), .large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)
        .sheet(isPresented: $showHeatEducation) {
            HeatIllnessEducationSheet()
        }
        .confirmationDialog(
            "This workout will not be logged in exertion history",
            isPresented: $showExcludeConfirm,
            titleVisibility: .visible
        ) {
            Button("Continue without logging", role: .destructive) {
                CadenceHaptics.skip()
                // Clear any prior rating; leave session without exertion log.
                session.effortRatingJSON = nil
                try? modelContext.save()
                onFinished()
            }
            Button("Go back and log it", role: .cancel) {
                countTowardHistory = true
            }
        } message: {
            Text("Your ratings and patterns will not include this session. You can still open run analysis.")
        }
        .onAppear { refresh() }
        .task {
            recovery = await HealthKitWorkoutService.shared.recoveryContext(before: session.startedAt)
            refresh()
        }
        .onChange(of: effortGiven) { _, _ in refresh() }
        .onChange(of: shortnessOfBreath) { _, _ in refresh() }
        .onChange(of: muscleFatigue) { _, _ in refresh() }
        .onChange(of: isRecoverySession) { _, _ in refresh() }
        .onChange(of: countTowardHistory) { _, _ in refresh() }
        .onChange(of: feelsLikeF) { _, _ in refresh() }
        .onChange(of: hasWeatherReading) { _, _ in refresh() }
    }

    @ViewBuilder
    private var ratingsContent: some View {
        Text("Exertion Log")
            .font(.cadencePageTitle)
            .foregroundStyle(CadenceTheme.primaryText)

        sessionPurposeSection

        scaleRow("Exertion you gave", value: $effortGiven, low: "Easy", high: "Max")
        scaleRow("Shortness of Breath", value: $shortnessOfBreath, low: "Conversational", high: "Wheezing")
        scaleRow("Muscle Fatigue", value: $muscleFatigue, low: "No Fatigue", high: "Cramping")

        if let e = evaluation {
            scoreCard(e)
                .padding(.top, 4)
                .padding(.bottom, 12)
        }
    }

    // MARK: Check-in

    @ViewBuilder
    private var checkInContent: some View {
        Text("Check-in")
            .font(.cadencePageTitle)
            .foregroundStyle(CadenceTheme.primaryText)

        Text("Any of these during or after the run?")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CadenceTheme.primaryText)

        ChipFlowLayout(spacing: 8) {
            ForEach(CheckInSymptom.allCases) { symptom in
                CadenceChip(title: symptom.label, isSelected: symptoms.contains(symptom)) {
                    toggle(symptom)
                }
            }
            CadenceChip(title: "None of these", isSelected: noneOfThese) {
                symptoms.removeAll()
                noneOfThese.toggle()
            }
        }

        if let response = ExertionCheckIn.response(for: symptoms) {
            checkInResponseCard(response)
                .id(Self.checkInResponseID)
        }
    }

    private func toggle(_ symptom: CheckInSymptom) {
        if symptoms.contains(symptom) {
            symptoms.remove(symptom)
        } else {
            symptoms.insert(symptom)
            noneOfThese = false
        }
    }

    private func checkInResponseCard(_ response: CheckInResponse) -> some View {
        let tint = response.severity == .warning ? CadenceTheme.gold : CadenceTheme.danger
        return VStack(alignment: .leading, spacing: 10) {
            Text(response.title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
            Text(response.text)
                .font(.footnote)
                .foregroundStyle(CadenceTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            if response.offersEmergencyCall {
                Button {
                    EmergencyDialer.openPhoneDialer()
                } label: {
                    Label("Call 911", systemImage: "phone.fill")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(CadenceTheme.danger)
            }
            if response.severity >= .urgent {
                Button {
                    showHeatEducation = true
                } label: {
                    Text("Warning signs")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CadenceTheme.danger)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tint.opacity(0.35), lineWidth: 1)
        )
    }

    private func submitTapped() {
        guard countTowardHistory else {
            showExcludeConfirm = true
            return
        }
        if showingCheckIn {
            saveAndFinish()
            return
        }
        refresh()
        if let reason = evaluation?.checkIn {
            checkInReason = reason
            withAnimation { showingCheckIn = true }
        } else {
            saveAndFinish()
        }
    }

    // MARK: Score card

    private func scoreCard(_ e: ExertionEvaluation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.0f", e.score.score))
                    .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(exertionColor(score: e.score.score))
                Text("/\(Int(ExertionScoreCalculator.displayTotal))")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(CadenceTheme.mutedText)
                ExertionInfoButton()
                Spacer()
            }
            Text("Today")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(CadenceTheme.mutedText)

            weatherContextRow(e)

            baselineRows(e)

            HStack {
                Text("Avg Heart Rate")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
                Spacer()
                if let bpm = e.score.averageHeartRateBPM {
                    Text("\(bpm) BPM")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(CadenceTheme.tint)
                } else if e.heartRateSource != .measured {
                    Text("est.")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }
            heatHorizonBlock(e)
            patternBlock(e)
            checkInBlock(e)
        }
    }

    @ViewBuilder
    private func baselineRows(_ e: ExertionEvaluation) -> some View {
        baselineRow(
            title: ExertionCopy.yourBaselineTitle,
            valueText: e.personalBaseline.map { String(format: "%.0f", $0) } ?? "Not enough data yet"
        )
        baselineRow(
            title: ExertionCopy.standardBaselineTitle,
            valueText: String(format: "%.0f", e.score.objectiveBaseline)
        )
        baselineRow(
            title: ExertionCopy.efficiencyTitle,
            valueText: ExertionScoreCalculator.objectiveEfficiencyLabel(residual: e.score.objectiveResidual)
        )
        if let comparisonCopy = baselineComparisonCopy(e) {
            Text(comparisonCopy)
                .font(.caption2.weight(.medium))
                .foregroundStyle(CadenceTheme.primaryText)
        }
    }

    // MARK: Heat horizon and pattern

    @ViewBuilder
    private func heatHorizonBlock(_ e: ExertionEvaluation) -> some View {
        if e.heat.level >= .headsUp {
            VStack(alignment: .leading, spacing: 4) {
                Text("Heat: \(e.heat.level.label)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(heatColor(e.heat.level))
                if !e.heat.factors.isEmpty {
                    Text(e.heat.factorLine)
                        .font(.caption2)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
                if let note = e.heat.note {
                    Text(note)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(CadenceTheme.primaryText)
                }
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private func patternBlock(_ e: ExertionEvaluation) -> some View {
        if countTowardHistory {
            VStack(alignment: .leading, spacing: 4) {
                if let tier = e.tier, tier != .normal {
                    Text("Pattern: \(CompoundingStrainEngine.shortLabel(for: tier))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(strainTierColor(tier))
                } else if e.tier == nil && !isRecoverySession {
                    Text("Pattern: Learning your normal · \(e.learningRunsDone) of \(e.learningRunsNeeded)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CadenceTheme.mutedText)
                }
                let notes = [e.patternNote, e.recoveryNote].compactMap { $0 }
                if !notes.isEmpty {
                    Text(notes.joined(separator: " "))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(CadenceTheme.primaryText)
                }
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private func checkInBlock(_ e: ExertionEvaluation) -> some View {
        let tips = HeatIllnessEducation.checkInTips(tier: e.tier, heatLevel: e.heat.level)
        if !tips.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Check-ins")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
                ForEach(tips, id: \.self) { tip in
                    Text("· \(tip)")
                        .font(.caption2)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }
            .padding(.top, 4)
        }
        if HeatIllnessEducation.shouldShowSignsAndSymptoms(tier: e.tier, heatLevel: e.heat.level) {
            Button {
                showHeatEducation = true
            } label: {
                HeatIllnessEducationPanel(compact: true)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
    }

    private func strainTierColor(_ tier: CombinedStrainTier) -> Color {
        switch tier {
        case .normal: CadenceTheme.mutedText
        case .performance: CadenceTheme.gold
        case .rest, .watch: Color.orange
        case .safety: CadenceTheme.danger
        }
    }

    private func heatColor(_ level: HeatHorizonLevel) -> Color {
        switch level {
        case .clear: CadenceTheme.mutedText
        case .headsUp: CadenceTheme.gold
        case .strain: Color.orange
        case .high: CadenceTheme.danger
        }
    }

    @ViewBuilder
    private var sessionPurposeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Session purpose")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CadenceTheme.primaryText)
            Picker("Session purpose", selection: $isRecoverySession) {
                Text("Training").tag(false)
                Text("Recovery").tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: isRecoverySession) { _, recovery in
                if recovery {
                    // Recovery still scores but is auto-excluded from trend by default.
                    countTowardHistory = true
                }
            }

            Toggle(isOn: $countTowardHistory) {
                Text("Count in exertion history")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CadenceTheme.primaryText)
            }
            .tint(CadenceTheme.borderAccent)
        }
        .padding(.bottom, 4)
    }

    // MARK: Model

    /// Replays the runner's history once; later calls only re-evaluate this run.
    private func loadModelIfNeeded() {
        guard memory == nil else { return }
        let records = ExertionHistory.records(from: Array(allSessions), excluding: session.id, ownerID: profile?.id)
        memory = ExertionPipeline.replay(records, profile: exertionProfile)
        baseRecord = ExertionRunRecord(session: session, rating: nil, includeDrift: true)
    }

    /// This run with the ratings, purpose and weather currently on the sheet.
    private func currentRecord() -> ExertionRunRecord? {
        guard var record = baseRecord else { return nil }
        record.effort = effortGiven
        record.breath = shortnessOfBreath
        record.fatigue = muscleFatigue
        record.isRecovery = isRecoverySession
        record.feelsLikeF = weather.feelsLikeF
        record.uvIndex = weather.uvIndex
        record.isDaylight = weather.isDaylight
        record.hrvLow = recovery.hrvLow
        record.sleepShort = recovery.sleepShort
        if checkInReason != nil {
            record.checkInShown = true
            record.symptoms = checkInSkipped ? nil : symptoms
        }
        return record
    }

    private func refresh() {
        loadModelIfNeeded()
        guard let memory, let record = currentRecord() else { return }
        evaluation = ExertionPipeline.evaluate(record, memory: memory, profile: exertionProfile)
    }

    @ViewBuilder
    private func weatherContextRow(_ e: ExertionEvaluation) -> some View {
        if hasWeatherReading, let feels = feelsLikeF {
            let hum = humidity ?? 50
            let flag = HeatFlagCondition.from(feelsLikeFahrenheit: feels)
            HStack(spacing: 6) {
                Image(systemName: "thermometer.medium")
                    .font(.caption2)
                    .foregroundStyle(flag.color)
                Text(weatherLine(feels: feels, humidity: hum, flag: flag))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
                Spacer(minLength: 0)
                if e.score.heatMultiplier > 1.01 {
                    Text(String(format: "×%.2f heat", e.score.heatMultiplier))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(flag.color)
                }
            }
        }
    }

    private func exertionColor(score: Double) -> Color {
        let t = min(1, max(0, score / ExertionScoreCalculator.displayTotal))
        return Color(
            red: 0.25 + t * (0.86 - 0.25),
            green: 0.72 + t * (0.15 - 0.72),
            blue: 0.38 + t * (0.15 - 0.38)
        )
    }

    private func scaleRow(_ title: String, value: Binding<Int>, low: String, high: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(exertionColor(score: Double(value.wrappedValue) / 5.0 * ExertionScoreCalculator.displayTotal))
            Picker(title, selection: value) {
                ForEach(1...5, id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .frame(minHeight: 44)
            HStack {
                Text(low).font(.caption2).foregroundStyle(CadenceTheme.mutedText)
                Spacer()
                Text(high).font(.caption2).foregroundStyle(CadenceTheme.mutedText)
            }
        }
    }

    private func baselineRow(title: String, valueText: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
            Spacer()
            Text(valueText)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(CadenceTheme.primaryText)
        }
    }

    private func weatherLine(feels: Double, humidity: Int, flag: HeatFlagCondition) -> String {
        var line = "Feels \(Int(feels.rounded()))°F · Humidity \(humidity)% · Flag \(flag.displayName)"
        if let uv = uvIndex {
            line += " · UV \(uv)"
        }
        if let source = weatherSource, !source.isEmpty {
            line += " · \(source)"
        }
        return line
    }

    /// Plain-language compare Today vs Personal / Objective.
    private func baselineComparisonCopy(_ e: ExertionEvaluation) -> String? {
        let today = e.score.score
        let objective = e.score.objectiveBaseline
        let aboveObj = today > objective + 1
        let belowObj = today < objective - 1
        if let personal = e.personalBaseline {
            let abovePer = today > personal + 1
            let belowPer = today < personal - 1
            if aboveObj && abovePer {
                return "Above your normal and above the institutional standard for your bracket."
            }
            if aboveObj && !abovePer {
                return "Above the standard for fit, acclimated servicemembers in your bracket — early or lighter days for your own trend."
            }
            if belowObj && abovePer {
                return "A strong day for you personally, though below the bracket objective standard."
            }
            if belowObj && belowPer {
                return "Below both your personal trend and the bracket objective — easy/recovery day, or leave room to build."
            }
            return nil
        }
        if aboveObj {
            return "Above the standard fit-and-acclimated servicemembers in your bracket typically show — early days for your own trend."
        }
        if belowObj {
            return "Below the bracket objective standard — normal for easy days; keep logging to build your personal baseline."
        }
        return "Near the institutional objective for your age and sex bracket."
    }

    private func saveAndFinish(skippingCheckIn: Bool = false) {
        checkInSkipped = skippingCheckIn
        refresh()
        guard let e = evaluation, let record = currentRecord(), var memory else {
            onFinished()
            return
        }
        let counts = countTowardHistory
        let recovery = isRecoverySession
        // Conditions and recent days only, as they stood before this run (tracked, not shown).
        let start = preRunWeather ?? weather
        let preRun = ExertionPipeline.preRunHeat(
            memory: memory, date: session.startedAt,
            feelsLikeF: start.feelsLikeF, uvIndex: start.uvIndex, isDaylight: start.isDaylight
        )
        if counts {
            ExertionPipeline.commit(e, run: record, to: &memory)
            CompoundingStrainEngine.saveModel(ExertionPipeline.driftSnapshot(memory), userKey: driftUserKey)
        }

        // Ensure session is attributed for org analytics
        if session.ownerUserID == nil {
            session.ownerUserID = profile?.id
        }
        var log = savedLog(e, counts: counts, recovery: recovery)
        log.checkInReason = checkInReason?.rawValue
        log.symptoms = checkInReason == nil || checkInSkipped ? nil : symptoms.map(\.rawValue).sorted()
        log.preRunHeatLevel = preRun.level.rawValue
        log.preRunHeatFactors = preRun.factors.map(\.rawValue)
        log.preRunFeelsLikeF = start.feelsLikeF
        log.peakHeartRateBPM = record.peakHeartRateBPM
        log.workDensity = record.workDensity
        log.recoveryHRVLow = record.hrvLow
        log.recoverySleepShort = record.sleepShort
        session.effortRatingJSON = RunSession.encodeJSON(log)
        try? modelContext.save()
        // Re-upload summary with exertion/strain fields when authenticated.
        RunSummaryUploader.shared.uploadIfPossible(session)
        onFinished()
    }

    private func savedLog(_ e: ExertionEvaluation, counts: Bool, recovery: Bool) -> EffortRatingInputs {
        let measured = e.heartRateSource == .measured
        let note = e.patternNote ?? (recovery ? ExertionCopy.recoveryPlainLanguage : nil)
        return EffortRatingInputs(
            effortGiven: effortGiven,
            shortnessOfBreath: shortnessOfBreath,
            muscleFatigue: muscleFatigue,
            computedScore: e.score.score,
            // Only a measured average is stored, so later fill-ins never feed on estimates.
            averageHeartRateBPM: measured ? e.score.averageHeartRateBPM : nil,
            hrIntensityFraction: e.score.hrIntensityFraction,
            feelsLikeF: effectiveFeelsLikeF,
            humidity: effectiveHumidity,
            objectiveBaseline: e.score.objectiveBaseline,
            personalBaseline: counts && !recovery ? e.personalBaseline : nil,
            costIndex: e.score.costIndex,
            outputIndex: e.score.outputIndex,
            heatMultiplier: e.score.heatMultiplier,
            costResidual: e.strain.inTrackA ? (e.strain.residual * 10).rounded() / 10 : nil,
            strainTierRaw: counts ? e.tier?.rawValue : nil,
            strainPlainLanguage: counts ? note : nil,
            objectiveResidual: e.score.objectiveResidual,
            objectiveEfficiencyIndex: e.score.objectiveEfficiencyIndex,
            isRecoverySession: recovery,
            countsTowardExertionHistory: counts,
            uvIndex: weather.uvIndex,
            isDaylight: weather.isDaylight,
            heartRateMeasured: measured,
            heatHorizonLevel: e.heat.level.rawValue,
            heatHorizonFactors: e.heat.factors.map(\.rawValue),
            heatPlainLanguage: e.heat.note,
            overtrainingPatternRaw: counts ? e.pattern?.rawValue : nil,
            easyRunFeltHard: e.easyRunFeltHard,
            unusualEffort: e.unusualEffort,
            modelVersion: 2
        )
    }
}

/// Wraps chips onto as many lines as they need.
private struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
