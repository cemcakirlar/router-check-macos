import XCTest
@testable import RouterCheck

final class CopyFeedbackStateTests: XCTestCase {
    func testInitialStateIsIdle() {
        let state = CopyFeedbackState()
        XCTAssertFalse(state.isCopied)
        XCTAssertNil(state.copiedValue)
        XCTAssertEqual(state.generation, 0)
    }

    func testMarkCopiedSetsStateAndResetsOnlyForMatchingGeneration() {
        var state = CopyFeedbackState()
        let firstToken = state.markCopied(value: "123456")
        XCTAssertTrue(state.isCopied)
        XCTAssertEqual(state.copiedValue, "123456")

        let secondToken = state.markCopied(value: "654321")
        XCTAssertNotEqual(firstToken, secondToken)
        XCTAssertTrue(state.isCopied)
        XCTAssertEqual(state.copiedValue, "654321")

        // Stale timer from the first copy must not clear the newer confirmation.
        XCTAssertFalse(state.resetIfCurrent(generation: firstToken))
        XCTAssertTrue(state.isCopied)
        XCTAssertEqual(state.copiedValue, "654321")

        // Current timer clears confirmation.
        XCTAssertTrue(state.resetIfCurrent(generation: secondToken))
        XCTAssertFalse(state.isCopied)
        XCTAssertNil(state.copiedValue)
    }

    func testManualResetInvalidatesPendingGenerationToken() {
        var state = CopyFeedbackState()
        let token = state.markCopied(value: "998877")
        XCTAssertTrue(state.isCopied)

        state.reset()
        XCTAssertFalse(state.isCopied)
        XCTAssertNil(state.copiedValue)
        XCTAssertFalse(state.resetIfCurrent(generation: token))
    }
}
