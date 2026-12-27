import XCTest
@testable import RouterCheck

@MainActor
final class RouterStoreFreshnessTests: XCTestCase {
    private func makeStore(
        client: MockRouterClient,
        config: AppConfig = AppConfig(
            auto_refresh_on_startup: false,
            main_window_on_startup: "visible",
            theme_mode: "system"
        ),
        persistConfig: @escaping (AppConfig) throws -> Void = { _ in }
    ) -> RouterStore {
        RouterStore(
            config: config,
            client: client,
            persistConfig: persistConfig
        )
    }

    private func telemetry(
        provider: String,
        rsrp: String,
        sinr: String = "12",
        rx: String = "1000",
        tx: String = "500"
    ) -> RouterData {
        RouterData(
            lte_rsrp: rsrp,
            sinr: sinr,
            network_provider: provider,
            network_type: "LTE",
            realtime_rx_thrpt: rx,
            realtime_tx_thrpt: tx,
            ppp_status: "connected"
        )
    }

    private func waitFor(
        _ description: String,
        condition: @MainActor () -> Bool
    ) async {
        for _ in 0..<2000 {
            if condition() {
                return
            }
            await Task.yield()
        }
        XCTFail("Timed out waiting for \(description)")
    }

    // MARK: - Freshness and pause state

    func testFailedRefreshMarksExistingDataStaleUntilNextSuccess() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "OldProvider", rsrp: "-80"))
        let store = makeStore(client: client)
        store.autoRefresh = true

        XCTAssertEqual(store.dataFreshness, .unavailable)

        await store.refresh()
        let firstUpdate = store.lastUpdate
        XCTAssertNotNil(firstUpdate)
        XCTAssertEqual(store.status, .connected)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertEqual(store.dataFreshness, .live)
        XCTAssertEqual(store.rsrpHistory, [-80])
        XCTAssertEqual(store.dlHistory, [8000])
        XCTAssertEqual(store.ulHistory, [4000])

        await client.setFetchError("geçici ağ hatası")
        await store.refresh()

        if case .error = store.status {} else {
            XCTFail("Expected error status after failed refresh, got \(store.status)")
        }
        XCTAssertTrue(store.lastRefreshFailed)
        XCTAssertEqual(store.dataFreshness, .stale)
        XCTAssertEqual(store.routerData?.network_provider, "OldProvider")
        XCTAssertEqual(store.lastUpdate, firstUpdate)
        XCTAssertEqual(store.rsrpHistory, [-80])
        XCTAssertEqual(store.dlHistory, [8000])
        XCTAssertNotNil(store.errorMessage)

        await client.setFetchError(nil)
        await store.refresh()

        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.dataFreshness, .live)
        XCTAssertEqual(store.rsrpHistory, [-80, -80])
        XCTAssertNil(store.errorMessage)
    }

    func testPausedStateIsDistinctFromLiveAndFailedRefreshIsStale() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider", rsrp: "-85"))
        let store = makeStore(client: client)

        XCTAssertEqual(store.autoRefresh, false)
        XCTAssertEqual(store.dataFreshness, .unavailable)

        await store.refresh()
        XCTAssertEqual(store.status, .connected)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertEqual(store.dataFreshness, .paused)

        store.autoRefresh = true
        XCTAssertEqual(store.dataFreshness, .live)

        store.stopPolling()
        XCTAssertEqual(store.autoRefresh, false)
        XCTAssertEqual(store.dataFreshness, .paused)

        await client.setFetchError("failure while paused")
        await store.refresh()
        XCTAssertEqual(store.dataFreshness, .stale)
    }

    // MARK: - Settings changes

    func testHostChangeClearsStateAndTriggersImmediateRefreshEvenWhenPaused() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "OldProvider", rsrp: "-80", rx: "1000", tx: "500"))
        let saveCount = LockedCounter()
        let store = makeStore(client: client, persistConfig: { _ in saveCount.increment() })
        await store.refresh()
        XCTAssertNotNil(store.routerData)
        XCTAssertNotNil(store.lastUpdate)
        XCTAssertEqual(store.rsrpHistory, [-80])
        XCTAssertEqual(store.dataFreshness, .paused)

        await client.setTelemetry(telemetry(provider: "NewProvider", rsrp: "-100", rx: "2000", tx: "700"))

        let saved = store.updateConfig(
            ip: "10.0.0.99",
            password: "",
            intervalMinutes: 1440,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "system"
        )

        XCTAssertTrue(saved)
        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(saveCount.value, 1)
        XCTAssertNil(store.routerData)
        XCTAssertNil(store.lastUpdate)
        XCTAssertTrue(store.rsrpHistory.isEmpty)
        XCTAssertTrue(store.sinrHistory.isEmpty)
        XCTAssertTrue(store.dlHistory.isEmpty)
        XCTAssertTrue(store.ulHistory.isEmpty)
        XCTAssertEqual(store.status, .connecting)
        XCTAssertEqual(store.dataFreshness, .unavailable)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertTrue(store.isReconnectingAfterSettingsChange)

        await waitFor("host reconnect refresh") {
            !store.isReconnectingAfterSettingsChange && store.status == .connected && store.routerData != nil
        }

        XCTAssertEqual(store.routerData?.network_provider, "NewProvider")
        XCTAssertEqual(store.rsrpHistory, [-100])
        XCTAssertEqual(store.dlHistory, [16000])
        XCTAssertEqual(store.ulHistory, [5600])
        XCTAssertNotNil(store.lastUpdate)
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.dataFreshness, .paused)

        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "updateHost" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "resetSession" }.count, 1)
        let updateHostIndex = events.firstIndex(of: "updateHost")
        let resetSessionIndex = events.firstIndex(of: "resetSession")
        let lastFetchIndex = events.lastIndex(of: "fetch:default")
        XCTAssertNotNil(updateHostIndex)
        XCTAssertNotNil(resetSessionIndex)
        XCTAssertNotNil(lastFetchIndex)
        if let updateHostIndex, let resetSessionIndex, let lastFetchIndex {
            XCTAssertLessThan(updateHostIndex, resetSessionIndex)
            XCTAssertLessThan(resetSessionIndex, lastFetchIndex)
        }
    }

    func testPasswordChangeClearsStateAndTriggersImmediateRefreshWithoutHostChange() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "OldProvider", rsrp: "-80"))
        let saveCount = LockedCounter()
        let initialConfig = AppConfig(
            router_password: "sample-old-secret",
            auto_refresh_on_startup: false,
            main_window_on_startup: "visible",
            theme_mode: "system"
        )
        let store = makeStore(client: client, config: initialConfig, persistConfig: { _ in saveCount.increment() })
        await store.refresh()
        XCTAssertEqual(store.routerData?.network_provider, "OldProvider")
        XCTAssertEqual(store.rsrpHistory, [-80])

        await client.setTelemetry(telemetry(provider: "NewProvider", rsrp: "-95"))

        let saved = store.updateConfig(
            ip: "192.168.0.1",
            password: "sample-new-secret",
            intervalMinutes: 1,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "system"
        )

        XCTAssertTrue(saved)
        XCTAssertEqual(saveCount.value, 1)
        XCTAssertEqual(store.config.router_password, "sample-new-secret")
        XCTAssertNil(store.routerData)
        XCTAssertNil(store.lastUpdate)
        XCTAssertTrue(store.rsrpHistory.isEmpty)
        XCTAssertEqual(store.status, .connecting)
        XCTAssertEqual(store.dataFreshness, .unavailable)

        await waitFor("password reconnect refresh") {
            !store.isReconnectingAfterSettingsChange && store.status == .connected && store.routerData != nil
        }

        XCTAssertEqual(store.routerData?.network_provider, "NewProvider")
        XCTAssertEqual(store.rsrpHistory, [-95])
        XCTAssertEqual(store.dataFreshness, .paused)
        let events = await client.recordedEvents()
        XCTAssertFalse(events.contains("updateHost"))
        XCTAssertEqual(events.filter { $0 == "resetSession" }.count, 1)
        let resetSessionIndex = events.firstIndex(of: "resetSession")
        let lastFetchIndex = events.lastIndex(of: "fetch:default")
        XCTAssertNotNil(resetSessionIndex)
        XCTAssertNotNil(lastFetchIndex)
        if let resetSessionIndex, let lastFetchIndex {
            XCTAssertLessThan(resetSessionIndex, lastFetchIndex)
        }
    }

    func testUnrelatedSettingsSavePreservesDataFreshnessAndDoesNotRefresh() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider", rsrp: "-82"))
        let saveCount = LockedCounter()
        let initialConfig = AppConfig(
            router_password: "sample-secret",
            auto_refresh_on_startup: true,
            main_window_on_startup: "visible",
            theme_mode: "system"
        )
        let store = makeStore(client: client, config: initialConfig, persistConfig: { _ in saveCount.increment() })
        defer {
            store.stopPolling()
        }
        store.autoRefresh = true
        await store.refresh()
        let originalUpdate = store.lastUpdate
        XCTAssertNotNil(originalUpdate)
        XCTAssertEqual(store.dataFreshness, .live)
        XCTAssertEqual(store.rsrpHistory, [-82])
        let eventsBefore = await client.recordedEvents()

        let saved = store.updateConfig(
            ip: "192.168.0.1",
            password: "sample-secret",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "dark"
        )
        for _ in 0..<50 {
            await Task.yield()
        }

        XCTAssertTrue(saved)
        XCTAssertEqual(saveCount.value, 1)
        XCTAssertEqual(store.config.auto_refresh_interval, 5)
        XCTAssertFalse(store.config.auto_refresh_on_startup)
        XCTAssertEqual(store.config.main_window_on_startup, "hidden")
        XCTAssertEqual(store.config.theme_mode, "dark")
        XCTAssertEqual(store.routerData?.network_provider, "FixtureProvider")
        XCTAssertEqual(store.lastUpdate, originalUpdate)
        XCTAssertEqual(store.rsrpHistory, [-82])
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.dataFreshness, .live)
        let eventsAfter = await client.recordedEvents()
        XCTAssertEqual(eventsAfter, eventsBefore)
        XCTAssertFalse(store.isReconnectingAfterSettingsChange)
    }

    // MARK: - In-flight old-host refresh and active locks

    func testHostChangeIgnoresInFlightOldHostRefreshAndRefreshesNewHost() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "OldProvider", rsrp: "-80"))
        let store = makeStore(client: client)
        await store.refresh()
        XCTAssertEqual(store.routerData?.network_provider, "OldProvider")

        let gate = AsyncGate()
        let signal = AsyncSignal()
        await client.setGate(gate, for: "fetch:default")
        await client.setSignal(signal, for: "fetch:default")
        await client.setTelemetry(telemetry(provider: "OldProvider", rsrp: "-81"))

        let oldRefreshTask = Task { await store.refresh() }
        await signal.wait()
        await client.setTelemetry(telemetry(provider: "NewProvider", rsrp: "-99"))

        let saved = store.updateConfig(
            ip: "10.0.0.99",
            password: "",
            intervalMinutes: 1,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "system"
        )
        XCTAssertTrue(saved)
        XCTAssertNil(store.routerData)
        XCTAssertEqual(store.status, .connecting)
        XCTAssertTrue(store.isReconnectingAfterSettingsChange)

        for _ in 0..<50 {
            await Task.yield()
        }
        let eventsWhileOldRefreshBlocked = await client.recordedEvents()
        XCTAssertFalse(eventsWhileOldRefreshBlocked.contains("updateHost"))
        XCTAssertFalse(eventsWhileOldRefreshBlocked.contains("resetSession"))
        XCTAssertEqual(eventsWhileOldRefreshBlocked.filter { $0 == "fetch:default" }.count, 2)
        XCTAssertNil(store.routerData)
        XCTAssertEqual(store.status, .connecting)

        await gate.open()
        await oldRefreshTask.value

        await waitFor("new host refresh after old refresh finishes") {
            !store.isReconnectingAfterSettingsChange && store.status == .connected && store.routerData != nil
        }

        XCTAssertEqual(store.routerData?.network_provider, "NewProvider")
        XCTAssertEqual(store.rsrpHistory, [-99])
        let events = await client.recordedEvents()
        let fetchIndexes = events.indices.filter { events[$0] == "fetch:default" }
        XCTAssertEqual(fetchIndexes.count, 3)
        let resetIndex = events.firstIndex(of: "resetSession")
        let updateHostIndex = events.firstIndex(of: "updateHost")
        let lastFetchIndex = events.lastIndex(of: "fetch:default")
        XCTAssertNotNil(resetIndex)
        XCTAssertNotNil(updateHostIndex)
        XCTAssertNotNil(lastFetchIndex)
        if let resetIndex, let updateHostIndex, let lastFetchIndex, fetchIndexes.count == 3 {
            XCTAssertLessThan(fetchIndexes[1], updateHostIndex)
            XCTAssertLessThan(updateHostIndex, resetIndex)
            XCTAssertLessThan(resetIndex, lastFetchIndex)
        }
    }

    func testOldRefreshLoginFinishesBeforeSessionResetOnPasswordChange() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "OldProvider", rsrp: "-80"))
        await client.setFetchZTEError(.notLoggedIn)
        let loginGate = AsyncGate()
        let loginStarted = AsyncSignal()
        await client.setGate(loginGate, for: "login")
        await client.setSignal(loginStarted, for: "login")
        let initialConfig = AppConfig(
            router_password: "sample-old-secret",
            auto_refresh_on_startup: false,
            main_window_on_startup: "visible",
            theme_mode: "system"
        )
        let store = makeStore(client: client, config: initialConfig)

        let oldRefreshTask = Task { await store.refresh() }
        await loginStarted.wait()

        let saved = store.updateConfig(
            ip: "192.168.0.1",
            password: "sample-new-secret",
            intervalMinutes: 1,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "system"
        )
        XCTAssertTrue(saved)
        XCTAssertTrue(store.isReconnectingAfterSettingsChange)

        for _ in 0..<100 {
            await Task.yield()
        }
        let eventsWhileLoginBlocked = await client.recordedEvents()
        XCTAssertFalse(eventsWhileLoginBlocked.contains("resetSession"))
        XCTAssertFalse(eventsWhileLoginBlocked.contains("updateHost"))
        XCTAssertEqual(eventsWhileLoginBlocked.filter { $0 == "fetch:default" }.count, 1)
        XCTAssertNil(store.routerData)
        XCTAssertEqual(store.status, .connecting)

        await client.setFetchZTEError(nil)
        await client.setTelemetry(telemetry(provider: "NewProvider", rsrp: "-97"))
        await loginGate.open()
        await oldRefreshTask.value

        await waitFor("password reconnect refresh after old login finishes") {
            !store.isReconnectingAfterSettingsChange && store.status == .connected && store.routerData != nil
        }

        XCTAssertEqual(store.routerData?.network_provider, "NewProvider")
        XCTAssertEqual(store.rsrpHistory, [-97])
        let events = await client.recordedEvents()
        let firstFetchIndex = events.firstIndex(of: "fetch:default")
        let loginIndex = events.firstIndex(of: "login")
        let resetIndex = events.firstIndex(of: "resetSession")
        let lastFetchIndex = events.lastIndex(of: "fetch:default")
        XCTAssertNotNil(firstFetchIndex)
        XCTAssertNotNil(loginIndex)
        XCTAssertNotNil(resetIndex)
        XCTAssertNotNil(lastFetchIndex)
        if let firstFetchIndex, let loginIndex, let resetIndex, let lastFetchIndex {
            XCTAssertLessThan(firstFetchIndex, loginIndex)
            XCTAssertLessThan(loginIndex, resetIndex)
            XCTAssertLessThan(resetIndex, lastFetchIndex)
        }
        XCTAssertEqual(events.filter { $0 == "login" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "resetSession" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "fetch:default" }.count, 2)
    }

    func testActionsAndConfirmationRequestsAreBlockedDuringReconnect() async {
        let client = MockRouterClient()
        let resetGate = AsyncGate()
        let resetStarted = AsyncSignal()
        await client.setTelemetry(telemetry(provider: "NewProvider", rsrp: "-90"))
        let store = makeStore(client: client)

        await client.setGate(resetGate, for: "resetSession")
        await client.setSignal(resetStarted, for: "resetSession")

        let saved = store.updateConfig(
            ip: "10.0.0.99",
            password: "",
            intervalMinutes: 1,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "system"
        )
        XCTAssertTrue(saved)
        await resetStarted.wait()
        XCTAssertTrue(store.isReconnectingAfterSettingsChange)

        await store.login()
        await store.logout()
        await store.connectPPP()
        await store.disconnectPPP()
        await store.setBearerPreference("Only_LTE")
        store.requestDisconnectPPP(source: .mainWindow)
        store.requestStartCellRecovery(source: .mainWindow)
        await store.startCellRecovery()
        await store.retryRecoveryCleanup()
        await store.confirmPendingConfirmation()
        store.toggleAutoRefresh()

        XCTAssertNil(store.pendingConfirmation)
        XCTAssertNil(store.activeAction)
        XCTAssertNil(store.actionFeedback)
        XCTAssertEqual(store.recoveryStep, .idle)
        XCTAssertFalse(store.autoRefresh)
        let eventsWhileBlocked = await client.recordedEvents()
        XCTAssertEqual(eventsWhileBlocked, ["updateHost", "resetSession"])

        await resetGate.open()
        await waitFor("reconnect refresh after reset gate opens") {
            !store.isReconnectingAfterSettingsChange && store.status == .connected && store.routerData != nil
        }

        XCTAssertEqual(store.routerData?.network_provider, "NewProvider")
        XCTAssertEqual(store.rsrpHistory, [-90])
        XCTAssertEqual(store.dataFreshness, .paused)
        XCTAssertNil(store.pendingConfirmation)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "resetSession" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "fetch:default" }.count, 1)
        XCTAssertFalse(events.contains("login"))
        XCTAssertFalse(events.contains("logout"))
        XCTAssertFalse(events.contains("connect"))
        XCTAssertFalse(events.contains("disconnect"))
        XCTAssertFalse(events.contains("bearer:Only_LTE"))
    }
}
