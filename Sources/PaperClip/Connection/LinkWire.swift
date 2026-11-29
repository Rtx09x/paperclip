import CryptoKit
import Foundation

enum LinkWire {
    static let preamble = Data("PCL1".utf8)
    static let randomSize = 32
    static let tagSize = 16
    static let maximumRecordSize = 512 * 1024
    static let maximumBluetoothRecordSize = 8 * 1024

    enum WireError: Error {
        case invalidRecord
        case invalidMessage
        case counterExhausted
    }

    static func random() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    static func recordSize(_ header: Data, maximum: Int) throws -> Int {
        guard header.count == MemoryLayout<UInt32>.size else {
            throw WireError.invalidRecord
        }
        let size = header.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))) }
        guard size > tagSize, size <= maximum else {
            throw WireError.invalidRecord
        }
        return size
    }

    struct Cipher {
        private let key: SymmetricKey
        private var counter: UInt64 = 0

        init(secret: Data, clientRandom: Data, serverRandom: Data, direction: String) {
            key = HKDF<SHA256>.deriveKey(
                inputKeyMaterial: SymmetricKey(data: secret),
                salt: clientRandom + serverRandom,
                info: Data("PaperClip/PCL1/\(direction)".utf8),
                outputByteCount: 32
            )
        }

        mutating func seal(_ encodedMessage: Data) throws -> Data {
            let recordSize = encodedMessage.count + tagSize
            guard recordSize > tagSize, recordSize <= maximumRecordSize else {
                throw WireError.invalidRecord
            }
            let sealed = try AES.GCM.seal(encodedMessage, using: key, nonce: nonce())
            var frame = withUnsafeBytes(of: UInt32(recordSize).bigEndian) { Data($0) }
            frame.append(sealed.ciphertext)
            frame.append(sealed.tag)
            return frame
        }

        mutating func open(_ record: Data) throws -> [String: Any] {
            guard record.count > tagSize, record.count <= maximumRecordSize else {
                throw WireError.invalidRecord
            }
            let sealed = try AES.GCM.SealedBox(
                nonce: nonce(),
                ciphertext: record.dropLast(tagSize),
                tag: record.suffix(tagSize)
            )
            let plaintext = try AES.GCM.open(sealed, using: key)
            guard let message = try JSONSerialization.jsonObject(with: plaintext) as? [String: Any],
                  let type = message["type"] as? String, !type.isEmpty else {
                throw WireError.invalidMessage
            }
            return message
        }

        private mutating func nonce() throws -> AES.GCM.Nonce {
            guard counter < UInt64.max else { throw WireError.counterExhausted }
            var nonce = Data(repeating: 0, count: 4)
            withUnsafeBytes(of: counter.bigEndian) { nonce.append(contentsOf: $0) }
            counter += 1
            return try AES.GCM.Nonce(data: nonce)
        }
    }
}

enum LinkRoute {
    case wifi, bluetooth

    var maximumRecordSize: Int {
        switch self {
        case .wifi: LinkWire.maximumRecordSize
        case .bluetooth: LinkWire.maximumBluetoothRecordSize
        }
    }

    func wireDirection(_ direction: String) -> String {
        self == .bluetooth ? "ble/\(direction)" : direction
    }

    func allows(_ message: [String: Any]) -> Bool {
        if self == .wifi { return true }
        switch message["type"] as? String {
        case "ping", "pong", "presence", "battery", "ring", "stopRing", "ringState", "link", "error": return true
        default: return false
        }
    }
}
