import Foundation
import CryptoKit

public enum ZTEError: LocalizedError, Sendable {
    case invalidHost(String)
    case invalidURL
    case wrongPassword
    case loginFailed(String)
    case notLoggedIn
    case sessionNotEstablished
    case routerCommandFailed(String)
    case networkError(String)
    case decodingError(String)
    case httpError(statusCode: Int, body: String)

    public var errorDescription: String? {
        switch self {
        case .invalidHost(let host):
            return "Geçersiz Router IP veya adresi: \(host)"
        case .invalidURL:
            return "Geçersiz istek URL'i"
        case .wrongPassword:
            return "Hatalı şifre! Lütfen şifrenizi kontrol edin."
        case .loginFailed(let code):
            return "Giriş başarısız oldu (Hata kodu: \(code))"
        case .notLoggedIn:
            return "Router oturumu açık değil."
        case .sessionNotEstablished:
            return "Oturum doğrulanamadı."
        case .routerCommandFailed(let msg):
            return "Router komutu başarısız: \(msg)"
        case .networkError(let msg):
            return "Ağ hatası: \(msg)"
        case .decodingError(let msg):
            return "Veri okuma hatası: \(msg)"
        case .httpError(let code, let body):
            return "HTTP \(code): \(body)"
        }
    }
}

public actor ZTEClient {
    public static let standardCommands = [
        "modem_main_state", "signalbar", "network_type", "network_provider",
        "rssi", "rscp", "lte_rsrp", "lte_rsrq", "sinr", "cell_id", "Z_dl_earfcn",
        "realtime_tx_bytes", "realtime_rx_bytes", "realtime_tx_thrpt", "realtime_rx_thrpt",
        "monthly_rx_bytes", "monthly_tx_bytes", "monthly_time", "imei", "msisdn",
        "cr_version", "wa_version", "hardware_version", "lan_ipaddr", "mac_address",
        "wan_ipaddr", "ppp_status", "wifi_access_sta_num", "sms_unread_num",
        "host_name_web", "mac_addr_web", "ip_addr_web", "lan_netmask",
        "dhcpEnabled", "guest_dhcpEnabled", "net_select"
    ]

    private var host: String
    private var session: URLSession
    private let cookieStorage: HTTPCookieStorage
    private let protocolClasses: [AnyClass]?

    public init(host: String = "192.168.0.1") {
        let storage = HTTPCookieStorage.shared
        self.host = (try? RouterHostValidator.normalize(host)) ?? host
        self.cookieStorage = storage
        self.protocolClasses = nil
        self.session = URLSession(configuration: Self.makeConfiguration(cookieStorage: storage, protocolClasses: nil))
    }

    init(host: String, protocolClasses: [AnyClass]?) {
        let storage = HTTPCookieStorage.shared
        self.host = (try? RouterHostValidator.normalize(host)) ?? host
        self.cookieStorage = storage
        self.protocolClasses = protocolClasses
        self.session = URLSession(configuration: Self.makeConfiguration(cookieStorage: storage, protocolClasses: protocolClasses))
    }

    private static func makeConfiguration(cookieStorage: HTTPCookieStorage, protocolClasses: [AnyClass]?) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = cookieStorage
        config.timeoutIntervalForRequest = 5.0
        config.timeoutIntervalForResource = 5.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if let protocolClasses {
            config.protocolClasses = protocolClasses
        }
        return config
    }

    public func updateHost(_ newHost: String) {
        let normalized = (try? RouterHostValidator.normalize(newHost)) ?? newHost
        if self.host != normalized {
            clearCookies(forHost: self.host)
            self.host = normalized
            resetSession()
        }
    }

    public func resetSession() {
        clearCookies(forHost: host)
        self.session = URLSession(configuration: Self.makeConfiguration(cookieStorage: cookieStorage, protocolClasses: protocolClasses))
    }

    private func clearCookies(forHost rawHost: String) {
        let normalized = (try? RouterHostValidator.normalize(rawHost)) ?? rawHost
        guard let hostOnly = Self.hostOnlyValue(from: normalized) else { return }
        if let cookies = cookieStorage.cookies {
            for cookie in cookies {
                let cookieDomain = Self.normalizedCookieDomain(cookie.domain)
                if cookieDomain == hostOnly
                    || cookieDomain.hasSuffix("." + hostOnly)
                    || hostOnly.hasSuffix("." + cookieDomain) {
                    cookieStorage.deleteCookie(cookie)
                }
            }
        }
    }

    /// Strips port and IPv6 brackets so the value can be compared with `HTTPCookie.domain`.
    static func hostOnlyValue(from normalizedHost: String) -> String? {
        let value = normalizedHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains("/") else { return nil }
        if value.hasPrefix("[") {
            guard let closeIndex = value.firstIndex(of: "]"), closeIndex > value.index(after: value.startIndex) else {
                return nil
            }
            return String(value[value.index(after: value.startIndex)..<closeIndex]).lowercased()
        }
        if let colonIndex = value.lastIndex(of: ":") {
            let hostPart = String(value[..<colonIndex])
            return hostPart.isEmpty ? nil : hostPart.lowercased()
        }
        return value.lowercased()
    }

    private static func normalizedCookieDomain(_ domain: String) -> String {
        var value = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasPrefix(".") {
            value.removeFirst()
        }
        if value.hasPrefix("["), value.hasSuffix("]"), value.count > 2 {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }

    private var epochMs: Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func applyHeaders(to request: inout URLRequest, host: String) {
        request.setValue("http://\(host)/index.html", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue("tr,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
    }

    // MARK: - Generic Request Maker

    private func makeRequest(
        path: String,
        method: String = "GET",
        formData: [String: String]? = nil
    ) async throws -> (Data, String) {
        let validatedHost = try RouterHostValidator.normalize(host)
        guard let url = URL(string: "http://\(validatedHost)/goform\(path)") else {
            throw ZTEError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        applyHeaders(to: &request, host: validatedHost)

        if let formData = formData, method == "POST" {
            request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(FormURLEncoder.body(from: formData).utf8)
        }

        if Task.isCancelled {
            throw CancellationError()
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled || error is CancellationError {
                throw CancellationError()
            }
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                throw CancellationError()
            }
            throw ZTEError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ZTEError.networkError("Geçersiz sunucu yanıtı")
        }

        let bodyString = String(decoding: data, as: UTF8.self)

        guard (200...299).contains(httpResponse.statusCode) else {
            let snippet = String(bodyString.prefix(200))
            throw ZTEError.httpError(statusCode: httpResponse.statusCode, body: snippet)
        }

        return (data, bodyString)
    }

    private static let sessionExpiryCodes: Set<String> = [
        "not_login",
        "no_auth",
        "login_required",
        "session_timeout",
        "session_expired",
        "unauthorized"
    ]

    private static let htmlTagPattern = try? NSRegularExpression(
        pattern: #"<\s*(!doctype\s+html|html|head|body|title|script|form|meta|div|h[1-6]|p|pre)\b"#,
        options: [.caseInsensitive]
    )

    static func isHTMLResponse(_ body: String) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("<") else { return false }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return htmlTagPattern?.firstMatch(in: trimmed, range: range) != nil
    }

    private static func indicatesSessionExpiry(_ text: String) -> Bool {
        let normalized = text.lowercased()
        let cues = [
            "not logged in",
            "not_login",
            "no_auth",
            "login required",
            "session expired",
            "session timeout",
            "session_timeout",
            "session_expired",
            "unauthorized",
            "location.href",
            "window.location",
            "top.location",
            "type=\"password\"",
            "type='password'",
            "login_multi_user",
            "<form"
        ]
        if cues.contains(where: { normalized.contains($0) }) {
            return true
        }
        return false
    }

    private static func sanitizedSnippet(_ body: String, maxLength: Int = 120) -> String {
        let collapsed = body
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(maxLength)) + "…"
    }

    /// Classifies non-JSON, HTML, plain-text, and JSON session-expiry responses into clear `ZTEError` states.
    static func classifyTelemetryResponseError(data: Data, body: String) -> ZTEError? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .decodingError("Router boş yanıt döndürdü.")
        }

        if isHTMLResponse(trimmed) {
            if indicatesSessionExpiry(trimmed) {
                return .notLoggedIn
            }
            return .decodingError("Router JSON yerine HTML hata yanıtı döndürdü.")
        }

        if let jsonObject = try? JSONSerialization.jsonObject(with: data) {
            guard let json = jsonObject as? [String: Any] else {
                return .decodingError("Telemetri yanıtı beklenen JSON nesnesi değil.")
            }
            for key in ["result", "error", "error_code"] {
                if let value = json[key] as? String {
                    let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if sessionExpiryCodes.contains(normalized) {
                        return .notLoggedIn
                    }
                }
            }
            return nil
        }

        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return .decodingError("Telemetri verisi bozuk JSON nedeniyle çözülemedi.")
        }

        if indicatesSessionExpiry(trimmed) {
            return .notLoggedIn
        }

        return .decodingError("Router JSON yerine düz metin hata yanıtı döndürdü: \(sanitizedSnippet(trimmed))")
    }

    // MARK: - Authentication & Status

    public func verifyLoginStatus() async -> Bool {
        let path = "/goform_get_cmd_process?isTest=false&multi_data=1&cmd=hardware_version&_=\(epochMs)"
        do {
            let (data, body) = try await makeRequest(path: path)
            if Self.isHTMLResponse(body) { return false }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let hw = json["hardware_version"] as? String,
               !hw.isEmpty {
                return true
            }
        } catch {
            return false
        }
        return false
    }

    static func loginFormData(password: String) -> [String: String] {
        let base64Password = Data(password.utf8).base64EncodedString()
        return [
            "isTest": "false",
            "goformId": "LOGIN_MULTI_USER",
            "user": "admin",
            "password": base64Password
        ]
    }

    public func login(password: String) async throws {
        resetSession()

        let payload = Self.loginFormData(password: password)
        let (data, body) = try await makeRequest(path: "/goform_set_cmd_process", method: "POST", formData: payload)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            resetSession()
            if Self.isHTMLResponse(body) {
                throw ZTEError.decodingError("Router JSON yerine HTML yanıtı döndürdü.")
            }
            let snippet = Self.sanitizedSnippet(body)
            throw ZTEError.decodingError("Router yanıtı JSON olarak okunamadı: \(snippet)")
        }

        let resultCode: String? = {
            if let str = json["result"] as? String { return str }
            if let num = json["result"] as? Int { return String(num) }
            return nil
        }()

        guard let code = resultCode else {
            resetSession()
            throw ZTEError.loginFailed("Eksik yanıt kodu")
        }

        if code == "1" {
            resetSession()
            throw ZTEError.wrongPassword
        }

        if code != "0" {
            resetSession()
            throw ZTEError.loginFailed(code)
        }

        let isVerified = await verifyLoginStatus()
        guard isVerified else {
            resetSession()
            throw ZTEError.sessionNotEstablished
        }

        // Verify telemetry fields are accessible
        let testPath = "/goform_get_cmd_process?isTest=false&multi_data=1&cmd=hardware_version,network_provider&_=\(epochMs)"
        let (testData, _) = try await makeRequest(path: testPath)
        if let testJson = try? JSONSerialization.jsonObject(with: testData) as? [String: Any] {
            let hw = testJson["hardware_version"] as? String ?? ""
            let prov = testJson["network_provider"] as? String ?? ""
            if hw.isEmpty && prov.isEmpty {
                resetSession()
                throw ZTEError.sessionNotEstablished
            }
        }
    }

    public func logout() async throws {
        let ad = (try? await fetchADToken()) ?? ""
        var payload: [String: String] = [
            "isTest": "false",
            "goformId": "LOGOUT"
        ]
        if !ad.isEmpty {
            payload["AD"] = ad
        }

        _ = try? await makeRequest(path: "/goform_set_cmd_process", method: "POST", formData: payload)
        resetSession()
    }

    // MARK: - Telemetry & Data Fetching

    public func fetchRouterData(commands: [String] = ZTEClient.standardCommands) async throws -> RouterData {
        let joined = commands.joined(separator: ",")
        let path = "/goform_get_cmd_process?isTest=false&multi_data=1&cmd=\(joined)&_=\(epochMs)"

        let (data, body) = try await makeRequest(path: path)

        if let classifiedError = Self.classifyTelemetryResponseError(data: data, body: body) {
            throw classifiedError
        }

        do {
            let routerData = try JSONDecoder().decode(RouterData.self, from: data)
            return routerData
        } catch {
            throw ZTEError.decodingError("Telemetri verisi çözülemedi: \(error.localizedDescription)")
        }
    }

    // MARK: - Security Token (AD) & Actions

    private func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func fetchADToken() async throws -> String {
        let path = "/goform_get_cmd_process?isTest=false&multi_data=1&cmd=wa_inner_version,cr_version,RD&_=\(epochMs)"
        let (data, _) = try await makeRequest(path: path)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let waInner = json["wa_inner_version"] as? String,
              let crVersion = json["cr_version"] as? String,
              let rd = json["RD"] as? String else {
            throw ZTEError.routerCommandFailed("AD token bileşenleri (wa_inner_version, cr_version, RD) alınamadı")
        }

        let firstConcat = "\(waInner)\(crVersion)"
        let firstMD5 = md5Hex(firstConcat)
        let secondConcat = "\(firstMD5)\(rd)"
        return md5Hex(secondConcat)
    }

    public func disconnectNetwork() async throws {
        let ad = try await fetchADToken()
        let payload: [String: String] = [
            "isTest": "false",
            "notCallback": "true",
            "goformId": "DISCONNECT_NETWORK",
            "AD": ad
        ]
        let (data, _) = try await makeRequest(path: "/goform_set_cmd_process", method: "POST", formData: payload)
        try verifyCommandSuccess(data: data)
    }

    public func connectNetwork() async throws {
        let ad = try await fetchADToken()
        let payload: [String: String] = [
            "isTest": "false",
            "notCallback": "true",
            "goformId": "CONNECT_NETWORK",
            "AD": ad
        ]
        let (data, _) = try await makeRequest(path: "/goform_set_cmd_process", method: "POST", formData: payload)
        try verifyCommandSuccess(data: data)
    }

    public func setBearerPreference(_ preference: String) async throws {
        guard ["Only_LTE", "Only_WCDMA", "NETWORK_auto"].contains(preference) else {
            throw ZTEError.routerCommandFailed("Geçersiz taşıyıcı tercihi: \(preference)")
        }
        let ad = try await fetchADToken()
        let payload: [String: String] = [
            "isTest": "false",
            "goformId": "SET_BEARER_PREFERENCE",
            "BearerPreference": preference,
            "AD": ad
        ]
        let (data, _) = try await makeRequest(path: "/goform_set_cmd_process", method: "POST", formData: payload)
        try verifyCommandSuccess(data: data)
    }

    private func verifyCommandSuccess(data: Data) throws {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ZTEError.routerCommandFailed("Yanıt okunamadı")
        }
        let code = (json["result"] as? String ?? "\(json["result"] ?? "")").lowercased()
        if !["0", "ok", "success"].contains(code) {
            throw ZTEError.routerCommandFailed("Hata kodu: \(code)")
        }
    }
}
