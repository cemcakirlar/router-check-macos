import XCTest
@testable import RouterCheck

final class FormattersTests: XCTestCase {
    func testDisplayTextReturnsFallbackForMissingOrWhitespaceAndPreservesLongValues() {
        XCTAssertEqual(Formatters.displayText(nil), "--")
        XCTAssertEqual(Formatters.displayText(""), "--")
        XCTAssertEqual(Formatters.displayText("   \n\t "), "--")
        XCTAssertEqual(Formatters.displayText(nil, fallback: "Bilinmiyor"), "Bilinmiyor")
        XCTAssertEqual(Formatters.displayText("  value  "), "value")

        let longIPv6 = "2001:0db8:85a3:0000:0000:8a2e:0370:7334"
        XCTAssertEqual(Formatters.displayText(longIPv6), longIPv6)

        let longFirmware = "SYNTHETIC_ROUTER_FW_BUILD_2026_12_30_EXTENDED_EDITION"
        XCTAssertEqual(Formatters.displayText(longFirmware), longFirmware)
    }

    func testNetworkTypeAndMenuBarStatusLabelDoNotFabricateRadioTypes() {
        XCTAssertEqual(Formatters.networkTypeLabel(nil), "--")
        XCTAssertEqual(Formatters.networkTypeLabel(""), "--")
        XCTAssertEqual(Formatters.networkTypeLabel("   "), "--")
        XCTAssertEqual(Formatters.networkTypeLabel("5G_NSA"), "5G_NSA")

        let missingLabel = Formatters.menuBarStatusLabel(networkType: nil, sinr: nil, cellId: nil)
        XCTAssertFalse(missingLabel.contains("4G"))
        XCTAssertFalse(missingLabel.contains("LTE"))
        XCTAssertTrue(missingLabel.contains("--"))
        XCTAssertTrue(missingLabel.contains("-- dB"))

        let populatedLabel = Formatters.menuBarStatusLabel(networkType: "LTE", sinr: 12.5, cellId: "998877")
        XCTAssertTrue(populatedLabel.contains("LTE"))
        XCTAssertTrue(populatedLabel.contains("12.5 dB"))
        XCTAssertTrue(populatedLabel.contains("CID 998877"))
    }

    func testFormatBytesDistinguishesMissingFromZero() {
        XCTAssertEqual(Formatters.formatBytes(nil), "--")
        XCTAssertEqual(Formatters.formatBytes(-1), "--")
        XCTAssertEqual(Formatters.formatBytes(0), "0 B")
        XCTAssertEqual(Formatters.formatBytes(1024), "1.0 KB")
        XCTAssertEqual(Formatters.formatBytes(1_048_576), "1.00 MB")
    }

    func testFormatSpeedAndDurationHandleMissingValuesHonestly() {
        XCTAssertEqual(Formatters.formatSpeed(bps: nil), "--")
        XCTAssertEqual(Formatters.formatSpeed(bps: -10), "--")
        XCTAssertEqual(Formatters.formatSpeed(bps: 0), "0 bps")
        XCTAssertEqual(Formatters.formatSpeedParts(bps: nil).value, "--")
        XCTAssertEqual(Formatters.formatSpeedParts(bps: nil).unit, "")

        XCTAssertEqual(Formatters.formatDuration(seconds: nil), "--")
        XCTAssertEqual(Formatters.formatDuration(seconds: 0), "--")
        XCTAssertEqual(Formatters.formatDuration(seconds: 65), "01m 05s")
    }

    func testSampleWindowLabelShowsLast50SamplesAndClampsCount() {
        XCTAssertEqual(Formatters.sampleWindowLabel(count: 0), "Son 50 örnek")
        XCTAssertEqual(Formatters.sampleWindowLabel(count: -3), "Son 50 örnek")
        XCTAssertEqual(Formatters.sampleWindowLabel(count: 1), "Son 50 örnek (1/50)")
        XCTAssertEqual(Formatters.sampleWindowLabel(count: 25), "Son 50 örnek (25/50)")
        XCTAssertEqual(Formatters.sampleWindowLabel(count: 50), "Son 50 örnek (50/50)")
        XCTAssertEqual(Formatters.sampleWindowLabel(count: 72), "Son 50 örnek (50/50)")
    }
}
