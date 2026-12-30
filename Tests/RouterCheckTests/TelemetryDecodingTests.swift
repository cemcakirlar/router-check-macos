import XCTest
@testable import RouterCheck

private final class StubTelemetryURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class TelemetryDecodingTests: XCTestCase {
    override func tearDown() {
        StubTelemetryURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - RouterData lossy decoding

    func testRouterDataDecodesMixedStringNumericBoolNullMissingAndUnexpectedFields() throws {
        let json = """
        {
          "lte_rsrp": -84,
          "sinr": 13.5,
          "cell_id": 123456,
          "network_provider": "SyntheticCarrier",
          "network_type": "LTE",
          "realtime_rx_thrpt": 1000,
          "realtime_tx_thrpt": 250.5,
          "realtime_rx_bytes": 4096,
          "realtime_tx_bytes": "2048",
          "monthly_rx_bytes": 100000,
          "monthly_tx_bytes": 50000,
          "dhcpEnabled": true,
          "sms_unread_num": 0,
          "wifi_access_sta_num": false,
          "wan_ipaddr": null,
          "lan_ipaddr": { "nested": "object" },
          "mac_address": ["unexpected", "array"],
          "ppp_status": "ipv4_ipv6_connected",
          "result": 0
        }
        """

        let decoded = try JSONDecoder().decode(RouterData.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.lte_rsrp, "-84")
        XCTAssertEqual(decoded.rsrpValue, -84)
        XCTAssertEqual(decoded.sinr, "13.5")
        XCTAssertEqual(decoded.sinrValue, 13.5)
        XCTAssertEqual(decoded.cell_id, "123456")
        XCTAssertEqual(decoded.network_provider, "SyntheticCarrier")
        XCTAssertEqual(decoded.realtime_rx_thrpt, "1000")
        XCTAssertEqual(decoded.dlSpeedBps, 8000)
        XCTAssertEqual(decoded.realtime_tx_thrpt, "250.5")
        XCTAssertEqual(decoded.ulSpeedBps, 2004)
        XCTAssertEqual(decoded.sessionRxBytes, 4096)
        XCTAssertEqual(decoded.sessionTxBytes, 2048)
        XCTAssertEqual(decoded.sessionTotalBytes, 6144)
        XCTAssertEqual(decoded.monthlyTotalBytes, 150000)
        XCTAssertEqual(decoded.dhcpEnabled, "true")
        XCTAssertEqual(decoded.sms_unread_num, "0")
        XCTAssertEqual(decoded.wifi_access_sta_num, "false")
        XCTAssertNil(decoded.wan_ipaddr)
        XCTAssertNil(decoded.lan_ipaddr)
        XCTAssertNil(decoded.mac_address)
        XCTAssertNil(decoded.imei)
        XCTAssertEqual(decoded.result, "0")
        XCTAssertFalse(decoded.isMissingNetworkProvider)
    }

    func testMissingNetworkProviderIsIndependentOfOtherPublicTelemetry() {
        let blank = RouterData()
        XCTAssertTrue(blank.isMissingNetworkProvider)

        let whitespaceOnly = RouterData(network_provider: "  ", ppp_status: "\n")
        XCTAssertTrue(whitespaceOnly.isMissingNetworkProvider)

        let emptyProviderWithPublicFields = RouterData(
            lte_rsrp: "-90",
            network_provider: "",
            network_type: "LTE",
            ppp_status: "connected",
            imei: "000000000000000",
            cr_version: "BD_TEST",
            sms_unread_num: "2"
        )
        XCTAssertTrue(emptyProviderWithPublicFields.isMissingNetworkProvider)

        let withProvider = RouterData(network_provider: "Synthetic", ppp_status: "connected")
        XCTAssertFalse(withProvider.isMissingNetworkProvider)
    }

    // MARK: - HTML, session-expiry, plain-text, and malformed JSON classification

    func testClassifyDetectsMixedCaseHTMLSessionExpiryAndHTMLError() {
        let loginHTML = "  <!DOCTYPE HTML> <HTML><BODY><FORM><input type='password'></FORM></BODY></HTML>"
        let loginError = ZTEClient.classifyTelemetryResponseError(data: Data(loginHTML.utf8), body: loginHTML)
        guard case .notLoggedIn = loginError else {
            return XCTFail("Expected .notLoggedIn for HTML login form, got \(String(describing: loginError))")
        }

        let redirectHTML = "\n  <SCRIPT> window.location = '/login.html'; </SCRIPT>"
        let redirectError = ZTEClient.classifyTelemetryResponseError(data: Data(redirectHTML.utf8), body: redirectHTML)
        guard case .notLoggedIn = redirectError else {
            return XCTFail("Expected .notLoggedIn for HTML redirect script, got \(String(describing: redirectError))")
        }

        let genericHTMLError = "  <BODY>  <H1>500 Internal Server Error</H1> </BODY>"
        let htmlDecodingError = ZTEClient.classifyTelemetryResponseError(data: Data(genericHTMLError.utf8), body: genericHTMLError)
        guard case .decodingError = htmlDecodingError else {
            return XCTFail("Expected .decodingError for generic HTML error body, got \(String(describing: htmlDecodingError))")
        }

        let divHTMLError = "<div>Service temporarily unavailable</div>"
        let divError = ZTEClient.classifyTelemetryResponseError(data: Data(divHTMLError.utf8), body: divHTMLError)
        guard case .decodingError = divError else {
            return XCTFail("Expected .decodingError for div HTML error body, got \(String(describing: divError))")
        }
    }

    func testClassifyDetectsSessionExpiryJSONPlainTextAndMalformedJSON() {
        let jsonExpirySamples = [
            #"{"result": "not_login"}"#,
            #"{"error": "session_expired"}"#,
            #"{"error_code": "no_auth"}"#
        ]
        for sample in jsonExpirySamples {
            let err = ZTEClient.classifyTelemetryResponseError(data: Data(sample.utf8), body: sample)
            guard case .notLoggedIn = err else {
                return XCTFail("Expected .notLoggedIn for \(sample), got \(String(describing: err))")
            }
        }

        let plainAuth = "Session expired"
        guard case .notLoggedIn = ZTEClient.classifyTelemetryResponseError(data: Data(plainAuth.utf8), body: plainAuth) else {
            return XCTFail("Expected .notLoggedIn for plain-text session expiry")
        }

        let plainError = "ERROR: backend unavailable"
        guard case .decodingError = ZTEClient.classifyTelemetryResponseError(data: Data(plainError.utf8), body: plainError) else {
            return XCTFail("Expected .decodingError for plain-text error")
        }

        let malformedJSON = "{ \"lte_rsrp\": -85, "
        guard case .decodingError = ZTEClient.classifyTelemetryResponseError(data: Data(malformedJSON.utf8), body: malformedJSON) else {
            return XCTFail("Expected .decodingError for malformed JSON")
        }

        let arrayJSON = "[1, 2, 3]"
        guard case .decodingError = ZTEClient.classifyTelemetryResponseError(data: Data(arrayJSON.utf8), body: arrayJSON) else {
            return XCTFail("Expected .decodingError for non-object JSON")
        }

        let emptyBody = "   \n  "
        guard case .decodingError = ZTEClient.classifyTelemetryResponseError(data: Data(emptyBody.utf8), body: emptyBody) else {
            return XCTFail("Expected .decodingError for empty body")
        }

        let validJSON = #"{"network_provider": "Synthetic", "lte_rsrp": -80}"#
        XCTAssertNil(ZTEClient.classifyTelemetryResponseError(data: Data(validJSON.utf8), body: validJSON))
    }

    func testValidJSONContainingHTMLTagsIsNotMisclassifiedAsHTMLOrNotLoggedIn() async throws {
        let htmlInParagraph = #"{"network_provider": "Test <p>Carrier", "lte_rsrp": "-80"}"#
        XCTAssertNil(
            ZTEClient.classifyTelemetryResponseError(
                data: Data(htmlInParagraph.utf8),
                body: htmlInParagraph
            )
        )

        let htmlInForm = #"{"network_provider": "Test <form>Carrier</form>", "lte_rsrp": "-81"}"#
        XCTAssertNil(
            ZTEClient.classifyTelemetryResponseError(
                data: Data(htmlInForm.utf8),
                body: htmlInForm
            )
        )

        let client = ZTEClient(host: "192.0.2.10", protocolClasses: [StubTelemetryURLProtocol.self])
        StubTelemetryURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(htmlInForm.utf8))
        }
        let decoded = try await client.fetchRouterData(commands: ["network_provider", "lte_rsrp"])
        XCTAssertEqual(decoded.network_provider, "Test <form>Carrier</form>")
        XCTAssertEqual(decoded.lte_rsrp, "-81")
    }

    func testZTEClientFetchMapsMixedTypesAndErrorBodiesThroughURLProtocol() async throws {
        let client = ZTEClient(host: "192.0.2.10", protocolClasses: [StubTelemetryURLProtocol.self])

        // Mixed-type telemetry decodes successfully.
        StubTelemetryURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let body = #"{"lte_rsrp": -79, "dhcpEnabled": true, "lan_ipaddr": {"bad": 1}, "network_provider": "Synthetic"}"#
            return (response, Data(body.utf8))
        }
        let data = try await client.fetchRouterData(commands: ["lte_rsrp", "dhcpEnabled", "lan_ipaddr", "network_provider"])
        XCTAssertEqual(data.lte_rsrp, "-79")
        XCTAssertEqual(data.dhcpEnabled, "true")
        XCTAssertNil(data.lan_ipaddr)
        XCTAssertEqual(data.network_provider, "Synthetic")

        // Malformed JSON maps to decodingError.
        StubTelemetryURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("{broken".utf8))
        }
        do {
            _ = try await client.fetchRouterData(commands: ["lte_rsrp"])
            XCTFail("Expected decodingError for malformed JSON")
        } catch ZTEError.decodingError {
            // Expected
        }

        // Plain-text error maps to decodingError.
        StubTelemetryURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("ERROR: upstream busy".utf8))
        }
        do {
            _ = try await client.fetchRouterData(commands: ["lte_rsrp"])
            XCTFail("Expected decodingError for plain-text error")
        } catch ZTEError.decodingError {
            // Expected
        }

        // Mixed-case HTML login page maps to notLoggedIn.
        StubTelemetryURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("<HTML><BODY><script>location.href='/login';</script></BODY></HTML>".utf8))
        }
        do {
            _ = try await client.fetchRouterData(commands: ["lte_rsrp"])
            XCTFail("Expected notLoggedIn for HTML login redirect")
        } catch ZTEError.notLoggedIn {
            // Expected
        }
    }

    // MARK: - RouterStore empty network_provider re-login guard

    @MainActor
    func testEmptyNetworkProviderWithPublicFieldsTriggersOneLoginThenConnectedData() async {
        let client = MockRouterClient()
        await client.setTelemetry(
            RouterData(
                network_provider: "",
                network_type: "LTE",
                ppp_status: "connected",
                imei: "000000000000000",
                cr_version: "BD_TEST",
                sms_unread_num: "2"
            )
        )
        await client.setTelemetryAfterLogin(
            RouterData(
                lte_rsrp: "-85",
                sinr: "10",
                network_provider: "Synthetic",
                network_type: "LTE",
                ppp_status: "connected",
                imei: "000000000000000",
                cr_version: "BD_TEST",
                sms_unread_num: "2"
            )
        )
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

        await store.refresh()

        XCTAssertEqual(store.status, .connected)
        XCTAssertEqual(store.routerData?.network_provider, "Synthetic")
        XCTAssertEqual(store.routerData?.lte_rsrp, "-85")
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "login" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "fetch:default" }.count, 2)
    }

    @MainActor
    func testStillEmptyProviderAfterReloginSurfacesSessionErrorWithoutRepeatingLogin() async {
        let client = MockRouterClient()
        await client.setTelemetry(
            RouterData(
                network_provider: "",
                network_type: "LTE",
                ppp_status: "connected",
                imei: "000000000000000",
                cr_version: "BD_TEST"
            )
        )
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

        await store.refresh()
        XCTAssertNotEqual(store.status, .connected)
        XCTAssertEqual(store.status, .error("Oturum hatası"))
        XCTAssertTrue(store.lastRefreshFailed)

        await store.refresh()
        await store.refresh()

        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "login" }.count, 1)
        XCTAssertNotEqual(store.status, .connected)
    }

    @MainActor
    func testBlankNetworkProviderRetriesLoginAtMostOnceUntilValidDataReturns() async {
        let client = MockRouterClient()
        await client.setTelemetry(RouterData())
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

        await store.refresh()
        await store.refresh()
        await store.refresh()

        let eventsWhileBlank = await client.recordedEvents()
        XCTAssertEqual(eventsWhileBlank.filter { $0 == "login" }.count, 1)
        XCTAssertNotEqual(store.status, .connected)

        // Once valid telemetry returns, the guard resets so a later blank response can retry once.
        await client.setTelemetry(RouterData(lte_rsrp: "-80", network_provider: "Synthetic", ppp_status: "connected"))
        await store.refresh()
        XCTAssertEqual(store.status, .connected)

        await client.setTelemetry(RouterData())
        await store.refresh()
        await store.refresh()

        let eventsAfterRecovery = await client.recordedEvents()
        XCTAssertEqual(eventsAfterRecovery.filter { $0 == "login" }.count, 2)
        XCTAssertNotEqual(store.status, .connected)
    }

    @MainActor
    func testFailedEmptyProviderReloginKeepsOriginalLoginErrorOnLaterPolls() async {
        let client = MockRouterClient()
        await client.setTelemetry(
            RouterData(
                network_provider: "",
                network_type: "LTE",
                ppp_status: "connected",
                imei: "000000000000000",
                cr_version: "BD_TEST"
            )
        )
        await client.setLoginZTEError(.wrongPassword)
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

        await store.refresh()
        XCTAssertEqual(store.status, .error("Hatalı şifre"))
        XCTAssertTrue(store.lastRefreshFailed)

        await store.refresh()
        await store.refresh()

        XCTAssertEqual(store.status, .error("Hatalı şifre"))
        XCTAssertNotEqual(store.status, .error("Oturum hatası"))
        XCTAssertTrue(store.lastRefreshFailed)
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "login" }.count, 1)
    }
}
