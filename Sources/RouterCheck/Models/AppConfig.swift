import Foundation
import Darwin

/// Typed appearance preference persisted as `"system"`, `"light"`, or `"dark"`.
public enum ThemeMode: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark
}

/// Typed startup window visibility persisted as `"visible"` or `"hidden"`.
public enum StartupVisibility: String, Codable, Sendable, CaseIterable {
    case visible
    case hidden
}

public struct AppConfig: Codable, Sendable, Equatable {
    public static let minimumRefreshIntervalMinutes = 1
    public static let maximumRefreshIntervalMinutes = 1440
    private static let legacyMillisecondsPerMinute = 60_000

    public var router_ip: String
    /// Held in memory for router login and Settings input only. Never encoded to the config file;
    /// production persistence stores it in the Keychain through `ConfigStore`.
    public var router_password: String
    /// Auto refresh interval in minutes (integer)
    public var auto_refresh_interval: Int
    public var auto_refresh_on_startup: Bool
    public var main_window_on_startup: String
    public var theme_mode: String

    public init(
        router_ip: String = "192.168.0.1",
        router_password: String = "",
        auto_refresh_interval: Int = AppConfig.minimumRefreshIntervalMinutes,
        auto_refresh_on_startup: Bool = true,
        main_window_on_startup: String = "visible",
        theme_mode: String = "system"
    ) {
        self.router_ip = router_ip
        self.router_password = router_password
        self.auto_refresh_interval = Self.sanitizedRefreshIntervalMinutes(auto_refresh_interval)
        self.auto_refresh_on_startup = auto_refresh_on_startup
        self.main_window_on_startup = main_window_on_startup
        self.theme_mode = theme_mode
    }

    private enum CodingKeys: String, CodingKey {
        case router_ip
        case router_password
        case auto_refresh_interval
        case auto_refresh_on_startup
        case main_window_on_startup
        case theme_mode
    }

    /// Decodes legacy config files that may still contain a plaintext `router_password`.
    /// The decoded password stays in memory for migration/current session use.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.router_ip = try container.decode(String.self, forKey: .router_ip)
        self.router_password = try container.decodeIfPresent(String.self, forKey: .router_password) ?? ""
        self.auto_refresh_interval = try container.decode(Int.self, forKey: .auto_refresh_interval)
        self.auto_refresh_on_startup = try container.decode(Bool.self, forKey: .auto_refresh_on_startup)
        self.main_window_on_startup = try container.decode(String.self, forKey: .main_window_on_startup)
        self.theme_mode = try container.decode(String.self, forKey: .theme_mode)
    }

    /// Encodes every setting except `router_password`; the password is never written to the config file.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(router_ip, forKey: .router_ip)
        try container.encode(auto_refresh_interval, forKey: .auto_refresh_interval)
        try container.encode(auto_refresh_on_startup, forKey: .auto_refresh_on_startup)
        try container.encode(main_window_on_startup, forKey: .main_window_on_startup)
        try container.encode(theme_mode, forKey: .theme_mode)
    }

    public static let `default` = AppConfig()

    public var refreshIntervalMinutes: Int {
        Self.sanitizedRefreshIntervalMinutes(auto_refresh_interval)
    }

    public var refreshIntervalSeconds: Double {
        Double(refreshIntervalMinutes) * 60.0
    }

    /// Typed wrapper around the persisted `theme_mode` string, falling back to `.system`.
    public var themeMode: ThemeMode {
        get { ThemeMode(rawValue: theme_mode) ?? .system }
        set { theme_mode = newValue.rawValue }
    }

    /// Typed wrapper around the persisted `main_window_on_startup` string, falling back to `.visible`.
    public var startupVisibility: StartupVisibility {
        get { StartupVisibility(rawValue: main_window_on_startup) ?? .visible }
        set { main_window_on_startup = newValue.rawValue }
    }

    /// Clamps a polling interval to the supported 1...1440 minute range.
    public static func sanitizedRefreshIntervalMinutes(_ minutes: Int) -> Int {
        min(max(minutes, minimumRefreshIntervalMinutes), maximumRefreshIntervalMinutes)
    }

    /// Default config file URL under Application Support. Does not create directories.
    public static func defaultConfigURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("RouterCheck", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    /// Loads config from `url`, or the default Application Support location when `url` is nil.
    /// Stored values 1...1440 are minutes. Larger values are legacy milliseconds: convert with
    /// integer division by 60,000, then clamp to 1...1440. Normalized values are written back.
    ///
    /// This is a file-only helper for legacy callers; production loading (including Keychain
    /// migration and malformed-file warnings) goes through `ConfigStore`.
    public static func load(from url: URL? = nil) -> AppConfig {
        let fileURL = url ?? defaultConfigURL()
        guard let data = try? Data(contentsOf: fileURL),
              var config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return .default
        }

        var needsRewrite = false
        if let normalizedHost = try? RouterHostValidator.normalize(config.router_ip) {
            if normalizedHost != config.router_ip {
                config.router_ip = normalizedHost
                needsRewrite = true
            }
        } else {
            // An invalid persisted host must never be used for requests; empty means settings are needed.
            config.router_ip = ""
        }

        let stored = config.auto_refresh_interval
        let migrated = stored > maximumRefreshIntervalMinutes
            ? stored / legacyMillisecondsPerMinute
            : stored
        let sanitized = sanitizedRefreshIntervalMinutes(migrated)
        if sanitized != stored {
            config.auto_refresh_interval = sanitized
            needsRewrite = true
        }
        // Never drop an unmigrated legacy plaintext password by rewriting this file here.
        if needsRewrite && config.router_password.isEmpty {
            try? config.save(to: fileURL)
        }
        return config
    }

    /// Saves the non-secret config fields to `url` (or the default Application Support location).
    /// The config file is created with mode 0600 inside a 0700 directory.
    public func save(to url: URL? = nil) throws {
        let fileURL = url ?? Self.defaultConfigURL()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try Self.writeConfigData(data, to: fileURL)
    }

    static func isDefaultConfigDirectory(_ directory: URL) -> Bool {
        directory.standardizedFileURL.path == defaultConfigURL().deletingLastPathComponent().standardizedFileURL.path
    }

    static func writeConfigData(_ data: Data, to fileURL: URL) throws {
        let fileManager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        let directoryExisted = fileManager.fileExists(atPath: directory.path)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        // Only enforce 0700 on the app-owned default directory or a newly created private directory;
        // never change permissions of an arbitrary existing injected parent directory.
        if isDefaultConfigDirectory(directory) || !directoryExisted {
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }

        let temporaryURL = directory.appendingPathComponent(".\(fileURL.lastPathComponent).tmp-\(UUID().uuidString)")
        guard fileManager.createFile(
            atPath: temporaryURL.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw AppConfigFileError.writeFailed("Geçici ayar dosyası oluşturulamadı.")
        }

        do {
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporaryURL.path)
            guard rename(temporaryURL.path, fileURL.path) == 0 else {
                let code = errno
                throw AppConfigFileError.writeFailed(String(cString: strerror(code)))
            }
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw error
        }
    }
}

enum AppConfigFileError: Error, LocalizedError {
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .writeFailed(let reason):
            return "Ayar dosyası yazılamadı: \(reason)"
        }
    }
}
