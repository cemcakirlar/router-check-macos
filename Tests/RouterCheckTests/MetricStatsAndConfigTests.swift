import XCTest
@testable import RouterCheck

final class MetricStatsAndConfigTests: XCTestCase {
    // MARK: - SignalGrade thresholds

    func testSignalGradeRsrpThresholds() {
        XCTAssertEqual(SignalGrade.forRsrp(nil), .unknown)
        XCTAssertEqual(SignalGrade.forRsrp(-80), .excellent)
        XCTAssertEqual(SignalGrade.forRsrp(-65), .excellent)
        XCTAssertEqual(SignalGrade.forRsrp(-81), .good)
        XCTAssertEqual(SignalGrade.forRsrp(-90), .good)
        XCTAssertEqual(SignalGrade.forRsrp(-91), .fair)
        XCTAssertEqual(SignalGrade.forRsrp(-105), .fair)
        XCTAssertEqual(SignalGrade.forRsrp(-106), .poor)
    }

    func testSignalGradeSinrThresholds() {
        XCTAssertEqual(SignalGrade.forSinr(nil), .unknown)
        XCTAssertEqual(SignalGrade.forSinr(15.0), .excellent)
        XCTAssertEqual(SignalGrade.forSinr(14.9), .good)
        XCTAssertEqual(SignalGrade.forSinr(10.0), .good)
        XCTAssertEqual(SignalGrade.forSinr(9.9), .fair)
        XCTAssertEqual(SignalGrade.forSinr(5.0), .fair)
        XCTAssertEqual(SignalGrade.forSinr(4.9), .poor)
        XCTAssertEqual(SignalGrade.forSinr(-3.0), .poor)
    }

    // MARK: - MetricStats history & percentages

    func testMetricStatsSummaryHandlesEmptySingleMultiNegativeAndZero() {
        XCTAssertNil(MetricStats.summary(for: []))

        XCTAssertEqual(MetricStats.summary(for: [42.0]), MetricSummary(min: 42.0, avg: 42.0, max: 42.0))
        XCTAssertEqual(MetricStats.summary(for: [0.0, 0.0, 0.0]), MetricSummary(min: 0.0, avg: 0.0, max: 0.0))

        let negative = MetricStats.summary(for: [-100.0, -80.0, -90.0])
        XCTAssertEqual(negative, MetricSummary(min: -100.0, avg: -90.0, max: -80.0))

        let multi = MetricStats.summary(for: [10.0, 20.0, 30.0, 40.0])
        XCTAssertEqual(multi, MetricSummary(min: 10.0, avg: 25.0, max: 40.0))
    }

    func testMetricStatsPercentagesClampAndHandleNil() {
        XCTAssertEqual(MetricStats.rsrpPercentage(for: nil), 0.0)
        XCTAssertEqual(MetricStats.rsrpPercentage(for: -130), 0.0)
        XCTAssertEqual(MetricStats.rsrpPercentage(for: -90), 0.5, accuracy: 0.0001)
        XCTAssertEqual(MetricStats.rsrpPercentage(for: -50), 1.0)

        XCTAssertEqual(MetricStats.sinrPercentage(for: nil), 0.0)
        XCTAssertEqual(MetricStats.sinrPercentage(for: -5.0), 0.0)
        XCTAssertEqual(MetricStats.sinrPercentage(for: 10.0), 0.5, accuracy: 0.0001)
        XCTAssertEqual(MetricStats.sinrPercentage(for: 25.0), 1.0)

        XCTAssertEqual(MetricStats.speedPercentage(for: nil, history: [], floorPeak: 50_000_000), 0.0)
        XCTAssertEqual(MetricStats.speedPercentage(for: 0, history: [100], floorPeak: 50_000_000), 0.0)
        XCTAssertEqual(MetricStats.speedPercentage(for: 25_000_000, history: [], floorPeak: 50_000_000), 0.5, accuracy: 0.0001)
        XCTAssertEqual(MetricStats.speedPercentage(for: 100_000_000, history: [200_000_000], floorPeak: 50_000_000), 0.5, accuracy: 0.0001)
        XCTAssertEqual(MetricStats.speedPercentage(for: 100, history: [], floorPeak: 0), 0.0)
    }

    // MARK: - Typed config enums & legacy compatibility

    func testTypedConfigEnumsRoundTripAndFallbackOnUnknownLegacyStrings() throws {
        var config = AppConfig()
        XCTAssertEqual(config.themeMode, .system)
        XCTAssertEqual(config.startupVisibility, .visible)

        config.themeMode = .dark
        config.startupVisibility = .hidden
        XCTAssertEqual(config.theme_mode, "dark")
        XCTAssertEqual(config.main_window_on_startup, "hidden")

        let encoded = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: encoded)
        XCTAssertEqual(decoded.themeMode, .dark)
        XCTAssertEqual(decoded.startupVisibility, .hidden)

        let legacyJSON = """
        {
          "router_ip": "192.0.2.1",
          "auto_refresh_interval": 2,
          "auto_refresh_on_startup": true,
          "main_window_on_startup": "unexpected_mode",
          "theme_mode": "sepia"
        }
        """
        let legacyDecoded = try JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyDecoded.themeMode, .system)
        XCTAssertEqual(legacyDecoded.startupVisibility, .visible)
    }

    func testDefaultConfigURLPointsToRouterCheckConfigJSON() {
        let url = AppConfig.defaultConfigURL()
        XCTAssertEqual(url.lastPathComponent, "config.json")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "RouterCheck")
    }
}
