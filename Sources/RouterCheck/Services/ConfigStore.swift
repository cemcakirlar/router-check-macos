import Foundation
import os

public enum ConfigStoreError: Error, LocalizedError, Equatable, Sendable {
    case malformedConfig
    case configReadFailed(String)
    case keychainReadFailed(String)
    case keychainMigrationFailed(String)
    case keychainSaveFailed(String)
    case configSaveFailed(String)
    case passwordStateUnknown
    case invalidHost(String)

    public var errorDescription: String? {
        switch self {
        case .malformedConfig:
            return "Ayar dosyası bozuk veya okunamadı; mevcut dosya korunuyor ve varsayılan ayarlar kullanılıyor."
        case .configReadFailed(let reason):
            return "Ayar dosyası okunamadı; mevcut dosya korunuyor ve varsayılan ayarlar kullanılıyor (\(reason))."
        case .keychainReadFailed(let reason):
            return "Kayıtlı router şifresi Anahtar Zinciri'nden okunamadı: \(reason)"
        case .keychainMigrationFailed(let reason):
            return "Router şifresi Anahtar Zinciri'ne taşınamadı; mevcut ayar dosyası değiştirilmedi: \(reason)"
        case .keychainSaveFailed(let reason):
            return "Router şifresi Anahtar Zinciri'ne kaydedilemedi: \(reason)"
        case .configSaveFailed(let reason):
            return "Ayar dosyası kaydedilemedi: \(reason)"
        case .passwordStateUnknown:
            return "Router şifresi Anahtar Zinciri'nden okunamadı. Lütfen router şifresini yeniden girin ve tekrar deneyin."
        case .invalidHost(let host):
            return "Geçersiz router adresi: \(host). Lütfen Ayarlar'dan geçerli bir adres girin."
        }
    }
}

public struct ConfigLoadResult: Equatable, Sendable {
    public let config: AppConfig
    public let warnings: [ConfigStoreError]
    /// False when the Keychain could not be read during load, so the in-memory password may not match it.
    public let passwordStateKnown: Bool
    /// False when the persisted router host failed validation; settings need correction first.
    public let isRouterHostValid: Bool

    public var warningMessage: String? {
        guard !warnings.isEmpty else { return nil }
        return warnings.map(\.localizedDescription).joined(separator: " ")
    }

    public init(
        config: AppConfig,
        warnings: [ConfigStoreError],
        passwordStateKnown: Bool = true,
        isRouterHostValid: Bool = true
    ) {
        self.config = config
        self.warnings = warnings
        self.passwordStateKnown = passwordStateKnown
        self.isRouterHostValid = isRouterHostValid
    }
}

/// Coordinates the non-secret config file with the Keychain-backed router password.
/// Legacy plaintext passwords are migrated once and stripped from the config file.
public final class ConfigStore: @unchecked Sendable {
    public let configURL: URL?
    private let passwordStore: any PasswordStore

    private struct RuntimeState: Sendable {
        var passwordStateKnown = true
        var loadedPassword = ""
    }

    private let runtimeState = OSAllocatedUnfairLock(initialState: RuntimeState())

    public init(configURL: URL? = nil, passwordStore: any PasswordStore) {
        self.configURL = configURL
        self.passwordStore = passwordStore
    }

    public var resolvedConfigURL: URL {
        configURL ?? AppConfig.defaultConfigURL()
    }

    public func load() -> ConfigLoadResult {
        let url = resolvedConfigURL
        var warnings: [ConfigStoreError] = []
        var config = AppConfig.default
        var parsedConfigFile = false
        var legacyPassword: String?
        var needsRewrite = false
        var routerHostValid = true

        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let data = try Data(contentsOf: url)
                do {
                    let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
                    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        throw ConfigStoreError.malformedConfig
                    }
                    config = decoded
                    parsedConfigFile = true
                    if object.keys.contains("router_password") {
                        legacyPassword = decoded.router_password
                        needsRewrite = true
                    }
                    do {
                        let normalizedHost = try RouterHostValidator.normalize(config.router_ip)
                        if normalizedHost != config.router_ip {
                            config.router_ip = normalizedHost
                            needsRewrite = true
                        }
                    } catch {
                        warnings.append(.invalidHost(config.router_ip))
                        routerHostValid = false
                    }
                    let stored = config.auto_refresh_interval
                    let migrated = stored > AppConfig.maximumRefreshIntervalMinutes
                        ? stored / 60_000
                        : stored
                    let sanitized = AppConfig.sanitizedRefreshIntervalMinutes(migrated)
                    if sanitized != stored {
                        config.auto_refresh_interval = sanitized
                        needsRewrite = true
                    }
                } catch let error as ConfigStoreError {
                    warnings.append(error)
                    config = .default
                    parsedConfigFile = false
                    legacyPassword = nil
                    needsRewrite = false
                } catch {
                    warnings.append(.malformedConfig)
                    config = .default
                    parsedConfigFile = false
                    legacyPassword = nil
                    needsRewrite = false
                }
            } catch {
                warnings.append(.configReadFailed(error.localizedDescription))
                config = .default
                parsedConfigFile = false
                legacyPassword = nil
                needsRewrite = false
            }
        }

        var existingKeychainPassword: String?
        var keychainReadSucceeded = false
        do {
            existingKeychainPassword = try passwordStore.readPassword()
            keychainReadSucceeded = true
        } catch {
            warnings.append(.keychainReadFailed(error.localizedDescription))
        }

        var canRewrite = parsedConfigFile
        var password = ""
        if let legacyPassword {
            if !keychainReadSucceeded {
                // Keep the legacy file untouched so the password is not lost, and never write it back.
                password = legacyPassword
                canRewrite = false
            } else if let existing = existingKeychainPassword, !existing.isEmpty {
                password = existing
            } else if !legacyPassword.isEmpty {
                do {
                    try passwordStore.savePassword(legacyPassword)
                    password = legacyPassword
                } catch {
                    warnings.append(.keychainMigrationFailed(error.localizedDescription))
                    password = legacyPassword
                    canRewrite = false
                }
            }
        } else {
            password = existingKeychainPassword ?? ""
        }
        config.router_password = password

        if needsRewrite && canRewrite {
            do {
                try config.save(to: url)
            } catch {
                warnings.append(.configSaveFailed(error.localizedDescription))
            }
        }

        let finalPassword = password
        let finalPasswordStateKnown = keychainReadSucceeded
        runtimeState.withLock { state in
            state.passwordStateKnown = finalPasswordStateKnown
            state.loadedPassword = finalPassword
        }
        return ConfigLoadResult(
            config: config,
            warnings: warnings,
            passwordStateKnown: finalPasswordStateKnown,
            isRouterHostValid: routerHostValid
        )
    }

    public func save(_ config: AppConfig) throws {
        var normalized = config
        normalized.router_ip = try RouterHostValidator.normalize(config.router_ip)
        normalized.auto_refresh_interval = AppConfig.sanitizedRefreshIntervalMinutes(config.auto_refresh_interval)

        let currentState = runtimeState.withLock { $0 }
        if !currentState.passwordStateKnown {
            let explicitlyEnteredNewPassword =
                !normalized.router_password.isEmpty &&
                normalized.router_password != currentState.loadedPassword
            guard explicitlyEnteredNewPassword else {
                throw ConfigStoreError.passwordStateUnknown
            }
        }

        let previousPassword: String?
        do {
            previousPassword = try passwordStore.readPassword()
        } catch {
            throw ConfigStoreError.keychainSaveFailed(error.localizedDescription)
        }

        do {
            if normalized.router_password.isEmpty {
                try passwordStore.deletePassword()
            } else {
                try passwordStore.savePassword(normalized.router_password)
            }
        } catch {
            throw ConfigStoreError.keychainSaveFailed(error.localizedDescription)
        }

        do {
            try normalized.save(to: resolvedConfigURL)
        } catch {
            do {
                if let previousPassword, !previousPassword.isEmpty {
                    try passwordStore.savePassword(previousPassword)
                } else {
                    try passwordStore.deletePassword()
                }
            } catch {
                // Best-effort rollback; surface the original config save failure.
            }
            throw ConfigStoreError.configSaveFailed(error.localizedDescription)
        }

        let savedPassword = normalized.router_password
        runtimeState.withLock { state in
            state.passwordStateKnown = true
            state.loadedPassword = savedPassword
        }
    }
}
