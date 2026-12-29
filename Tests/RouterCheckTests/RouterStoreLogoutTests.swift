import XCTest
@testable import RouterCheck

@MainActor
final class RouterStoreLogoutTests: XCTestCase {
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

    private func telemetry(provider: String = "FixtureProvider", rsrp: String = "-82") -> RouterData {
        RouterData(
            lte_rsrp: rsrp,
            sinr: "14",
            network_provider: provider,
            network_type: "LTE",
            realtime_rx_thrpt: "2000",
            realtime_tx_thrpt: "1000",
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

    func testAutoRefreshStopsOnLogoutAndSubsequentPollAttemptsDoNotLogin() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        store.startPolling()
        await waitFor("initial poll refresh") {
            store.status == .connected && !store.isRefreshing
        }
        XCTAssertTrue(store.autoRefresh)

        await client.setFetchZTEError(.notLoggedIn)
        await store.logout()

        XCTAssertTrue(store.isLoggedOut)
        XCTAssertFalse(store.autoRefresh)
        XCTAssertEqual(store.status, .offline)
        XCTAssertNil(store.routerData)

        let eventsRightAfterLogout = await client.recordedEvents()
        let loginCountAfterLogout = eventsRightAfterLogout.filter { $0 == "login" }.count

        // Attempt to restart polling / toggle auto-refresh while logged out.
        store.startPolling()
        store.toggleAutoRefresh()
        for _ in 0..<50 {
            await Task.yield()
        }

        XCTAssertFalse(store.autoRefresh)
        XCTAssertTrue(store.isLoggedOut)
        XCTAssertEqual(store.status, .offline)
        let eventsAfterAttempts = await client.recordedEvents()
        XCTAssertEqual(eventsAfterAttempts.filter { $0 == "login" }.count, loginCountAfterLogout)
    }

    func testManualRefreshWhileLoggedOutDoesNotAutoLogin() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        await store.refresh()
        XCTAssertEqual(store.status, .connected)

        await store.logout()
        XCTAssertTrue(store.isLoggedOut)
        XCTAssertEqual(store.status, .offline)

        await client.setFetchZTEError(.notLoggedIn)
        let eventsBeforeRefresh = await client.recordedEvents()
        await store.refresh()
        let eventsAfterRefresh = await client.recordedEvents()

        XCTAssertEqual(eventsAfterRefresh, eventsBeforeRefresh)
        XCTAssertTrue(store.isLoggedOut)
        XCTAssertEqual(store.status, .offline)
        XCTAssertNil(store.routerData)
        XCTAssertNil(store.errorMessage)
    }

    func testLogoutClearsErrorMessageAndStaleSessionState() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        await store.refresh()
        XCTAssertEqual(store.status, .connected)
        XCTAssertNotNil(store.routerData)
        XCTAssertNotNil(store.lastUpdate)
        XCTAssertFalse(store.rsrpHistory.isEmpty)
        XCTAssertFalse(store.sinrHistory.isEmpty)
        XCTAssertFalse(store.dlHistory.isEmpty)
        XCTAssertFalse(store.ulHistory.isEmpty)

        // Trigger a failed refresh so errorMessage and lastRefreshFailed become populated.
        await client.setFetchError("Simulated router error")
        await store.refresh()
        XCTAssertTrue(store.lastRefreshFailed)
        XCTAssertNotNil(store.errorMessage)

        await store.logout()

        XCTAssertTrue(store.isLoggedOut)
        XCTAssertFalse(store.autoRefresh)
        XCTAssertEqual(store.status, .offline)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.routerData)
        XCTAssertNil(store.lastUpdate)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertTrue(store.rsrpHistory.isEmpty)
        XCTAssertTrue(store.sinrHistory.isEmpty)
        XCTAssertTrue(store.dlHistory.isEmpty)
        XCTAssertTrue(store.ulHistory.isEmpty)
        XCTAssertEqual(store.dataFreshness, .unavailable)
        XCTAssertEqual(
            store.actionFeedback,
            .success("Çıkış yapıldı. Otomatik yenileme durduruldu ve yerel veriler temizlendi.")
        )
    }

    func testExplicitLoginClearsLoggedOutFlagAndResumesPolling() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        store.startPolling()
        await waitFor("initial poll refresh") {
            store.status == .connected && !store.isRefreshing
        }
        XCTAssertTrue(store.autoRefresh)

        await store.logout()
        XCTAssertTrue(store.isLoggedOut)
        XCTAssertFalse(store.autoRefresh)
        XCTAssertEqual(store.status, .offline)

        await store.login()

        XCTAssertFalse(store.isLoggedOut)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertNotNil(store.routerData)
        XCTAssertEqual(store.actionFeedback, .success("Giriş yapıldı."))

        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "login" }.count, 1)
    }

    func testFailedLoginKeepsLoggedOutStateAndAllowsRetry() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        store.startPolling()
        await waitFor("initial poll refresh") {
            store.status == .connected && !store.isRefreshing
        }
        await store.logout()
        XCTAssertTrue(store.isLoggedOut)

        await client.setLoginZTEError(.wrongPassword)
        await store.login()
        XCTAssertTrue(store.isLoggedOut)
        XCTAssertFalse(store.autoRefresh)
        XCTAssertNotNil(store.errorMessage)

        await client.setLoginZTEError(nil)
        await store.login()
        XCTAssertFalse(store.isLoggedOut)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)
    }

    func testFailedLogoutDoesNotSetLoggedOutOrStopAutoRefresh() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        store.startPolling()
        await waitFor("initial poll refresh") {
            store.status == .connected && !store.isRefreshing
        }
        let originalData = store.routerData

        await client.setLogoutZTEError(.networkError("offline"))
        await store.logout()

        XCTAssertFalse(store.isLoggedOut)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.routerData?.network_provider, originalData?.network_provider)
        XCTAssertTrue(store.actionFeedback?.isError == true)
    }

    func testLogoutConfirmationBlocksUntilConfirmedAndClearsOnCancel() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        await store.refresh()
        XCTAssertEqual(store.status, .connected)

        store.requestLogout(source: .mainWindow)
        XCTAssertEqual(store.pendingConfirmation, PendingConfirmation(action: .logout, source: .mainWindow))
        XCTAssertEqual(store.pendingConfirmation?.action.title, "Çıkış yapılsın mı?")
        XCTAssertEqual(store.pendingConfirmation?.action.confirmButtonTitle, "Çıkış Yap")
        XCTAssertTrue(store.pendingConfirmation?.action.message.contains("otomatik yenileme") == true)
        XCTAssertTrue(store.pendingConfirmation?.action.message.contains("yerel veriler") == true)

        store.cancelPendingConfirmation()
        XCTAssertNil(store.pendingConfirmation)
        XCTAssertFalse(store.isLoggedOut)
        XCTAssertEqual(store.status, .connected)
        let eventsAfterCancel = await client.recordedEvents()
        XCTAssertFalse(eventsAfterCancel.contains("logout"))

        store.requestLogout(source: .mainWindow)
        await store.confirmPendingConfirmation()

        XCTAssertNil(store.pendingConfirmation)
        XCTAssertTrue(store.isLoggedOut)
        XCTAssertEqual(store.status, .offline)
        let eventsAfterConfirm = await client.recordedEvents()
        XCTAssertEqual(eventsAfterConfirm.filter { $0 == "logout" }.count, 1)
    }

    func testCredentialChangeClearsLoggedOutAndReconnectsWhileNonCredentialChangeKeepsLoggedOut() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        await store.refresh()
        await store.logout()
        XCTAssertTrue(store.isLoggedOut)

        // Non-credential settings change must keep the store logged out.
        let savedTheme = store.updateConfig(
            ip: store.config.router_ip,
            password: store.config.router_password,
            intervalMinutes: 5,
            autoRefreshOnStartup: store.config.auto_refresh_on_startup,
            mainWindowOnStartup: store.config.main_window_on_startup,
            themeMode: "dark"
        )
        XCTAssertTrue(savedTheme)
        XCTAssertTrue(store.isLoggedOut)
        XCTAssertEqual(store.status, .offline)
        XCTAssertFalse(store.autoRefresh)

        // Credential change clears logged-out flag and reconnects.
        let savedPassword = store.updateConfig(
            ip: store.config.router_ip,
            password: "sample-new-password",
            intervalMinutes: 5,
            autoRefreshOnStartup: store.config.auto_refresh_on_startup,
            mainWindowOnStartup: store.config.main_window_on_startup,
            themeMode: "dark"
        )
        XCTAssertTrue(savedPassword)
        await waitFor("reconnect after credential change") {
            !store.isReconnectingAfterSettingsChange && store.status == .connected
        }
        XCTAssertFalse(store.isLoggedOut)
    }

    // MARK: - In-flight refresh during logout

    func testInFlightNotLoggedInRefreshDuringLogoutDoesNotAutoLoginOrWriteStaleState() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        await store.refresh()
        XCTAssertEqual(store.status, .connected)
        XCTAssertNotNil(store.routerData)

        let fetchGate = AsyncGate()
        let fetchSignal = AsyncSignal()
        let logoutGate = AsyncGate()
        let logoutSignal = AsyncSignal()
        await client.setFetchZTEError(.notLoggedIn)
        await client.setGate(fetchGate, for: "fetch:default")
        await client.setSignal(fetchSignal, for: "fetch:default")
        await client.setGate(logoutGate, for: "logout")
        await client.setSignal(logoutSignal, for: "logout")

        let refreshTask = Task { await store.refresh() }
        await fetchSignal.wait()

        let logoutTask = Task { await store.logout() }
        await logoutSignal.wait()

        // Release fetch while logout is still awaiting client.logout().
        await fetchGate.open()
        await refreshTask.value

        let eventsDuringLogout = await client.recordedEvents()
        XCTAssertEqual(eventsDuringLogout.filter { $0 == "login" }.count, 0)

        await logoutGate.open()
        await logoutTask.value

        XCTAssertTrue(store.isLoggedOut)
        XCTAssertEqual(store.status, .offline)
        XCTAssertNil(store.routerData)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.lastRefreshFailed)
        let eventsAfter = await client.recordedEvents()
        XCTAssertEqual(eventsAfter.filter { $0 == "login" }.count, 0)
    }

    func testInFlightEmptyProviderRefreshDuringLogoutDoesNotAutoLoginOrWriteStaleState() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        await store.refresh()
        XCTAssertEqual(store.status, .connected)

        let fetchGate = AsyncGate()
        let fetchSignal = AsyncSignal()
        let logoutGate = AsyncGate()
        let logoutSignal = AsyncSignal()
        await client.setTelemetry(telemetry(provider: ""))
        await client.setGate(fetchGate, for: "fetch:default")
        await client.setSignal(fetchSignal, for: "fetch:default")
        await client.setGate(logoutGate, for: "logout")
        await client.setSignal(logoutSignal, for: "logout")

        let refreshTask = Task { await store.refresh() }
        await fetchSignal.wait()

        let logoutTask = Task { await store.logout() }
        await logoutSignal.wait()

        // Release fetch returning empty network_provider while logout is still in flight.
        await fetchGate.open()
        await refreshTask.value

        let eventsDuringLogout = await client.recordedEvents()
        XCTAssertEqual(eventsDuringLogout.filter { $0 == "login" }.count, 0)

        await logoutGate.open()
        await logoutTask.value

        XCTAssertTrue(store.isLoggedOut)
        XCTAssertEqual(store.status, .offline)
        XCTAssertNil(store.routerData)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.lastRefreshFailed)
        let eventsAfter = await client.recordedEvents()
        XCTAssertEqual(eventsAfter.filter { $0 == "login" }.count, 0)
    }

    func testFailedLogoutDuringInFlightRefreshKeepsStateNeutralAndPreservesAutoRefresh() async {
        let client = MockRouterClient()
        await client.setTelemetry(telemetry())
        let store = makeStore(client: client)

        store.startPolling()
        await waitFor("initial poll refresh") {
            store.status == .connected && !store.isRefreshing
        }
        let originalData = store.routerData
        XCTAssertTrue(store.autoRefresh)

        let fetchGate = AsyncGate()
        let fetchSignal = AsyncSignal()
        let logoutGate = AsyncGate()
        let logoutSignal = AsyncSignal()
        await client.setFetchZTEError(.notLoggedIn)
        await client.setLogoutZTEError(.networkError("offline"))
        await client.setGate(fetchGate, for: "fetch:default")
        await client.setSignal(fetchSignal, for: "fetch:default")
        await client.setGate(logoutGate, for: "logout")
        await client.setSignal(logoutSignal, for: "logout")

        let refreshTask = Task { await store.refresh() }
        await fetchSignal.wait()

        let logoutTask = Task { await store.logout() }
        await logoutSignal.wait()

        await fetchGate.open()
        await refreshTask.value

        await logoutGate.open()
        await logoutTask.value

        XCTAssertFalse(store.isLoggedOut)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.routerData?.network_provider, originalData?.network_provider)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.lastRefreshFailed)
        XCTAssertTrue(store.actionFeedback?.isError == true)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertNil(store.activeAction)
        let eventsAfter = await client.recordedEvents()
        XCTAssertEqual(eventsAfter.filter { $0 == "login" }.count, 0)
    }
}
