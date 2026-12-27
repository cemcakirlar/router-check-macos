import XCTest
@testable import RouterCheck

final class FormURLEncoderTests: XCTestCase {
    // MARK: - Unreserved characters

    func testUnreservedCharactersAreNotEncoded() {
        let unreserved = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        XCTAssertEqual(FormURLEncoder.percentEncode(unreserved), unreserved)
    }

    func testReservedCharactersAndSpaceArePercentEncoded() {
        XCTAssertEqual(FormURLEncoder.percentEncode("+"), "%2B")
        XCTAssertEqual(FormURLEncoder.percentEncode("/"), "%2F")
        XCTAssertEqual(FormURLEncoder.percentEncode("="), "%3D")
        XCTAssertEqual(FormURLEncoder.percentEncode("&"), "%26")
        XCTAssertEqual(FormURLEncoder.percentEncode(" "), "%20")
        XCTAssertEqual(FormURLEncoder.percentEncode("a+b=c&d/e f"), "a%2Bb%3Dc%26d%2Fe%20f")
    }

    func testNonASCIICharactersUseUppercaseUTF8Hex() {
        XCTAssertEqual(FormURLEncoder.percentEncode("çğış"), "%C3%A7%C4%9F%C4%B1%C5%9F")
        XCTAssertEqual(FormURLEncoder.percentEncode("ü"), "%C3%BC")
        XCTAssertEqual(FormURLEncoder.percentEncode("🚀"), "%F0%9F%9A%80")
        XCTAssertEqual(FormURLEncoder.percentEncode("a b ç"), "a%20b%20%C3%A7")
    }

    func testLowercaseHexIsNeverProduced() {
        let encoded = FormURLEncoder.percentEncode("ç~+")
        XCTAssertEqual(encoded, "%C3%A7~%2B")
        let hexCharacters = Set("0123456789ABCDEF")
        let characters = Array(encoded)
        for index in characters.indices where characters[index] == "%" {
            XCTAssertTrue(hexCharacters.contains(String(characters[index + 1])))
            XCTAssertTrue(hexCharacters.contains(String(characters[index + 2])))
        }
    }

    // MARK: - Fields and bodies

    func testFieldEncodesKeyAndValue() {
        XCTAssertEqual(FormURLEncoder.field(name: "na me&+", value: "va/l=ue+"), "na%20me%26%2B=va%2Fl%3Due%2B")
        XCTAssertEqual(FormURLEncoder.field(name: "", value: ""), "=")
        XCTAssertEqual(FormURLEncoder.field(name: "key", value: "a b"), "key=a%20b")
    }

    func testBodyFromOrderedFieldsPreservesOrder() {
        let fields: [(key: String, value: String)] = [
            ("goformId", "LOGIN_MULTI_USER"),
            ("password", "fn5+"),
            ("user", "admin")
        ]
        XCTAssertEqual(FormURLEncoder.body(from: fields), "goformId=LOGIN_MULTI_USER&password=fn5%2B&user=admin")
    }

    func testBodyFromDictionaryIsDeterministicAndSorted() {
        let first: [String: String] = ["b": "2", "a": "1"]
        let second: [String: String] = ["a": "1", "b": "2"]

        XCTAssertEqual(FormURLEncoder.body(from: first), "a=1&b=2")
        XCTAssertEqual(FormURLEncoder.body(from: second), "a=1&b=2")
        XCTAssertEqual(FormURLEncoder.body(from: [:]), "")
    }

    func testValuesAreEncodedOnlyOnce() {
        XCTAssertEqual(FormURLEncoder.percentEncode("fn5+"), "fn5%2B")
        XCTAssertEqual(FormURLEncoder.percentEncode("%"), "%25")
        XCTAssertEqual(FormURLEncoder.percentEncode("already%2B"), "already%252B")

        let body = FormURLEncoder.body(from: ["password": "fn5+"])
        XCTAssertEqual(body, "password=fn5%2B")
        XCTAssertNotEqual(body, "password=fn5%252B")
        XCTAssertFalse(FormURLEncoder.body(from: ["password": "fn5+"]).contains("%252B"))
    }

    // MARK: - Login form body

    func testLoginFormDataBase64EncodesPassword() {
        XCTAssertEqual(
            ZTEClient.loginFormData(password: "~~~"),
            [
                "isTest": "false",
                "goformId": "LOGIN_MULTI_USER",
                "user": "admin",
                "password": "fn5+"
            ]
        )
    }

    func testLoginBodyWithPlusInBase64Password() {
        let body = FormURLEncoder.body(from: ZTEClient.loginFormData(password: "~~~"))
        XCTAssertEqual(body, "goformId=LOGIN_MULTI_USER&isTest=false&password=fn5%2B&user=admin")
    }

    func testLoginBodyWithSlashInBase64Password() {
        let body = FormURLEncoder.body(from: ZTEClient.loginFormData(password: "???"))
        XCTAssertEqual(body, "goformId=LOGIN_MULTI_USER&isTest=false&password=Pz8%2F&user=admin")
    }

    func testLoginBodyWithPaddingInBase64Password() {
        let body = FormURLEncoder.body(from: ZTEClient.loginFormData(password: "a"))
        XCTAssertEqual(body, "goformId=LOGIN_MULTI_USER&isTest=false&password=YQ%3D%3D&user=admin")
    }

    func testLoginBodyForStandardAlphanumericPasswordIsUnchanged() {
        let body = FormURLEncoder.body(from: ZTEClient.loginFormData(password: "adm"))
        XCTAssertEqual(body, "goformId=LOGIN_MULTI_USER&isTest=false&password=YWRt&user=admin")
    }

    func testLoginBodyWithReservedRawPasswordCharacters() {
        let body = FormURLEncoder.body(from: ZTEClient.loginFormData(password: "a+b=c&d/e"))
        XCTAssertEqual(body, "goformId=LOGIN_MULTI_USER&isTest=false&password=YStiPWMmZC9l&user=admin")
    }

    func testLoginBodyWithNonASCIIPassword() {
        let encoded = FormURLEncoder.body(from: ZTEClient.loginFormData(password: "şifre+"))
        XCTAssertEqual(encoded, "goformId=LOGIN_MULTI_USER&isTest=false&password=xZ9pZnJlKw%3D%3D&user=admin")
    }

    func testLoginBodyDeterministicAcrossCalls() {
        let first = FormURLEncoder.body(from: ZTEClient.loginFormData(password: "~~~"))
        let second = FormURLEncoder.body(from: ZTEClient.loginFormData(password: "~~~"))
        XCTAssertEqual(first, second)
    }

    // MARK: - Other ZTE form bodies

    func testZTECommandBodyEncodesReservedCharactersInADToken() {
        let body = FormURLEncoder.body(from: [
            "goformId": "DISCONNECT_NETWORK",
            "isTest": "false",
            "notCallback": "true",
            "AD": "abc+def=="
        ])
        XCTAssertEqual(body, "AD=abc%2Bdef%3D%3D&goformId=DISCONNECT_NETWORK&isTest=false&notCallback=true")
    }

    func testLogoutBodyMatchesExistingPayload() {
        let body = FormURLEncoder.body(from: [
            "goformId": "LOGOUT",
            "isTest": "false"
        ])
        XCTAssertEqual(body, "goformId=LOGOUT&isTest=false")
    }
}
