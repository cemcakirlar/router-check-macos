import Foundation

/// Single source for app version strings read from the bundle's `Info.plist`.
public struct AppVersion: Equatable, Sendable {
    public static let fallbackVersion = "1.0.0"

    public let version: String
    public let build: String?

    public init(version: String, build: String? = nil) {
        let trimmedVersion = version.trimmingCharacters(in: .whitespacesAndNewlines)
        self.version = trimmedVersion.isEmpty ? Self.fallbackVersion : trimmedVersion

        let trimmedBuild = build?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.build = trimmedBuild.isEmpty ? nil : trimmedBuild
    }

    public init(infoDictionary: [String: Any]?) {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = infoDictionary?["CFBundleVersion"] as? String
        self.init(version: version, build: build)
    }

    public static var current: AppVersion {
        AppVersion(infoDictionary: Bundle.main.infoDictionary)
    }

    /// Compact display for the popover and main window footer, for example `v1.1.2 (5)`.
    public var compactDisplay: String {
        guard let build else { return "v\(version)" }
        return "v\(version) (\(build))"
    }

    /// Build label for the About panel, for example `Build 5`; nil when no build is available.
    public var aboutBuildLabel: String? {
        guard let build else { return nil }
        return "Build \(build)"
    }

    /// Full About display for in-app surfaces, for example `Sürüm 1.1.2 (Build 5)`.
    public var aboutDisplay: String {
        guard let aboutBuildLabel else { return "Sürüm \(version)" }
        return "Sürüm \(version) (\(aboutBuildLabel))"
    }
}
