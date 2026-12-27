import Foundation
import Darwin

/// Validates and normalizes router host values before they are persisted or used in URLs.
public enum RouterHostValidator {
    /// Returns a normalized host (trimmed, trailing slash removed, lowercase hostname/IPv6,
    /// unbracketed IPv6 converted to bracketed form) or throws `ZTEError.invalidHost`.
    public static func normalize(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ZTEError.invalidHost(raw)
        }

        for scalar in trimmed.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F || scalar.properties.isWhitespace {
                throw ZTEError.invalidHost(trimmed)
            }
        }
        guard trimmed.unicodeScalars.allSatisfy({ $0.value <= 0x7F }) else {
            throw ZTEError.invalidHost(trimmed)
        }

        var value = trimmed
        if value.hasSuffix("/") {
            value.removeLast()
        }
        guard !value.isEmpty else {
            throw ZTEError.invalidHost(trimmed)
        }

        // Reject schemes, paths, queries, fragments, userinfo, and extra slashes.
        if value.contains("://") || value.contains(where: { $0 == "/" || $0 == "?" || $0 == "#" || $0 == "@" || $0 == "\\" }) {
            throw ZTEError.invalidHost(trimmed)
        }

        if value.hasPrefix("[") {
            let openIndex = value.index(after: value.startIndex)
            guard let closeIndex = value[openIndex...].firstIndex(of: "]"), closeIndex > openIndex else {
                throw ZTEError.invalidHost(trimmed)
            }
            let address = String(value[openIndex..<closeIndex])
            guard isValidIPv6(address) else {
                throw ZTEError.invalidHost(trimmed)
            }
            let suffix = String(value[value.index(after: closeIndex)...])
            if suffix.isEmpty {
                return "[\(address.lowercased())]"
            }
            guard suffix.hasPrefix(":"), let port = parsePort(String(suffix.dropFirst())) else {
                throw ZTEError.invalidHost(trimmed)
            }
            return "[\(address.lowercased())]:\(port)"
        }
        if value.contains("[") || value.contains("]") {
            throw ZTEError.invalidHost(trimmed)
        }

        let colonCount = value.filter { $0 == ":" }.count
        if colonCount > 1 {
            guard isValidIPv6(value) else {
                throw ZTEError.invalidHost(trimmed)
            }
            return "[\(value.lowercased())]"
        }

        var hostPart = value
        var portPart: String?
        if let colonIndex = value.lastIndex(of: ":") {
            hostPart = String(value[..<colonIndex])
            portPart = String(value[value.index(after: colonIndex)...])
        }
        guard !hostPart.isEmpty else {
            throw ZTEError.invalidHost(trimmed)
        }

        let normalizedHost: String
        if isValidIPv4(hostPart) {
            normalizedHost = hostPart
        } else if isValidHostname(hostPart) {
            normalizedHost = hostPart.lowercased()
        } else {
            throw ZTEError.invalidHost(trimmed)
        }

        if let portPart {
            guard let port = parsePort(portPart) else {
                throw ZTEError.invalidHost(trimmed)
            }
            return "\(normalizedHost):\(port)"
        }
        return normalizedHost
    }

    public static func validationMessage(for raw: String) -> String? {
        do {
            _ = try normalize(raw)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private static func parsePort(_ text: String) -> Int? {
        guard !text.isEmpty,
              text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
              let port = Int(text),
              (1...65535).contains(port) else {
            return nil
        }
        return port
    }

    private static func isValidIPv4(_ value: String) -> Bool {
        var address = in_addr()
        return value.withCString { inet_pton(AF_INET, $0, &address) } == 1
    }

    private static func isValidIPv6(_ value: String) -> Bool {
        var address = in6_addr()
        return value.withCString { inet_pton(AF_INET6, $0, &address) } == 1
    }

    private static func isValidHostname(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253 else {
            return false
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else {
            return false
        }
        var hasLetter = false
        for label in labels {
            guard !label.isEmpty, label.count <= 63 else {
                return false
            }
            let characters = Array(label)
            guard let first = characters.first,
                  let last = characters.last,
                  isAlphaNumeric(first),
                  isAlphaNumeric(last) else {
                return false
            }
            for character in characters {
                if isLetter(character) {
                    hasLetter = true
                }
                guard isAlphaNumeric(character) || character == "-" else {
                    return false
                }
            }
        }
        if !hasLetter {
            return isValidIPv4(host)
        }
        return true
    }

    private static func isAlphaNumeric(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else {
            return false
        }
        return (ascii >= 48 && ascii <= 57) || (ascii >= 65 && ascii <= 90) || (ascii >= 97 && ascii <= 122)
    }

    private static func isLetter(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else {
            return false
        }
        return (ascii >= 65 && ascii <= 90) || (ascii >= 97 && ascii <= 122)
    }
}
