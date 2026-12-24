import SwiftUI
import UIKit

struct ProfileStep: View {
    @Binding var firstName: String
    @Binding var lastName: String
    @Binding var birthYear: Int
    @Binding var heightCm: Double
    @Binding var weightKg: Double
    @Binding var gender: Gender
    var highlightRequired: Bool = false

    private var birthYearRange: [Int] {
        let currentYear = Calendar.current.component(.year, from: .now)
        return Array((currentYear - 80)...(currentYear - 13)).reversed()
    }

    @FocusState private var nameFocus: NameField?
    @FocusState private var weightFocused: Bool
    /// Local string so decimal-pad typing is not reformatted on every keystroke.
    @State private var weightText: String = ""

    private enum NameField: Hashable {
        case first, last
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                OnboardingTitle(title: "Your profile")

                VStack(alignment: .leading, spacing: 22) {
                    // Placeholders act as labels — no redundant headers above.
                    OnboardingTextField(
                        placeholder: "First Name",
                        text: $firstName,
                        textContentType: .givenName,
                        autocapitalization: .words,
                        disableAutocorrection: false,
                        isInvalid: highlightRequired && firstName.trimmingCharacters(in: .whitespaces).isEmpty
                    )
                    .focused($nameFocus, equals: .first)
                    .onChange(of: firstName) { old, new in
                        // Autofill often fills a full name in one step from empty.
                        if old.isEmpty && new.count >= 2 && nameFocus == .first {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                nameFocus = .last
                            }
                        }
                    }

                    OnboardingTextField(
                        placeholder: "Last Name",
                        text: $lastName,
                        textContentType: .familyName,
                        autocapitalization: .words,
                        disableAutocorrection: false,
                        isInvalid: highlightRequired && lastName.trimmingCharacters(in: .whitespaces).isEmpty
                    )
                    .focused($nameFocus, equals: .last)
                    .onChange(of: lastName) { old, new in
                        if old.isEmpty && new.count >= 2 && nameFocus == .last {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                nameFocus = nil // dismiss keyboard after last name autofill
                            }
                        }
                    }

                    // Compact menu pickers (Apple Health style) instead of tall scroll wheels.
                    formRow("Birth Year") {
                        Picker("Birth Year", selection: $birthYear) {
                            ForEach(birthYearRange, id: \.self) { year in
                                Text(String(year)).tag(year)
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sex")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(OnboardingTheme.muted)
                        Picker("Sex", selection: $gender) {
                            ForEach(Gender.allCases) { g in
                                Text(g.displayName).tag(g)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    formRow("Height") {
                        HStack(spacing: 4) {
                            Picker("Feet", selection: feetBinding) {
                                ForEach(4...7, id: \.self) { ft in
                                    Text("\(ft) ft").tag(ft)
                                }
                            }
                            .pickerStyle(.menu)

                            Picker("Inches", selection: inchesBinding) {
                                ForEach(0...11, id: \.self) { inch in
                                    Text("\(inch) in").tag(inch)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Weight (lb)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(OnboardingTheme.muted)
                        // Same high-contrast field as name (decimal pad has no Return — Done toolbar dismisses).
                        OnboardingTextField(
                            placeholder: "Weight",
                            text: $weightText,
                            keyboardType: .decimalPad
                        )
                        .focused($weightFocused)
                        .id("weightField")
                        .submitLabel(.done)
                        .onChange(of: weightText) { _, text in
                            let cleaned = text.replacingOccurrences(of: ",", with: ".")
                            guard let lb = Double(cleaned), lb > 0, lb < 1000 else { return }
                            weightKg = lb / 2.20462
                        }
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
            .padding(.bottom, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .onAppear {
            if weightText.isEmpty {
                let lb = weightKg * 2.20462
                // Whole pounds: a converted default like 169.8 reads as a typo.
                weightText = String(Int(lb.rounded()))
            }
        }
        .onChange(of: weightFocused) { _, focused in
            guard focused else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation {
                    proxy.scrollTo("weightField", anchor: .center)
                }
            }
        }
        }
    }

    private func formRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(OnboardingTheme.muted)
            Spacer()
            content()
                .tint(OnboardingTheme.spaceWhite)
        }
        .frame(minHeight: 44)
    }

    private var feetBinding: Binding<Int> {
        Binding(
            get: {
                let totalInches = Int((heightCm / 2.54).rounded())
                return max(4, min(7, totalInches / 12))
            },
            set: { newFeet in
                let inches = max(0, min(11, Int((heightCm / 2.54).rounded()) % 12))
                heightCm = Double(newFeet * 12 + inches) * 2.54
            }
        )
    }

    private var inchesBinding: Binding<Int> {
        Binding(
            get: {
                let totalInches = Int((heightCm / 2.54).rounded())
                return max(0, min(11, totalInches % 12))
            },
            set: { newInches in
                let feet = max(4, min(7, Int((heightCm / 2.54).rounded()) / 12))
                heightCm = Double(feet * 12 + max(0, min(11, newInches))) * 2.54
            }
        )
    }

}

/// Larger rounded field for onboarding forms (shared look).
/// Charcoal well on the panel, space-white text, sand never used for input text.
struct OnboardingTextField: View {
    let placeholder: String
    @Binding var text: String
    var isSecure: Bool = false
    var textContentType: UITextContentType? = nil
    var keyboardType: UIKeyboardType? = nil
    /// When nil, leave system defaults (important for name autofill).
    var autocapitalization: TextInputAutocapitalization? = nil
    var disableAutocorrection: Bool? = nil
    var isInvalid: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            coreField
                .font(.body)
                .foregroundStyle(OnboardingTheme.spaceWhite)
                .tint(OnboardingTheme.sand)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .background(OnboardingTheme.charcoal)
                .clipShape(RoundedRectangle(cornerRadius: OnboardingTheme.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: OnboardingTheme.cornerRadius, style: .continuous)
                        .strokeBorder(isInvalid ? OnboardingTheme.alert : OnboardingTheme.track, lineWidth: isInvalid ? 2 : 1)
                )
                .modifier(OptionalTextContentType(textContentType))
                .modifier(OptionalKeyboardType(keyboardType))
                .modifier(OptionalAutocap(autocapitalization))
                .modifier(OptionalAutocorrect(disableAutocorrection))
            if isInvalid {
                Text("Required")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(OnboardingTheme.alert)
                    .accessibilityLabel("Required field")
            }
        }
    }

    @ViewBuilder
    private var coreField: some View {
        // Explicit prompt color so placeholders read as hints, not entered text.
        let prompt = Text(placeholder).foregroundStyle(Color(cadenceHex: "8C8F88"))
        if isSecure {
            SecureField(placeholder, text: $text, prompt: prompt)
        } else {
            TextField(placeholder, text: $text, prompt: prompt)
        }
    }
}

private struct OptionalTextContentType: ViewModifier {
    let type: UITextContentType?
    init(_ type: UITextContentType?) { self.type = type }
    func body(content: Content) -> some View {
        // Only apply when set — nil must not clear predictive fill for names.
        if let type {
            content.textContentType(type)
        } else {
            content
        }
    }
}

private struct OptionalKeyboardType: ViewModifier {
    let type: UIKeyboardType?
    init(_ type: UIKeyboardType?) { self.type = type }
    func body(content: Content) -> some View {
        if let type { content.keyboardType(type) } else { content }
    }
}

private struct OptionalAutocap: ViewModifier {
    let value: TextInputAutocapitalization?
    init(_ value: TextInputAutocapitalization?) { self.value = value }
    func body(content: Content) -> some View {
        if let value { content.textInputAutocapitalization(value) } else { content }
    }
}

private struct OptionalAutocorrect: ViewModifier {
    let disabled: Bool?
    init(_ disabled: Bool?) { self.disabled = disabled }
    func body(content: Content) -> some View {
        if let disabled { content.autocorrectionDisabled(disabled) } else { content }
    }
}
