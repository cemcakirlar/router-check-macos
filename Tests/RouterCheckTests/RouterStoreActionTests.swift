import XCTest
@testable import RouterCheck

@MainActor
final class RouterStoreActionTests: XCTestCase {
    private func makeStore(
        client: MockRouterClient,
        clock: TestRecoveryClock = TestRecoveryClock(),
        persistConfig: @escaping (AppConfig) throws -> Void = { _ in }
    ) -> RouterStore {
        let store = RouterStore(
            config: AppConfig(
                auto_refresh_on_startup: false,
                main_window_on_startup: "visible",
                theme_mode: "system"
            ),
            client: client,
            recoveryClock: clock.clock,
            persistConfig: persistConfig
        )
        store.status = .connected
        return store
    }

    // MARK: - Action feedback

    func testPPPDisconnectFailureSetsVisibleErrorWhileStayingConnectedAndHidesRawResponse() async {
        let client = MockRouterClient()
        await client.setDisconnectZTEError(.httpError(statusCode: 500, body: "<html>raw router body secret</html>"))
        let store = makeStore(client: client)

        await store.disconnectPPP()

        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.actionFeedback, .error("PPP bağlantısı kesilemedi. Lütfen tekrar deneyin."))
        XCTAssertFalse(store.actionFeedback?.message.contains("raw router body") == true)
        XCTAssertFalse(store.actionFeedback?.message.contains("HTTP") == true)
        XCTAssertFalse(store.actionFeedback?.message.contains("html") == true)
        XCTAssertNil(store.activeAction)
    }

    func testPPPConnectFailureSetsVisibleErrorAndKeepsRawMessageOut() async {
        let client = MockRouterClient()
        await client.setConnectFailures(1, message: "raw connect failure detail")
        let store = makeStore(client: client)

        await store.connectPPP()

        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.actionFeedback, .error("PPP bağlantısı kurulamadı. Lütfen tekrar deneyin."))
        XCTAssertFalse(store.actionFeedback?.message.contains("raw connect") == true)
        XCTAssertNil(store.activeAction)
    }

    func testBearerActionFailureSetsVisibleErrorWhileStayingConnected() async {
        let client = MockRouterClient()
        await client.setBearerFailure("raw bearer failure", for: "Only_LTE", times: 1)
        let store = makeStore(client: client)

        await store.setBearerPreference("Only_LTE")

        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.actionFeedback, .error("Taşıyıcı modu değiştirilemedi. Lütfen tekrar deneyin."))
        XCTAssertFalse(store.actionFeedback?.message.contains("raw bearer") == true)
        XCTAssertNil(store.activeAction)
    }

    func testSuccessClearsPreviousErrorAndNewActionClearsOldFeedback() async {
        let client = MockRouterClient()
        await client.setDisconnectError("raw failure")
        let store = makeStore(client: client)

        await store.disconnectPPP()
        XCTAssertEqual(store.actionFeedback, .error("PPP bağlantısı kesilemedi. Lütfen tekrar deneyin."))

        await client.setDisconnectError(nil)
        await store.disconnectPPP()
        XCTAssertEqual(store.actionFeedback, .success("PPP bağlantısı kesildi."))
        XCTAssertEqual(store.status, .connected)

        let gate = AsyncGate()
        let started = AsyncSignal()
        await client.setGate(gate, for: "connect")
        await client.setSignal(started, for: "connect")
        let action = Task { await store.connectPPP() }
        await started.wait()

        XCTAssertNil(store.actionFeedback)
        XCTAssertTrue(store.isActionInFlight)
        XCTAssertEqual(store.activeAction, .pppConnect)
        XCTAssertEqual(store.status, .connected)

        await gate.open()
        await action.value

        XCTAssertEqual(store.actionFeedback, .success("PPP bağlantısı kuruldu."))
        XCTAssertNil(store.activeAction)
        XCTAssertEqual(store.status, .connected)
    }

    func testActionFeedbackCanBeDismissed() async {
        let client = MockRouterClient()
        await client.setDisconnectError("raw failure")
        let store = makeStore(client: client)

        await store.disconnectPPP()
        XCTAssertEqual(store.actionFeedback, .error("PPP bağlantısı kesilemedi. Lütfen tekrar deneyin."))

        store.clearActionFeedback()
        XCTAssertNil(store.actionFeedback)
        XCTAssertEqual(store.status, .connected)
    }

    // MARK: - In-flight action lock

    func testInFlightActionBlocksDuplicateAndOverlappingInvocation() async {
        let client = MockRouterClient()
        let gate = AsyncGate()
        let started = AsyncSignal()
        await client.setGate(gate, for: "connect")
        await client.setSignal(started, for: "connect")
        let store = makeStore(client: client)

        let first = Task { await store.connectPPP() }
        await started.wait()
        XCTAssertTrue(store.isActionInFlight)
        XCTAssertEqual(store.activeAction, .pppConnect)

        await store.connectPPP()
        await store.disconnectPPP()
        await store.setBearerPreference("Only_LTE")
        await store.logout()
        store.startPolling()
        store.requestStartCellRecovery(source: .mainWindow)

        XCTAssertFalse(store.autoRefresh)
        XCTAssertNil(store.pendingConfirmation)
        let eventsWhileBlocked = await client.recordedEvents()
        XCTAssertEqual(eventsWhileBlocked, ["connect"])

        await gate.open()
        await first.value

        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "connect" }.count, 1)
        XCTAssertFalse(events.contains("disconnect"))
        XCTAssertFalse(events.contains("bearer:Only_LTE"))
        XCTAssertEqual(store.activeAction, nil)
        XCTAssertEqual(store.actionFeedback, .success("PPP bağlantısı kuruldu."))
    }

    // MARK: - Destructive action confirmations

    func testDisconnectRequiresConfirmationBeforeCallingRouter() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestDisconnectPPP(source: .mainWindow)
        XCTAssertEqual(store.pendingConfirmation, PendingConfirmation(action: .disconnectPPP, source: .mainWindow))
        XCTAssertEqual(store.pendingConfirmation?.action.title, "PPP bağlantısını kes?")
        XCTAssertTrue(store.pendingConfirmation?.action.message.contains("İnternet bağlantısı") == true)
        let eventsBeforeCancel = await client.recordedEvents()
        XCTAssertEqual(eventsBeforeCancel, [])

        store.cancelPendingConfirmation()
        XCTAssertNil(store.pendingConfirmation)
        let eventsAfterCancel = await client.recordedEvents()
        XCTAssertEqual(eventsAfterCancel, [])

        store.requestDisconnectPPP(source: .popover)
        XCTAssertEqual(store.pendingConfirmation?.source, .popover)
        await store.confirmPendingConfirmation()

        XCTAssertNil(store.pendingConfirmation)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.first, "disconnect")
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
        XCTAssertEqual(store.actionFeedback, .success("PPP bağlantısı kesildi."))
    }

    func testCellRecoveryRequiresConfirmationAtBothEntryPoints() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestStartCellRecovery(source: .mainWindow)
        XCTAssertEqual(store.pendingConfirmation, PendingConfirmation(action: .startCellRecovery, source: .mainWindow))
        XCTAssertEqual(store.pendingConfirmation?.action.title, "Hücre kurtarma başlatılsın mı?")
        XCTAssertEqual(store.pendingConfirmation?.action.confirmButtonTitle, "Başlat")
        XCTAssertTrue(store.pendingConfirmation?.action.message.contains("İnternet bağlantısı") == true)
        let eventsBeforeCancel = await client.recordedEvents()
        XCTAssertEqual(eventsBeforeCancel, [])

        store.cancelPendingConfirmation()
        XCTAssertNil(store.pendingConfirmation)
        XCTAssertEqual(store.recoveryStep, .idle)

        store.requestStartCellRecovery(source: .popover)
        XCTAssertEqual(store.pendingConfirmation?.source, .popover)
        let eventsWhilePending = await client.recordedEvents()
        XCTAssertEqual(eventsWhilePending, [])

        await store.confirmPendingConfirmation()

        XCTAssertNil(store.pendingConfirmation)
        XCTAssertEqual(store.recoveryStep, .completed)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.first, "disconnect")
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
    }

    func testDuplicateConfirmationRequestAndConfirmWithoutPendingAreIgnored() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        await store.confirmPendingConfirmation()
        let eventsAfterEmptyConfirm = await client.recordedEvents()
        XCTAssertEqual(eventsAfterEmptyConfirm, [])

        store.requestDisconnectPPP(source: .mainWindow)
        store.requestStartCellRecovery(source: .popover)
        XCTAssertEqual(store.pendingConfirmation?.action, .disconnectPPP)
        XCTAssertEqual(store.pendingConfirmation?.source, .mainWindow)

        store.cancelPendingConfirmation()
        XCTAssertNil(store.pendingConfirmation)
        let eventsAfterRequests = await client.recordedEvents()
        XCTAssertEqual(eventsAfterRequests, [])
    }

    // MARK: - Confirmation alert dismissal ordering

    func testPopoverCellRecoveryConfirmationExecutesAfterAlertDismissalClearsPending() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestStartCellRecovery(source: .popover)
        guard let presented = store.pendingConfirmation else {
            return XCTFail("Expected a pending popover confirmation")
        }
        XCTAssertEqual(presented.source, .popover)

        // Simulate SwiftUI writing the alert's isPresented binding to false
        // before the confirm button action runs.
        store.cancelPendingConfirmation()
        XCTAssertNil(store.pendingConfirmation)

        await store.performConfirmedAction(presented)

        XCTAssertEqual(store.recoveryStep, .completed)
        XCTAssertNil(store.pendingConfirmation)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
    }

    func testPopoverPPPDisconnectConfirmationExecutesAfterAlertDismissalClearsPending() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestDisconnectPPP(source: .popover)
        guard let presented = store.pendingConfirmation else {
            return XCTFail("Expected a pending popover confirmation")
        }
        XCTAssertEqual(presented.action, .disconnectPPP)

        store.cancelPendingConfirmation()
        XCTAssertNil(store.pendingConfirmation)

        await store.performConfirmedAction(presented)

        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
        XCTAssertEqual(store.actionFeedback, .success("PPP bağlantısı kesildi."))
    }

    func testPopoverLogoutConfirmationExecutesAfterAlertDismissalClearsPending() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestLogout(source: .popover)
        guard let presented = store.pendingConfirmation else {
            return XCTFail("Expected a pending popover confirmation")
        }
        XCTAssertEqual(presented.action, .logout)

        store.cancelPendingConfirmation()
        XCTAssertNil(store.pendingConfirmation)

        await store.performConfirmedAction(presented)

        XCTAssertTrue(store.isLoggedOut)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "logout" }.count, 1)
    }

    func testMainWindowCellRecoveryConfirmationExecutesAfterAlertDismissalClearsPending() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestStartCellRecovery(source: .mainWindow)
        guard let presented = store.pendingConfirmation else {
            return XCTFail("Expected a pending main window confirmation")
        }
        XCTAssertEqual(presented.source, .mainWindow)

        store.cancelPendingConfirmation()
        XCTAssertNil(store.pendingConfirmation)

        await store.performConfirmedAction(presented)

        XCTAssertEqual(store.recoveryStep, .completed)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
    }

    // MARK: - Settings save guard while action is running

    func testSettingsSaveDuringInFlightActionIsBlockedAndWorksAfterAction() async {
        let client = MockRouterClient()
        let gate = AsyncGate()
        let started = AsyncSignal()
        await client.setGate(gate, for: "connect")
        await client.setSignal(started, for: "connect")
        let saveCount = LockedCounter()
        let store = makeStore(client: client, persistConfig: { _ in saveCount.increment() })
        let originalConfig = store.config

        let action = Task { await store.connectPPP() }
        await started.wait()
        XCTAssertTrue(store.isActionInFlight)
        XCTAssertEqual(store.activeAction, .pppConnect)

        let savedDuringAction = store.updateConfig(
            ip: "10.0.0.99",
            password: "sample-new-secret",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertFalse(savedDuringAction)
        XCTAssertEqual(store.config, originalConfig)
        XCTAssertEqual(saveCount.value, 0)
        let eventsDuringAction = await client.recordedEvents()
        XCTAssertFalse(eventsDuringAction.contains("updateHost"))
        XCTAssertFalse(eventsDuringAction.contains("resetSession"))
        XCTAssertTrue(store.isActionInFlight)
        XCTAssertEqual(store.activeAction, .pppConnect)

        await gate.open()
        await action.value

        XCTAssertNil(store.activeAction)
        XCTAssertEqual(store.actionFeedback, .success("PPP bağlantısı kuruldu."))
        XCTAssertEqual(store.config, originalConfig)

        let savedAfterAction = store.updateConfig(
            ip: "10.0.0.99",
            password: "sample-new-secret",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertTrue(savedAfterAction)
        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(store.config.router_password, "sample-new-secret")
        XCTAssertEqual(store.config.auto_refresh_interval, 5)
        XCTAssertEqual(store.config.main_window_on_startup, "hidden")
        XCTAssertEqual(store.config.theme_mode, "dark")
        XCTAssertEqual(saveCount.value, 1)
        let eventsAfterAction = await client.recordedEvents()
        XCTAssertTrue(eventsAfterAction.contains("updateHost"))
        XCTAssertTrue(eventsAfterAction.contains("resetSession"))
    }

    func testSettingsSaveDuringPendingConfirmationIsBlocked() async {
        let client = MockRouterClient()
        let saveCount = LockedCounter()
        let store = makeStore(client: client, persistConfig: { _ in saveCount.increment() })
        let originalConfig = store.config

        store.requestDisconnectPPP(source: .mainWindow)
        XCTAssertNotNil(store.pendingConfirmation)

        let savedWhilePending = store.updateConfig(
            ip: "10.0.0.99",
            password: "sample-new-secret",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertFalse(savedWhilePending)
        XCTAssertEqual(store.config, originalConfig)
        XCTAssertEqual(saveCount.value, 0)
        let eventsWhilePending = await client.recordedEvents()
        XCTAssertEqual(eventsWhilePending, [])

        store.cancelPendingConfirmation()
        let savedAfterCancel = store.updateConfig(
            ip: "10.0.0.99",
            password: "sample-new-secret",
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }
        XCTAssertTrue(savedAfterCancel)
        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(saveCount.value, 1)
    }

    func testConfirmationRequestsAreBlockedDuringActiveRecovery() async {
        let client = MockRouterClient()
        let gate = AsyncGate()
        let started = AsyncSignal()
        await client.setGate(gate, for: "disconnect")
        await client.setSignal(started, for: "disconnect")
        let store = makeStore(client: client)

        store.requestStartCellRecovery(source: .mainWindow)
        let recoveryTask = Task { await store.confirmPendingConfirmation() }
        await started.wait()
        XCTAssertTrue(store.isRecovering)

        store.requestStartCellRecovery(source: .popover)
        XCTAssertNil(store.pendingConfirmation)
        store.requestDisconnectPPP(source: .mainWindow)
        XCTAssertNil(store.pendingConfirmation)

        await gate.open()
        await recoveryTask.value
        XCTAssertEqual(store.recoveryStep, .completed)
    }
}
