import AppIntents
import Foundation

struct DialPhoneNumberIntent: AppIntent {
    static let title: LocalizedStringResource = "Dial a Phone Number on Android"
    static let description = IntentDescription("Send a number to your Android phone for you to open and confirm in its dialer.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Phone Number")
    var number: String

    static var parameterSummary: some ParameterSummary {
        Summary("Dial \(\.$number) on Android")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try CompanionIntentContext.checkAccess(to: .dial)
        guard let destination = PhoneDialNumber(number) else { throw DialIntentError.invalidNumber }
        let model = try await CompanionIntentContext.reachableModel(for: .dial)
        guard model.link.route == .wifi else { throw DialIntentError.wifiRequired }
        let confirmed = try await $number.requestConfirmation(
            for: destination.value, dialog: "Send \(destination.value) to the dialer on your Android phone?"
        )
        guard confirmed else { throw CancellationError() }
        try CompanionIntentContext.checkAccess(to: .dial)
        guard model.preparePhoneDial(destination, reportFailure: false) else { throw CompanionIntentError.unreachable }
        return .result(dialog: "Dial request sent. Open the notification on Android and confirm in its dialer.")
    }
}

struct DialPhoneContactIntent: AppIntent {
    static let title: LocalizedStringResource = "Dial a Contact on Android"
    static let description = IntentDescription("Choose a number from your Mac contacts to send to your Android dialer.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Contact Number")
    var contact: PhoneContactDestination

    static var parameterSummary: some ParameterSummary {
        Summary("Dial \(\.$contact) on Android")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = try await CompanionIntentContext.reachableModel(for: .dial)
        guard model.link.route == .wifi else { throw DialIntentError.wifiRequired }
        guard let destination = try await PhoneContacts.shared.existing([contact.id], requestAccess: true).first else {
            throw DialIntentError.contactNumberMissing
        }
        let confirmed = try await $contact.requestConfirmation(
            for: destination,
            dialog: "Send \(destination.name) at \(destination.number.value) to the dialer on your Android phone?"
        )
        guard confirmed else { throw CancellationError() }
        try CompanionIntentContext.checkAccess(to: .dial)
        guard model.preparePhoneDial(destination.number, reportFailure: false) else {
            throw CompanionIntentError.unreachable
        }
        return .result(dialog: "Dial request sent. Open the notification on Android and confirm in its dialer.")
    }
}

enum DialIntentError: LocalizedError {
    case invalidNumber, wifiRequired, contactsUnavailable, contactNumberMissing

    var errorDescription: String? {
        switch self {
        case .invalidNumber: "Enter 3 to 18 digits, with an optional leading plus sign."
        case .wifiRequired: "Connect to your Android phone over Wi-Fi to send a dial request."
        case .contactsUnavailable: "Allow PaperClip to access Contacts in System Settings, or dial a number directly."
        case .contactNumberMissing: "That contact number is no longer available."
        }
    }
}
