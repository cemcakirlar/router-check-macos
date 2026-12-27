import XCTest
@testable import RouterCheck

@MainActor
final class RecoveryStoreTests: XCTestCase {
    private func makeStore(
        client: MockRouterClient,
        clock: TestRecoveryClock = TestRecoveryClock()
    ) -> RouterStore {
        let config = AppConfig(
            auto_refresh_on_startup: false,
            main_window_on_startup: "visible",
            theme_mode: "system"
        )
        let store = RouterStore(config: config, client: client, recoveryClock: clock.clock)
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
