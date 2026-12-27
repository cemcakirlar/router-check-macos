import Foundation

public enum RecoveryStep: String, Sendable, Equatable {
    case idle
    case disconnecting = "Bağlantı Kesiliyor"
    case verifyingDisconnect = "Bağlantı Kesilmesi Doğrulanıyor"
    case switchingTo3G = "3G Moduna Geçiliyor"
    case verifying3G = "3G Şebekesi Bekleniyor"
    case switchingToAuto = "Otomatik 4G Moduna Dönülüyor"
    case verifying4G = "4G/LTE Şebekesi Bekleniyor"
    case connecting = "Yeniden Bağlanılıyor"
    case verifyingConnect = "İnternet Bağlantısı Doğrulanıyor"
    case completed = "Hücre Kurtarma Tamamlandı"
    case failed = "Hücre Kurtarma Başarısız"
    case cleanupFailed = "Bağlantı Geri Yüklenemedi"

    public var isTerminal: Bool {
        self == .idle || self == .completed || self == .failed || self == .cleanupFailed
    }
}

public enum RecoveryTerminationGuard {
    public static func shouldBlockTermination(isRecoveryActive: Bool) -> Bool {
        isRecoveryActive
    }
}

public protocol RecoveryRouterClient: Sendable {
    func disconnectNetwork() async throws
    func connectNetwork() async throws
    func setBearerPreference(_ preference: String) async throws
    func fetchRouterData(commands: [String]) async throws -> RouterData
}

public protocol RouterClient: RecoveryRouterClient {
    func fetchRouterData() async throws -> RouterData
    func login(password: String) async throws
    func logout() async throws
    func updateHost(_ newHost: String) async
    func resetSession() async
}

extension RouterClient {
    public func fetchRouterData() async throws -> RouterData {
        try await fetchRouterData(commands: ZTEClient.standardCommands)
    }
}

extension ZTEClient: RouterClient {}

public struct RecoveryClock: Sendable {
    public let sleep: @Sendable (UInt64) async throws -> Void

    public init(sleep: @escaping @Sendable (UInt64) async throws -> Void) {
        self.sleep = sleep
    }

    public static let live = RecoveryClock { nanoseconds in
        try await Task.sleep(nanoseconds: nanoseconds)
    }
}

public struct RecoveryCleanupResult: Equatable, Sendable {
    public let attempted: Bool
    public let bearerRestored: Bool
    public let reconnected: Bool
    public let failureMessages: [String]

    public var succeeded: Bool {
        !attempted || failureMessages.isEmpty
    }

    public static let notAttempted = RecoveryCleanupResult(
        attempted: false,
        bearerRestored: false,
        reconnected: false,
        failureMessages: []
    )
}

public enum CellRecoveryOutcome: Equatable, Sendable {
    case completed
    case cancelled(cleanup: RecoveryCleanupResult)
    case failed(message: String, cleanup: RecoveryCleanupResult)
}

@MainActor
public final class CellRecoveryWorkflow {
    public typealias ProgressHandler = @MainActor (RecoveryStep, Double, String) -> Void

    public static let bearer3G = "Only_WCDMA"
    public static let bearerAuto = "NETWORK_auto"

    private let client: RecoveryRouterClient
    private let clock: RecoveryClock
    private let isAborted: @MainActor () -> Bool
    private let onProgress: ProgressHandler

    public init(
        client: RecoveryRouterClient,
        clock: RecoveryClock = .live,
        isAborted: @escaping @MainActor () -> Bool = { false },
        onProgress: @escaping ProgressHandler
    ) {
        self.client = client
        self.clock = clock
        self.isAborted = isAborted
        self.onProgress = onProgress
    }

    /// Restores automatic bearer selection and reconnects PPP, collecting any failures
    /// instead of swallowing them.
    public static func restoreNetwork(using client: RecoveryRouterClient) async -> RecoveryCleanupResult {
        var bearerRestored = false
        var reconnected = false
        var failures: [String] = []

        do {
            try await client.setBearerPreference(bearerAuto)
            bearerRestored = true
        } catch {
            failures.append("Eski moda dönülemedi: \(error.localizedDescription)")
        }

        do {
            try await client.connectNetwork()
            reconnected = true
        } catch {
            failures.append("İnternet bağlantısı yeniden kurulamadı: \(error.localizedDescription)")
        }

        return RecoveryCleanupResult(
            attempted: true,
            bearerRestored: bearerRestored,
            reconnected: reconnected,
            failureMessages: failures
        )
    }

    public func run() async -> CellRecoveryOutcome {
        var pppDisconnected = false
        var bearerChanged = false

        do {
            try checkAbort()

            report(.disconnecting, 0.1, "İnternet bağlantısı kesiliyor...")
            pppDisconnected = true
            try await client.disconnectNetwork()
            try checkAbort()

            report(.verifyingDisconnect, 0.2, "Bağlantının kesilmesi doğrulanıyor...")
            var disconnected = false
            for attempt in 1...20 {
                try checkAbort()
                try await clock.sleep(1_000_000_000)
                try checkAbort()
                let data = try? await client.fetchRouterData(commands: ["ppp_status"])
                try checkAbort()
                report(.verifyingDisconnect, 0.2, "Bağlantının kesildiği doğrulanıyor (\(attempt)/20)...")
                if data?.isPppDisconnected == true {
                    disconnected = true
                    break
                }
            }
            try checkAbort()
            guard disconnected else {
                throw ZTEError.routerCommandFailed("Bağlantı kesme zaman aşımına uğradı")
            }

            try checkAbort()
            report(.switchingTo3G, 0.35, "Taşıyıcı 3G (Only_WCDMA) moduna alınıyor...")
            bearerChanged = true
            try await client.setBearerPreference(Self.bearer3G)
            try checkAbort()
            try await clock.sleep(2_000_000_000)
            try checkAbort()

            report(.verifying3G, 0.5, "3G şebekesine kayıt bekleniyor...")
            var registered3G = false
            for attempt in 1...20 {
                try checkAbort()
                let data = try? await client.fetchRouterData(commands: ["network_type"])
                try checkAbort()
                let network = (data?.network_type ?? "").lowercased()
                report(.verifying3G, 0.5, "3G şebekesine kayıt bekleniyor (\(attempt)/20) [\(data?.network_type ?? "Yok")]...")
                if network.contains("wcdma") || network.contains("umts") || network.contains("hsdpa") ||
                   network.contains("hsupa") || network.contains("hspa") || network.contains("3g") {
                    registered3G = true
                    break
                }
                try await clock.sleep(1_500_000_000)
                try checkAbort()
            }
            try checkAbort()
            guard registered3G else {
                throw ZTEError.routerCommandFailed("3G şebekesine kayıt zaman aşımına uğradı")
            }

            report(.switchingToAuto, 0.65, "Taşıyıcı Otomatik (NETWORK_auto) moduna alınıyor...")
            try checkAbort()
            try await client.setBearerPreference(Self.bearerAuto)
            bearerChanged = false
            try checkAbort()
            try await clock.sleep(2_000_000_000)
            try checkAbort()

            report(.verifying4G, 0.8, "4G/LTE şebekesine kayıt bekleniyor...")
            var registered4G = false
            for attempt in 1...25 {
                try checkAbort()
                let data = try? await client.fetchRouterData(commands: ["network_type"])
                try checkAbort()
                let network = (data?.network_type ?? "").lowercased()
                report(.verifying4G, 0.8, "4G/LTE şebekesine kayıt bekleniyor (\(attempt)/25) [\(data?.network_type ?? "Yok")]...")
                if network.contains("lte") || network.contains("4g") || network.contains("5g") ||
                   network.contains("lte_a") || network.contains("lte-a") || network.contains("lte+") {
                    registered4G = true
                    break
                }
                try await clock.sleep(1_500_000_000)
                try checkAbort()
            }
            try checkAbort()
            guard registered4G else {
                throw ZTEError.routerCommandFailed("4G/LTE şebekesine kayıt zaman aşımına uğradı")
            }

            report(.connecting, 0.9, "İnternet bağlantısı yeniden kuruluyor...")
            try checkAbort()
            try await client.connectNetwork()
            try checkAbort()
            try await clock.sleep(1_500_000_000)
            try checkAbort()

            report(.verifyingConnect, 0.95, "İnternet bağlantısı doğrulanıyor...")
            var connected = false
            for attempt in 1...20 {
                try checkAbort()
                let data = try? await client.fetchRouterData(commands: ["ppp_status"])
                try checkAbort()
                report(.verifyingConnect, 0.95, "İnternet bağlantısı doğrulanıyor (\(attempt)/20)...")
                if data?.isPppConnected == true {
                    connected = true
                    break
                }
                try await clock.sleep(1_000_000_000)
                try checkAbort()
            }
            try checkAbort()
            guard connected else {
                throw ZTEError.routerCommandFailed("İnternet bağlantısı kurulamadı")
            }

            report(.completed, 1.0, "Hücre kurtarma başarıyla tamamlandı!")
            return .completed
        } catch {
            let cleanup: RecoveryCleanupResult
            if pppDisconnected || bearerChanged {
                cleanup = await Self.restoreNetwork(using: client)
            } else {
                cleanup = .notAttempted
            }

            if isAborted() || error is CancellationError || Task.isCancelled {
                return .cancelled(cleanup: cleanup)
            }
            return .failed(message: error.localizedDescription, cleanup: cleanup)
        }
    }

    private func report(_ step: RecoveryStep, _ progress: Double, _ message: String) {
        onProgress(step, progress, message)
    }

    private func checkAbort() throws {
        if isAborted() || Task.isCancelled {
            throw CancellationError()
        }
    }
}
