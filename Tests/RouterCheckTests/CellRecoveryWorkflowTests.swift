import XCTest
@testable import RouterCheck

@MainActor
final class CellRecoveryWorkflowTests: XCTestCase {
    private func runWorkflow(
        client: MockRouterClient,
        clock: TestRecoveryClock,
        flag: AbortFlag
    ) async -> (outcome: CellRecoveryOutcome, progress: [(RecoveryStep, Double, String)]) {
        var progress: [(RecoveryStep, Double, String)] = []
        let workflow = CellRecoveryWorkflow(
            client: client,
            clock: clock.clock,
            isAborted: { flag.isAborted },
            onProgress: { step, value, message in
                progress.append((step, value, message))
            }
        )
        let outcome = await workflow.run()
        return (outcome, progress)
    }

    private func succeededCleanup() -> RecoveryCleanupResult {
        RecoveryCleanupResult(
            attempted: true,
            bearerRestored: true,
            reconnected: true,
            failureMessages: []
        )
    }

    // MARK: - Happy path

    func testHappyPathStepOrderSleepsAndMessages() async {
        let client = MockRouterClient()
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(result.outcome, .completed)
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [
            "disconnect",
            "fetch:ppp_status",
            "bearer:Only_WCDMA",
            "fetch:network_type",
            "bearer:NETWORK_auto",
            "fetch:network_type",
            "connect",
            "fetch:ppp_status"
        ])
        XCTAssertEqual(clock.sleeps, [1_000_000_000, 2_000_000_000, 2_000_000_000, 1_500_000_000])

        XCTAssertEqual(result.progress.first?.0, .disconnecting)
        XCTAssertEqual(result.progress.first?.1, 0.1)
        XCTAssertEqual(result.progress.first?.2, "İnternet bağlantısı kesiliyor...")
        XCTAssertEqual(result.progress.last?.0, .completed)
        XCTAssertEqual(result.progress.last?.1, 1.0)
        XCTAssertEqual(result.progress.last?.2, "Hücre kurtarma başarıyla tamamlandı!")
        XCTAssertEqual(result.progress.map { $0.0 }, [
            .disconnecting,
            .verifyingDisconnect,
            .verifyingDisconnect,
            .switchingTo3G,
            .verifying3G,
            .verifying3G,
            .switchingToAuto,
            .verifying4G,
            .verifying4G,
            .connecting,
            .verifyingConnect,
            .verifyingConnect,
            .completed
        ])
    }

    // MARK: - Timeouts

    func testDisconnectVerificationTimeoutRestoresNetwork() async {
        let client = MockRouterClient()
        await client.setPPPStatuses(["connected"])
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(
            result.outcome,
            .failed(
                message: "Router komutu başarısız: Bağlantı kesme zaman aşımına uğradı",
                cleanup: succeededCleanup()
            )
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(events.first, "disconnect")
        XCTAssertEqual(events.filter { $0 == "fetch:ppp_status" }.count, 20)
        XCTAssertEqual(Array(events.suffix(2)), ["bearer:NETWORK_auto", "connect"])
        XCTAssertEqual(clock.sleeps, Array(repeating: 1_000_000_000, count: 20))
    }

    func test3GRegistrationTimeoutRestoresNetwork() async {
        let client = MockRouterClient()
        await client.setNetworkTypes(["LTE"])
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(
            result.outcome,
            .failed(
                message: "Router komutu başarısız: 3G şebekesine kayıt zaman aşımına uğradı",
                cleanup: succeededCleanup()
            )
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(events.first, "disconnect")
        XCTAssertEqual(events[1], "fetch:ppp_status")
        XCTAssertEqual(events[2], "bearer:Only_WCDMA")
        XCTAssertEqual(events.filter { $0 == "fetch:network_type" }.count, 20)
        XCTAssertEqual(Array(events.suffix(2)), ["bearer:NETWORK_auto", "connect"])
        XCTAssertEqual(
            clock.sleeps,
            [1_000_000_000, 2_000_000_000] + Array(repeating: 1_500_000_000, count: 20)
        )
    }

    func test4GRegistrationTimeoutRestoresNetwork() async {
        let client = MockRouterClient()
        await client.setNetworkTypes(["WCDMA"])
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(
            result.outcome,
            .failed(
                message: "Router komutu başarısız: 4G/LTE şebekesine kayıt zaman aşımına uğradı",
                cleanup: succeededCleanup()
            )
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "fetch:network_type" }.count, 26)
        XCTAssertEqual(Array(events.suffix(2)), ["bearer:NETWORK_auto", "connect"])
        XCTAssertEqual(
            clock.sleeps,
            [1_000_000_000, 2_000_000_000, 2_000_000_000] + Array(repeating: 1_500_000_000, count: 25)
        )
    }

    func testConnectVerificationTimeoutRestoresNetwork() async {
        let client = MockRouterClient()
        await client.setPPPStatuses(["disconnected", "disconnected"])
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(
            result.outcome,
            .failed(
                message: "Router komutu başarısız: İnternet bağlantısı kurulamadı",
                cleanup: succeededCleanup()
            )
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(events.filter { $0 == "fetch:ppp_status" }.count, 21)
        XCTAssertEqual(Array(events.suffix(2)), ["bearer:NETWORK_auto", "connect"])
        XCTAssertEqual(
            clock.sleeps,
            [1_000_000_000, 2_000_000_000, 2_000_000_000, 1_500_000_000] + Array(repeating: 1_000_000_000, count: 20)
        )
    }

    // MARK: - Failures

    func testDisconnectFailureStillAttemptsRestore() async {
        let client = MockRouterClient()
        await client.setDisconnectError("disconnect boom")
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(
            result.outcome,
            .failed(message: "disconnect boom", cleanup: succeededCleanup())
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(events, ["disconnect", "bearer:NETWORK_auto", "connect"])
        XCTAssertEqual(clock.sleeps, [])
    }

    func test3GBearerSwitchFailureRestoresNetwork() async {
        let client = MockRouterClient()
        await client.setBearerFailure("3g bearer boom", for: "Only_WCDMA", times: 1)
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(
            result.outcome,
            .failed(message: "3g bearer boom", cleanup: succeededCleanup())
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [
            "disconnect",
            "fetch:ppp_status",
            "bearer:Only_WCDMA",
            "bearer:NETWORK_auto",
            "connect"
        ])
        XCTAssertEqual(clock.sleeps, [1_000_000_000])
    }

    func testAutoBearerSwitchFailureRestoresNetwork() async {
        let client = MockRouterClient()
        await client.setBearerFailure("auto bearer boom", for: "NETWORK_auto", times: 1)
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(
            result.outcome,
            .failed(message: "auto bearer boom", cleanup: succeededCleanup())
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [
            "disconnect",
            "fetch:ppp_status",
            "bearer:Only_WCDMA",
            "fetch:network_type",
            "bearer:NETWORK_auto",
            "bearer:NETWORK_auto",
            "connect"
        ])
        XCTAssertEqual(clock.sleeps, [1_000_000_000, 2_000_000_000])
    }

    func testConnectFailureRestoresNetwork() async {
        let client = MockRouterClient()
        await client.setConnectFailures(1, message: "connect boom")
        let clock = TestRecoveryClock()
        let flag = AbortFlag()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(
            result.outcome,
            .failed(message: "connect boom", cleanup: succeededCleanup())
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [
            "disconnect",
            "fetch:ppp_status",
            "bearer:Only_WCDMA",
            "fetch:network_type",
            "bearer:NETWORK_auto",
            "fetch:network_type",
            "connect",
            "bearer:NETWORK_auto",
            "connect"
        ])
        XCTAssertEqual(clock.sleeps, [1_000_000_000, 2_000_000_000, 2_000_000_000])
    }

    // MARK: - Cancellation

    func testCancelBeforeAnyNetworkCallSkipsCleanup() async {
        let client = MockRouterClient()
        let clock = TestRecoveryClock()
        let flag = AbortFlag()
        flag.requestAbort()

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(result.outcome, .cancelled(cleanup: .notAttempted))
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [])
        XCTAssertEqual(clock.sleeps, [])
    }

    func testCancelDuring4GVerificationFetchDoesNotConnectBeforeCleanup() async {
        let client = MockRouterClient()
        let clock = TestRecoveryClock()
        let flag = AbortFlag()
        let networkFetchCount = LockedCounter()
        await client.setOnEvent { [flag] event in
            if event == "fetch:network_type" {
                networkFetchCount.increment()
                if networkFetchCount.value == 2 {
                    flag.requestAbort()
                }
            }
        }

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(result.outcome, .cancelled(cleanup: succeededCleanup()))
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [
            "disconnect",
            "fetch:ppp_status",
            "bearer:Only_WCDMA",
            "fetch:network_type",
            "bearer:NETWORK_auto",
            "fetch:network_type",
            "bearer:NETWORK_auto",
            "connect"
        ])
        XCTAssertEqual(events.filter { $0 == "connect" }.count, 1)
        XCTAssertEqual(clock.sleeps, [1_000_000_000, 2_000_000_000, 2_000_000_000])
    }

    func testCancelDuringDisconnectVerificationDoesNotSwitchTo3G() async {
        let client = MockRouterClient()
        let clock = TestRecoveryClock()
        let flag = AbortFlag()
        await client.setOnEvent { [flag] event in
            if event == "fetch:ppp_status" {
                flag.requestAbort()
            }
        }

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(result.outcome, .cancelled(cleanup: succeededCleanup()))
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [
            "disconnect",
            "fetch:ppp_status",
            "bearer:NETWORK_auto",
            "connect"
        ])
        XCTAssertFalse(events.contains("bearer:Only_WCDMA"))
        XCTAssertEqual(clock.sleeps, [1_000_000_000])
    }

    func testCancelAfterBearerChangeRestoresNetwork() async {
        let client = MockRouterClient()
        let clock = TestRecoveryClock()
        let flag = AbortFlag()
        await client.setOnEvent { [flag] event in
            if event == "bearer:Only_WCDMA" {
                flag.requestAbort()
            }
        }

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(result.outcome, .cancelled(cleanup: succeededCleanup()))
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [
            "disconnect",
            "fetch:ppp_status",
            "bearer:Only_WCDMA",
            "bearer:NETWORK_auto",
            "connect"
        ])
        XCTAssertEqual(clock.sleeps, [1_000_000_000])
    }

    func testCancelDuring3GVerificationSleepRestoresNetwork() async {
        let client = MockRouterClient()
        let flag = AbortFlag()
        let counter = LockedCounter()
        let clock = TestRecoveryClock { nanoseconds in
            if nanoseconds == 2_000_000_000 {
                counter.increment()
                if counter.value == 1 {
                    flag.requestAbort()
                }
            }
        }

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        XCTAssertEqual(result.outcome, .cancelled(cleanup: succeededCleanup()))
        let events = await client.recordedEvents()
        XCTAssertEqual(events, [
            "disconnect",
            "fetch:ppp_status",
            "bearer:Only_WCDMA",
            "bearer:NETWORK_auto",
            "connect"
        ])
        XCTAssertEqual(clock.sleeps, [1_000_000_000, 2_000_000_000])
    }

    // MARK: - Cleanup failures

    func testCancelCleanupFailureSurfacesAllErrors() async {
        let client = MockRouterClient()
        let clock = TestRecoveryClock()
        let flag = AbortFlag()
        await client.setOnEvent { [flag] event in
            if event == "bearer:Only_WCDMA" {
                flag.requestAbort()
            }
        }
        await client.setBearerFailure("auto restore failed", for: "NETWORK_auto", times: 10)
        await client.setConnectFailures(10, message: "connect cleanup failed")

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        let expectedCleanup = RecoveryCleanupResult(
            attempted: true,
            bearerRestored: false,
            reconnected: false,
            failureMessages: [
                "Eski moda dönülemedi: auto restore failed",
                "İnternet bağlantısı yeniden kurulamadı: connect cleanup failed"
            ]
        )
        XCTAssertEqual(result.outcome, .cancelled(cleanup: expectedCleanup))
        let events = await client.recordedEvents()
        XCTAssertEqual(events.suffix(2), ["bearer:NETWORK_auto", "connect"])
        XCTAssertEqual(events.filter { $0 == "bearer:NETWORK_auto" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "connect" }.count, 1)
    }

    func testFailureCleanupFailureSurfacesAllErrorsAndStillAttemptsBothActions() async {
        let client = MockRouterClient()
        await client.setNetworkTypes(["LTE"])
        let clock = TestRecoveryClock()
        let flag = AbortFlag()
        await client.setBearerFailure("auto restore failed", for: "NETWORK_auto", times: 10)
        await client.setConnectFailures(10, message: "connect cleanup failed")

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        let expectedCleanup = RecoveryCleanupResult(
            attempted: true,
            bearerRestored: false,
            reconnected: false,
            failureMessages: [
                "Eski moda dönülemedi: auto restore failed",
                "İnternet bağlantısı yeniden kurulamadı: connect cleanup failed"
            ]
        )
        XCTAssertEqual(
            result.outcome,
            .failed(
                message: "Router komutu başarısız: 3G şebekesine kayıt zaman aşımına uğradı",
                cleanup: expectedCleanup
            )
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(Array(events.suffix(2)), ["bearer:NETWORK_auto", "connect"])
    }

    func testCleanupAttemptsReconnectWhenBearerRestoreFails() async {
        let client = MockRouterClient()
        await client.setNetworkTypes(["LTE"])
        let clock = TestRecoveryClock()
        let flag = AbortFlag()
        await client.setBearerFailure("auto restore failed", for: "NETWORK_auto", times: 1)

        let result = await runWorkflow(client: client, clock: clock, flag: flag)

        let expectedCleanup = RecoveryCleanupResult(
            attempted: true,
            bearerRestored: false,
            reconnected: true,
            failureMessages: ["Eski moda dönülemedi: auto restore failed"]
        )
        XCTAssertEqual(
            result.outcome,
            .failed(
                message: "Router komutu başarısız: 3G şebekesine kayıt zaman aşımına uğradı",
                cleanup: expectedCleanup
            )
        )
        let events = await client.recordedEvents()
        XCTAssertEqual(Array(events.suffix(2)), ["bearer:NETWORK_auto", "connect"])
    }

    // MARK: - Termination guard

    func testTerminationGuardBlocksOnlyWhileActive() {
        XCTAssertTrue(RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: true))
        XCTAssertFalse(RecoveryTerminationGuard.shouldBlockTermination(isRecoveryActive: false))
    }
}
