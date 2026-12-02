import AppIntents
import Foundation

@MainActor
enum CompanionIntentContext {
    static weak var model: CompanionModel?

    static func checkAccess(to action: CompanionShortcutAction) throws {
        guard action.isAllowed(in: .standard) else { throw CompanionIntentError.disabled }
    }

    static func pairedModel(for action: CompanionShortcutAction) async throws -> CompanionModel {
        try checkAccess(to: action)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while clock.now < deadline {
            if let model, model.link.pairingResolved {
                try checkAccess(to: action)
                if model.link.pairingCredentialLocked { throw CompanionIntentError.pairingLocked }
                guard model.link.peerName != nil else { throw CompanionIntentError.unpaired }
                return model
            }
            try await clock.sleep(for: .milliseconds(100))
        }
        throw CompanionIntentError.startingUp
    }

    static func reachableModel(for action: CompanionShortcutAction) async throws -> CompanionModel {
        let model = try await pairedModel(for: action)
        if !model.link.isConnected, try await model.link.checkReachability() == nil {
            throw CompanionIntentError.unreachable
        }
        try checkAccess(to: action)
        return model
    }
}

enum CompanionIntentError: LocalizedError {
    case disabled, unpaired, pairingLocked, startingUp, unreachable, batteryUnknown, invalidLink

    var errorDescription: String? {
        switch self {
        case .disabled: "Allow this action in PaperClip settings under Siri & Shortcuts."
        case .unpaired: "Pair a phone in PaperClip first."
        case .pairingLocked: "Open PaperClip to unlock your saved pairing."
        case .startingUp: "PaperClip is still starting. Try again in a moment."
        case .unreachable: "PaperClip couldn’t reach your phone."
        case .batteryUnknown: "PaperClip hasn’t received a battery level from your phone yet."
        case .invalidLink: "Use a complete HTTP or HTTPS link."
        }
    }
}

struct RingPhoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Ring Phone"
    static let description = IntentDescription("Play your paired phone’s find sound.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = try await CompanionIntentContext.reachableModel(for: .ring)
        guard model.setPhoneRing(true, reportFailure: false) else { throw CompanionIntentError.unreachable }
        return .result(dialog: "Ring request sent.")
    }
}

struct StopPhoneRingIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Ringing Phone"
    static let description = IntentDescription("Stop the find sound on your paired phone.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = try await CompanionIntentContext.reachableModel(for: .ring)
        guard model.setPhoneRing(false, reportFailure: false) else { throw CompanionIntentError.unreachable }
        return .result(dialog: "Stop request sent.")
    }
}

struct PhoneBatteryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Phone Battery Level"
    static let description = IntentDescription("Return the battery percentage reported by your paired phone.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let model = try await CompanionIntentContext.reachableModel(for: .battery)
        guard model.link.isConnected else { throw CompanionIntentError.unreachable }
        guard let battery = model.phoneBattery else { throw CompanionIntentError.batteryUnknown }
        return .result(value: battery, dialog: "Your phone last reported \(battery) percent battery.")
    }
}

struct CheckPhoneConnectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Phone Connection"
    static let description = IntentDescription("Check whether your paired phone responds over Wi-Fi or Bluetooth.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let model = try await CompanionIntentContext.pairedModel(for: .connection)
        let route = try await model.link.checkReachability()
        try CompanionIntentContext.checkAccess(to: .connection)
        switch route {
        case .wifi: return .result(value: true, dialog: "Your phone responded over Wi-Fi.")
        case .bluetooth: return .result(value: true, dialog: "Your phone responded over Bluetooth.")
        case nil: return .result(value: false, dialog: "PaperClip couldn’t reach your phone.")
        }
    }
}

struct SendPhoneLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Link on Phone"
    static let description = IntentDescription("Send a web address to your paired phone.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Link")
    var link: URL

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$link) on Phone")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = try await CompanionIntentContext.reachableModel(for: .link)
        guard let url = CompanionModel.webURL(link.absoluteString) else { throw CompanionIntentError.invalidLink }
        guard model.post(["type": "link", "url": url.absoluteString], reportFailure: false) else {
            throw CompanionIntentError.unreachable
        }
        return .result(dialog: "Link sent to your phone.")
    }
}

struct SendPhoneFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Send File to Phone"
    static let description = IntentDescription("Queue a file for your paired phone.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "File")
    var file: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$file) to Phone")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = try await CompanionIntentContext.pairedModel(for: .file)
        let file = self.file
        try await model.transfers.offerTemporaryFile(from: file.fileURL, name: file.filename, authorize: {
            try CompanionIntentContext.checkAccess(to: .file)
        }) { file.data }
        return .result(dialog: "File queued for your phone.")
    }
}
