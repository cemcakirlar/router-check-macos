import SwiftUI
import XCTest
@testable import RouterCheck

@MainActor
final class ConfirmationAlertTests: XCTestCase {
    private func makeStore(client: MockRouterClient) -> RouterStore {
        let store = RouterStore(
            config: AppConfig(
                auto_refresh_on_startup: false,
                main_window_on_startup: "visible",
                theme_mode: "system"
            ),
            client: client,
            recoveryClock: TestRecoveryClock().clock,
            persistConfig: { _ in }
        )
        store.status = .connected
        return store
    }

    private func presentedAlert(
        store: RouterStore,
        source: ConfirmationSource,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> ConfirmationAlert? {
        guard let alert = ConfirmationAlert.presented(store: store, source: source) else {
            XCTFail("Expected a presented confirmation for \(source)", file: file, line: line)
            return nil
        }
        return alert
    }

    private func dismissBeforeAction(alert: ConfirmationAlert, store: RouterStore) {
        let binding = ConfirmationAlert.isPresentedBinding(store: store, source: alert.pending.source)
        XCTAssertTrue(binding.wrappedValue)
        // Simulate SwiftUI writing the alert's isPresented binding to false
        // before the confirm button action runs.
        binding.wrappedValue = false
        XCTAssertNil(store.pendingConfirmation)
    }

    // MARK: - Confirm after dismissal

    func testPopoverCellRecoveryConfirmationExecutesAfterDismissalBindingClearsPending() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestStartCellRecovery(source: .popover)
        guard let alert = presentedAlert(store: store, source: .popover) else { return }
        XCTAssertEqual(alert.title, "Hücre kurtarma başlatılsın mı?")
        XCTAssertEqual(alert.confirmButtonTitle, "Başlat")
        XCTAssertEqual(alert.message, PendingAction.startCellRecovery.message)

        dismissBeforeAction(alert: alert, store: store)
        await alert.confirm(using: store)

        XCTAssertEqual(store.recoveryStep, .completed)
        XCTAssertNil(store.pendingConfirmation)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
    }

    func testPopoverPPPDisconnectConfirmationExecutesAfterDismissalBindingClearsPending() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestDisconnectPPP(source: .popover)
        guard let alert = presentedAlert(store: store, source: .popover) else { return }

        dismissBeforeAction(alert: alert, store: store)
        await alert.confirm(using: store)

        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
        XCTAssertEqual(store.actionFeedback, .success("PPP bağlantısı kesildi."))
    }

    func testPopoverLogoutConfirmationExecutesAfterDismissalBindingClearsPending() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestLogout(source: .popover)
        guard let alert = presentedAlert(store: store, source: .popover) else { return }

        dismissBeforeAction(alert: alert, store: store)
        await alert.confirm(using: store)

        XCTAssertTrue(store.isLoggedOut)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "logout" }.count, 1)
    }

    func testMainWindowCellRecoveryConfirmationExecutesAfterDismissalBindingClearsPending() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestStartCellRecovery(source: .mainWindow)
        guard let alert = presentedAlert(store: store, source: .mainWindow) else { return }

        dismissBeforeAction(alert: alert, store: store)
        await alert.confirm(using: store)

        XCTAssertEqual(store.recoveryStep, .completed)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "disconnect" }.count, 1)
    }

    // MARK: - Cancel, dismissal, and source matching

    func testDismissalAndCancelStartNothing() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestStartCellRecovery(source: .popover)
        guard let alert = presentedAlert(store: store, source: .popover) else { return }

        let binding = ConfirmationAlert.isPresentedBinding(store: store, source: .popover)
        XCTAssertTrue(binding.wrappedValue)
        binding.wrappedValue = false
        XCTAssertNil(store.pendingConfirmation)

        alert.cancel(using: store)
        XCTAssertNil(store.pendingConfirmation)
        XCTAssertEqual(store.recoveryStep, .idle)
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [])
    }

    func testCancelButtonStartsNothingAfterCapturedPresentation() async {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestDisconnectPPP(source: .mainWindow)
        guard let alert = presentedAlert(store: store, source: .mainWindow) else { return }

        alert.cancel(using: store)

        XCTAssertNil(store.pendingConfirmation)
        XCTAssertNil(store.actionFeedback)
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [])
    }

    func testPresentationIsScopedToRequestingSource() {
        let client = MockRouterClient()
        let store = makeStore(client: client)

        store.requestLogout(source: .popover)
        XCTAssertNotNil(ConfirmationAlert.presented(store: store, source: .popover))
        XCTAssertNil(ConfirmationAlert.presented(store: store, source: .mainWindow))

        let popoverBinding = ConfirmationAlert.isPresentedBinding(store: store, source: .popover)
        let mainWindowBinding = ConfirmationAlert.isPresentedBinding(store: store, source: .mainWindow)
        XCTAssertTrue(popoverBinding.wrappedValue)
        XCTAssertFalse(mainWindowBinding.wrappedValue)
    }
}
