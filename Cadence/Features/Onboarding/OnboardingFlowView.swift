import SwiftUI
import SwiftData
import OSLog

struct OnboardingDraft {
    var serviceBranch: ServiceBranch = .marineCorps
    var userType: UserType = .civilian
    var firstName = ""
    var lastName = ""
    var birthYear = Calendar.current.component(.year, from: .now) - 25
    var heightCm: Double = 175
    var weightKg: Double = 77
    var gender: Gender = .male
    var recruiterInterest: RecruiterInterest = .maybeLater
    var username = ""
    var profileImageData: Data?
    var preferICloudSync = true
    var linkedSignInProvider: SignInProvider?
    var phoneNumber: String = ""
    var emailForLogin: String = ""
    /// Goals are optional — empty draft means nil goals (nothing assumed).
    var goals = GoalsDraft()
}

private enum OnboardingStep: Hashable {
    case serviceBranch
    case userType
    case health
    case profile
    case recruiter
    /// Optional: fitness baseline + goal type (was two separate steps).
    case goals
    case account
}

struct OnboardingFlowView: View {
    private static let log = Logger(subsystem: "com.cadence.app", category: "Onboarding")

    var onFinished: (() -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var notificationPreferences = NotificationPreferences.shared
    @ObservedObject private var notificationService = NotificationService.shared
    @ObservedObject private var authManager = AuthSessionManager.shared

    @State private var step: OnboardingStep = .serviceBranch
    @State private var draft = OnboardingDraft()
    @State private var accountErrorMessage: String?
    @State private var isSigningIn = false
    @State private var showRequiredHints = false
    @State private var healthConnected = false

    private var orderedSteps: [OnboardingStep] {
        // Health comes before Profile so the profile can be pre-filled from it.
        // Notifications are asked in context later (Profile / org join), not here.
        var steps: [OnboardingStep] = [.serviceBranch, .userType, .health, .profile]
        if draft.userType == .recruit {
            steps.append(.recruiter)
        }
        steps.append(contentsOf: [.goals, .account])
        return steps
    }

    private var stepIndex: Int {
        orderedSteps.firstIndex(of: step) ?? 0
    }

    private var totalSteps: Int {
        orderedSteps.count
    }

    var body: some View {
        NavigationStack {
        ZStack {
            // Cadence brand, not the branch skin: the chosen service's colors apply after setup.
            OnboardingTheme.charcoal
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Color.clear.frame(height: 52)
                progressHeader

                TabView(selection: $step) {
                    ServiceBranchStep(serviceBranch: Binding(
                        get: { draft.serviceBranch },
                        set: { branch in
                            // Update the global skin before the draft change triggers the remount,
                            // so every re-created view reads the new branch's colors.
                            ServiceBranchStore.current = branch
                            draft.serviceBranch = branch
                        }
                    ))
                        .tag(OnboardingStep.serviceBranch)

                    UserTypeStep(userType: $draft.userType)
                        .tag(OnboardingStep.userType)

                    HealthConnectStep { fill in
                        healthConnected = true
                        if let year = fill.birthYear { draft.birthYear = year }
                        if let female = fill.isFemale { draft.gender = female ? .female : .male }
                        if let height = fill.heightCm { draft.heightCm = height }
                        if let weight = fill.weightKg { draft.weightKg = weight }
                    }
                    .tag(OnboardingStep.health)

                    ProfileStep(
                        firstName: $draft.firstName,
                        lastName: $draft.lastName,
                        birthYear: $draft.birthYear,
                        heightCm: $draft.heightCm,
                        weightKg: $draft.weightKg,
                        gender: $draft.gender,
                        highlightRequired: showRequiredHints && step == .profile
                    )
                    .tag(OnboardingStep.profile)

                    if draft.userType == .recruit {
                        RecruiterStep(recruiterInterest: $draft.recruiterInterest)
                            .tag(OnboardingStep.recruiter)
                    }

                    GoalsStep(
                        draft: $draft.goals,
                        serviceBranch: draft.serviceBranch,
                        gender: draft.gender,
                        birthYear: draft.birthYear
                    )
                    .tag(OnboardingStep.goals)
                    .onAppear {
                        let tests = ServiceFitnessTestCatalog.tests(for: draft.serviceBranch)
                        if !tests.contains(draft.goals.fitnessTestType) {
                            draft.goals.selectTest(tests.first ?? .pft)
                        }
                    }

                    OnboardingAccountStep(
                        username: $draft.username,
                        profileImageData: $draft.profileImageData,
                        preferICloudSync: $draft.preferICloudSync,
                        linkedSignInProvider: $draft.linkedSignInProvider,
                        phoneNumber: $draft.phoneNumber,
                        emailForLogin: $draft.emailForLogin,
                        highlightRequired: showRequiredHints && step == .account
                    )
                    .tag(OnboardingStep.account)
                    .onAppear {
                        if authManager.isAuthenticated {
                            draft.linkedSignInProvider = .apple
                            if draft.emailForLogin.isEmpty {
                                draft.emailForLogin = authManager.session?.email
                                    ?? UserDefaults.standard.string(forKey: "lastAppleEmail")
                                    ?? ""
                            }
                        }
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .scrollDismissesKeyboard(.immediately)
                .animation(.easeInOut, value: step)

                navigationBar
            }
            // The goal editors are shared with Records and still read the branch skin (static lookups);
            // remount the step area so they pick up the new branch. Draft and step live on this view,
            // so nothing entered is lost.
            .id(draft.serviceBranch)
        }
        // Container only: the keyboard must still push the steps up so focused fields stay visible.
        .ignoresSafeArea(.container)
        .onAppear { ServiceBranchStore.current = draft.serviceBranch }
        .onChange(of: step) { _, _ in UIApplication.shared.dismissKeyboard() }
        .onChange(of: draft.userType) { _, _ in
            if !orderedSteps.contains(step) {
                step = orderedSteps.last ?? .account
            }
        }
        // Keep the suggestion in step with the name until the user types their own username.
        .onChange(of: draft.firstName) { old, _ in
            refreshSuggestedUsername(previous: suggestedUsername(from: "\(old) \(draft.lastName)"))
        }
        .onChange(of: draft.lastName) { old, _ in
            refreshSuggestedUsername(previous: suggestedUsername(from: "\(draft.firstName) \(old)"))
        }
        .navigationBarHidden(true)
        } // NavigationStack — required for decimal-pad Done toolbar on profile step
    }

    private var progressHeader: some View {
        OnboardingStepHeader(
            step: stepIndex + 1,
            total: totalSteps,
            isOptional: step == .health || step == .goals
        )
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var navigationBar: some View {
        VStack(spacing: 8) {
            if let accountErrorMessage {
                Text(accountErrorMessage)
                    .font(.caption)
                    .foregroundStyle(OnboardingTheme.alert)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            } else if let blockedReason {
                Text(blockedReason)
                    .font(.caption)
                    .foregroundStyle(OnboardingTheme.alert)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }

            HStack(spacing: 16) {
                if stepIndex > 0 {
                    Button("Back") {
                        withAnimation {
                            step = orderedSteps[stepIndex - 1]
                        }
                    }
                    .foregroundStyle(OnboardingTheme.muted)
                    .frame(minHeight: 44)
                }

                if step == .goals {
                    Button("Skip") {
                        draft.goals = GoalsDraft()
                        showRequiredHints = false
                        withAnimation { step = orderedSteps[stepIndex + 1] }
                    }
                    .foregroundStyle(OnboardingTheme.spaceWhite)
                    .frame(minHeight: 44)
                }

                if step == .health && !healthConnected {
                    // "Connect Apple Health" is the one primary action on this step.
                    Spacer()
                    Button("Not Now") {
                        withAnimation { step = orderedSteps[stepIndex + 1] }
                    }
                    .font(.headline)
                    .foregroundStyle(OnboardingTheme.spaceWhite)
                    .frame(minHeight: 44)
                } else if isLastStep {
                    lastStepButton
                } else {
                    Button {
                        attemptAdvance()
                    } label: {
                        Text("Continue").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                }
            }
        }
        .padding()
    }

    private var blockedReason: String? {
        guard showRequiredHints else { return nil }
        switch step {
        case .profile:
            let first = draft.firstName.trimmingCharacters(in: .whitespaces).isEmpty
            let last = draft.lastName.trimmingCharacters(in: .whitespaces).isEmpty
            if first && last { return "Enter first and last name to continue." }
            if first { return "Enter first name to continue." }
            if last { return "Enter last name to continue." }
            return nil
        case .account:
            if !hasAccountUsername { return "Enter a username to continue." }
            return nil
        default:
            return nil
        }
    }

    private func attemptAdvance() {
        if canAdvance {
            showRequiredHints = false
            withAnimation {
                step = orderedSteps[stepIndex + 1]
            }
        } else {
            showRequiredHints = true
        }
    }

    @ViewBuilder
    private var lastStepButton: some View {
        if authManager.isAuthenticated {
            Button {
                if canAdvance {
                    showRequiredHints = false
                    completeOnboarding()
                } else {
                    showRequiredHints = true
                }
            } label: {
                Text("Get After It").frame(maxWidth: .infinity)
            }
            .buttonStyle(OnboardingPrimaryButtonStyle())
        } else {
            Button {
                if hasAccountUsername {
                    showRequiredHints = false
                    Task { await signInAppleFromLastStep() }
                } else {
                    showRequiredHints = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "apple.logo")
                    Text(isSigningIn ? "Signing in…" : "Sign in with Apple")
                }
                .font(.headline.weight(.semibold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.white)
                .clipShape(Capsule())
            }
            .disabled(isSigningIn)
            .opacity(isSigningIn ? 0.55 : 1)
        }
    }

    private func signInAppleFromLastStep() async {
        accountErrorMessage = nil
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let session = try await authManager.signIn(with: .apple)
            draft.linkedSignInProvider = .apple
            if let email = session.email, !email.isEmpty {
                draft.emailForLogin = email
            } else if let saved = UserDefaults.standard.string(forKey: "lastAppleEmail") {
                draft.emailForLogin = saved
            }
        } catch let err as AuthSessionError {
            if err != .cancelled {
                accountErrorMessage = err.localizedDescription
            }
        } catch {
            accountErrorMessage = error.localizedDescription
        }
    }

    private var isLastStep: Bool {
        stepIndex == totalSteps - 1
    }

    private var canAdvance: Bool {
        switch step {
        case .serviceBranch, .userType, .health, .recruiter, .goals:
            return true
        case .profile:
            return !draft.firstName.trimmingCharacters(in: .whitespaces).isEmpty
                && !draft.lastName.trimmingCharacters(in: .whitespaces).isEmpty
                && draft.birthYear > 1900
                && draft.birthYear <= Calendar.current.component(.year, from: .now) - 13
        case .account:
            return hasAccountUsername && authManager.isAuthenticated
        }
    }

    private var hasAccountUsername: Bool {
        !draft.username.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func refreshSuggestedUsername(previous: String) {
        guard draft.username.isEmpty || draft.username == previous else { return }
        draft.username = suggestedUsername(from: "\(draft.firstName) \(draft.lastName)")
    }

    private func suggestedUsername(from name: String) -> String {
        name
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: "_")
            .filter { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private func completeOnboarding() {
        Task { await completeOnboardingAsync() }
    }

    private func completeOnboardingAsync() async {
        let recruiterInterest: Bool? = draft.userType == .recruit
            ? draft.recruiterInterest == .yes
            : nil

        let trimmedUsername = draft.username.trimmingCharacters(in: .whitespaces)
        let fullName = [draft.firstName, draft.lastName].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        var remoteUserID: UUID?
        let cognitoSub: String? = AuthSessionManager.shared.currentCognitoSub()
        var avatarURL: String?
        var lastSyncedAt: Date?

        if APIConfiguration.isConfigured, AuthSessionManager.shared.isAuthenticated {
            do {
                // Normalize handle for server (must match friends search).
                let serverUsername = trimmedUsername
                    .lowercased()
                    .filter { $0.isLetter || $0.isNumber || $0 == "_" }
                let bootstrapName = serverUsername.isEmpty ? "user\(Int.random(in: 1000...9999))" : serverUsername

                let remote = try await CadenceAPIClient.shared.bootstrapProfile(
                    BootstrapProfileRequest(
                        username: String(bootstrapName.prefix(32)),
                        displayName: fullName.isEmpty ? bootstrapName : fullName,
                        userType: draft.userType.rawValue,
                        discoverable: true,
                        notifyFriendsActivity: notificationPreferences.friendsActivity
                    )
                )
                remoteUserID = remote.id
                lastSyncedAt = .now
                UserDefaults.standard.set(remote.username, forKey: "lastCommunityUsername")
                UserDefaults.standard.set(remote.displayName, forKey: "lastCommunityDisplayName")

                if let imageData = draft.profileImageData {
                    let presign = try await CadenceAPIClient.shared.presignAvatarUpload()
                    if let uploadURL = presign.uploadURL {
                        try await CadenceAPIClient.shared.uploadAvatar(data: imageData, to: uploadURL)
                        avatarURL = presign.avatarUrl
                        _ = try? await CadenceAPIClient.shared.updateAvatarURL(presign.avatarUrl)
                    }
                }
            } catch {
                Self.log.error("community bootstrap/avatar sync failed: \(String(describing: error), privacy: .public)")
            }
        }

        ServiceBranchStore.apply(draft.serviceBranch, to: nil)

        let profile = UserProfile(
            name: fullName.isEmpty ? "User" : fullName,
            username: trimmedUsername,
            birthYear: draft.birthYear,
            heightCm: draft.heightCm,
            weightKg: draft.weightKg,
            gender: draft.gender,
            userType: draft.userType,
            serviceBranch: draft.serviceBranch,
            interestedInRecruiter: recruiterInterest,
            // Baseline now comes from the goals step's capability answers (asked once).
            estimatedFastestMileSeconds: draft.goals.capabilityFastestMile,
            estimatedMaxDistanceMeters: draft.goals.capabilityMaxDistanceMeters,
            estimatedMaxDistancePaceSecondsPerMile: draft.goals.capabilityMaxDistancePace,
            profileImageData: draft.profileImageData,
            discoverableToNonFriends: true,
            preferICloudSync: draft.preferICloudSync,
            linkedSignInProvider: draft.linkedSignInProvider,
            remoteUserID: remoteUserID,
            cognitoSub: cognitoSub,
            avatarURL: avatarURL,
            lastSyncedAt: lastSyncedAt,
            notifyFriendsActivity: notificationPreferences.friendsActivity,
            phoneNumber: draft.phoneNumber.trimmingCharacters(in: .whitespaces).isEmpty ? nil : draft.phoneNumber,
            emailForLogin: draft.emailForLogin.trimmingCharacters(in: .whitespaces).isEmpty ? nil : draft.emailForLogin,
            isAccountValidated: (draft.linkedSignInProvider != nil && draft.linkedSignInProvider != .email),
            hasCompletedOrganizerTutorial: false
        )
        modelContext.insert(profile)

        // Goals: only insert if user opted in. Skip → nil goals (no first-class / 286 assumption).
        if draft.goals.includeFitnessTest || draft.goals.includePersonal {
            GoalPersistence.saveDraft(
                draft.goals,
                profile: profile,
                context: modelContext,
                replacingActive: false
            )
        }

        try? modelContext.save()

        // Persist hints for community re-bootstrap (friends invite, etc.)
        UserDefaults.standard.set(trimmedUsername, forKey: "lastCommunityUsername")
        UserDefaults.standard.set(fullName.isEmpty ? trimmedUsername : fullName, forKey: "lastCommunityDisplayName")
        UserDefaults.standard.set(true, forKey: LocalProfileRestorer.completedOnboardingKey)

        // Upsert CloudKit profile so future “Continue with Apple” can restore this account.
        if draft.preferICloudSync, let appleId = AuthSessionManager.shared.currentUserSub() {
            await CommunityBackendProvider.prepare()
            try? await CommunityBackendProvider.current.upsertProfile(
                appleUserId: appleId,
                username: trimmedUsername,
                displayName: fullName.isEmpty ? trimmedUsername : fullName,
                userType: draft.userType.rawValue,
                serviceBranch: draft.serviceBranch.rawValue,
                discoverable: true
            )
        }

        if notificationPreferences.masterEnabled {
            await notificationService.rescheduleRecurringNotifications()
        }

        // Defer so SwiftData @Query can publish the new profile before RootView leaves onboarding.
        await MainActor.run {
            onFinished?()
        }
    }
}

// OnboardingTheme and its button styles live in Theme/BranchTheme.swift