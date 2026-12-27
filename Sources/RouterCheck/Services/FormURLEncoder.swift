import Foundation

/// Builds application/x-www-form-urlencoded bodies using RFC 3986 unreserved characters only.
enum FormURLEncoder {
    private static let hexDigits: [UInt8] = Array("0123456789ABCDEF".utf8)

    /// Percent-encodes UTF-8 bytes, leaving only A-Z, a-z, 0-9, "-", ".", "_", and "~" unchanged.
    static func percentEncode(_ value: String) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(value.utf8.count * 3)

        for byte in value.utf8 {
            if isUnreserved(byte) {
                bytes.append(byte)
            } else {
                bytes.append(0x25)
                bytes.append(hexDigits[Int(byte >> 4)])
                bytes.append(hexDigits[Int(byte & 0x0F)])
            }
        }

        return String(decoding: bytes, as: UTF8.self)
    }

    static func field(name: String, value: String) -> String {
        "\(percentEncode(name))=\(percentEncode(value))"
    }

    /// Encodes fields in the provided order.
    static func body(from fields: [(key: String, value: String)]) -> String {
        fields.map { field(name: $0.key, value: $0.value) }.joined(separator: "&")
    }

    /// Encodes form data deterministically with keys sorted alphabetically.
    static func body(from formData: [String: String]) -> String {
        body(from: formData.keys.sorted().map { (key: $0, value: formData[$0] ?? "") })
    }

    private static func isUnreserved(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x2E, 0x5F, 0x7E:
            return true
        default:
            return false
        }
    }
}
