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

    // Authenticated file payload: zero marker, byte-length of ID, big-endian
    // 64-bit offset, UTF-8 ID, then the chunk. JSON messages retain their format.
    static let binaryChunkSize = 480 * 1024
    private static let fileChunkHeaderSize = 10

    static func encode(_ message: [String: Any]) throws -> Data {
        guard let chunk = message["data"] as? Data else {
            guard JSONSerialization.isValidJSONObject(message) else { throw WireError.invalidMessage }
            return try JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
        }
        guard message["type"] as? String == "fileChunk",
              let id = message["id"] as? String, (1...128).contains(id.utf8.count),
              let offset = message["offset"] as? Int64, offset >= 0,
              (1...binaryChunkSize).contains(chunk.count) else { throw WireError.invalidMessage }
        var payload = Data(capacity: fileChunkHeaderSize + id.utf8.count + chunk.count)
        payload.append(0)
        payload.append(UInt8(id.utf8.count))
        withUnsafeBytes(of: offset.bigEndian) { payload.append(contentsOf: $0) }
        payload.append(contentsOf: id.utf8)
        payload.append(chunk)
        return payload
    }

    static func decodeJSON(_ plaintext: Data) throws -> [String: Any] {
        guard let message = try JSONSerialization.jsonObject(with: plaintext) as? [String: Any],
              let type = message["type"] as? String, !type.isEmpty else {
            throw WireError.invalidMessage
        }
        return message
    }

    private static func decodeBinaryChunk(_ plaintext: Data) throws -> [String: Any] {
        guard plaintext.count >= fileChunkHeaderSize else { throw WireError.invalidMessage }
        let idSize = Int(plaintext[1])
        let dataStart = fileChunkHeaderSize + idSize
        guard (1...128).contains(idSize), (1...binaryChunkSize).contains(plaintext.count - dataStart),
              let id = String(data: plaintext[fileChunkHeaderSize..<dataStart], encoding: .utf8) else {
            throw WireError.invalidMessage
        }
        let offset = plaintext.withUnsafeBytes { Int64(bigEndian: $0.loadUnaligned(fromByteOffset: 2, as: Int64.self)) }
        guard offset >= 0 else { throw WireError.invalidMessage }
        return ["type": "fileChunk", "id": id, "offset": offset, "data": plaintext.dropFirst(dataStart)]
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
            if plaintext.first == 0 { return try decodeBinaryChunk(plaintext) }
            return try decodeJSON(plaintext)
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

    func allows(_ message: [String: Any], bluetoothPayloads: Bool = false) -> Bool {
        guard let type = message["type"] as? String else { return false }
        return allows(type: type, bluetoothPayloads: bluetoothPayloads)
    }

    func allows(type: String, bluetoothPayloads: Bool) -> Bool {
        if self == .wifi { return true }
        switch type {
        case "ping", "pong", "presence", "battery", "ring", "stopRing", "ringState",
             "callState", "callRefresh", "callCommand", "link", "error", "proximity", "proximitySample":
            return true
        case "clipboard", "getClipboard", "mediaState", "mediaRequest", "mediaCommand",
             "photoRequest", "photoCanceled", "photoResult":
            return bluetoothPayloads
        default:
            return false
        }
    }
}
