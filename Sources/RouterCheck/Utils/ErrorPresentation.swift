import Foundation

/// Sanitized, user-facing presentation of router, network, and decoding errors.
public struct ErrorPresentation: Equatable, Sendable {
    /// Short, actionable Turkish message safe for main banners and popovers.
    public let userMessage: String
    /// Concise Turkish label suitable for constrained header status pills.
    public let statusLabel: String
    /// Optional sanitized technical detail for an expandable/copyable disclosure view.
    public let technicalDetail: String?
    /// Indicates whether opening Settings (host/password) is a relevant next step.
    public let suggestsSettings: Bool

    public init(
        userMessage: String,
        statusLabel: String,
        technicalDetail: String? = nil,
        suggestsSettings: Bool = true
    ) {
        self.userMessage = userMessage
        self.statusLabel = statusLabel
        self.technicalDetail = technicalDetail
        self.suggestsSettings = suggestsSettings
    }

    /// Maps any error to a sanitized Turkish message and concise status pill label.
    public static func from(_ error: Error) -> ErrorPresentation {
        if let urlError = error as? URLError {
            return fromURLError(urlError)
        }
        if let zteError = error as? ZTEError {
            return fromZTEError(zteError)
        }
        let detail = sanitizeTechnicalDetail(error.localizedDescription)
        return ErrorPresentation(
            userMessage: "Beklenmeyen bir bağlantı hatası oluştu. Ayarları kontrol edip tekrar deneyin.",
            statusLabel: "Hata",
            technicalDetail: detail,
            suggestsSettings: true
        )
    }

    private static func fromURLError(_ error: URLError) -> ErrorPresentation {
        let detail = sanitizeTechnicalDetail("URLError \(error.errorCode): \(error.localizedDescription)")
        switch error.code {
        case .timedOut:
            return ErrorPresentation(
                userMessage: "Router yanıt vermedi (zaman aşımı). Bağlantıyı ve ayarlardaki router adresini kontrol edin.",
                statusLabel: "Zaman aşımı",
                technicalDetail: detail,
                suggestsSettings: true
            )
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet, .networkConnectionLost:
            return ErrorPresentation(
                userMessage: "Router'a ulaşılamadı. Aynı ağda olduğunuzu ve ayarlardaki router adresini kontrol edin.",
                statusLabel: "Bağlantı yok",
                technicalDetail: detail,
                suggestsSettings: true
            )
        default:
            return ErrorPresentation(
                userMessage: "Ağ bağlantısı hatası oluştu. Bağlantıyı ve ayarları kontrol edip tekrar deneyin.",
                statusLabel: "Ağ hatası",
                technicalDetail: detail,
                suggestsSettings: true
            )
        }
    }

    private static func fromZTEError(_ error: ZTEError) -> ErrorPresentation {
        switch error {
        case .invalidHost(let host):
            return ErrorPresentation(
                userMessage: "Router adresi geçersiz. Ayarlardan geçerli bir IP veya alan adı girin.",
                statusLabel: "Geçersiz adres",
                technicalDetail: sanitizeTechnicalDetail("Host: \(host)"),
                suggestsSettings: true
            )
        case .invalidURL:
            return ErrorPresentation(
                userMessage: "İstek adresi oluşturulamadı. Ayarlardan router adresini kontrol edin.",
                statusLabel: "Geçersiz adres",
                technicalDetail: nil,
                suggestsSettings: true
            )
        case .wrongPassword:
            return ErrorPresentation(
                userMessage: "Router şifresi hatalı. Ayarlardan şifrenizi güncelleyin.",
                statusLabel: "Hatalı şifre",
                technicalDetail: nil,
                suggestsSettings: true
            )
        case .notLoggedIn:
            return ErrorPresentation(
                userMessage: "Router oturumu kapalı veya süresi doldu. Yeniden giriş yapmayı deneyin.",
                statusLabel: "Oturum kapalı",
                technicalDetail: nil,
                suggestsSettings: false
            )
        case .sessionNotEstablished:
            return ErrorPresentation(
                userMessage: "Router oturumu doğrulanamadı. Şifreyi kontrol edip tekrar deneyin.",
                statusLabel: "Oturum hatası",
                technicalDetail: nil,
                suggestsSettings: true
            )
        case .loginFailed(let code):
            return ErrorPresentation(
                userMessage: "Router'a giriş yapılamadı. Şifreyi ve router durumunu kontrol edin.",
                statusLabel: "Giriş hatası",
                technicalDetail: sanitizeTechnicalDetail("Kod: \(code)"),
                suggestsSettings: true
            )
        case .routerCommandFailed(let msg):
            return ErrorPresentation(
                userMessage: "Router komutu tamamlanamadı. Bağlantıyı kontrol edip tekrar deneyin.",
                statusLabel: "Komut hatası",
                technicalDetail: sanitizeTechnicalDetail(msg),
                suggestsSettings: false
            )
        case .networkError(let msg):
            let normalized = msg.lowercased()
            if normalized.contains("timed out") || normalized.contains("timeout") || normalized.contains("zaman aşımı") {
                return ErrorPresentation(
                    userMessage: "Router yanıt vermedi (zaman aşımı). Bağlantıyı ve ayarlardaki router adresini kontrol edin.",
                    statusLabel: "Zaman aşımı",
                    technicalDetail: sanitizeTechnicalDetail(msg),
                    suggestsSettings: true
                )
            }
            return ErrorPresentation(
                userMessage: "Router'a ulaşılamadı. Aynı ağda olduğunuzu ve ayarlardaki router adresini kontrol edin.",
                statusLabel: "Ağ hatası",
                technicalDetail: sanitizeTechnicalDetail(msg),
                suggestsSettings: true
            )
        case .decodingError(let msg):
            let normalized = msg.lowercased()
            if normalized.contains("html") {
                return ErrorPresentation(
                    userMessage: "Router beklenmeyen bir HTML yanıtı döndürdü. Oturumu ve ayarlardaki router adresini kontrol edin.",
                    statusLabel: "Geçersiz yanıt",
                    technicalDetail: sanitizeTechnicalDetail(msg),
                    suggestsSettings: true
                )
            }
            return ErrorPresentation(
                userMessage: "Router yanıtı okunamadı. Bağlantıyı ve ayarları kontrol edip tekrar deneyin.",
                statusLabel: "Veri hatası",
                technicalDetail: sanitizeTechnicalDetail(msg),
                suggestsSettings: true
            )
        case .httpError(let statusCode, let body):
            let detail = sanitizeTechnicalDetail(body.isEmpty ? "HTTP \(statusCode)" : "HTTP \(statusCode): \(body)")
            if statusCode == 401 || statusCode == 403 {
                return ErrorPresentation(
                    userMessage: "Router erişimi reddetti (HTTP \(statusCode)). Ayarlardan şifreyi kontrol edin.",
                    statusLabel: "Erişim hatası",
                    technicalDetail: detail,
                    suggestsSettings: true
                )
            }
            if statusCode == 404 {
                return ErrorPresentation(
                    userMessage: "Router adresi beklenen arayüzü sunmuyor (HTTP 404). Ayarlardan adresi kontrol edin.",
                    statusLabel: "Adres hatası",
                    technicalDetail: detail,
                    suggestsSettings: true
                )
            }
            if (500...599).contains(statusCode) {
                return ErrorPresentation(
                    userMessage: "Router geçici olarak yanıt veremiyor (HTTP \(statusCode)). Biraz sonra tekrar deneyin.",
                    statusLabel: "Sunucu hatası",
                    technicalDetail: detail,
                    suggestsSettings: false
                )
            }
            return ErrorPresentation(
                userMessage: "Router HTTP \(statusCode) hatası döndürdü. Bağlantıyı ve ayarları kontrol edin.",
                statusLabel: "HTTP \(statusCode)",
                technicalDetail: detail,
                suggestsSettings: true
            )
        }
    }

    /// Strips HTML tags, collapses whitespace, and caps length for safe secondary display.
    public static func sanitizeTechnicalDetail(_ raw: String, maxLength: Int = 240) -> String? {
        let withoutTags = raw.replacingOccurrences(
            of: #"<[^>]*>"#,
            with: " ",
            options: .regularExpression
        )
        let collapsed = withoutTags
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(maxLength)) + "…"
    }
}
