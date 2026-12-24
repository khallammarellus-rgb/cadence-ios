import SwiftUI
import UIKit

/// Gate when there is no usable local profile.
/// One action: Sign in with Apple. Returning users restore; new users go through setup.
struct SignInGateView: View {
    @ObservedObject private var auth = AuthSessionManager.shared

    @AppStorage(AuthSessionManager.accountDeletedNoticeKey) private var showAccountDeleted = false
    @State private var errorMessage: String?
    @State private var isBusy = false

    var body: some View {
        NavigationStack {
            ZStack {
                // Cadence brand ground, same as onboarding (never branch-skinned).
                OnboardingTheme.charcoal.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 28) {
                        Image(CadenceBrand.logoImageName)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 156, height: 156)
                            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                            .shadow(color: .black.opacity(0.55), radius: 24, x: 0, y: 16)
                            .accessibilityLabel(CadenceBrand.displayName)

                        VStack(alignment: .leading, spacing: 18) {
                            Text("FREE  ·  PRIVATE  ·  EVERY BRANCH")
                                .font(.footnote.weight(.semibold))
                                .tracking(2.5)
                                .foregroundStyle(OnboardingTheme.sand)
                            Rectangle()
                                .fill(OnboardingTheme.scarlet)
                                .frame(width: 56, height: 5)
                                .accessibilityHidden(true)
                            Text("Train hard, train smart, stay ready.")
                                .font(.title3)
                                .foregroundStyle(OnboardingTheme.spaceWhite)
                        }
                    }
                    .padding(.top, 72)

                    Spacer(minLength: 32)

                    VStack(spacing: 14) {
                        if showAccountDeleted { AccountDeletedNotice() }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(OnboardingTheme.alert)
                                .multilineTextAlignment(.center)
                        }

                        Button {
                            Task { await signInApple() }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "apple.logo")
                                Text(isBusy ? "Signing in…" : "Sign in with Apple")
                            }
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Color.white)
                            .clipShape(Capsule())
                        }
                        .disabled(isBusy)
                        .opacity(isBusy ? 0.55 : 1)

                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }
            .navigationBarHidden(true)
        }
    }

    private func signInApple() async {
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await auth.signIn(with: .apple)
            // RootView restores a prior Cadence profile or routes a new Apple ID into onboarding.
        } catch let err as AuthSessionError {
            if err != .cancelled {
                errorMessage = err.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
