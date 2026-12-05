import SwiftUI
import ContactsUI

struct PickedContact {
    let identifier: String
    let name: String
    let phoneNumber: String
}

struct ContactPicker: UIViewControllerRepresentable {
    var onPick: ([PickedContact]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        return picker
    }

    func updateUIViewController(_ uiViewController: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onPick: ([PickedContact]) -> Void

        init(onPick: @escaping ([PickedContact]) -> Void) { self.onPick = onPick }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            let picked = contacts.compactMap { contact -> PickedContact? in
                guard let phone = contact.phoneNumbers.first?.value.stringValue else { return nil }
                let name = CNContactFormatter.string(from: contact, style: .fullName) ?? phone
                return PickedContact(identifier: contact.identifier, name: name, phoneNumber: PhoneNumber.clean(phone))
            }
            onPick(picked)
        }
    }
}

enum PhoneNumber {
    static func clean(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.filter(\.isNumber)
        if trimmed.hasPrefix("+") { return "+" + digits }
        if trimmed.hasPrefix("00") { return "+" + digits.dropFirst(2) }
        return digits
    }
}
