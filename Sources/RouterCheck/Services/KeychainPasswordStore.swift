import Foundation
import Security

public protocol PasswordStore: Sendable {
    func readPassword() throws -> String?
    func savePassword(_ password: String) throws
    func deletePassword() throws
}

public enum KeychainPasswordStoreError: Error, LocalizedError, Equatable, Sendable {
    case unexpectedData
    case operationFailed(operation: String, status: OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unexpectedData:
            return "Anahtar Zinciri'ndeki şifre verisi okunamadı."
        case .operationFailed(let operation, let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "kod \(status)"
            return "Anahtar Zinciri \(operation) hatası: \(detail) (\(status))"
        }
    }
}

/// Stores the router password as a generic password item in the login Keychain.
public struct KeychainPasswordStore: PasswordStore {
    public let service: String
    public let account: String

    public init(
        service: String = "com.routercheck.macos",
        account: String = "router-password"
    ) {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func readPassword() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainPasswordStoreError.operationFailed(operation: "okuma", status: status)
        }
        guard let data = item as? Data, let password = String(data: data, encoding: .utf8) else {
            throw KeychainPasswordStoreError.unexpectedData
        }
        return password
    }

    public func savePassword(_ password: String) throws {
        let data = Data(password.utf8)
        let attributesToUpdate: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return
            }
            throw KeychainPasswordStoreError.operationFailed(operation: "kaydetme", status: addStatus)
        }
        throw KeychainPasswordStoreError.operationFailed(operation: "güncelleme", status: updateStatus)
    }

    public func deletePassword() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw KeychainPasswordStoreError.operationFailed(operation: "silme", status: status)
    }
}
