import XCTest
@testable import RouterCheck

final class AppConfigTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RouterCheckTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    private func configURL(_ name: String = "config.json") -> URL {
        temporaryDirectory.appendingPathComponent(name)
    }

    private func writeRawConfig(_ json: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
    }

    private func rawConfigJSON(interval: Int, extraFields: String = "") -> String {
        """
        {
          "auto_refresh_interval": \(interval),
          "auto_refresh_on_startup": false,
          "main_window_on_startup": "hidden",
          "router_ip": "192.168.0.1",
          "router_password": "",
          "theme_mode": "dark"\(extraFields)
        }
        """
    }

    private func storedInterval(at url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(object["auto_refresh_interval"] as? Int)
    }

    // MARK: - Sanitizer and initializer boundaries

    func testSanitizerClampsToSupportedRange() {
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(1), 1)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(60), 60)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(61), 61)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(120), 120)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(1440), 1440)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(1441), 1440)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(0), 1)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(-10), 1)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(Int.max), 1440)
        XCTAssertEqual(AppConfig.sanitizedRefreshIntervalMinutes(Int.min), 1)
    }

    func testInitializerSanitizesInterval() {
        for value in [1, 60, 61, 120, 1440] {
            let config = AppConfig(auto_refresh_interval: value)
            XCTAssertEqual(config.auto_refresh_interval, value)
            XCTAssertEqual(config.refreshIntervalMinutes, value)
            XCTAssertEqual(config.refreshIntervalSeconds, Double(value) * 60.0)
        }

        XCTAssertEqual(AppConfig(auto_refresh_interval: 1441).auto_refresh_interval, 1440)
        XCTAssertEqual(AppConfig(auto_refresh_interval: 0).auto_refresh_interval, 1)
        XCTAssertEqual(AppConfig.`default`.auto_refresh_interval, 1)
    }

    // MARK: - Load boundaries

    func testLoadPreservesBoundaryValuesWithoutRewritingFile() throws {
        let boundaries = [1, 60, 61, 120, 1440]
        for value in boundaries {
            let url = configURL("boundary-\(value).json")
            let json = rawConfigJSON(interval: value)
            try writeRawConfig(json, to: url)

            let loaded = AppConfig.load(from: url)

            XCTAssertEqual(loaded.auto_refresh_interval, value, "interval \(value) must survive load")
            XCTAssertEqual(loaded.refreshIntervalMinutes, value)
            XCTAssertEqual(String(data: try Data(contentsOf: url), encoding: .utf8), json, "load must not rewrite a valid file for interval \(value)")
        }
    }

    func testStoredValueAboveMaximumIsTreatedAsLegacyMillisecondsAndNormalized() throws {
        let url = configURL("above-max.json")
        try writeRawConfig(rawConfigJSON(interval: 1441), to: url)

        let loaded = AppConfig.load(from: url)

        XCTAssertEqual(loaded.auto_refresh_interval, 1)
        XCTAssertEqual(try storedInterval(at: url), 1)
        XCTAssertEqual(AppConfig.load(from: url).auto_refresh_interval, 1)
    }

    func testLoadClampsBelowMinimumAndPersistsNormalizedValue() throws {
        for value in [0, -1] {
            let url = configURL("below-min-\(value).json")
            try writeRawConfig(rawConfigJSON(interval: value), to: url)

            let loaded = AppConfig.load(from: url)

            XCTAssertEqual(loaded.auto_refresh_interval, 1)
            XCTAssertEqual(try storedInterval(at: url), 1)
        }
    }

    func testLoadRewritesOnlyTheIntervalAndKeepsOtherFields() throws {
        let url = configURL("rewrite.json")
        try writeRawConfig(rawConfigJSON(interval: 0), to: url)

        let loaded = AppConfig.load(from: url)

        XCTAssertEqual(loaded.router_ip, "192.168.0.1")
        XCTAssertEqual(loaded.router_password, "")
        XCTAssertFalse(loaded.auto_refresh_on_startup)
        XCTAssertEqual(loaded.main_window_on_startup, "hidden")
        XCTAssertEqual(loaded.theme_mode, "dark")
        XCTAssertEqual(loaded.auto_refresh_interval, 1)
        XCTAssertEqual(try storedInterval(at: url), 1)
    }

    // MARK: - Legacy millisecond migration

    func testLegacyMillisecondValuesMigrateToMinutes() throws {
        let cases: [(stored: Int, expected: Int)] = [
            (60_000, 1),
            (120_000, 2),
            (1_800_000, 30),
            (86_400_000, 1440),
            (90_000_000, 1440)
        ]

        for testCase in cases {
            let url = configURL("legacy-\(testCase.stored).json")
            try writeRawConfig(rawConfigJSON(interval: testCase.stored), to: url)

            let loaded = AppConfig.load(from: url)

            XCTAssertEqual(loaded.auto_refresh_interval, testCase.expected, "legacy \(testCase.stored) ms")
            XCTAssertEqual(try storedInterval(at: url), testCase.expected)
            XCTAssertEqual(loaded.theme_mode, "dark")
            XCTAssertEqual(loaded.main_window_on_startup, "hidden")
        }
    }

    // MARK: - Malformed and missing files

    func testMalformedJSONFallsBackToDefaultWithoutOverwritingFile() throws {
        let malformedPayloads = [
            "",
            "{",
            "not json",
            "[]",
            "{\"auto_refresh_interval\": \"120\"}",
            "{\"auto_refresh_interval\": 120}"
        ]

        for (index, payload) in malformedPayloads.enumerated() {
            let url = configURL("malformed-\(index).json")
            try writeRawConfig(payload, to: url)

            let loaded = AppConfig.load(from: url)

            XCTAssertEqual(loaded, .default)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), payload)
        }
    }

    func testMissingFileFallsBackToDefault() {
        let url = configURL("missing.json")

        XCTAssertEqual(AppConfig.load(from: url), .default)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - Save and relaunch regression

    func testSaveCreatesDirectoryAndRoundTrips() throws {
        let url = configURL("nested/directory/config.json")
        let config = AppConfig(
            auto_refresh_interval: 120,
            auto_refresh_on_startup: false,
            main_window_on_startup: "hidden",
            theme_mode: "light"
        )

        try config.save(to: url)

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(AppConfig.load(from: url), config)
        let data = try Data(contentsOf: url)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((object["auto_refresh_interval"] as? NSNumber)?.intValue, 120)
    }

    func testRelaunchKeeps120MinuteInterval() throws {
        let url = configURL("relaunch-120.json")
        let settingsValue = AppConfig.sanitizedRefreshIntervalMinutes(120)
        try AppConfig(auto_refresh_interval: settingsValue).save(to: url)

        let afterFirstRelaunch = AppConfig.load(from: url)
        let afterSecondRelaunch = AppConfig.load(from: url)

        XCTAssertEqual(afterFirstRelaunch.auto_refresh_interval, 120)
        XCTAssertEqual(afterSecondRelaunch.auto_refresh_interval, 120)
        XCTAssertEqual(afterSecondRelaunch.refreshIntervalMinutes, 120)
        XCTAssertEqual(try storedInterval(at: url), 120)
    }

    func testSettingsValueAboveMaximumIsClampedBeforeSavingAndOnRelaunch() throws {
        let url = configURL("relaunch-1441.json")
        let settingsValue = AppConfig.sanitizedRefreshIntervalMinutes(1441)
        try AppConfig(auto_refresh_interval: settingsValue).save(to: url)

        let afterRelaunch = AppConfig.load(from: url)

        XCTAssertEqual(settingsValue, 1440)
        XCTAssertEqual(afterRelaunch.auto_refresh_interval, 1440)
        XCTAssertEqual(try storedInterval(at: url), 1440)
    }
}
