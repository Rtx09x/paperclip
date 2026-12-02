import Foundation

/// Splits feature messages into bounded, authenticated BLE records without blocking control traffic.
struct LinkBluetoothPayload {
    static let version = 1
    static let chunkType = "blePayload"
    static let maximumSize = 512 * 1024
    private static let chunkSize = 6000
    private static let maximumEncodedChunkSize = 8000
    static let supportedTypes: Set<String> = ["clipboard", "mediaState", "photoResult"]

    private var size: Int?
    private var data = Data()

    static func chunk(_ data: Data, at offset: Int) -> (message: [String: Any], nextOffset: Int) {
        let end = min(offset + chunkSize, data.count)
        return ([
            "type": chunkType, "size": data.count, "offset": offset,
            "data": data[offset..<end].base64EncodedString()
        ], end)
    }

    mutating func receive(_ message: [String: Any]) throws -> [String: Any]? {
        guard let length = message["size"] as? Int, (1...Self.maximumSize).contains(length),
              let offset = message["offset"] as? Int, offset == data.count, offset < length,
              size == nil || size == length,
              let encoded = message["data"] as? String, encoded.utf8.count <= Self.maximumEncodedChunkSize,
              let chunk = Data(base64Encoded: encoded),
              chunk.count == min(Self.chunkSize, length - offset) else {
            throw LinkWire.WireError.invalidMessage
        }
        if size == nil {
            size = length
            data.reserveCapacity(length)
        }
        data.append(chunk)
        guard data.count == length else { return nil }
        let decoded = try LinkWire.decodeJSON(data)
        data = Data()
        size = nil
        guard let type = decoded["type"] as? String, Self.supportedTypes.contains(type) else {
            throw LinkWire.WireError.invalidMessage
        }
        return decoded
    }
}
