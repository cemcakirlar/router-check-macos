import XCTest
@testable import RouterCheck

final class ErrorPresentationTests: XCTestCase {
    func testNetworkTimeoutMapsToShortActionableTurkishMessage() {
        let urlPresentation = ErrorPresentation.from(URLError(.timedOut))
        XCTAssertEqual(urlPresentation.statusLabel, "Zaman aşımı")
        XCTAssertTrue(urlPresentation.userMessage.contains("zaman aşımı"))
        XCTAssertTrue(urlPresentation.suggestsSettings)

        let ztePresentation = ErrorPresentation.from(ZTEError.networkError("The request timed out."))
        XCTAssertEqual(ztePresentation.statusLabel, "Zaman aşımı")
        XCTAssertTrue(ztePresentation.userMessage.contains("zaman aşımı"))
        XCTAssertTrue(ztePresentation.suggestsSettings)
    }

    func testUnreachableHostMapsToConnectionMessage() {
        let presentation = ErrorPresentation.from(URLError(.cannotConnectToHost))
        XCTAssertEqual(presentation.statusLabel, "Bağlantı yok")
        XCTAssertTrue(presentation.userMessage.contains("Aynı ağda"))
        XCTAssertTrue(presentation.suggestsSettings)
    }

    func testWrongPasswordAndSessionExpiryMapCleanly() {
        let wrongPassword = ErrorPresentation.from(ZTEError.wrongPassword)
        XCTAssertEqual(wrongPassword.statusLabel, "Hatalı şifre")
        XCTAssertTrue(wrongPassword.userMessage.contains("şifre"))
        XCTAssertTrue(wrongPassword.suggestsSettings)
        XCTAssertNil(wrongPassword.technicalDetail)

        let notLoggedIn = ErrorPresentation.from(ZTEError.notLoggedIn)
        XCTAssertEqual(notLoggedIn.statusLabel, "Oturum kapalı")
        XCTAssertFalse(notLoggedIn.suggestsSettings)

        let htmlDecoding = ErrorPresentation.from(ZTEError.decodingError("Router JSON yerine HTML hata yanıtı döndürdü."))
        XCTAssertEqual(htmlDecoding.statusLabel, "Geçersiz yanıt")
        XCTAssertTrue(htmlDecoding.userMessage.contains("HTML"))
        XCTAssertTrue(htmlDecoding.suggestsSettings)
    }

    func testHTTPErrorsMapByStatusCodeAndSanitizeRawHTMLBodies() {
        let unauthorized = ErrorPresentation.from(ZTEError.httpError(statusCode: 401, body: "<html><body><h1>Unauthorized</h1></body></html>"))
        XCTAssertEqual(unauthorized.statusLabel, "Erişim hatası")
        XCTAssertTrue(unauthorized.userMessage.contains("401"))
        XCTAssertTrue(unauthorized.suggestsSettings)
        XCTAssertFalse(unauthorized.technicalDetail?.contains("<html>") == true)
        XCTAssertTrue(unauthorized.technicalDetail?.contains("Unauthorized") == true)

        let notFound = ErrorPresentation.from(ZTEError.httpError(statusCode: 404, body: "Not Found"))
        XCTAssertEqual(notFound.statusLabel, "Adres hatası")
        XCTAssertTrue(notFound.suggestsSettings)

        let serverError = ErrorPresentation.from(ZTEError.httpError(statusCode: 503, body: "<div>  Bad\nGateway  </div>"))
        XCTAssertEqual(serverError.statusLabel, "Sunucu hatası")
        XCTAssertFalse(serverError.suggestsSettings)
        XCTAssertFalse(serverError.userMessage.contains("<div>"))
        XCTAssertEqual(serverError.technicalDetail, "HTTP 503: Bad Gateway")

        let otherHTTP = ErrorPresentation.from(ZTEError.httpError(statusCode: 418, body: ""))
        XCTAssertEqual(otherHTTP.statusLabel, "HTTP 418")
        XCTAssertEqual(otherHTTP.technicalDetail, "HTTP 418")
    }

    func testSanitizeTechnicalDetailStripsTagsCollapsesWhitespaceAndTruncatesLongBodies() {
        let longBody = "<html><body>" + String(repeating: "router error detail ", count: 30) + "</body></html>"
        let sanitized = ErrorPresentation.sanitizeTechnicalDetail(longBody, maxLength: 80)
        XCTAssertNotNil(sanitized)
        XCTAssertFalse(sanitized?.contains("<") == true)
        XCTAssertFalse(sanitized?.contains(">") == true)
        XCTAssertTrue(sanitized?.hasSuffix("…") == true)
        XCTAssertEqual(sanitized?.count, 81)

        XCTAssertNil(ErrorPresentation.sanitizeTechnicalDetail("<html>  \n\t </html>"))
        XCTAssertNil(ErrorPresentation.sanitizeTechnicalDetail("   "))
    }

    @MainActor
    func testRouterStoreSanitizesRefreshErrorAndClearsTechnicalDetailOnRecovery() async {
        let client = MockRouterClient()
        let rawBody = "<html><body><h1>Internal Failure</h1><p>" + String(repeating: "x", count: 400) + "</p></body></html>"
        await client.setFetchZTEError(.httpError(statusCode: 500, body: rawBody))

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
        XCTAssertEqual(store.status, .error("Sunucu hatası"))
        XCTAssertFalse(store.errorMessage?.contains("<html") == true)
        XCTAssertFalse(store.errorMessage?.contains("xxxx") == true)
        XCTAssertNotNil(store.technicalErrorDetail)
        XCTAssertFalse(store.technicalErrorDetail?.contains("<html") == true)
        XCTAssertTrue(store.technicalErrorDetail?.hasSuffix("…") == true)

        await client.setFetchZTEError(nil)
        await client.setTelemetry(RouterData(lte_rsrp: "-80", network_provider: "Synthetic", ppp_status: "connected"))
        await store.refresh()

        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.technicalErrorDetail)
    }
}
