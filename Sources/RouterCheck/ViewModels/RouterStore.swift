import SwiftUI
import Observation
import Foundation

public enum ActionFeedback: Equatable, Sendable {
    case success(String)
    case error(String)

    public var message: String {
        switch self {
        case .success(let message), .error(let message):
            return message
        }
    }

    public var isError: Bool {
        if case .error = self {
            return true
        }
        return false
    }
}

public enum RouterAction: Equatable, Sendable {
    case login
    case logout
    case pppDisconnect
    case pppConnect
    case bearer(String)
}

public enum ConfirmationSource: Equatable, Sendable {
    case mainWindow
    case popover
}

public enum PendingAction: Equatable, Sendable {
    case disconnectPPP
    case startCellRecovery
    case logout

    public var title: String {
        switch self {
        case .disconnectPPP:
            return "PPP bağlantısını kes?"
        case .startCellRecovery:
            return "Hücre kurtarma başlatılsın mı?"
        case .logout:
            return "Çıkış yapılsın mı?"
        }
    }

    public var message: String {
        switch self {
        case .disconnectPPP:
            return "İnternet bağlantısı kesilecek; bağlı cihazlar çevrimdışı kalacak."
        case .startCellRecovery:
            return "İnternet bağlantısı geçici olarak kesilecek, router 3G'ye alınıp yeniden 4G/5G'ye bağlanacak."
        case .logout:
            return "Router oturumu kapatılacak, otomatik yenileme durdurulacak ve yerel veriler temizlenecek. Tekrar giriş yapana kadar otomatik giriş yapılmayacak."
        }
    }

    public var confirmButtonTitle: String {
        switch self {
        case .disconnectPPP:
            return "Bağlantıyı Kes"
        case .startCellRecovery:
            return "Başlat"
        case .logout:
            return "Çıkış Yap"
        }
    }
}

public struct PendingConfirmation: Equatable, Sendable {
    public let action: PendingAction
    public let source: ConfirmationSource

    public init(action: PendingAction, source: ConfirmationSource) {
        self.action = action
        self.source = source
    }
}

public enum DataFreshness: Equatable, Sendable {
    case unavailable
    case live
    case stale
    case paused
}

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
    /// Timestamp of the last successful refresh; stale data keeps its old timestamp.
    public var lastUpdate: Date?
    /// True after the latest refresh failed; old data remains visible but is marked stale.
    public private(set) var lastRefreshFailed: Bool = false
    public var errorMessage: String?
    /// Optional sanitized technical detail displayed behind an expandable disclosure view.
    public var technicalErrorDetail: String?
    /// True after an explicit logout until the user logs in again or changes credentials.
    public private(set) var isLoggedOut: Bool = false

    /// Explicit freshness of the displayed telemetry, independent of `status`.
    public var dataFreshness: DataFreshness {
        guard routerData != nil else { return .unavailable }
        if lastRefreshFailed { return .stale }
        if !autoRefresh { return .paused }
        return .live
    }
    /// Latest config load/save warning or error shown in the UI. Cleared after a successful save or dismissal.
    public var configErrorMessage: String?
    /// Visible result of the latest manual action, independent of `status`.
    public private(set) var actionFeedback: ActionFeedback?
    /// Action currently awaiting a network command; blocks duplicate/overlapping actions.
    public private(set) var activeAction: RouterAction?
    /// Destructive action waiting for explicit user confirmation.
    public private(set) var pendingConfirmation: PendingConfirmation?

    public var isActionInFlight: Bool {
        activeAction != nil
    }

    public var isReconnectingAfterSettingsChange: Bool {
        isReconfiguringAfterSettingsChange
    }

    public var hasValidRouterHost: Bool {
        (try? RouterHostValidator.normalize(config.router_ip)) != nil
    }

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
    private var configUpdateTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0
    private var isReconfiguringAfterSettingsChange = false
    private var shouldRefreshAfterDeferredReconnect = false
    private var resumeAutoRefreshAfterLogin = false
    private var hasAttemptedEmptyTelemetryRelogin = false
    /// Login error from the one empty-provider re-login attempt. Later polls
    /// rethrow this instead of replacing it with a session error.
    private var lastEmptyTelemetryReloginError: Error?

    public var colorScheme: ColorScheme? {
        switch config.themeMode {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    public static func applyThemeMode(_ mode: ThemeMode) {
        DispatchQueue.main.async {
            let app = NSApplication.shared
            switch mode {
            case .light:
                app.appearance = NSAppearance(named: .aqua)
            case .dark:
                app.appearance = NSAppearance(named: .darkAqua)
            case .system:
                app.appearance = nil
            }
        }
    }

    public static func applyThemeMode(_ mode: String) {
        applyThemeMode(ThemeMode(rawValue: mode) ?? .system)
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
        let hasValidHost = loadResult.isRouterHostValid
        self.config = loadedConfig
        self.autoRefresh = hasValidHost ? loadedConfig.auto_refresh_on_startup : false
        self.isWindowVisible = (loadedConfig.startupVisibility != .hidden)
        self.client = ZTEClient(host: loadedConfig.router_ip)
        self.recoveryClock = recoveryClock
        self.persistConfig = { config in
            try configStore.save(config)
        }
        self.configErrorMessage = loadResult.warningMessage

        WindowManager.shared.store = self

        Self.applyThemeMode(loadedConfig.theme_mode)

        if hasValidHost && loadedConfig.auto_refresh_on_startup {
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
        startPollingLoop(refreshImmediately: true)
    }

    private func startPollingLoop(refreshImmediately: Bool) {
        guard hasValidRouterHost,
              !isLoggedOut,
              !isRecoveryOperationActive,
              activeAction == nil,
              !isReconfiguringAfterSettingsChange else { return }
        let previousPolling = pollingTask
        previousPolling?.cancel()
        let previousRefresh = inFlightRefreshTask
        previousRefresh?.cancel()
        autoRefresh = true
        pollingTask = Task { [weak self] in
            guard let self else { return }
            // Wait for the previous polling loop and its cancelled refresh to finish before
            // starting a new cycle, so a cancelled request cannot skip this cycle's refresh.
            await previousPolling?.value
            await previousRefresh?.value
            guard !Task.isCancelled else { return }
            await self.runPollingLoop(refreshImmediately: refreshImmediately)
        }
    }

    private func restartPollingTimer() {
        guard autoRefresh, !isRecoveryOperationActive, activeAction == nil, !isReconfiguringAfterSettingsChange else { return }
        let previousPolling = pollingTask
        previousPolling?.cancel()
        pollingTask = Task { [weak self] in
            guard let self else { return }
            await previousPolling?.value
            guard !Task.isCancelled else { return }
            await self.runPollingLoop(refreshImmediately: false)
        }
    }

    private func runPollingLoop(refreshImmediately: Bool) async {
        if refreshImmediately {
            await refresh()
        }

        while !Task.isCancelled {
            let interval = config.refreshIntervalSeconds
            do {
                try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            } catch {
                break
            }
            guard !Task.isCancelled else { break }
            await refresh()
        }
    }

    public func stopPolling() {
        autoRefresh = false
        let task = pollingTask
        pollingTask = nil
        let refresh = inFlightRefreshTask
        task?.cancel()
        refresh?.cancel()
    }

    private func stopPollingAndWait() async {
        autoRefresh = false
        let task = pollingTask
        pollingTask = nil
        let refresh = inFlightRefreshTask
        task?.cancel()
        refresh?.cancel()
        await task?.value
        await refresh?.value
    }

    public func toggleAutoRefresh() {
        guard !isReconfiguringAfterSettingsChange else { return }
        if autoRefresh {
            stopPolling()
        } else {
            startPolling()
        }
    }

    // MARK: - Refresh & Telemetry Fetching

    private func resetEmptyTelemetryReloginGuard() {
        hasAttemptedEmptyTelemetryRelogin = false
        lastEmptyTelemetryReloginError = nil
    }

    public func refresh() async {
        guard hasValidRouterHost,
              !isLoggedOut,
              !isRecoveryOperationActive,
              activeAction == nil,
              !isReconfiguringAfterSettingsChange else { return }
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
        let generation = refreshGeneration
        let statusBeforeRefresh = status
        defer {
            isRefreshing = false
            inFlightRefreshTask = nil
        }

        func stopIfStaleOrCancelled() -> Bool {
            if generation != refreshGeneration {
                return true
            }
            if Task.isCancelled {
                status = statusBeforeRefresh
                return true
            }
            return false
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
                if stopIfStaleOrCancelled() { return }
                if isLoggedOut || activeAction == .logout {
                    if isLoggedOut { status = .offline }
                    return
                }
                status = .loggingIn
                try await client.login(password: config.router_password)
                if stopIfStaleOrCancelled() { return }
                data = try await client.fetchRouterData()
            }
            if stopIfStaleOrCancelled() { return }

            // `network_provider` is the login-required signal. Public fields such as
            // network type, firmware, IMEI, PPP status, or SMS count can arrive
            // without a session and must not be treated as proof of login.
            // Re-login at most once while the provider stays empty so later polls
            // do not loop; the guard resets after a non-empty provider, explicit
            // login, logout, or a host/password change.
            if data.isMissingNetworkProvider {
                if isLoggedOut || activeAction == .logout {
                    if isLoggedOut { status = .offline }
                    return
                }
                if !hasAttemptedEmptyTelemetryRelogin {
                    hasAttemptedEmptyTelemetryRelogin = true
                    status = .loggingIn
                    do {
                        try await client.login(password: config.router_password)
                    } catch {
                        if Self.isCancellationError(error) || Task.isCancelled {
                            resetEmptyTelemetryReloginGuard()
                        } else {
                            // Keep the original login failure. Later polls must not
                            // replace it with a session error after the guard is set.
                            lastEmptyTelemetryReloginError = error
                        }
                        throw error
                    }
                    lastEmptyTelemetryReloginError = nil
                    if stopIfStaleOrCancelled() { return }
                    data = try await client.fetchRouterData()
                    if stopIfStaleOrCancelled() { return }
                } else if let lastEmptyTelemetryReloginError {
                    throw lastEmptyTelemetryReloginError
                }
                if data.isMissingNetworkProvider {
                    // Login did not restore a session. Do not mark the refresh
                    // connected with public fields that hide the failure.
                    throw ZTEError.sessionNotEstablished
                }
                resetEmptyTelemetryReloginGuard()
            } else {
                resetEmptyTelemetryReloginGuard()
            }

            if stopIfStaleOrCancelled() { return }
            self.routerData = data
            self.status = .connected
            self.lastUpdate = Date()
            self.lastRefreshFailed = false
            self.errorMessage = nil
            self.technicalErrorDetail = nil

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
            if generation != refreshGeneration {
                return
            }
            if Self.isCancellationError(error) || Task.isCancelled {
                status = statusBeforeRefresh
                return
            }
            let presentation = ErrorPresentation.from(error)
            self.status = .error(presentation.statusLabel)
            self.errorMessage = presentation.userMessage
            self.technicalErrorDetail = presentation.technicalDetail
            self.lastRefreshFailed = true
        }
    }

    // MARK: - Action State and Confirmation

    private func beginAction(_ action: RouterAction) -> Bool {
        guard hasValidRouterHost,
              !isRecoveryOperationActive,
              activeAction == nil,
              !isReconfiguringAfterSettingsChange else { return false }
        pendingConfirmation = nil
        shouldRefreshAfterDeferredReconnect = false
        actionFeedback = nil
        activeAction = action
        return true
    }

    public func requestDisconnectPPP(source: ConfirmationSource = .mainWindow) {
        guard hasValidRouterHost,
              !isRecoveryOperationActive,
              activeAction == nil,
              pendingConfirmation == nil,
              !isReconfiguringAfterSettingsChange else { return }
        pendingConfirmation = PendingConfirmation(action: .disconnectPPP, source: source)
    }

    public func requestStartCellRecovery(source: ConfirmationSource = .mainWindow) {
        guard hasValidRouterHost,
              canStartRecovery,
              !isRecoveryOperationActive,
              activeAction == nil,
              pendingConfirmation == nil,
              !isReconfiguringAfterSettingsChange else { return }
        pendingConfirmation = PendingConfirmation(action: .startCellRecovery, source: source)
    }

    public func requestLogout(source: ConfirmationSource = .mainWindow) {
        guard hasValidRouterHost,
              !isRecoveryOperationActive,
              activeAction == nil,
              pendingConfirmation == nil,
              !isReconfiguringAfterSettingsChange else { return }
        pendingConfirmation = PendingConfirmation(action: .logout, source: source)
    }

    public func cancelPendingConfirmation() {
        pendingConfirmation = nil
        triggerDeferredRefreshIfPossible()
    }

    private func triggerDeferredRefreshIfPossible() {
        guard shouldRefreshAfterDeferredReconnect,
              !isReconfiguringAfterSettingsChange,
              !isRecoveryOperationActive,
              activeAction == nil,
              pendingConfirmation == nil else { return }
        shouldRefreshAfterDeferredReconnect = false
        Task { [weak self] in
            guard let self else { return }
            await self.performTrackedRefresh()
        }
    }

    public func confirmPendingConfirmation() async {
        guard !isReconfiguringAfterSettingsChange, let pending = pendingConfirmation else { return }
        await performConfirmedAction(pending)
    }

    public func performConfirmedAction(_ pending: PendingConfirmation) async {
        guard !isReconfiguringAfterSettingsChange else { return }
        if pendingConfirmation == pending {
            pendingConfirmation = nil
        }
        switch pending.action {
        case .disconnectPPP:
            await disconnectPPP()
        case .startCellRecovery:
            await startCellRecovery()
        case .logout:
            await logout()
        }
    }

    public func clearActionFeedback() {
        actionFeedback = nil
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private static func actionErrorMessage(for error: Error, fallback: String) -> String {
        guard let zteError = error as? ZTEError else {
            return fallback
        }
        switch zteError {
        case .wrongPassword:
            return "Hatalı şifre. Lütfen router şifresini kontrol edin."
        case .invalidHost, .invalidURL:
            return "Router adresi geçersiz. Lütfen ayarları kontrol edin."
        case .notLoggedIn, .sessionNotEstablished:
            return "Router oturumu kurulamadı. Lütfen tekrar deneyin."
        case .networkError:
            return "Router'a ulaşılamadı. Lütfen bağlantıyı kontrol edip tekrar deneyin."
        case .loginFailed, .routerCommandFailed, .httpError, .decodingError:
            return fallback
        }
    }

    // MARK: - Authentication Actions

    public func login() async {
        guard beginAction(.login) else { return }
        if let task = inFlightLoginTask {
            await task.value
            activeAction = nil
            return
        }
        let statusBeforeLogin = status
        status = .loggingIn
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performLogin(statusBeforeLogin: statusBeforeLogin)
        }
        inFlightLoginTask = task
        await task.value
        if !isLoggedOut,
           resumeAutoRefreshAfterLogin,
           !isRecoveryOperationActive,
           activeAction == nil,
           !isReconfiguringAfterSettingsChange {
            resumeAutoRefreshAfterLogin = false
            startPollingLoop(refreshImmediately: false)
        }
    }

    private func performLogin(statusBeforeLogin: ConnectionStatus) async {
        defer {
            inFlightLoginTask = nil
            activeAction = nil
        }
        do {
            try await client.login(password: config.router_password)
            if Task.isCancelled {
                if status == .loggingIn { status = statusBeforeLogin }
                return
            }
            isLoggedOut = false
            resetEmptyTelemetryReloginGuard()
            if !isRecoveryOperationActive {
                await performTrackedRefresh()
                if Task.isCancelled {
                    if status == .loggingIn { status = statusBeforeLogin }
                    return
                }
                actionFeedback = .success("Giriş yapıldı.")
            }
        } catch {
            if Self.isCancellationError(error) || Task.isCancelled {
                if status == .loggingIn { status = statusBeforeLogin }
                return
            }
            let presentation = ErrorPresentation.from(error)
            status = .error(presentation.statusLabel)
            errorMessage = presentation.userMessage
            technicalErrorDetail = presentation.technicalDetail
            actionFeedback = .error(presentation.userMessage)
        }
    }

    public func logout() async {
        guard beginAction(.logout) else { return }
        defer {
            activeAction = nil
        }
        // Invalidate and cancel any in-flight refresh/polling before awaiting client.logout()
        // so it cannot trigger automatic re-login or write stale state while logout is in flight.
        let wasAutoRefresh = autoRefresh
        refreshGeneration &+= 1
        let previousPolling = pollingTask
        pollingTask = nil
        let previousRefresh = inFlightRefreshTask
        previousPolling?.cancel()
        previousRefresh?.cancel()

        do {
            try await client.logout()
            if Task.isCancelled {
                await previousPolling?.value
                await previousRefresh?.value
                activeAction = nil
                if wasAutoRefresh && !isLoggedOut && !isRecoveryOperationActive && !isReconfiguringAfterSettingsChange {
                    restartPollingTimer()
                }
                return
            }
            await stopPollingAndWait()
            await previousPolling?.value
            await previousRefresh?.value
            self.isLoggedOut = true
            resetEmptyTelemetryReloginGuard()
            self.resumeAutoRefreshAfterLogin = wasAutoRefresh
            self.routerData = nil
            self.status = .offline
            self.errorMessage = nil
            self.technicalErrorDetail = nil
            self.rsrpHistory.removeAll()
            self.sinrHistory.removeAll()
            self.dlHistory.removeAll()
            self.ulHistory.removeAll()
            self.lastUpdate = nil
            self.lastRefreshFailed = false
            actionFeedback = .success("Çıkış yapıldı. Otomatik yenileme durduruldu ve yerel veriler temizlendi.")
        } catch {
            let isCancelled = Self.isCancellationError(error) || Task.isCancelled
            if !isCancelled {
                actionFeedback = .error(Self.actionErrorMessage(for: error, fallback: "Çıkış yapılamadı. Lütfen tekrar deneyin."))
            }
            await previousPolling?.value
            await previousRefresh?.value
            activeAction = nil
            if wasAutoRefresh && !isLoggedOut && !isRecoveryOperationActive && !isReconfiguringAfterSettingsChange {
                restartPollingTimer()
            }
        }
    }

    // MARK: - Network Control Actions

    public func disconnectPPP() async {
        guard beginAction(.pppDisconnect) else { return }
        defer {
            activeAction = nil
        }
        do {
            try await client.disconnectNetwork()
            if Task.isCancelled { return }
            await performTrackedRefresh()
            if Task.isCancelled { return }
            actionFeedback = .success("PPP bağlantısı kesildi.")
        } catch {
            if Self.isCancellationError(error) || Task.isCancelled { return }
            actionFeedback = .error(Self.actionErrorMessage(for: error, fallback: "PPP bağlantısı kesilemedi. Lütfen tekrar deneyin."))
        }
    }

    public func connectPPP() async {
        guard beginAction(.pppConnect) else { return }
        defer {
            activeAction = nil
        }
        do {
            try await client.connectNetwork()
            if Task.isCancelled { return }
            await performTrackedRefresh()
            if Task.isCancelled { return }
            actionFeedback = .success("PPP bağlantısı kuruldu.")
        } catch {
            if Self.isCancellationError(error) || Task.isCancelled { return }
            actionFeedback = .error(Self.actionErrorMessage(for: error, fallback: "PPP bağlantısı kurulamadı. Lütfen tekrar deneyin."))
        }
    }

    public func setBearerPreference(_ preference: String) async {
        guard beginAction(.bearer(preference)) else { return }
        defer {
            activeAction = nil
        }
        do {
            try await client.setBearerPreference(preference)
            if Task.isCancelled { return }
            await performTrackedRefresh()
            if Task.isCancelled { return }
            actionFeedback = .success("Taşıyıcı modu güncellendi.")
        } catch {
            if Self.isCancellationError(error) || Task.isCancelled { return }
            actionFeedback = .error(Self.actionErrorMessage(for: error, fallback: "Taşıyıcı modu değiştirilemedi. Lütfen tekrar deneyin."))
        }
    }

    // MARK: - Cell Recovery Workflow

    public func startCellRecovery() async {
        guard hasValidRouterHost, canStartRecovery, !isReconfiguringAfterSettingsChange else { return }
        if let activeAction, activeAction != .login {
            return
        }
        pendingConfirmation = nil
        shouldRefreshAfterDeferredReconnect = false
        actionFeedback = nil
        abortRecoveryRequested = false
        recoveryCleanupError = nil
        recoveryStep = .disconnecting
        recoveryProgress = 0.05
        recoveryMessage = "Router oturumu doğrulanıyor..."

        let wasAutoRefresh = autoRefresh
        await stopPollingAndWait()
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
        guard hasValidRouterHost,
              recoveryStep == .cleanupFailed,
              !isRecoveryCleanupRetrying,
              activeAction == nil,
              !isReconfiguringAfterSettingsChange else { return }
        isRecoveryCleanupRetrying = true
        recoveryMessage = "Bağlantı geri yükleniyor..."

        let wasAutoRefresh = autoRefresh
        await stopPollingAndWait()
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
        guard !isRecoveryOperationActive,
              activeAction == nil,
              pendingConfirmation == nil,
              !isReconfiguringAfterSettingsChange else { return false }
        let validatedIp: String
        do {
            validatedIp = try RouterHostValidator.normalize(ip)
        } catch {
            configErrorMessage = error.localizedDescription
            return false
        }
        let sanitizedInterval = AppConfig.sanitizedRefreshIntervalMinutes(intervalMinutes)
        let hostChanged = (config.router_ip != validatedIp)
        let passwordChanged = (config.router_password != password)
        let intervalChanged = (config.auto_refresh_interval != sanitizedInterval)

        var updated = config
        updated.router_ip = validatedIp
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

        let needsReconnect = hostChanged || passwordChanged
        if needsReconnect {
            prepareForReconnect()
            let task = Task { [weak self] in
                guard let self else { return }
                await self.reconnectAfterSettingsChange(hostChanged: hostChanged, newHost: validatedIp)
                if self.autoRefresh {
                    self.restartPollingTimer()
                }
                self.configUpdateTask = nil
            }
            configUpdateTask = task
        } else if intervalChanged && autoRefresh {
            // Apply a new polling interval without clearing data or forcing an immediate refresh.
            restartPollingTimer()
        }
        return true
    }

    private func prepareForReconnect() {
        refreshGeneration &+= 1
        isLoggedOut = false
        resumeAutoRefreshAfterLogin = false
        resetEmptyTelemetryReloginGuard()
        isReconfiguringAfterSettingsChange = true
        shouldRefreshAfterDeferredReconnect = false
        routerData = nil
        rsrpHistory.removeAll()
        sinrHistory.removeAll()
        dlHistory.removeAll()
        ulHistory.removeAll()
        lastUpdate = nil
        lastRefreshFailed = false
        errorMessage = nil
        technicalErrorDetail = nil
        actionFeedback = nil
        status = .connecting
    }

    private func reconnectAfterSettingsChange(hostChanged: Bool, newHost: String) async {
        defer {
            isReconfiguringAfterSettingsChange = false
        }
        // Stop the old polling loop and finish any old-host/old-password request first so
        // its cookies/session writes happen before the session reset for the new configuration.
        let oldPolling = pollingTask
        pollingTask = nil
        oldPolling?.cancel()
        let oldRefresh = inFlightRefreshTask
        oldRefresh?.cancel()
        await oldRefresh?.value
        await oldPolling?.value

        if hostChanged {
            await client.updateHost(newHost)
        }
        await client.resetSession()

        guard !isRecoveryOperationActive, activeAction == nil, pendingConfirmation == nil else {
            status = .offline
            shouldRefreshAfterDeferredReconnect = true
            return
        }
        shouldRefreshAfterDeferredReconnect = false
        await performTrackedRefresh()
    }

    public func clearConfigError() {
        configErrorMessage = nil
    }
}
