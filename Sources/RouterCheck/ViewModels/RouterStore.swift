import SwiftUI
import Observation

public enum ConnectionStatus: Equatable, Sendable {
    case offline
    case connecting
    case loggingIn
    case connected
    case error(String)

    public var title: String {
        switch self {
        case .offline: return "Çevrimdışı"
        case .connecting: return "Bağlanıyor..."
        case .loggingIn: return "Giriş Yapılıyor..."
        case .connected: return "Bağlı"
        case .error(let msg): return "Hata: \(msg)"
        }
    }

    public var color: Color {
        switch self {
        case .offline: return .secondary
        case .connecting, .loggingIn: return .orange
        case .connected: return Color(red: 0.18, green: 0.84, blue: 0.45)
        case .error: return Color(red: 0.96, green: 0.26, blue: 0.35)
        }
    }
}

@Observable
@MainActor
public final class RouterStore {
    public var config: AppConfig
    public var routerData: RouterData?
    public var status: ConnectionStatus = .offline
    public var isRefreshing: Bool = false
    public var autoRefresh: Bool = true
    public var lastUpdate: Date?
    public var errorMessage: String?
    /// Latest config load/save warning or error shown in the UI. Cleared after a successful save or dismissal.
    public var configErrorMessage: String?

    // Sparklines history (max 50 items)
    public var rsrpHistory: [Double] = []
    public var sinrHistory: [Double] = []
    public var dlHistory: [Double] = []
    public var ulHistory: [Double] = []

    // Settings sheet
    public var isSettingsPresented: Bool = false

    // Cell Recovery state
    public var recoveryStep: RecoveryStep = .idle
    public var recoveryMessage: String = ""
    public var recoveryProgress: Double = 0.0
    public var recoveryCleanupError: String?
    public var isRecoveryCleanupRetrying: Bool = false
    private var abortRecoveryRequested: Bool = false

    public var isRecovering: Bool {
        !recoveryStep.isTerminal
    }

    public var canStartRecovery: Bool {
        !isRecovering && recoveryStep != .cleanupFailed
    }

    public var isRecoveryOperationActive: Bool {
        isRecovering || isRecoveryCleanupRetrying
    }

    private let client: any RouterClient
    private let recoveryClock: RecoveryClock
    private let persistConfig: (AppConfig) throws -> Void
    private var pollingTask: Task<Void, Never>?
    private var inFlightRefreshTask: Task<Void, Never>?
    private var inFlightLoginTask: Task<Void, Never>?

    public var colorScheme: ColorScheme? {
        switch config.theme_mode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    public static func applyThemeMode(_ mode: String) {
        DispatchQueue.main.async {
            let app = NSApplication.shared
            switch mode {
            case "light":
                app.appearance = NSAppearance(named: .aqua)
            case "dark":
                app.appearance = NSAppearance(named: .darkAqua)
            default:
                app.appearance = nil
            }
        }
    }

    // Window visibility state
    public var isWindowVisible: Bool = true

    public static func showMainWindow() {
        WindowManager.shared.showMainWindow()
    }

    public static func hideMainWindow() {
        WindowManager.shared.hideMainWindow()
    }

    public func toggleMainWindow() {
        WindowManager.shared.toggleMainWindow()
    }

    public init(recoveryClock: RecoveryClock = .live) {
        let configStore = ConfigStore(passwordStore: KeychainPasswordStore())
        let loadResult = configStore.load()
        let loadedConfig = loadResult.config
        self.config = loadedConfig
        self.autoRefresh = loadedConfig.auto_refresh_on_startup
        self.isWindowVisible = (loadedConfig.main_window_on_startup != "hidden")
        self.client = ZTEClient(host: loadedConfig.router_ip)
        self.recoveryClock = recoveryClock
        self.persistConfig = { config in
            try configStore.save(config)
        }
        self.configErrorMessage = loadResult.warningMessage

        WindowManager.shared.store = self

        Self.applyThemeMode(loadedConfig.theme_mode)

        if loadedConfig.auto_refresh_on_startup {
            startPolling()
        }
    }

    init(
        config: AppConfig,
        client: any RouterClient,
        recoveryClock: RecoveryClock = .live,
        persistConfig: @escaping (AppConfig) throws -> Void = { try $0.save() },
        configErrorMessage: String? = nil
    ) {
        self.config = config
        self.autoRefresh = false
        self.isWindowVisible = true
        self.client = client
        self.recoveryClock = recoveryClock
        self.persistConfig = persistConfig
        self.configErrorMessage = configErrorMessage
    }

    // MARK: - Polling Management

    public func startPolling() {
        guard !isRecoveryOperationActive else { return }
        stopPolling()
        autoRefresh = true
        pollingTask = Task { [weak self] in
            guard let self = self else { return }
            // Immediately perform a refresh upon starting or resuming polling
            await self.refresh()

            while !Task.isCancelled {
                let interval = self.config.refreshIntervalSeconds
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled else { break }
                await self.refresh()
            }
        }
    }

    public func stopPolling() {
        autoRefresh = false
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func stopPollingAndWait() async {
        autoRefresh = false
        let task = pollingTask
        pollingTask = nil
        task?.cancel()
        await task?.value
    }

    public func toggleAutoRefresh() {
        if autoRefresh {
            stopPolling()
        } else {
            startPolling()
        }
    }

    // MARK: - Refresh & Telemetry Fetching

    public func refresh() async {
        guard !isRecoveryOperationActive else { return }
        await performTrackedRefresh()
    }

    private func waitForInFlightNetworkWork() async {
        if let task = inFlightLoginTask {
            await task.value
        }
        if let task = inFlightRefreshTask {
            await task.value
        }
    }

    private func performTrackedRefresh() async {
        if let task = inFlightRefreshTask {
            await task.value
            return
        }
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performRefresh()
        }
        inFlightRefreshTask = task
        await task.value
    }

    private func performRefresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            inFlightRefreshTask = nil
        }

        do {
            if case .offline = status {
                status = .connecting
            }

            var data: RouterData
            do {
                data = try await client.fetchRouterData()
            } catch ZTEError.notLoggedIn {
                // Needs authentication
                status = .loggingIn
                try await client.login(password: config.router_password)
                data = try await client.fetchRouterData()
            }

            // Verify if authentication was required (e.g. empty network_provider on MF286R)
            if data.network_provider == nil || data.network_provider?.isEmpty == true {
                status = .loggingIn
                try await client.login(password: config.router_password)
                data = try await client.fetchRouterData()
            }

            self.routerData = data
            self.status = .connected
            self.lastUpdate = Date()
            self.errorMessage = nil

            // Append Sparklines
            if let rsrp = data.rsrpValue {
                rsrpHistory.append(Double(rsrp))
                if rsrpHistory.count > 50 { rsrpHistory.removeFirst() }
            }
            if let sinr = data.sinrValue {
                sinrHistory.append(sinr)
                if sinrHistory.count > 50 { sinrHistory.removeFirst() }
            }
            if let dl = data.dlSpeedBps {
                dlHistory.append(dl)
                if dlHistory.count > 50 { dlHistory.removeFirst() }
            }
            if let ul = data.ulSpeedBps {
                ulHistory.append(ul)
                if ulHistory.count > 50 { ulHistory.removeFirst() }
            }

        } catch {
            let desc = error.localizedDescription
            self.status = .error(desc)
            self.errorMessage = desc
        }
    }

    // MARK: - Authentication Actions

    public func login() async {
        guard !isRecoveryOperationActive else { return }
        if let task = inFlightLoginTask {
            await task.value
            return
        }
        status = .loggingIn
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performLogin()
        }
        inFlightLoginTask = task
        await task.value
    }

    private func performLogin() async {
        defer {
            inFlightLoginTask = nil
        }
        do {
            try await client.login(password: config.router_password)
            await refresh()
        } catch {
            status = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    public func logout() async {
        guard !isRecoveryOperationActive else { return }
        do {
            try await client.logout()
            self.routerData = nil
            self.status = .offline
            self.rsrpHistory.removeAll()
            self.sinrHistory.removeAll()
            self.dlHistory.removeAll()
            self.ulHistory.removeAll()
            self.lastUpdate = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Network Control Actions

    public func disconnectPPP() async {
        guard !isRecoveryOperationActive else { return }
        do {
            try await client.disconnectNetwork()
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func connectPPP() async {
        guard !isRecoveryOperationActive else { return }
        do {
            try await client.connectNetwork()
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func setBearerPreference(_ preference: String) async {
        guard !isRecoveryOperationActive else { return }
        do {
            try await client.setBearerPreference(preference)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Cell Recovery Workflow

    public func startCellRecovery() async {
        guard canStartRecovery else { return }
        abortRecoveryRequested = false
        recoveryCleanupError = nil
        recoveryStep = .disconnecting
        recoveryProgress = 0.05
        recoveryMessage = "Router oturumu doğrulanıyor..."

        let wasAutoRefresh = autoRefresh
        if autoRefresh {
            await stopPollingAndWait()
        }
        await waitForInFlightNetworkWork()

        if status != .connected {
            await performTrackedRefresh()
            if status != .connected {
                let message = errorMessage ?? ZTEError.notLoggedIn.localizedDescription
                recoveryStep = .failed
                recoveryMessage = "Hata: \(message)"
                if wasAutoRefresh {
                    startPolling()
                }
                return
            }
        }

        let workflow = CellRecoveryWorkflow(
            client: client,
            clock: recoveryClock,
            isAborted: { [weak self] in self?.abortRecoveryRequested ?? false },
            onProgress: { [weak self] step, progress, message in
                guard let self else { return }
                self.recoveryStep = step
                self.recoveryProgress = progress
                self.recoveryMessage = message
            }
        )
        let outcome = await workflow.run()
        applyRecoveryOutcome(outcome)

        if wasAutoRefresh {
            startPolling()
        } else {
            await refresh()
        }
    }

    public func abortCellRecovery() {
        guard isRecovering else { return }
        abortRecoveryRequested = true
        recoveryMessage = "İptal ediliyor..."
    }

    public func dismissRecovery() {
        guard recoveryStep != .cleanupFailed else { return }
        recoveryStep = .idle
        recoveryProgress = 0.0
        recoveryMessage = ""
        recoveryCleanupError = nil
    }

    public func retryRecoveryCleanup() async {
        guard recoveryStep == .cleanupFailed, !isRecoveryCleanupRetrying else { return }
        isRecoveryCleanupRetrying = true
        recoveryMessage = "Bağlantı geri yükleniyor..."

        let wasAutoRefresh = autoRefresh
        if autoRefresh {
            await stopPollingAndWait()
        }
        await waitForInFlightNetworkWork()

        let result = await CellRecoveryWorkflow.restoreNetwork(using: client)
        isRecoveryCleanupRetrying = false

        if result.succeeded {
            recoveryCleanupError = nil
            recoveryStep = .completed
            recoveryProgress = 1.0
            recoveryMessage = "Bağlantı ve eski mod geri yüklendi!"
            scheduleCompletedReset()
            if wasAutoRefresh {
                startPolling()
            } else {
                await refresh()
            }
        } else {
            let details = result.failureMessages.joined(separator: " ")
            recoveryCleanupError = details
            recoveryStep = .cleanupFailed
            recoveryMessage = "Bağlantı hâlâ geri yüklenemedi: \(details)"
            if wasAutoRefresh {
                startPolling()
            }
        }
    }

    private func applyRecoveryOutcome(_ outcome: CellRecoveryOutcome) {
        switch outcome {
        case .completed:
            recoveryCleanupError = nil
            recoveryStep = .completed
            recoveryProgress = 1.0
            recoveryMessage = "Hücre kurtarma başarıyla tamamlandı!"
            scheduleCompletedReset()
        case .cancelled(let cleanup):
            if cleanup.succeeded {
                recoveryCleanupError = nil
                recoveryStep = .idle
                recoveryProgress = 0.0
                recoveryMessage = "Hücre kurtarma kullanıcı tarafından iptal edildi."
            } else {
                let details = cleanup.failureMessages.joined(separator: " ")
                recoveryCleanupError = details
                recoveryStep = .cleanupFailed
                recoveryMessage = "İptal edildi, ancak eski bağlantı ayarları geri yüklenemedi: \(details)"
            }
        case .failed(let message, let cleanup):
            if cleanup.succeeded {
                recoveryCleanupError = nil
                recoveryStep = .failed
                recoveryMessage = "Hata: \(message)"
            } else {
                let details = cleanup.failureMessages.joined(separator: " ")
                recoveryCleanupError = details
                recoveryStep = .cleanupFailed
                recoveryMessage = "Hata: \(message) Eski bağlantı ayarları geri yüklenemedi: \(details)"
            }
        }
    }

    private func scheduleCompletedReset() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self else { return }
            if self.recoveryStep == .completed {
                self.recoveryStep = .idle
            }
        }
    }

    // MARK: - Config Updating

    @discardableResult
    public func updateConfig(
        ip: String,
        password: String,
        intervalMinutes: Int,
        autoRefreshOnStartup: Bool,
        mainWindowOnStartup: String,
        themeMode: String
    ) -> Bool {
        guard !isRecoveryOperationActive else { return false }
        let trimmedIp = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitizedInterval = AppConfig.sanitizedRefreshIntervalMinutes(intervalMinutes)
        let hostChanged = (config.router_ip != trimmedIp)
        let intervalChanged = (config.auto_refresh_interval != sanitizedInterval)

        var updated = config
        updated.router_ip = trimmedIp
        updated.router_password = password
        updated.auto_refresh_interval = sanitizedInterval
        updated.auto_refresh_on_startup = autoRefreshOnStartup
        updated.main_window_on_startup = mainWindowOnStartup
        updated.theme_mode = themeMode

        do {
            try persistConfig(updated)
        } catch {
            configErrorMessage = "Ayarlar kaydedilemedi: \(error.localizedDescription)"
            return false
        }

        config = updated
        configErrorMessage = nil
        Self.applyThemeMode(themeMode)

        Task {
            if hostChanged {
                await client.updateHost(trimmedIp)
                await client.resetSession()
            }
            if intervalChanged && autoRefresh {
                startPolling()
            }
        }
        return true
    }

    public func clearConfigError() {
        configErrorMessage = nil
    }
}
