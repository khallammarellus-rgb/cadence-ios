import PhotosUI
import SwiftUI
import SwiftData
import UIKit

struct OnboardingAccountStep: View {
    @Binding var username: String
    @Binding var profileImageData: Data?
    @Binding var preferICloudSync: Bool
    @Binding var linkedSignInProvider: SignInProvider?
    @Binding var phoneNumber: String
    @Binding var emailForLogin: String
    var highlightRequired: Bool = false

    @ObservedObject private var authManager = AuthSessionManager.shared

    @State private var photoItem: PhotosPickerItem?

    @State private var suggestedFriendsFromContacts: [UserProfile] = []
    @Query private var allProfiles: [UserProfile]

    @FocusState private var focusedField: AccountField?

    private enum AccountField: Hashable {
        case communityUsername
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing * 1.25) {
                OnboardingTitle(title: "Your call sign")

                VStack(spacing: CadenceTheme.standardSpacing) {
                    profilePhotoRow

                    VStack(alignment: .leading, spacing: CadenceTheme.smallSpacing) {
                        Text("Username")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(OnboardingTheme.muted)
                        OnboardingTextField(
                            placeholder: "e.g. sosa_marine",
                            text: $username,
                            isInvalid: highlightRequired && username.trimmingCharacters(in: .whitespaces).isEmpty
                        )
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focusedField, equals: .communityUsername)
                    }

                    Toggle("Sync community data with iCloud", isOn: $preferICloudSync)
                        .foregroundStyle(OnboardingTheme.spaceWhite)
                        .tint(OnboardingTheme.scarlet)
                        .onChange(of: preferICloudSync) { _, on in
                            CommunityPreferences.preferICloudSync = on
                        }
                    Text("Profile and run summaries only, never GPS maps. You can delete this cloud data anytime.")
                        .font(.caption)
                        .foregroundStyle(OnboardingTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if authManager.isAuthenticated {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Apple account linked", systemImage: "checkmark.seal.fill")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(OnboardingTheme.sand)
                            if let email = authManager.session?.email ?? emailForLogin.nilIfEmpty {
                                Text(email)
                                    .font(.caption)
                                    .foregroundStyle(OnboardingTheme.muted)
                            }
                            Button("Use a different Apple ID") {
                                authManager.signOut()
                                linkedSignInProvider = nil
                                emailForLogin = ""
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(OnboardingTheme.spaceWhite)
                            .underline()
                            .frame(minHeight: 44)
                        }
                        .padding(.top, 8)
                    }

                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: OnboardingTheme.cornerRadius, style: .continuous)
                        .fill(OnboardingTheme.panel)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OnboardingTheme.cornerRadius, style: .continuous)
                        .strokeBorder(OnboardingTheme.hairline, lineWidth: 1)
                )
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    profileImageData = data
                }
            }
        }
        .onAppear {
            if let email = authManager.session?.email, emailForLogin.isEmpty {
                emailForLogin = email
            }
        }
    }

    private var profilePhotoRow: some View {
        HStack(spacing: CadenceTheme.standardSpacing) {
            if profileImageData == nil {
                // ProfileAvatarView is branch-skinned; onboarding stays on the Cadence brand.
                Text(username.isEmpty ? "?" : String(username.prefix(1)).uppercased())
                    .font(OnboardingTheme.title(size: 32))
                    .foregroundStyle(OnboardingTheme.sand)
                    .frame(width: 72, height: 72)
                    .background(Circle().fill(OnboardingTheme.charcoal))
                    .overlay(Circle().strokeBorder(OnboardingTheme.sand, lineWidth: 2))
                    .accessibilityHidden(true)
            } else {
                ProfileAvatarView(imageData: profileImageData, name: username.isEmpty ? "?" : username, size: 72)
            }

            PhotosPicker(selection: $photoItem, matching: .images) {
                Text(profileImageData == nil ? "Add photo" : "Change photo")
            }
            .buttonStyle(OnboardingSecondaryButtonStyle())

            Spacer()
        }
    }

}

private extension String {
    var nilIfEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

enum SignInProvider: String, Codable, CaseIterable, Identifiable {
    case apple
    /// Archived Cognito Hosted UI providers — retained for SwiftData decode of older profiles.
    case google
    case microsoft
    case email

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        case .microsoft: "Microsoft"
        case .email: "Email"
        }
    }
}
