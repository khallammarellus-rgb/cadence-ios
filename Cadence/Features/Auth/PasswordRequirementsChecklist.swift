import SwiftUI

/// Live red/green checklist matching Cognito policy (min 12, upper, lower, digit).
struct PasswordRequirementsChecklist: View {
    let password: String

    private var rules: [(String, Bool)] {
        [
            ("At least 12 characters", password.count >= 12),
            ("One uppercase letter (A–Z)", password.rangeOfCharacter(from: .uppercaseLetters) != nil),
            ("One lowercase letter (a–z)", password.rangeOfCharacter(from: .lowercaseLetters) != nil),
            ("One number (0–9)", password.rangeOfCharacter(from: .decimalDigits) != nil),
        ]
    }

    var allMet: Bool {
        rules.allSatisfy(\.1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Password must include:")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CadenceTheme.mutedText)
            ForEach(Array(rules.enumerated()), id: \.offset) { _, rule in
                HStack(spacing: 8) {
                    Image(systemName: rule.1 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(rule.1 ? Color.green : CadenceTheme.scarlet)
                        .font(.caption)
                    Text(rule.0)
                        .font(.caption)
                        .foregroundStyle(rule.1 ? Color.green.opacity(0.95) : CadenceTheme.scarlet.opacity(0.95))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

enum PasswordPolicy {
    static func isValid(_ password: String) -> Bool {
        password.count >= 12
            && password.rangeOfCharacter(from: .uppercaseLetters) != nil
            && password.rangeOfCharacter(from: .lowercaseLetters) != nil
            && password.rangeOfCharacter(from: .decimalDigits) != nil
    }
}
