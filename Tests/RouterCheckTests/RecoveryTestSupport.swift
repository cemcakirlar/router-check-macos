import Foundation
import os
@testable import RouterCheck

struct StubRouterError: LocalizedError, Sendable, Equatable {
    let message: String

    var errorDescription: String? { message }
}

final class AbortFlag: @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)

    func requestAbort() {
        state.withLock { $0 = true }
    }

    var isAborted: Bool {
        state.withLock { $0 }
    }
}

final class LockedCounter: @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: 0)

    func increment() {
        state.withLock { $0 += 1 }
    }

    var value: Int {
        state.withLock { $0 }
    }
}

final class TestRecoveryClock: @unchecked Sendable {
    private let recordedSleeps = OSAllocatedUnfairLock(initialState: [UInt64]())
    private let onSleep: (@Sendable (UInt64) -> Void)?

    init(onSleep: (@Sendable (UInt64) -> Void)? = nil) {
        self.onSleep = onSleep
    }

    var clock: RecoveryClock {
        RecoveryClock { [self] nanoseconds in
            recordedSleeps.withLock { $0.append(nanoseconds) }
            onSleep?(nanoseconds)
        }
    }

    var sleeps: [UInt64] {
        recordedSleeps.withLock { $0 }
    }
}

actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            if isOpen {
                continuation.resume()
            } else {
                waiters.append(continuation)
            }
        }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }
}

actor AsyncSignal {
    private var fired = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func fire() {
        if fired { return }
        fired = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }

    func wait() async {
        if fired { return }
        await withCheckedContinuation { continuation in
            if fired {
                continuation.resume()
            } else {
                waiters.append(continuation)
            }
        }
    }
}

actor MockRouterClient: RouterClient {
    private(set) var events: [String] = []

    private var disconnectError: StubRouterError?
    private var disconnectZTEError: ZTEError?
    private var connectError: StubRouterError?
    private var connectFailuresRemaining = 0
    private var bearerErrors: [String: StubRouterError] = [:]
    private var bearerFailuresRemaining: [String: Int] = [:]
    private var pppStatuses: [String] = ["disconnected", "connected"]
    private var networkTypes: [String] = ["WCDMA", "LTE"]
    private var pppIndex = 0
    private var networkIndex = 0
    private var fetchError: StubRouterError?
    private var fetchZTEError: ZTEError?
    private var fetchCancellationError = false
    private var fetchURLError: URLError?
    private var connectCancellationError = false
    private var connectURLError: URLError?
    private var loginZTEError: ZTEError?
    private var logoutZTEError: ZTEError?
    private var onEvent: (@Sendable (String) -> Void)?
    private var gates: [String: AsyncGate] = [:]
    private var signals: [String: AsyncSignal] = [:]
    private var telemetry = RouterData(network_provider: "FixtureProvider", ppp_status: "connected")
    private var telemetryAfterLogin: RouterData?

    private func record(_ event: String) async {
        events.append(event)
        onEvent?(event)
        if let signal = signals[event] {
            await signal.fire()
        }
        if let gate = gates[event] {
            await gate.wait()
        }
    }

    // MARK: - Configuration

    func setDisconnectError(_ message: String?) {
        disconnectError = message.map(StubRouterError.init(message:))
    }

    func setDisconnectZTEError(_ error: ZTEError?) {
        disconnectZTEError = error
    }

    func setFetchError(_ message: String?) {
        fetchError = message.map(StubRouterError.init(message:))
    }

    func setFetchZTEError(_ error: ZTEError?) {
        fetchZTEError = error
    }

    func setFetchCancellationError(_ enabled: Bool) {
        fetchCancellationError = enabled
    }

    func setFetchURLError(_ error: URLError?) {
        fetchURLError = error
    }

    func setConnectCancellationError(_ enabled: Bool) {
        connectCancellationError = enabled
    }

    func setConnectURLError(_ error: URLError?) {
        connectURLError = error
    }

    func setLoginZTEError(_ error: ZTEError?) {
        loginZTEError = error
    }

    func setLogoutZTEError(_ error: ZTEError?) {
        logoutZTEError = error
    }

    func setTelemetry(_ data: RouterData) {
        telemetry = data
    }

    /// When set, a successful login replaces the telemetry returned by later fetches.
    func setTelemetryAfterLogin(_ data: RouterData?) {
        telemetryAfterLogin = data
    }

    func setConnectFailures(_ count: Int, message: String = "mock connect failure") {
        connectFailuresRemaining = count
        connectError = StubRouterError(message: message)
    }

    func setBearerFailure(_ message: String, for preference: String, times: Int = 1) {
        bearerErrors[preference] = StubRouterError(message: message)
        bearerFailuresRemaining[preference] = times
    }

    func setPPPStatuses(_ statuses: [String]) {
        pppStatuses = statuses
        pppIndex = 0
    }

    func setNetworkTypes(_ types: [String]) {
        networkTypes = types
        networkIndex = 0
    }

    func setOnEvent(_ handler: (@Sendable (String) -> Void)?) {
        onEvent = handler
    }

    func setGate(_ gate: AsyncGate, for event: String) {
        gates[event] = gate
    }

    func setSignal(_ signal: AsyncSignal, for event: String) {
        signals[event] = signal
    }

    // MARK: - RouterClient

    func disconnectNetwork() async throws {
        await record("disconnect")
        if let disconnectZTEError {
            throw disconnectZTEError
        }
        if let disconnectError {
            throw disconnectError
        }
    }

    func connectNetwork() async throws {
        await record("connect")
        if connectCancellationError {
            throw CancellationError()
        }
        if let connectURLError {
            throw connectURLError
        }
        if connectFailuresRemaining > 0 {
            connectFailuresRemaining -= 1
            throw connectError ?? StubRouterError(message: "mock connect failure")
        }
    }

    func setBearerPreference(_ preference: String) async throws {
        await record("bearer:\(preference)")
        let remaining = bearerFailuresRemaining[preference] ?? 0
        if remaining > 0 {
            bearerFailuresRemaining[preference] = remaining - 1
            throw bearerErrors[preference] ?? StubRouterError(message: "mock bearer failure")
        }
    }

    func fetchRouterData(commands: [String]) async throws -> RouterData {
        let command = commands.joined(separator: ",")
        await record("fetch:\(command)")

        switch command {
        case "ppp_status":
            let index = min(pppIndex, pppStatuses.count - 1)
            if pppIndex < pppStatuses.count - 1 {
                pppIndex += 1
            }
            return RouterData(network_provider: "FixtureProvider", ppp_status: pppStatuses[index])
        case "network_type":
            let index = min(networkIndex, networkTypes.count - 1)
            if networkIndex < networkTypes.count - 1 {
                networkIndex += 1
            }
            return RouterData(
                network_provider: "FixtureProvider",
                network_type: networkTypes[index],
                ppp_status: "connected"
            )
        default:
            return telemetry
        }
    }

    func fetchRouterData() async throws -> RouterData {
        let response = telemetry
        await record("fetch:default")
        if fetchCancellationError {
            throw CancellationError()
        }
        if let fetchURLError {
            throw fetchURLError
        }
        if let fetchZTEError {
            throw fetchZTEError
        }
        if let fetchError {
            throw fetchError
        }
        return response
    }

    func login(password: String) async throws {
        await record("login")
        if let loginZTEError {
            throw loginZTEError
        }
        if let telemetryAfterLogin {
            telemetry = telemetryAfterLogin
        }
    }

    func logout() async throws {
        await record("logout")
        if let logoutZTEError {
            throw logoutZTEError
        }
    }

    func updateHost(_ newHost: String) async {
        await record("updateHost")
    }

    func resetSession() async {
        await record("resetSession")
    }

    func recordedEvents() -> [String] {
        events
    }
}
