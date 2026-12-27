import XCTest
@testable import RouterCheck

@MainActor
final class RecoveryStoreTests: XCTestCase {
    private func makeStore(
        client: MockRouterClient,
        clock: TestRecoveryClock = TestRecoveryClock(),
        persistConfig: @escaping (AppConfig) -> Void = { _ in }
    ) -> RouterStore {
        let config = AppConfig(
            auto_refresh_on_startup: false,
            main_window_on_startup: "visible",
            theme_mode: "system"
        )
        let store = RouterStore(
            config: config,
            client: client,
            recoveryClock: clock.clock,
            persistConfig: persistConfig
        )
        store.status = .connected
        return store
    }

    func testDoubleStartIsIgnoredWhileRecoveryIsRunning() async {
        let client = MockRouterClient()
        let gate = AsyncGate()
        let started = AsyncSignal()
        await client.setGate(gate, for: "disconnect")
        await client.setSignal(started, for: "disconnect")
        let store = makeStore(client: client)

        let first = Task { await store.startCellRecovery() }
        await started.wait()

        XCTAssertTrue(store.isRecovering)
        XCTAssertEqual(store.recoveryStep, .disconnecting)
        XCTAssertFalse(store.canStartRecovery)
        XCTAssertTrue(store.isRecoveryOperationActive)
        XCTAssertTrue(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )

        await store.startCellRecovery()
        store.startPolling()
        XCTAssertFalse(store.autoRefresh)

        await gate.open()
        await first.value

        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "connect" }.count, 1)
        XCTAssertEqual(store.recoveryStep, .completed)
        XCTAssertFalse(store.isRecoveryOperationActive)
        XCTAssertFalse(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )
    }

    func testRecoveryWaitsForInFlightRefreshBeforeNetworkCommands() async {
        let client = MockRouterClient()
        let refreshGate = AsyncGate()
        let refreshStarted = AsyncSignal()
        await client.setGate(refreshGate, for: "fetch:default")
        await client.setSignal(refreshStarted, for: "fetch:default")
        let store = makeStore(client: client)

        let refreshTask = Task { await store.refresh() }
        await refreshStarted.wait()
        XCTAssertTrue(store.isRefreshing)

        let recoveryTask = Task { await store.startCellRecovery() }
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertEqual(store.recoveryStep, .disconnecting)
        XCTAssertTrue(store.isRecoveryOperationActive)
        let eventsBeforeRecoveryProceeds = await client.recordedEvents()
        XCTAssertEqual(eventsBeforeRecoveryProceeds, ["fetch:default"])

        await refreshGate.open()
        await refreshTask.value
        await recoveryTask.value

        let events = await client.recordedEvents()
        XCTAssertEqual(events.first, "fetch:default")
        let disconnectIndex = try? XCTUnwrap(events.firstIndex(of: "disconnect"))
        XCTAssertNotNil(disconnectIndex)
        XCTAssertGreaterThan(disconnectIndex ?? 0, 0)
        XCTAssertFalse(store.isRecovering)
        XCTAssertFalse(store.isRecoveryOperationActive)
    }

    func testRecoveryWaitsForInFlightLoginBeforeNetworkCommands() async {
        let client = MockRouterClient()
        let loginGate = AsyncGate()
        let loginStarted = AsyncSignal()
        await client.setGate(loginGate, for: "login")
        await client.setSignal(loginStarted, for: "login")
        let store = makeStore(client: client)
        store.status = .offline

        let loginTask = Task { await store.login() }
        await loginStarted.wait()
        XCTAssertEqual(store.status, .loggingIn)

        let recoveryTask = Task { await store.startCellRecovery() }
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertEqual(store.recoveryStep, .disconnecting)
        let eventsBeforeRecoveryProceeds = await client.recordedEvents()
        XCTAssertEqual(eventsBeforeRecoveryProceeds, ["login"])

        await loginGate.open()
        await loginTask.value
        await recoveryTask.value

        let events = await client.recordedEvents()
        XCTAssertEqual(events.first, "login")
        XCTAssertFalse(store.isRecovering)
        XCTAssertEqual(store.recoveryStep, .completed)
    }

    func testCleanupFailureAllowsQuitAndRetryBlocksUntilFinished() async {
        let client = MockRouterClient()
        await client.setBearerFailure("3g switch failed", for: "Only_WCDMA", times: 1)
        await client.setBearerFailure("auto restore failed", for: "NETWORK_auto", times: 1)
        let store = makeStore(client: client)

        await store.startCellRecovery()

        XCTAssertEqual(store.recoveryStep, .cleanupFailed)
        XCTAssertEqual(
            store.recoveryCleanupError,
            "Eski moda dönülemedi: auto restore failed"
        )
        XCTAssertFalse(store.isRecovering)
        XCTAssertFalse(store.isRecoveryCleanupRetrying)
        XCTAssertFalse(store.isRecoveryOperationActive)
        XCTAssertFalse(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )
        XCTAssertFalse(store.canStartRecovery)

        let retryGate = AsyncGate()
        let retryStarted = AsyncSignal()
        await client.setGate(retryGate, for: "bearer:NETWORK_auto")
        await client.setSignal(retryStarted, for: "bearer:NETWORK_auto")

        let retryTask = Task { await store.retryRecoveryCleanup() }
        await retryStarted.wait()

        XCTAssertTrue(store.isRecoveryCleanupRetrying)
        XCTAssertTrue(store.isRecoveryOperationActive)
        XCTAssertTrue(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )

        let eventsBeforeBlockedActions = await client.recordedEvents()
        await store.refresh()
        store.startPolling()
        XCTAssertFalse(store.autoRefresh)
        let eventsAfterBlockedActions = await client.recordedEvents()
        XCTAssertEqual(eventsAfterBlockedActions, eventsBeforeBlockedActions)

        await retryGate.open()
        await retryTask.value

        XCTAssertEqual(store.recoveryStep, .completed)
        XCTAssertNil(store.recoveryCleanupError)
        XCTAssertFalse(store.isRecoveryCleanupRetrying)
        XCTAssertFalse(store.isRecoveryOperationActive)
        XCTAssertFalse(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )
    }

    func testRetryFailureStaysCleanupFailedAndReleasesQuitGuard() async {
        let client = MockRouterClient()
        await client.setBearerFailure("3g switch failed", for: "Only_WCDMA", times: 1)
        await client.setBearerFailure("auto restore failed", for: "NETWORK_auto", times: 3)
        await client.setConnectFailures(3, message: "connect cleanup failed")
        let store = makeStore(client: client)

        await store.startCellRecovery()
        XCTAssertEqual(store.recoveryStep, .cleanupFailed)
        XCTAssertFalse(store.isRecoveryOperationActive)

        await store.retryRecoveryCleanup()

        XCTAssertEqual(store.recoveryStep, .cleanupFailed)
        XCTAssertFalse(store.isRecoveryCleanupRetrying)
        XCTAssertFalse(store.isRecoveryOperationActive)
        XCTAssertFalse(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )
        XCTAssertTrue(store.recoveryMessage.contains("Bağlantı hâlâ geri yüklenemedi"))
        XCTAssertNotNil(store.recoveryCleanupError)
    }

    func testSettingsSaveDuringActiveRecoveryIsBlocked() async {
        let client = MockRouterClient()
        let gate = AsyncGate()
        let started = AsyncSignal()
        await client.setGate(gate, for: "disconnect")
        await client.setSignal(started, for: "disconnect")
        let saveCount = LockedCounter()
        let store = makeStore(client: client, persistConfig: { _ in saveCount.increment() })
        let initialConfig = store.config

        let recoveryTask = Task { await store.startCellRecovery() }
        await started.wait()
        XCTAssertTrue(store.isRecoveryOperationActive)
        XCTAssertTrue(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )

        store.updateConfig(
            ip: "10.0.0.99",
            password: "",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertEqual(store.config, initialConfig)
        XCTAssertEqual(saveCount.value, 0)
        let eventsDuringRecovery = await client.recordedEvents()
        XCTAssertFalse(eventsDuringRecovery.contains("updateHost"))
        XCTAssertFalse(eventsDuringRecovery.contains("resetSession"))
        XCTAssertTrue(store.isRecoveryOperationActive)
        XCTAssertTrue(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )

        await gate.open()
        await recoveryTask.value

        XCTAssertEqual(store.config, initialConfig)
        XCTAssertEqual(saveCount.value, 0)
        XCTAssertFalse(store.isRecoveryOperationActive)

        store.updateConfig(
            ip: "10.0.0.99",
            password: "",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(store.config.auto_refresh_interval, 5)
        XCTAssertEqual(store.config.main_window_on_startup, "hidden")
        XCTAssertEqual(store.config.theme_mode, "dark")
        XCTAssertEqual(saveCount.value, 1)
        let eventsAfterSave = await client.recordedEvents()
        XCTAssertTrue(eventsAfterSave.contains("updateHost"))
        XCTAssertTrue(eventsAfterSave.contains("resetSession"))
    }

    func testSettingsSaveDuringCleanupRetryIsBlockedAndAllowedAfterCleanupFailure() async {
        let client = MockRouterClient()
        await client.setBearerFailure("3g switch failed", for: "Only_WCDMA", times: 1)
        await client.setBearerFailure("auto restore failed", for: "NETWORK_auto", times: 1)
        let saveCount = LockedCounter()
        let store = makeStore(client: client, persistConfig: { _ in saveCount.increment() })

        await store.startCellRecovery()

        XCTAssertEqual(store.recoveryStep, .cleanupFailed)
        XCTAssertFalse(store.isRecoveryOperationActive)
        XCTAssertFalse(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )

        // Settings save is still allowed after cleanupFailed without an active retry.
        store.updateConfig(
            ip: "10.0.0.99",
            password: "",
            intervalMinutes: 2,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }
        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(store.config.auto_refresh_interval, 2)
        XCTAssertEqual(store.config.theme_mode, "dark")
        XCTAssertEqual(saveCount.value, 1)

        let retryGate = AsyncGate()
        let retryStarted = AsyncSignal()
        await client.setGate(retryGate, for: "bearer:NETWORK_auto")
        await client.setSignal(retryStarted, for: "bearer:NETWORK_auto")

        let retryTask = Task { await store.retryRecoveryCleanup() }
        await retryStarted.wait()
        XCTAssertTrue(store.isRecoveryCleanupRetrying)
        XCTAssertTrue(store.isRecoveryOperationActive)
        XCTAssertTrue(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )

        let eventsBeforeBlockedSave = await client.recordedEvents()
        store.updateConfig(
            ip: "10.0.0.100",
            password: "",
            intervalMinutes: 7,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "light"
        )
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(store.config.auto_refresh_interval, 2)
        XCTAssertEqual(store.config.theme_mode, "dark")
        XCTAssertEqual(saveCount.value, 1)
        let eventsAfterBlockedSave = await client.recordedEvents()
        XCTAssertEqual(eventsAfterBlockedSave, eventsBeforeBlockedSave)

        await retryGate.open()
        await retryTask.value

        XCTAssertEqual(store.recoveryStep, .completed)
        XCTAssertFalse(store.isRecoveryOperationActive)
        XCTAssertFalse(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )

        store.updateConfig(
            ip: "10.0.0.100",
            password: "",
            intervalMinutes: 7,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "light"
        )
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertEqual(store.config.router_ip, "10.0.0.100")
        XCTAssertEqual(store.config.auto_refresh_interval, 7)
        XCTAssertEqual(store.config.theme_mode, "light")
        XCTAssertEqual(saveCount.value, 2)
        let eventsAfterFinalSave = await client.recordedEvents()
        XCTAssertEqual(eventsAfterFinalSave.filter { $0 == "updateHost" }.count, 2)
        XCTAssertEqual(eventsAfterFinalSave.filter { $0 == "resetSession" }.count, 2)
    }

    func testFailedRecoveryWithSuccessfulCleanupIsTerminalAndAllowsQuit() async {
        let client = MockRouterClient()
        await client.setBearerFailure("3g switch failed", for: "Only_WCDMA", times: 1)
        let store = makeStore(client: client)

        await store.startCellRecovery()

        XCTAssertEqual(store.recoveryStep, .failed)
        XCTAssertNil(store.recoveryCleanupError)
        XCTAssertFalse(store.isRecovering)
        XCTAssertFalse(store.isRecoveryOperationActive)
        XCTAssertFalse(
            RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: store.isRecoveryOperationActive)
        )
    }
}
