import XCTest
@testable import RouterCheck

@MainActor
final class RouterStorePollingLifecycleTests: XCTestCase {
    private func makeStore(
        client: MockRouterClient,
        config: AppConfig = AppConfig(
            auto_refresh_on_startup: false,
            main_window_on_startup: "visible",
            theme_mode: "system"
        ),
        clock: TestRecoveryClock = TestRecoveryClock()
    ) -> RouterStore {
        RouterStore(
            config: config,
            client: client,
            recoveryClock: clock.clock,
            persistConfig: { _ in }
        )
    }

    private func telemetry(provider: String, rsrp: String = "-80") -> RouterData {
        RouterData(
            lte_rsrp: rsrp,
            sinr: "12",
            network_provider: provider,
            network_type: "LTE",
            realtime_rx_thrpt: "1000",
            realtime_tx_thrpt: "500",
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

    private func waitForFetchCount(
        _ expected: Int,
        client: MockRouterClient,
        store: RouterStore
    ) async {
        for _ in 0..<2000 {
            let events = await client.recordedEvents()
            if events.filter({ $0 == "fetch:default" }).count >= expected && !store.isRefreshing {
                return
            }
            await Task.yield()
        }
        XCTFail("Timed out waiting for \(expected) default fetches")
    }

    // MARK: - Cancellation neutrality

    func testCancellationErrorsDoNotBecomeNetworkErrorsOrErrorStatus() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider"))
        let store = makeStore(client: client)
        await store.refresh()
        let originalUpdate = store.lastUpdate
        XCTAssertEqual(store.status, .connected)
        XCTAssertNotNil(originalUpdate)

        await client.setFetchURLError(URLError(.cancelled))
        await store.refresh()
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertEqual(store.lastUpdate, originalUpdate)
        XCTAssertEqual(store.routerData?.network_provider, "FixtureProvider")
        XCTAssertEqual(store.dataFreshness, .paused)

        await client.setFetchURLError(nil)
        await client.setFetchCancellationError(true)
        await store.refresh()
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertEqual(store.lastUpdate, originalUpdate)

        let offlineClient = MockRouterClient()
        await offlineClient.setFetchURLError(URLError(.cancelled))
        let offlineStore = makeStore(client: offlineClient)
        XCTAssertEqual(offlineStore.status, .offline)
        await offlineStore.refresh()
        XCTAssertEqual(offlineStore.status, .offline)
        XCTAssertNil(offlineStore.errorMessage)
        XCTAssertNil(offlineStore.routerData)
        XCTAssertFalse(offlineStore.isRefreshing)
        XCTAssertFalse(offlineStore.lastRefreshFailed)
        XCTAssertEqual(offlineStore.dataFreshness, .unavailable)
    }

    func testActionCancellationIsNeutralAndClearsActiveAction() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)
        store.status = .connected

        await client.setConnectURLError(URLError(.cancelled))
        await store.connectPPP()
        XCTAssertNil(store.activeAction)
        XCTAssertFalse(store.isActionInFlight)
        XCTAssertNil(store.actionFeedback)
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)

        await client.setConnectURLError(nil)
        await client.setConnectCancellationError(true)
        await store.connectPPP()
        XCTAssertNil(store.activeAction)
        XCTAssertNil(store.actionFeedback)
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)
    }

    // MARK: - Polling pause, restart, interval change

    func testPauseDuringInFlightPollingRefreshIsNeutralAndRestoresStatus() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider"))
        let gate = AsyncGate()
        let signal = AsyncSignal()
        await client.setGate(gate, for: "fetch:default")
        await client.setSignal(signal, for: "fetch:default")
        let store = makeStore(client: client)

        store.startPolling()
        await signal.wait()
        XCTAssertTrue(store.autoRefresh)
        XCTAssertTrue(store.isRefreshing)
        XCTAssertEqual(store.status, .connecting)

        store.stopPolling()
        XCTAssertFalse(store.autoRefresh)
        await gate.open()
        await waitFor("cancelled polling refresh cleanup") {
            !store.isRefreshing && store.status == .offline
        }

        XCTAssertEqual(store.status, .offline)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertNil(store.routerData)
        XCTAssertEqual(store.dataFreshness, .unavailable)
        XCTAssertFalse(store.autoRefresh)
        let events = await client.recordedEvents()
        XCTAssertEqual(events, ["fetch:default"])
    }

    func testPauseThenImmediateRestartWaitsForCancelledRefreshAndRunsNewImmediateRefresh() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider"))
        let gate = AsyncGate()
        let signal = AsyncSignal()
        await client.setGate(gate, for: "fetch:default")
        await client.setSignal(signal, for: "fetch:default")
        let store = makeStore(client: client)
        defer { store.stopPolling() }

        store.startPolling()
        await signal.wait()
        store.stopPolling()
        store.startPolling()

        for _ in 0..<30 {
            await Task.yield()
        }
        XCTAssertTrue(store.autoRefresh)
        let eventsWhileOldRefreshCancelled = await client.recordedEvents()
        XCTAssertEqual(eventsWhileOldRefreshCancelled, ["fetch:default"])

        await gate.open()
        await waitFor("new polling immediate refresh after cancelled refresh") {
            store.routerData != nil && store.status == .connected && !store.isRefreshing
        }
        for _ in 0..<30 {
            await Task.yield()
        }

        let events = await client.recordedEvents()
        XCTAssertEqual(events, ["fetch:default", "fetch:default"])
        XCTAssertEqual(store.routerData?.network_provider, "FixtureProvider")
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertEqual(store.dataFreshness, .live)

        store.stopPolling()
        XCTAssertFalse(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.dataFreshness, .paused)
    }

    func testRapidStartStopCyclesStayNeutral() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider"))
        let gate = AsyncGate()
        let signal = AsyncSignal()
        await client.setGate(gate, for: "fetch:default")
        await client.setSignal(signal, for: "fetch:default")
        let store = makeStore(client: client)

        store.startPolling()
        await signal.wait()
        XCTAssertTrue(store.isRefreshing)
        store.stopPolling()
        store.startPolling()
        store.stopPolling()
        store.startPolling()
        store.stopPolling()

        await gate.open()
        await waitFor("rapid start/stop cleanup") {
            !store.isRefreshing && store.status == .offline
        }
        for _ in 0..<50 {
            await Task.yield()
        }

        XCTAssertFalse(store.autoRefresh)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertEqual(store.status, .offline)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertNil(store.routerData)
        XCTAssertEqual(store.dataFreshness, .unavailable)
        let events = await client.recordedEvents()
        XCTAssertEqual(events, ["fetch:default"])
    }

    func testIntervalChangeWhileIdlePollingPreservesDataAndDoesNotRefresh() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider"))
        let store = makeStore(client: client)
        defer { store.stopPolling() }

        store.startPolling()
        await waitFor("initial polling refresh") {
            store.routerData != nil && store.status == .connected && !store.isRefreshing
        }
        let initialUpdate = store.lastUpdate
        XCTAssertNotNil(initialUpdate)
        XCTAssertEqual(store.dataFreshness, .live)

        let saved = store.updateConfig(
            ip: "192.168.0.1",
            password: "",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "system"
        )
        for _ in 0..<50 {
            await Task.yield()
        }

        XCTAssertTrue(saved)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.lastUpdate, initialUpdate)
        XCTAssertEqual(store.routerData?.network_provider, "FixtureProvider")
        XCTAssertEqual(store.rsrpHistory, [-80])
        XCTAssertEqual(store.dataFreshness, .live)
        XCTAssertNil(store.errorMessage)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "fetch:default" }.count, 1)
        XCTAssertFalse(events.contains("updateHost"))
        XCTAssertFalse(events.contains("resetSession"))

        store.stopPolling()
        XCTAssertFalse(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.dataFreshness, .paused)
        XCTAssertNil(store.errorMessage)
    }

    func testIntervalChangeDuringInFlightPollingRefreshKeepsResultAndStartsNewTimer() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider"))
        let gate = AsyncGate()
        let signal = AsyncSignal()
        await client.setGate(gate, for: "fetch:default")
        await client.setSignal(signal, for: "fetch:default")
        let store = makeStore(client: client)
        defer { store.stopPolling() }

        store.startPolling()
        await signal.wait()

        let saved = store.updateConfig(
            ip: "192.168.0.1",
            password: "",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "system"
        )
        XCTAssertTrue(saved)
        for _ in 0..<30 {
            await Task.yield()
        }

        await gate.open()
        await waitFor("in-flight polling refresh completes after interval change") {
            store.routerData != nil && store.status == .connected && !store.isRefreshing
        }
        for _ in 0..<30 {
            await Task.yield()
        }

        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.routerData?.network_provider, "FixtureProvider")
        XCTAssertEqual(store.dataFreshness, .live)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertNil(store.errorMessage)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "fetch:default" }.count, 1)
    }

    // MARK: - Config update vs polling

    func testConfigUpdateDuringInFlightPollingRefreshSerializesReconnect() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "OldProvider", rsrp: "-80"))
        let gate = AsyncGate()
        let signal = AsyncSignal()
        await client.setGate(gate, for: "fetch:default")
        await client.setSignal(signal, for: "fetch:default")
        let store = makeStore(client: client)
        defer { store.stopPolling() }

        store.startPolling()
        await signal.wait()
        await client.setTelemetry(telemetry(provider: "NewProvider", rsrp: "-95"))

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
        XCTAssertTrue(store.isReconnectingAfterSettingsChange)

        for _ in 0..<50 {
            await Task.yield()
        }
        let eventsWhileOldPollingGated = await client.recordedEvents()
        XCTAssertEqual(eventsWhileOldPollingGated, ["fetch:default"])
        XCTAssertNil(store.routerData)

        await gate.open()
        await waitFor("config reconnect after cancelled polling refresh") {
            !store.isReconnectingAfterSettingsChange
                && store.status == .connected
                && store.routerData?.network_provider == "NewProvider"
        }
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertEqual(store.routerData?.network_provider, "NewProvider")
        XCTAssertEqual(store.rsrpHistory, [-95])
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.dataFreshness, .live)
        let events = await client.recordedEvents()
        let fetchIndexes = events.indices.filter { events[$0] == "fetch:default" }
        XCTAssertEqual(fetchIndexes.count, 2)
        let updateHostIndex = events.firstIndex(of: "updateHost")
        let resetSessionIndex = events.firstIndex(of: "resetSession")
        XCTAssertNotNil(updateHostIndex)
        XCTAssertNotNil(resetSessionIndex)
        if fetchIndexes.count == 2, let updateHostIndex, let resetSessionIndex {
            XCTAssertLessThan(fetchIndexes[0], updateHostIndex)
            XCTAssertLessThan(updateHostIndex, resetSessionIndex)
            XCTAssertLessThan(resetSessionIndex, fetchIndexes[1])
        }
    }

    // MARK: - Recovery polling ordering

    func testRecoveryStopsPollingDeterministicallyAndResumesAfterCompletion() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider"))
        let store = makeStore(client: client)
        defer { store.stopPolling() }

        store.startPolling()
        await waitFor("initial polling data") {
            store.routerData != nil && store.status == .connected && !store.isRefreshing
        }
        XCTAssertTrue(store.autoRefresh)

        let gate = AsyncGate()
        let started = AsyncSignal()
        await client.setGate(gate, for: "disconnect")
        await client.setSignal(started, for: "disconnect")

        let recoveryTask = Task { await store.startCellRecovery() }
        await started.wait()

        XCTAssertFalse(store.autoRefresh)
        XCTAssertTrue(store.isRecovering)
        for _ in 0..<20 {
            await Task.yield()
        }
        let eventsWhileRecoveryGated = await client.recordedEvents()
        XCTAssertEqual(eventsWhileRecoveryGated, ["fetch:default", "disconnect"])

        await gate.open()
        await recoveryTask.value
        await waitForFetchCount(2, client: client, store: store)

        XCTAssertEqual(store.recoveryStep, .completed)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.dataFreshness, .live)
        XCTAssertNil(store.errorMessage)
        let events = await client.recordedEvents()
        let fetchIndexes = events.indices.filter { events[$0] == "fetch:default" }
        XCTAssertEqual(fetchIndexes.count, 2)
        let disconnectIndex = events.firstIndex(of: "disconnect")
        XCTAssertNotNil(disconnectIndex)
        if fetchIndexes.count == 2, let disconnectIndex {
            XCTAssertLessThan(fetchIndexes[0], disconnectIndex)
            XCTAssertLessThan(disconnectIndex, fetchIndexes[1])
        }
    }

    func testRecoveryStartCancelsInFlightPollingRefreshBeforeFlow() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry(provider: "FixtureProvider"))
        let gate = AsyncGate()
        let signal = AsyncSignal()
        await client.setGate(gate, for: "fetch:default")
        await client.setSignal(signal, for: "fetch:default")
        let store = makeStore(client: client)
        defer { store.stopPolling() }

        store.startPolling()
        await signal.wait()
        XCTAssertTrue(store.isRefreshing)
        XCTAssertEqual(store.status, .connecting)

        let recoveryTask = Task { await store.startCellRecovery() }
        for _ in 0..<50 {
            await Task.yield()
        }
        XCTAssertEqual(store.recoveryStep, .disconnecting)
        XCTAssertFalse(store.autoRefresh)
        let eventsWhileRefreshGated = await client.recordedEvents()
        XCTAssertEqual(eventsWhileRefreshGated, ["fetch:default"])

        await gate.open()
        await recoveryTask.value
        await waitForFetchCount(3, client: client, store: store)

        XCTAssertEqual(store.recoveryStep, .completed)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)
        let events = await client.recordedEvents()
        let fetchIndexes = events.indices.filter { events[$0] == "fetch:default" }
        XCTAssertEqual(fetchIndexes.count, 3)
        let disconnectIndex = events.firstIndex(of: "disconnect")
        XCTAssertNotNil(disconnectIndex)
        if fetchIndexes.count == 3, let disconnectIndex {
            XCTAssertLessThan(fetchIndexes[0], fetchIndexes[1])
            XCTAssertLessThan(fetchIndexes[1], disconnectIndex)
            XCTAssertLessThan(disconnectIndex, fetchIndexes[2])
        }
    }
}
