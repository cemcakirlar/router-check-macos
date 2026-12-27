import Foundation

public struct AppConfig: Codable, Sendable, Equatable {
    public static let minimumRefreshIntervalMinutes = 1
    public static let maximumRefreshIntervalMinutes = 1440
    private static let legacyMillisecondsPerMinute = 60_000

    public var router_ip: String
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

    public static let `default` = AppConfig()

    public var refreshIntervalMinutes: Int {
        Self.sanitizedRefreshIntervalMinutes(auto_refresh_interval)
    }

    public var refreshIntervalSeconds: Double {
        Double(refreshIntervalMinutes) * 60.0
    }

    /// Clamps a polling interval to the supported 1...1440 minute range.
    public static func sanitizedRefreshIntervalMinutes(_ minutes: Int) -> Int {
        min(max(minutes, minimumRefreshIntervalMinutes), maximumRefreshIntervalMinutes)
    }

    private static var configURL: URL {
        let fileManager = FileManager.default
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("RouterCheck", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("config.json")
    }

    /// Loads config from `url`, or the default Application Support location when `url` is nil.
    /// Stored values 1...1440 are minutes. Larger values are legacy milliseconds: convert with
    /// integer division by 60,000, then clamp to 1...1440. Normalized values are written back.
    public static func load(from url: URL? = nil) -> AppConfig {
        let fileURL = url ?? configURL
        guard let data = try? Data(contentsOf: fileURL),
              var config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return .default
        }

        let stored = config.auto_refresh_interval
        let migrated = stored > maximumRefreshIntervalMinutes
            ? stored / legacyMillisecondsPerMinute
            : stored
        let sanitized = sanitizedRefreshIntervalMinutes(migrated)
        if sanitized != stored {
            config.auto_refresh_interval = sanitized
            config.save(to: fileURL)
        }
        return config
    }

    /// Saves config to `url`, or the default Application Support location when `url` is nil.
    public func save(to url: URL? = nil) {
        let fileURL = url ?? Self.configURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(self)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("Failed to save config: \(error)")
        }
    }
}
