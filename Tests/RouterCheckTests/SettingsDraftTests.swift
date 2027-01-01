import XCTest
@testable import RouterCheck

@MainActor
final class SettingsDraftTests: XCTestCase {
    func testSettingsTabsHaveExpectedOrderTitlesIconsAndIdentifiers() {
        XCTAssertEqual(SettingsTab.allCases, [.general, .startup, .router, .about])
        XCTAssertEqual(SettingsTab.allCases.map(\.title), ["Genel", "Başlangıç", "Router", "Hakkında"])
        XCTAssertEqual(SettingsTab.allCases.map(\.systemImage), ["gear", "power", "wifi.router", "info.circle"])
        XCTAssertEqual(
            SettingsTab.allCases.map(\.accessibilityIdentifier),
            ["settings.tab.general", "settings.tab.startup", "settings.tab.router", "settings.tab.about"]
        )
    }

    func testDraftLoadsEveryFieldFromConfig() {
        let hiddenConfig = AppConfig(
            router_ip: "10.0.0.5:8080",
            router_password: "sample-secret",
            auto_refresh_interval: 15,
            auto_refresh_on_startup: false,
            main_window_on_startup: "hidden",
            theme_mode: "dark"
        )
        let hiddenDraft = SettingsDraft(config: hiddenConfig)
        XCTAssertEqual(hiddenDraft.routerIp, "10.0.0.5:8080")
        XCTAssertEqual(hiddenDraft.routerPassword, "sample-secret")
        XCTAssertEqual(hiddenDraft.refreshIntervalMinutes, 15)
        XCTAssertFalse(hiddenDraft.autoRefreshOnStartup)
        XCTAssertFalse(hiddenDraft.showWindowOnStartup)
        XCTAssertEqual(hiddenDraft.themeMode, .dark)
        XCTAssertNil(hiddenDraft.saveErrorMessage)

        let visibleConfig = AppConfig(
            auto_refresh_interval: 5,
            auto_refresh_on_startup: true,
            main_window_on_startup: "visible",
            theme_mode: "light"
        )
        let visibleDraft = SettingsDraft(config: visibleConfig)
        XCTAssertTrue(visibleDraft.autoRefreshOnStartup)
        XCTAssertTrue(visibleDraft.showWindowOnStartup)
        XCTAssertEqual(visibleDraft.themeMode, .light)
    }

    func testDraftEditsDoNotChangeStoreUntilSave() async {
        let client = MockRouterClient()
        let saveCount = LockedCounter()
        let store = makeStore(client: client, saveCount: saveCount)
        let originalConfig = store.config
        var draft = SettingsDraft(config: originalConfig)

        draft.routerIp = "10.0.0.99"
        draft.routerPassword = "sample-new-secret"
        draft.refreshIntervalMinutes = 30
        draft.autoRefreshOnStartup = false
        draft.showWindowOnStartup = false
        draft.themeMode = .dark

        XCTAssertEqual(store.config, originalConfig)
        XCTAssertEqual(saveCount.value, 0)
        let events = await client.recordedEvents()
        XCTAssertTrue(events.isEmpty)
    }

    func testSaveAppliesDraftAndClampsInterval() async {
        let client = MockRouterClient()
        let saveCount = LockedCounter()
        let store = makeStore(client: client, saveCount: saveCount)
        var draft = SettingsDraft(config: store.config)
        draft.routerIp = "10.0.0.99"
        draft.routerPassword = "sample-new-secret"
        draft.refreshIntervalMinutes = 5000
        draft.autoRefreshOnStartup = false
        draft.showWindowOnStartup = false
        draft.themeMode = .light

        let saved = draft.save(to: store)
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertTrue(saved)
        XCTAssertNil(draft.saveErrorMessage)
        XCTAssertEqual(saveCount.value, 1)
        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(store.config.router_password, "sample-new-secret")
        XCTAssertEqual(store.config.auto_refresh_interval, AppConfig.maximumRefreshIntervalMinutes)
        XCTAssertFalse(store.config.auto_refresh_on_startup)
        XCTAssertEqual(store.config.main_window_on_startup, "hidden")
        XCTAssertEqual(store.config.theme_mode, "light")
    }

    func testSaveFailureKeepsStoreUnchangedAndStoresErrorMessage() async {
        let client = MockRouterClient()
        let store = RouterStore(
            config: AppConfig(
                auto_refresh_on_startup: false,
                main_window_on_startup: "visible",
                theme_mode: "system"
            ),
            client: client,
            persistConfig: { _ in throw StubRouterError(message: "disk full") }
        )
        let originalConfig = store.config
        var draft = SettingsDraft(config: originalConfig)
        draft.routerIp = "10.0.0.99"
        draft.routerPassword = "sample-new-secret"
        draft.refreshIntervalMinutes = 5
        draft.themeMode = .dark

        let saved = draft.save(to: store)
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertFalse(saved)
        XCTAssertEqual(store.config, originalConfig)
        let message = try? XCTUnwrap(draft.saveErrorMessage)
        XCTAssertTrue(message?.contains("Ayarlar kaydedilemedi") == true)
        XCTAssertTrue(message?.contains("disk full") == true)
        XCTAssertFalse(message?.contains("sample-new-secret") == true)
        let events = await client.recordedEvents()
        XCTAssertFalse(events.contains("updateHost"))
        XCTAssertFalse(events.contains("resetSession"))
    }

    func testSaveBlockedReasonCoversEveryBlockedStateInPriorityOrder() {
        XCTAssertNil(SettingsDraft.saveBlockedReason(
            isRecoveryOperationActive: false,
            isActionInFlight: false,
            hasPendingConfirmation: false,
            isReconnectingAfterSettingsChange: false
        ))
        XCTAssertEqual(SettingsDraft.saveBlockedReason(
            isRecoveryOperationActive: true,
            isActionInFlight: false,
            hasPendingConfirmation: false,
            isReconnectingAfterSettingsChange: false
        ), "Kurtarma veya bağlantı geri yükleme sürerken ayarlar kaydedilemez.")
        XCTAssertEqual(SettingsDraft.saveBlockedReason(
            isRecoveryOperationActive: false,
            isActionInFlight: true,
            hasPendingConfirmation: false,
            isReconnectingAfterSettingsChange: false
        ), "İşlem sürerken ayarlar kaydedilemez.")
        XCTAssertEqual(SettingsDraft.saveBlockedReason(
            isRecoveryOperationActive: false,
            isActionInFlight: false,
            hasPendingConfirmation: true,
            isReconnectingAfterSettingsChange: false
        ), "İşlem sürerken ayarlar kaydedilemez.")
        XCTAssertEqual(SettingsDraft.saveBlockedReason(
            isRecoveryOperationActive: false,
            isActionInFlight: false,
            hasPendingConfirmation: false,
            isReconnectingAfterSettingsChange: true
        ), "Yeni router bağlantısı kuruluyor; ayarlar şimdi kaydedilemez.")
        XCTAssertEqual(SettingsDraft.saveBlockedReason(
            isRecoveryOperationActive: true,
            isActionInFlight: true,
            hasPendingConfirmation: true,
            isReconnectingAfterSettingsChange: true
        ), "Kurtarma veya bağlantı geri yükleme sürerken ayarlar kaydedilemez.")
        XCTAssertEqual(SettingsDraft.saveBlockedReason(
            isRecoveryOperationActive: false,
            isActionInFlight: true,
            hasPendingConfirmation: false,
            isReconnectingAfterSettingsChange: true
        ), "İşlem sürerken ayarlar kaydedilemez.")
    }

    func testSaveBlockedWhileConfirmationPendingKeepsStoreUnchanged() async {
        let client = MockRouterClient()
        let saveCount = LockedCounter()
        let store = makeStore(client: client, saveCount: saveCount)
        store.requestDisconnectPPP(source: .mainWindow)
        XCTAssertNotNil(store.pendingConfirmation)
        let originalConfig = store.config
        var draft = SettingsDraft(config: originalConfig)
        draft.routerIp = "10.0.0.99"
        draft.refreshIntervalMinutes = 10

        XCTAssertEqual(draft.saveBlockedReason(in: store), "İşlem sürerken ayarlar kaydedilemez.")

        let saved = draft.save(to: store)
        XCTAssertFalse(saved)
        XCTAssertEqual(draft.saveErrorMessage, "İşlem sürerken ayarlar kaydedilemez.")
        XCTAssertEqual(store.config, originalConfig)
        XCTAssertEqual(saveCount.value, 0)
        XCTAssertNotNil(store.pendingConfirmation)
        let events = await client.recordedEvents()
        XCTAssertTrue(events.isEmpty)
    }

    func testCancelRevertsThemePreviewWithoutSaving() async {
        let client = MockRouterClient()
        let saveCount = LockedCounter()
        let store = makeStore(client: client, saveCount: saveCount)
        let originalConfig = store.config
        var draft = SettingsDraft(config: originalConfig)
        var appliedThemes: [ThemeMode] = []
        draft.themeMode = .dark
        draft.routerIp = "10.0.0.99"

        draft.applyThemePreview { appliedThemes.append($0) }
        XCTAssertEqual(appliedThemes, [.dark], "Selecting a draft theme should preview it immediately")

        draft.revertThemePreview(in: store) { appliedThemes.append($0) }

        XCTAssertEqual(
            appliedThemes,
            [.dark, .system],
            "Cancelling should re-apply the persisted theme after the live preview"
        )
        XCTAssertEqual(store.config, originalConfig)
        XCTAssertEqual(store.config.themeMode, .system)
        XCTAssertEqual(saveCount.value, 0)
        let events = await client.recordedEvents()
        XCTAssertTrue(events.isEmpty)
    }

    func testHostValidationReflectsDraftWithoutMutatingStore() {
        let client = MockRouterClient()
        let store = makeStore(client: client)
        let originalConfig = store.config
        var draft = SettingsDraft(config: originalConfig)

        draft.routerIp = "192.168.0.1:8080"
        XCTAssertNil(draft.hostValidationError)

        draft.routerIp = "http://192.168.0.1"
        XCTAssertNotNil(draft.hostValidationError)

        draft.routerIp = ""
        XCTAssertNotNil(draft.hostValidationError)
        XCTAssertEqual(store.config, originalConfig)
    }

    private func makeStore(client: MockRouterClient, saveCount: LockedCounter = LockedCounter()) -> RouterStore {
        RouterStore(
            config: AppConfig(
                auto_refresh_on_startup: false,
                main_window_on_startup: "visible",
                theme_mode: "system"
            ),
            client: client,
            persistConfig: { _ in saveCount.increment() }
        )
    }
}
