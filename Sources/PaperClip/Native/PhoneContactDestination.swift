import AppIntents
import Contacts
import Foundation

struct PhoneContactDestination: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Contact Number"
    static let defaultQuery = PhoneContactQuery()

    let id: String
    let name: String
    let number: PhoneDialNumber
    let numberLabel: String?

    var displayRepresentation: DisplayRepresentation {
        let detail = numberLabel.map { "\($0) · \(number.value)" } ?? number.value
        return DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }
}

struct PhoneContactQuery: EntityStringQuery {
    func suggestedEntities() async throws -> [PhoneContactDestination] { [] }

    func entities(matching string: String) async throws -> [PhoneContactDestination] {
        try await CompanionIntentContext.checkAccess(to: .dial)
        let name = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return [] }
        return try await PhoneContacts.shared.search(name)
    }

    func entities(for identifiers: [String]) async throws -> [PhoneContactDestination] {
        try await CompanionIntentContext.checkAccess(to: .dial)
        return try await PhoneContacts.shared.existing(identifiers, requestAccess: false)
    }
}

actor PhoneContacts {
    static let shared = PhoneContacts()
    private let store = CNContactStore()
    private let keys: [any CNKeyDescriptor] = [
        CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
        CNContactPhoneNumbersKey as CNKeyDescriptor
    ]

    func search(_ name: String) async throws -> [PhoneContactDestination] {
        guard try await canRead(requestAccess: true) else { throw DialIntentError.contactsUnavailable }
        let contacts = try store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)
        return Array(contacts.lazy.flatMap(Self.destinations).prefix(30))
    }

    func existing(_ identifiers: [String], requestAccess: Bool) async throws -> [PhoneContactDestination] {
        let contactIdentifiers = Set(identifiers.compactMap { identifier -> String? in
            guard let prefix = identifier.split(separator: ".", maxSplits: 1).first,
                  let data = Data(base64Encoded: String(prefix)) else { return nil }
            return String(data: data, encoding: .utf8)
        })
        guard !contactIdentifiers.isEmpty else { return [] }
        guard try await canRead(requestAccess: requestAccess) else {
            if requestAccess { throw DialIntentError.contactsUnavailable }
            return []
        }
        let contacts = try store.unifiedContacts(
            matching: CNContact.predicateForContacts(withIdentifiers: Array(contactIdentifiers)), keysToFetch: keys
        )
        let requested = Set(identifiers)
        return contacts.flatMap(Self.destinations).filter { requested.contains($0.id) }
    }

    private func canRead(requestAccess: Bool) async throws -> Bool {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: return true
        case .notDetermined where requestAccess: return try await store.requestAccess(for: .contacts)
        default: return false
        }
    }

    private static func destinations(_ contact: CNContact) -> [PhoneContactDestination] {
        let name = CNContactFormatter.string(from: contact, style: .fullName) ?? String(localized: "Unnamed Contact")
        let prefix = Data(contact.identifier.utf8).base64EncodedString()
        return contact.phoneNumbers.compactMap { phone in
            guard let number = PhoneDialNumber(phone.value.stringValue) else { return nil }
            let suffix = Data(phone.identifier.utf8).base64EncodedString()
            let label = phone.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel: $0) }
            return PhoneContactDestination(id: "\(prefix).\(suffix)", name: name, number: number, numberLabel: label)
        }
    }
}
