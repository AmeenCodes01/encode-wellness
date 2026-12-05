import SwiftUI

struct AboutYouView: View {
    @Binding var name: String
    @Binding var phone: String
    let onBack: () -> Void
    let onContinue: () -> Void

    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && phone.filter(\.isNumber).count >= 6
    }

    var body: some View {
        OnboardingScaffold(step: 3, title: "About you", subtitle: "Friends see your name when you start driving.", onBack: onBack) {
            field("Your name", text: $name)
                .textContentType(.name)
                .textInputAutocapitalization(.words)
            field("Phone number (+41…)", text: $phone)
                .textContentType(.telephoneNumber)
                .keyboardType(.phonePad)
            Spacer()
            PrimaryButton(title: "Continue", enabled: valid, action: onContinue)
        }
    }

    private func field(_ placeholder: String, text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(placeholder).foregroundStyle(MR.muted))
            .font(AppFont.semibold(20, relativeTo: .title3))
            .foregroundStyle(MR.text)
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .background(MR.surface)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(MR.surface2, lineWidth: 2))
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
