import CoreWLAN
import Darwin
import Foundation
import Network
import Security

struct LinkCredential: Codable {
    let secret: Data
    let peerName: String
}

enum LinkIdentity {
    private static let serviceKey = "PaperClip.BonjourService"
    private static let keychainQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "PaperClip paired Android device",
        kSecAttrAccount as String: "android"
    ]

    struct KeychainError: Error {
        let status: OSStatus
    }

    static func bonjourName() -> String {
        if let name = UserDefaults.standard.string(forKey: serviceKey) {
            return name
        }
        let name = "PaperClip-\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(name, forKey: serviceKey)
        return name
    }

    static func shouldRequestAccess(for error: Error) -> Bool {
        guard let failure = error as? KeychainError,
              [errSecInteractionNotAllowed, errSecAuthFailed].contains(failure.status) else { return false }
        var code: SecCode?
        var executable: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &executable) == errSecSuccess, let executable,
              SecCodeCopySigningInformation(executable, [], &info) == errSecSuccess,
              let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return false }
        let build = hash.base64EncodedString()
        let key = "PaperClip.LastPairingAuthorizationBuild"
        guard UserDefaults.standard.string(forKey: key) != build else { return false }
        UserDefaults.standard.set(build, forKey: key)
        return true
    }

    static func computerName() -> String {
        let name = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.flatMap { $0.isEmpty ? nil : String($0.prefix(128)) } ?? "Mac"
    }

    static func loadCredential(interactive: Bool = false) throws -> LinkCredential? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // Ad-hoc local builds use the file-based login keychain. Its legacy ACL
        // prompt is independent of the newer data-protection authentication context.
        var originalInteraction = DarwinBoolean(true)
        let restoreInteraction = !interactive
            && SecKeychainGetUserInteractionAllowed(&originalInteraction) == errSecSuccess
            && SecKeychainSetUserInteractionAllowed(false) == errSecSuccess
        defer {
            if restoreInteraction { SecKeychainSetUserInteractionAllowed(originalInteraction.boolValue) }
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainError(status: status)
        }
        let credential = try JSONDecoder().decode(LinkCredential.self, from: data)
        guard credential.secret.count == LinkWire.randomSize else {
            throw KeychainError(status: errSecDecode)
        }
        return credential
    }

    static func saveCredential(_ credential: LinkCredential) throws {
        var query = keychainQuery
        query[kSecValueData as String] = try JSONEncoder().encode(credential)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    static func removeCredential() throws {
        let status = SecItemDelete(keychainQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    // Select the LAN interface directly so a VPN or an offline hotspot can still pair.
    static func localAddress(on path: NWPath?) -> String? {
        localAddresses(on: path)?.first
    }

    static func localAddresses(on path: NWPath?) -> [String]? {
        let wifiName = CWWiFiClient.shared().interface()?.interfaceName
        let interfaces = path?.availableInterfaces ?? []
        let lanNames = Set(interfaces.filter { $0.type == .wifi || $0.type == .wiredEthernet }.map(\.name))
        var addresses: [(priority: Int, address: String)] = []
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }

        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let interface = current?.pointee {
            current = interface.ifa_next
            guard let address = interface.ifa_addr,
                  interface.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  interface.ifa_flags & UInt32(IFF_LOOPBACK | IFF_POINTOPOINT) == 0 else { continue }
            let name = String(cString: interface.ifa_name)
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            guard name == wifiName || lanNames.contains(name) || name.hasPrefix("en") || name.hasPrefix("bridge")
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let endpoint = String(cString: host)
            // The peer cannot use the Mac's zone identifier for IPv6 link-local addresses.
            guard !endpoint.contains("%"), endpoint != "0.0.0.0", endpoint != "::" else { continue }
            let rank = name == wifiName ? 0 : lanNames.contains(name) ? 2 : 4
            addresses.append((rank + (family == AF_INET ? 0 : 1), endpoint))
        }
        return addresses.sorted { $0.priority < $1.priority }.map(\.address)
    }
}
