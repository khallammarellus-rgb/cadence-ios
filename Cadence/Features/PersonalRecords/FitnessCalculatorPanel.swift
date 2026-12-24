import SwiftUI

struct FitnessCalculatorPanel: View {
    let profile: UserProfile
    let onDismiss: () -> Void

    @State private var testType: FitnessTestType
    @State private var entry = FitnessEntry()

    init(profile: UserProfile, onDismiss: @escaping () -> Void) {
        self.profile = profile
        self.onDismiss = onDismiss
        _testType = State(initialValue: ServiceFitnessTestCatalog.defaultTest(for: profile.serviceBranch).logType)
    }

    private var tests: [ServiceFitnessTestID] {
        ServiceFitnessTestCatalog.tests(for: profile.serviceBranch)
    }

    private var specialtyTests: [ServiceFitnessTestID] {
        ServiceFitnessTestCatalog.specialtyTests(for: profile.serviceBranch)
    }

    private var result: FitnessTestResult { entry.result(testType, profile: profile) }

    var body: some View {
        SlideUpPanel(
            title: "\(ServiceFitnessTestCatalog.sectionTitle(for: profile.serviceBranch)) Calculator",
            subtitle: nil,
            onBack: onDismiss
        ) {
            ScrollView {
                VStack(spacing: 16) {
                    if tests.count > 1 {
                        Picker("Test", selection: $testType) {
                            ForEach(tests) { test in
                                Text(test.shortName).tag(test.logType)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 24)
                    }

                    if !specialtyTests.isEmpty {
                        specialtyMenu
                    }

                    FitnessEntryInputs(testType: testType, heightCm: profile.heightCm, entry: $entry)

                    scoreCard
                }
                .padding(.bottom, 24)
            }
        }
        .onAppear { entry.seedEventValues(testType, profile: profile) }
        .onChange(of: testType) { _, newType in entry.seedEventValues(newType, profile: profile) }
    }

    /// Specialty selection / screening tests (MARSOC, SEAL PST, PJ IFT…).
    private var specialtyMenu: some View {
        Menu {
            ForEach(specialtyTests) { test in
                Button(test.fullName) { testType = test.logType }
            }
        } label: {
            HStack {
                Text(testType.serviceTest.isSpecialty ? testType.serviceTest.fullName : "Specialty tests")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
            }
            .foregroundStyle(.white)
            .padding(12)
            .cadenceCard()
        }
        .padding(.horizontal, 24)
    }

    private var scoreCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Estimated Score")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Text("\(result.totalScore)")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
            }
            Text(result.rating)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CadenceTheme.gold)
            ForEach(result.eventScores.sorted(by: { $0.key < $1.key }), id: \.key) { event, score in
                HStack {
                    Text(event).foregroundStyle(CadenceTheme.mutedText)
                    Spacer()
                    Text("\(score)").foregroundStyle(.white)
                }
                .font(.caption)
            }
        }
        .padding(14)
        .cadenceCard()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 24)
    }
}
