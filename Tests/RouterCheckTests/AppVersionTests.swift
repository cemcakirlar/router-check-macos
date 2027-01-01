import XCTest
@testable import RouterCheck

final class AppVersionTests: XCTestCase {
    func testCompactAndAboutDisplaysIncludeVersionAndBuild() {
        let version = AppVersion(
            infoDictionary: [
                "CFBundleShortVersionString": "1.1.2",
                "CFBundleVersion": "5"
            ]
        )

        XCTAssertEqual(version.version, "1.1.2")
        XCTAssertEqual(version.build, "5")
        XCTAssertEqual(version.compactDisplay, "v1.1.2 (5)")
        XCTAssertEqual(version.aboutBuildLabel, "Build 5")
        XCTAssertEqual(version.aboutDisplay, "Sürüm 1.1.2 (Build 5)")
    }

    func testMissingOrBlankBuildUsesVersionOnly() {
        let missingBuild = AppVersion(
            infoDictionary: [
                "CFBundleShortVersionString": "1.1.2"
            ]
        )
        XCTAssertNil(missingBuild.build)
        XCTAssertNil(missingBuild.aboutBuildLabel)
        XCTAssertEqual(missingBuild.compactDisplay, "v1.1.2")
        XCTAssertEqual(missingBuild.aboutDisplay, "Sürüm 1.1.2")

        let blankBuild = AppVersion(
            infoDictionary: [
                "CFBundleShortVersionString": "1.1.2",
                "CFBundleVersion": "  \n "
            ]
        )
        XCTAssertNil(blankBuild.build)
        XCTAssertEqual(blankBuild.compactDisplay, "v1.1.2")
        XCTAssertEqual(blankBuild.aboutDisplay, "Sürüm 1.1.2")
    }

    func testMissingBundleValuesFallBackSafely() {
        let noDictionary = AppVersion(infoDictionary: nil)
        XCTAssertEqual(noDictionary.version, AppVersion.fallbackVersion)
        XCTAssertNil(noDictionary.build)
        XCTAssertEqual(noDictionary.compactDisplay, "v1.0.0")
        XCTAssertEqual(noDictionary.aboutDisplay, "Sürüm 1.0.0")

        let emptyDictionary = AppVersion(infoDictionary: [:])
        XCTAssertEqual(emptyDictionary, noDictionary)

        let nonStringValues = AppVersion(
            infoDictionary: [
                "CFBundleShortVersionString": 112,
                "CFBundleVersion": 5
            ]
        )
        XCTAssertEqual(nonStringValues, noDictionary)

        let blankVersionWithBuild = AppVersion(
            infoDictionary: [
                "CFBundleShortVersionString": "   ",
                "CFBundleVersion": "5"
            ]
        )
        XCTAssertEqual(blankVersionWithBuild.version, AppVersion.fallbackVersion)
        XCTAssertEqual(blankVersionWithBuild.build, "5")
        XCTAssertEqual(blankVersionWithBuild.compactDisplay, "v1.0.0 (5)")
        XCTAssertEqual(blankVersionWithBuild.aboutDisplay, "Sürüm 1.0.0 (Build 5)")
    }

    func testWhitespaceIsTrimmedFromVersionAndBuild() {
        let version = AppVersion(
            infoDictionary: [
                "CFBundleShortVersionString": " 1.1.2 \n",
                "CFBundleVersion": " 5 "
            ]
        )

        XCTAssertEqual(version.version, "1.1.2")
        XCTAssertEqual(version.build, "5")
        XCTAssertEqual(version.compactDisplay, "v1.1.2 (5)")
        XCTAssertEqual(version.aboutDisplay, "Sürüm 1.1.2 (Build 5)")
    }
}
