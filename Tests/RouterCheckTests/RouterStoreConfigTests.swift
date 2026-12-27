import XCTest
@testable import RouterCheck

@MainActor
final class RouterStoreConfigTests: XCTestCase {
    func testUpdateConfigSaveFailureReturnsFalseKeepsConfigAndShowsError() async {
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

        let saved = store.updateConfig(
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

        XCTAssertFalse(saved)
        XCTAssertEqual(store.config, originalConfig)
        let message = try? XCTUnwrap(store.configErrorMessage)
        XCTAssertNotNil(message)
        XCTAssertTrue(message?.contains("Ayarlar kaydedilemedi") == true)
        XCTAssertTrue(message?.contains("disk full") == true)
        XCTAssertFalse(message?.contains("sample-new-secret") == true)
        let events = await client.recordedEvents()
        XCTAssertFalse(events.contains("updateHost"))
        XCTAssertFalse(events.contains("resetSession"))
    }

    func testUpdateConfigSuccessUpdatesConfigClearsWarningAndChangesHost() async {
        let client = MockRouterClient()
        let saveCount = LockedCounter()
        let store = RouterStore(
            config: AppConfig(
                auto_refresh_on_startup: false,
                main_window_on_startup: "visible",
                theme_mode: "system"
            ),
            client: client,
            persistConfig: { _ in saveCount.increment() },
            configErrorMessage: "önceki ayar uyarısı"
        )
        XCTAssertEqual(store.configErrorMessage, "önceki ayar uyarısı")

        let saved = store.updateConfig(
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

        XCTAssertTrue(saved)
        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(store.config.router_password, "sample-new-secret")
        XCTAssertEqual(store.config.auto_refresh_interval, 5)
        XCTAssertFalse(store.config.auto_refresh_on_startup)
        XCTAssertEqual(store.config.main_window_on_startup, "hidden")
        XCTAssertEqual(store.config.theme_mode, "dark")
        XCTAssertNil(store.configErrorMessage)
        XCTAssertEqual(saveCount.value, 1)
        let events = await client.recordedEvents()
        XCTAssertTrue(events.contains("updateHost"))
        XCTAssertTrue(events.contains("resetSession"))
    }

    func testUpdateConfigBlocksUnknownPasswordStateUntilNewPasswordEntered() async {
        let configDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RouterStoreConfigTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: configDirectory)
        }
        let configURL = configDirectory.appendingPathComponent("config.json")
        let passwords = InMemoryPasswordStore(password: "sample-real-secret")
        passwords.setReadError("geçici kilit")
        let configStore = ConfigStore(configURL: configURL, passwordStore: passwords)
        let loadResult = configStore.load()
        XCTAssertFalse(loadResult.passwordStateKnown)

        let client = MockRouterClient()
        let store = RouterStore(
            config: loadResult.config,
            client: client,
            persistConfig: { try configStore.save($0) },
            configErrorMessage: loadResult.warningMessage
        )
        passwords.setReadError(nil)
        let originalConfig = store.config

        // Password field left untouched (empty) while Keychain state is unknown: save is blocked.
        let blocked = store.updateConfig(
            ip: "10.0.0.99",
            password: originalConfig.router_password,
            intervalMinutes: 5,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "hidden",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertFalse(blocked)
        XCTAssertEqual(store.config, originalConfig)
        XCTAssertEqual(passwords.password, "sample-real-secret")
        XCTAssertEqual(passwords.deleteCount, 0)
        XCTAssertTrue(store.configErrorMessage?.contains("yeniden girin") == true)
        let eventsAfterBlocked = await client.recordedEvents()
        XCTAssertFalse(eventsAfterBlocked.contains("updateHost"))
        XCTAssertFalse(eventsAfterBlocked.contains("resetSession"))

        // Explicitly entering a new password allows the save and clears the warning.
        let saved = store.updateConfig(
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

        XCTAssertTrue(saved)
        XCTAssertEqual(store.config.router_ip, "10.0.0.99")
        XCTAssertEqual(store.config.router_password, "sample-new-secret")
        XCTAssertNil(store.configErrorMessage)
        XCTAssertEqual(passwords.password, "sample-new-secret")
        let eventsAfterSave = await client.recordedEvents()
        XCTAssertTrue(eventsAfterSave.contains("updateHost"))
        XCTAssertTrue(eventsAfterSave.contains("resetSession"))
        let text = try? String(contentsOf: configURL, encoding: .utf8)
        XCTAssertFalse(text?.contains("sample-new-secret") == true)
        XCTAssertFalse(text?.contains("router_password") == true)
    }

    func testConfigErrorMessageCanBeDismissed() {
        let client = MockRouterClient()
        let store = RouterStore(
            config: AppConfig(auto_refresh_on_startup: false),
            client: client,
            persistConfig: { _ in },
            configErrorMessage: "bozuk ayar dosyası"
        )

        XCTAssertEqual(store.configErrorMessage, "bozuk ayar dosyası")
        store.clearConfigError()
        XCTAssertNil(store.configErrorMessage)
    }
}
