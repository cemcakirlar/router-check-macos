import Foundation

/// Tabs shown in the settings sheet, in display order.
public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case startup
    case router
    case about

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: return "Genel"
        case .startup: return "Başlangıç"
        case .router: return "Router"
        case .about: return "Hakkında"
        }
    }

    public var systemImage: String {
        switch self {
        case .general: return "gear"
        case .startup: return "power"
        case .router: return "wifi.router"
        case .about: return "info.circle"
        }
    }

    public var accessibilityIdentifier: String {
        "settings.tab.\(rawValue)"
    }
}

/// Editable copy of the settings values. Edits stay in the draft until `save(to:)`;
/// cancelling only reverts the live theme preview.
public struct SettingsDraft: Equatable, Sendable {
    public static let intervalPresets = [1, 2, 5, 10, 15, 30]

    public var routerIp: String
    public var routerPassword: String
    public var refreshIntervalMinutes: Int
    public var autoRefreshOnStartup: Bool
    public var showWindowOnStartup: Bool
    public var themeMode: ThemeMode
    public var saveErrorMessage: String?

    public init(
        routerIp: String = "",
        routerPassword: String = "",
        refreshIntervalMinutes: Int = AppConfig.minimumRefreshIntervalMinutes,
        autoRefreshOnStartup: Bool = true,
        showWindowOnStartup: Bool = true,
        themeMode: ThemeMode = .system
    ) {
        self.routerIp = routerIp
        self.routerPassword = routerPassword
        self.refreshIntervalMinutes = refreshIntervalMinutes
        self.autoRefreshOnStartup = autoRefreshOnStartup
        self.showWindowOnStartup = showWindowOnStartup
        self.themeMode = themeMode
    }

    public init(config: AppConfig) {
        self.init(
            routerIp: config.router_ip,
            routerPassword: config.router_password,
            refreshIntervalMinutes: config.refreshIntervalMinutes,
            autoRefreshOnStartup: config.auto_refresh_on_startup,
            showWindowOnStartup: config.startupVisibility != .hidden,
            themeMode: config.themeMode
        )
    }

    public var hostValidationError: String? {
        RouterHostValidator.validationMessage(for: routerIp)
    }

    public static func saveBlockedReason(
        isRecoveryOperationActive: Bool,
        isActionInFlight: Bool,
        hasPendingConfirmation: Bool,
        isReconnectingAfterSettingsChange: Bool
    ) -> String? {
        if isRecoveryOperationActive {
            return "Kurtarma veya bağlantı geri yükleme sürerken ayarlar kaydedilemez."
        }
        if isActionInFlight || hasPendingConfirmation {
            return "İşlem sürerken ayarlar kaydedilemez."
        }
        if isReconnectingAfterSettingsChange {
            return "Yeni router bağlantısı kuruluyor; ayarlar şimdi kaydedilemez."
        }
        return nil
    }

    @MainActor
    public func saveBlockedReason(in store: RouterStore) -> String? {
        Self.saveBlockedReason(
            isRecoveryOperationActive: store.isRecoveryOperationActive,
            isActionInFlight: store.isActionInFlight,
            hasPendingConfirmation: store.pendingConfirmation != nil,
            isReconnectingAfterSettingsChange: store.isReconnectingAfterSettingsChange
        )
    }

    /// Applies the draft to the store. Returns true only when the store accepted the configuration.
    @MainActor
    @discardableResult
    public mutating func save(to store: RouterStore) -> Bool {
        let visibility: StartupVisibility = showWindowOnStartup ? .visible : .hidden
        let saved = store.updateConfig(
            ip: routerIp,
            password: routerPassword,
            intervalMinutes: AppConfig.sanitizedRefreshIntervalMinutes(refreshIntervalMinutes),
            autoRefreshOnStartup: autoRefreshOnStartup,
            mainWindowOnStartup: visibility.rawValue,
            themeMode: themeMode.rawValue
        )
        if saved {
            saveErrorMessage = nil
        } else {
            saveErrorMessage = store.configErrorMessage ?? saveBlockedReason(in: store) ?? "Kaydetme engellendi."
        }
        return saved
    }

    /// Applies the draft theme as a live preview without persisting it.
    @MainActor
    public func applyThemePreview(
        using applyTheme: @MainActor (ThemeMode) -> Void = { RouterStore.applyThemeMode($0) }
    ) {
        applyTheme(themeMode)
    }

    /// Restores the persisted theme after a live preview change is cancelled.
    @MainActor
    public func revertThemePreview(
        in store: RouterStore,
        using applyTheme: @MainActor (ThemeMode) -> Void = { RouterStore.applyThemeMode($0) }
    ) {
        applyTheme(store.config.themeMode)
    }
}
