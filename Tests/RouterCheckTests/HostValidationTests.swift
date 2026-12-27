import XCTest
import os
@testable import RouterCheck

private final class CapturingURLProtocol: URLProtocol {
    private struct Capture: Sendable {
        var count = 0
        var lastURL: URL?
    }

    private static let state = OSAllocatedUnfairLock(initialState: Capture())

    static func reset() {
        state.withLock { $0 = Capture() }
    }

    static var requestCount: Int {
        state.withLock { $0.count }
    }

    static var lastRequestURL: URL? {
        state.withLock { $0.lastURL }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let url = request.url
        Self.state.withLock { capture in
            capture.count += 1
            if capture.lastURL == nil {
                capture.lastURL = url
            }
        }
        client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
    }

    override func stopLoading() {}
}

@MainActor
final class HostValidationTests: XCTestCase {
    private let validHosts: [(input: String, expected: String)] = [
        ("192.168.0.1", "192.168.0.1"),
        (" 192.168.0.1 ", "192.168.0.1"),
        ("192.168.0.1/", "192.168.0.1"),
        ("192.168.0.1/ ", "192.168.0.1"),
        ("192.168.0.1:8080", "192.168.0.1:8080"),
        ("192.168.0.1:80", "192.168.0.1:80"),
        ("router.local", "router.local"),
        ("Router.Local", "router.local"),
        ("router", "router"),
        ("router-1.local:8080", "router-1.local:8080"),
        ("[fe80::1]", "[fe80::1]"),
        ("[FE80::1]:8080", "[fe80::1]:8080"),
        ("[::1]:80", "[::1]:80"),
        ("fe80::1", "[fe80::1]"),
        ("::1", "[::1]"),
        ("192.168.0.1:1", "192.168.0.1:1"),
        ("192.168.0.1:65535", "192.168.0.1:65535")
    ]

    private let invalidHosts: [String] = [
        "",
        "   ",
        "/",
        "//",
        "http://192.168.0.1",
        "https://192.168.0.1",
        "ftp://router.local",
        "192.168.0.1@other-host",
        "user:pass@192.168.0.1",
        "user@192.168.0.1",
        "192.168.0.1/path",
        "192.168.0.1/evil",
        "192.168.0.1//",
        "192.168.0.1?x=1",
        "192.168.0.1#frag",
        "192.168.0.1:0",
        "192.168.0.1:65536",
        "192.168.0.1:",
        "192.168.0.1:abc",
        ":8080",
        "192.168.0.1:80:90",
        "router local",
        "router\tlocal",
        "router\nlocal",
        "router\rlocal",
        "192.168.0.1\u{0000}",
        "192.168.0.1\u{0007}",
        "192.168.0.1\u{007F}",
        "999.1.1.1",
        "256.0.0.1",
        "192.168.0",
        "192.168.0.1.2",
        "1.2.3.4.5",
        "12345",
        "123",
        "-router.local",
        "router-.local",
        "router..local",
        "router.local.",
        ".router.local",
        "[fe80::1",
        "fe80::1]",
        "[fe80::1]extra",
        "[fe80::1]:99999",
        "[fe80::1]:abc",
        "[not-ipv6]",
        "fe80::zzzz",
        "http://",
        "router%2elocal",
        "router/example",
        "router\\local",
        "routér.local"
    ]

    private func makeStore(
        client: MockRouterClient,
        config: AppConfig = AppConfig(
            auto_refresh_on_startup: false,
            main_window_on_startup: "visible",
            theme_mode: "system"
        ),
        clock: TestRecoveryClock = TestRecoveryClock(),
        persistConfig: @escaping (AppConfig) throws -> Void = { _ in }
    ) -> RouterStore {
        RouterStore(
            config: config,
            client: client,
            recoveryClock: clock.clock,
            persistConfig: persistConfig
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

    // MARK: - Validator

    func testRouterHostValidatorNormalizesValidHosts() throws {
        for testCase in validHosts {
            let normalized = try RouterHostValidator.normalize(testCase.input)
            XCTAssertEqual(normalized, testCase.expected, "input: \(testCase.input)")
            XCTAssertEqual(try RouterHostValidator.normalize(normalized), normalized, "normalization must be idempotent")
            XCTAssertNil(RouterHostValidator.validationMessage(for: testCase.input))
        }
    }

    func testRouterHostValidatorRejectsInvalidHosts() {
        for host in invalidHosts {
            do {
                _ = try RouterHostValidator.normalize(host)
                XCTFail("Expected invalidHost for \(host.debugDescription)")
            } catch ZTEError.invalidHost {
                // expected
            } catch {
                XCTFail("Expected invalidHost for \(host.debugDescription), got \(error)")
            }
            XCTAssertNotNil(RouterHostValidator.validationMessage(for: host))
        }
    }

    // MARK: - ZTEClient request construction

    func testZTEClientNormalizesHostBeforeBuildingRequestURL() async {
        CapturingURLProtocol.reset()
        let client = ZTEClient(host: " 192.168.0.1/ ", protocolClasses: [CapturingURLProtocol.self])
        do {
            _ = try await client.fetchRouterData()
            XCTFail("Expected network failure from capturing protocol")
        } catch ZTEError.networkError {
            // expected from the protocol failure
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(CapturingURLProtocol.requestCount, 1)
        XCTAssertEqual(CapturingURLProtocol.lastRequestURL?.host, "192.168.0.1")
        XCTAssertEqual(CapturingURLProtocol.lastRequestURL?.port, nil)
        XCTAssertEqual(CapturingURLProtocol.lastRequestURL?.path, "/goform/goform_get_cmd_process")
    }

    func testZTEClientAcceptsBracketedIPv6HostLiteral() async {
        CapturingURLProtocol.reset()
        let client = ZTEClient(host: "[FE80::1]:8080", protocolClasses: [CapturingURLProtocol.self])
        do {
            _ = try await client.fetchRouterData()
            XCTFail("Expected network failure from capturing protocol")
        } catch ZTEError.networkError {
            // expected from the protocol failure
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(CapturingURLProtocol.requestCount, 1)
        XCTAssertTrue(CapturingURLProtocol.lastRequestURL?.absoluteString.hasPrefix("http://[fe80::1]:8080/goform/") == true)
    }

    func testZTEClientRejectsInvalidHostsWithZeroNetworkRequests() async {
        let client = ZTEClient(host: "192.168.0.1", protocolClasses: [CapturingURLProtocol.self])
        for host in invalidHosts {
            CapturingURLProtocol.reset()
            await client.updateHost(host)

            do {
                _ = try await client.fetchRouterData()
                XCTFail("Expected invalidHost for fetch with host \(host.debugDescription)")
            } catch ZTEError.invalidHost {
                // expected
            } catch {
                XCTFail("Expected invalidHost for fetch with host \(host.debugDescription), got \(error)")
            }
            XCTAssertEqual(CapturingURLProtocol.requestCount, 0, "fetch must not send a request for \(host.debugDescription)")

            do {
                try await client.login(password: "sample-password")
                XCTFail("Expected invalidHost for login with host \(host.debugDescription)")
            } catch ZTEError.invalidHost {
                // expected
            } catch {
                XCTFail("Expected invalidHost for login with host \(host.debugDescription), got \(error)")
            }
            XCTAssertEqual(CapturingURLProtocol.requestCount, 0, "login must not send a request for \(host.debugDescription)")
        }

        CapturingURLProtocol.reset()
        let invalidClient = ZTEClient(host: "192.168.0.1@other-host", protocolClasses: [CapturingURLProtocol.self])
        do {
            try await invalidClient.login(password: "sample-password")
            XCTFail("Expected invalidHost from invalid initial host")
        } catch ZTEError.invalidHost {
            // expected
        } catch {
            XCTFail("Expected invalidHost, got \(error)")
        }
        XCTAssertEqual(CapturingURLProtocol.requestCount, 0)
    }

    // MARK: - Session cookie cleanup

    private let testCookieDomains: Set<String> = ["192.168.0.1", "10.0.0.5", "fe80::1", "router.local"]

    private func addTestCookie(domain: String, name: String = "session") {
        let properties: [HTTPCookiePropertyKey: Any] = [
            .domain: domain,
            .path: "/",
            .name: name,
            .value: "stale-session",
            .expires: Date().addingTimeInterval(3600)
        ]
        guard let cookie = HTTPCookie(properties: properties) else {
            XCTFail("Could not create test cookie for domain \(domain)")
            return
        }
        HTTPCookieStorage.shared.setCookie(cookie)
    }

    private func hasTestCookie(domain: String, name: String = "session") -> Bool {
        (HTTPCookieStorage.shared.cookies ?? []).contains { cookie in
            cookie.name == name && cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")) == domain
        }
    }

    private func removeTestCookies() {
        for cookie in HTTPCookieStorage.shared.cookies ?? [] {
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if testCookieDomains.contains(domain) {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
    }

    func testResetSessionClearsCookiesForHostWithPort() async {
        removeTestCookies()
        defer { removeTestCookies() }
        addTestCookie(domain: "192.168.0.1")
        XCTAssertTrue(hasTestCookie(domain: "192.168.0.1"))

        let client = ZTEClient(host: "192.168.0.1:8080")
        await client.resetSession()

        XCTAssertFalse(hasTestCookie(domain: "192.168.0.1"))
    }

    func testResetSessionClearsCookiesForBracketedIPv6Host() async {
        removeTestCookies()
        defer { removeTestCookies() }
        addTestCookie(domain: "fe80::1")
        XCTAssertTrue(hasTestCookie(domain: "fe80::1"))

        let client = ZTEClient(host: "[fe80::1]")
        await client.resetSession()
        XCTAssertFalse(hasTestCookie(domain: "fe80::1"))

        addTestCookie(domain: "fe80::1")
        let portedClient = ZTEClient(host: "[fe80::1]:8080")
        await portedClient.resetSession()
        XCTAssertFalse(hasTestCookie(domain: "fe80::1"))
    }

    func testUpdateHostClearsOldHostCookiesBeforeSwitching() async {
        removeTestCookies()
        defer { removeTestCookies() }
        addTestCookie(domain: "192.168.0.1")
        addTestCookie(domain: "10.0.0.5")
        XCTAssertTrue(hasTestCookie(domain: "192.168.0.1"))

        let client = ZTEClient(host: "192.168.0.1:8080")
        await client.updateHost("router.local:8080")

        XCTAssertFalse(hasTestCookie(domain: "192.168.0.1"), "old host cookie must be removed on host change")
        XCTAssertTrue(hasTestCookie(domain: "10.0.0.5"), "unrelated host cookies must be preserved")
    }

    func testHostOnlyValueStripsPortAndIPv6Brackets() {
        XCTAssertEqual(ZTEClient.hostOnlyValue(from: "192.168.0.1:8080"), "192.168.0.1")
        XCTAssertEqual(ZTEClient.hostOnlyValue(from: "192.168.0.1"), "192.168.0.1")
        XCTAssertEqual(ZTEClient.hostOnlyValue(from: "[fe80::1]"), "fe80::1")
        XCTAssertEqual(ZTEClient.hostOnlyValue(from: "[fe80::1]:8080"), "fe80::1")
        XCTAssertEqual(ZTEClient.hostOnlyValue(from: "Router.Local"), "router.local")
        XCTAssertNil(ZTEClient.hostOnlyValue(from: ""))
        XCTAssertNil(ZTEClient.hostOnlyValue(from: "192.168.0.1/path"))
    }

    // MARK: - Config load/save validation

    func testConfigStoreRejectsInvalidPersistedHostWithoutRewritingFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HostValidationTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = """
        {
          "auto_refresh_interval": 120,
          "auto_refresh_on_startup": false,
          "main_window_on_startup": "hidden",
          "router_ip": "192.168.0.1@other-host",
          "theme_mode": "dark"
        }
        """
        try Data(original.utf8).write(to: url)
        let passwords = InMemoryPasswordStore()
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertFalse(result.isRouterHostValid)
        XCTAssertEqual(result.config.router_ip, "192.168.0.1@other-host")
        XCTAssertEqual(result.warnings, [.invalidHost("192.168.0.1@other-host")])
        XCTAssertTrue(result.warningMessage?.contains("Geçersiz router adresi") == true)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
        XCTAssertNil(passwords.password)

        XCTAssertThrowsError(try store.save(result.config)) { error in
            guard case ZTEError.invalidHost = error else {
                return XCTFail("Expected invalidHost from save, got \(error)")
            }
        }
        XCTAssertNil(passwords.password)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
    }

    func testConfigStoreNormalizesValidPersistedHostAndRewritesFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HostValidationTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = """
        {
          "auto_refresh_interval": 120,
          "auto_refresh_on_startup": false,
          "main_window_on_startup": "hidden",
          "router_ip": " Router.Local/ ",
          "theme_mode": "dark"
        }
        """
        try Data(original.utf8).write(to: url)
        let store = ConfigStore(configURL: url, passwordStore: InMemoryPasswordStore())

        let result = store.load()

        XCTAssertTrue(result.isRouterHostValid)
        XCTAssertEqual(result.config.router_ip, "router.local")
        XCTAssertTrue(result.warnings.isEmpty)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(object["router_ip"] as? String, "router.local")
        XCTAssertEqual(store.load().config.router_ip, "router.local")
    }

    func testAppConfigLoadSanitizesHost() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HostValidationTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let raw = """
        {
          "auto_refresh_interval": 120,
          "auto_refresh_on_startup": false,
          "main_window_on_startup": "hidden",
          "router_ip": "http://192.168.0.1",
          "theme_mode": "dark"
        }
        """
        try Data(raw.utf8).write(to: url)
        XCTAssertEqual(AppConfig.load(from: url).router_ip, "")
    }

    // MARK: - RouterStore validation and invalid persisted host

    func testRouterStoreRejectsInvalidHostUpdateAndNormalizesValidHost() async {
        let client = MockRouterClient()
        let saveCount = LockedCounter()
        let store = makeStore(client: client, persistConfig: { _ in saveCount.increment() })
        let originalConfig = store.config

        for host in invalidHosts {
            let saved = store.updateConfig(
                ip: host,
                password: "",
                intervalMinutes: 1,
                autoRefreshOnStartup: false,
                mainWindowOnStartup: "visible",
                themeMode: "system"
            )
            XCTAssertFalse(saved, "host should be rejected: \(host.debugDescription)")
            XCTAssertEqual(store.config, originalConfig)
            XCTAssertEqual(saveCount.value, 0)
            XCTAssertTrue(store.configErrorMessage?.contains("Geçersiz") == true)
            let events = await client.recordedEvents()
            XCTAssertTrue(events.isEmpty)
        }

        let savedNormalized = store.updateConfig(
            ip: " 192.168.0.1/ ",
            password: "",
            intervalMinutes: 2,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "dark"
        )
        for _ in 0..<20 {
            await Task.yield()
        }
        XCTAssertTrue(savedNormalized)
        XCTAssertEqual(store.config.router_ip, "192.168.0.1")
        XCTAssertEqual(store.config.auto_refresh_interval, 2)
        XCTAssertEqual(store.config.theme_mode, "dark")
        XCTAssertNil(store.configErrorMessage)
        XCTAssertEqual(saveCount.value, 1)
        let eventsAfterValidSave = await client.recordedEvents()
        XCTAssertFalse(eventsAfterValidSave.contains("updateHost"))
        XCTAssertFalse(eventsAfterValidSave.contains("resetSession"))
    }

    func testRouterStoreBlocksNetworkActionsWhenPersistedHostIsInvalidUntilSettingsFixed() async {
        let client = MockRouterClient()
        let invalidConfig = AppConfig(
            router_ip: "192.168.0.1@other-host",
            auto_refresh_on_startup: true,
            main_window_on_startup: "visible",
            theme_mode: "system"
        )
        let store = makeStore(client: client, config: invalidConfig)
        XCTAssertFalse(store.hasValidRouterHost)

        await store.refresh()
        store.startPolling()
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
        for _ in 0..<20 {
            await Task.yield()
        }

        XCTAssertFalse(store.autoRefresh)
        XCTAssertNil(store.pendingConfirmation)
        XCTAssertEqual(store.recoveryStep, .idle)
        XCTAssertEqual(store.status, .offline)
        let eventsWhileInvalid = await client.recordedEvents()
        XCTAssertEqual(eventsWhileInvalid, [])

        let saved = store.updateConfig(
            ip: "10.0.0.5",
            password: "",
            intervalMinutes: 1,
            autoRefreshOnStartup: false,
            mainWindowOnStartup: "visible",
            themeMode: "system"
        )
        XCTAssertTrue(saved)
        XCTAssertTrue(store.hasValidRouterHost)
        await waitFor("valid host reconnect after settings fix") {
            !store.isReconnectingAfterSettingsChange && store.status == .connected && store.routerData != nil
        }
        let eventsAfterFix = await client.recordedEvents()
        XCTAssertEqual(eventsAfterFix, ["updateHost", "resetSession", "fetch:default"])
    }
}
