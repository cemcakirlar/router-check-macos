import XCTest
import os
@testable import RouterCheck

struct StubPasswordStoreError: LocalizedError, Sendable {
    let message: String

    var errorDescription: String? { message }
}

final class InMemoryPasswordStore: PasswordStore, @unchecked Sendable {
    struct State: Sendable {
        var password: String?
        var readErrorMessage: String?
        var saveErrorMessage: String?
        var deleteErrorMessage: String?
        var readCount = 0
        var saveCount = 0
        var deleteCount = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    init(password: String? = nil) {
        state.withLock { $0.password = password }
    }

    var password: String? {
        state.withLock { $0.password }
    }

    var readCount: Int {
        state.withLock { $0.readCount }
    }

    var saveCount: Int {
        state.withLock { $0.saveCount }
    }

    var deleteCount: Int {
        state.withLock { $0.deleteCount }
    }

    func setReadError(_ message: String?) {
        state.withLock { $0.readErrorMessage = message }
    }

    func setSaveError(_ message: String?) {
        state.withLock { $0.saveErrorMessage = message }
    }

    func setDeleteError(_ message: String?) {
        state.withLock { $0.deleteErrorMessage = message }
    }

    func readPassword() throws -> String? {
        try state.withLock { state in
            state.readCount += 1
            if let message = state.readErrorMessage {
                throw StubPasswordStoreError(message: message)
            }
            return state.password
        }
    }

    func savePassword(_ password: String) throws {
        try state.withLock { state in
            state.saveCount += 1
            if let message = state.saveErrorMessage {
                throw StubPasswordStoreError(message: message)
            }
            state.password = password
        }
    }

    func deletePassword() throws {
        try state.withLock { state in
            state.deleteCount += 1
            if let message = state.deleteErrorMessage {
                throw StubPasswordStoreError(message: message)
            }
            state.password = nil
        }
    }
}

final class ConfigStoreTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RouterCheckTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporaryDirectory.path)
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    private func configURL(_ name: String = "config.json") -> URL {
        temporaryDirectory.appendingPathComponent(name)
    }

    private func legacyConfigJSON(
        interval: Int = 120,
        password: String,
        ip: String = "192.168.0.1",
        theme: String = "dark",
        autoRefreshOnStartup: Bool = false,
        mainWindowOnStartup: String = "hidden"
    ) -> String {
        """
        {
          "auto_refresh_interval": \(interval),
          "auto_refresh_on_startup": \(autoRefreshOnStartup),
          "main_window_on_startup": "\(mainWindowOnStartup)",
          "router_ip": "\(ip)",
          "router_password": "\(password)",
          "theme_mode": "\(theme)"
        }
        """
    }

    private func writeRawConfig(_ json: String, to url: URL, directoryPermissions: Int? = nil) throws {
        let directory = url.deletingLastPathComponent()
        var attributes: [FileAttributeKey: Any]?
        if let directoryPermissions {
            attributes = [.posixPermissions: directoryPermissions]
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: attributes)
        try Data(json.utf8).write(to: url)
    }

    private func permissions(at url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    private func configObject(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Keychain migration

    func testLegacyPlaintextMigrationMovesPasswordToKeychainAndStripsConfigFile() throws {
        let url = configURL()
        let legacy = legacyConfigJSON(password: "sample-legacy-secret")
        try writeRawConfig(legacy, to: url, directoryPermissions: 0o755)
        let passwords = InMemoryPasswordStore()
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.config.router_password, "sample-legacy-secret")
        XCTAssertEqual(result.config.router_ip, "192.168.0.1")
        XCTAssertEqual(result.config.auto_refresh_interval, 120)
        XCTAssertFalse(result.config.auto_refresh_on_startup)
        XCTAssertEqual(result.config.main_window_on_startup, "hidden")
        XCTAssertEqual(result.config.theme_mode, "dark")
        XCTAssertEqual(passwords.password, "sample-legacy-secret")
        XCTAssertEqual(passwords.saveCount, 1)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("router_password"))
        XCTAssertFalse(text.contains("sample-legacy-secret"))
        let object = try configObject(at: url)
        XCTAssertNil(object["router_password"])
        XCTAssertEqual((object["auto_refresh_interval"] as? NSNumber)?.intValue, 120)
        XCTAssertEqual(object["theme_mode"] as? String, "dark")
        XCTAssertEqual(try permissions(at: url), 0o600)
        XCTAssertEqual(try permissions(at: temporaryDirectory), 0o755)
    }

    func testLegacyMigrationRunsOnlyOnce() throws {
        let url = configURL()
        try writeRawConfig(legacyConfigJSON(password: "sample-legacy-secret"), to: url)
        let passwords = InMemoryPasswordStore()
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        _ = store.load()
        let dataAfterMigration = try Data(contentsOf: url)
        let result = store.load()

        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.config.router_password, "sample-legacy-secret")
        XCTAssertEqual(passwords.saveCount, 1)
        XCTAssertEqual(passwords.password, "sample-legacy-secret")
        XCTAssertEqual(try Data(contentsOf: url), dataAfterMigration)
    }

    func testExistingKeychainPasswordWinsAndLegacyPlaintextIsStripped() throws {
        let url = configURL()
        try writeRawConfig(legacyConfigJSON(password: "stale-plaintext-secret"), to: url)
        let passwords = InMemoryPasswordStore(password: "sample-existing-secret")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.config.router_password, "sample-existing-secret")
        XCTAssertEqual(passwords.password, "sample-existing-secret")
        XCTAssertEqual(passwords.saveCount, 0)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("stale-plaintext-secret"))
        XCTAssertFalse(text.contains("router_password"))
    }

    func testLegacyEmptyPasswordIsStrippedWithoutKeychainWrite() throws {
        let url = configURL()
        try writeRawConfig(legacyConfigJSON(password: ""), to: url)
        let passwords = InMemoryPasswordStore()
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.config.router_password, "")
        XCTAssertNil(passwords.password)
        XCTAssertEqual(passwords.saveCount, 0)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("router_password"))
        XCTAssertEqual(try configObject(at: url)["auto_refresh_interval"] as? Int, 120)
    }

    func testKeychainWriteFailureDuringMigrationKeepsLegacyFileIntactAndReportsError() throws {
        let url = configURL()
        let legacy = legacyConfigJSON(interval: 120, password: "sample-legacy-secret")
        try writeRawConfig(legacy, to: url)
        let passwords = InMemoryPasswordStore()
        passwords.setSaveError("Anahtar Zinciri kapalı")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertEqual(result.config.router_ip, "192.168.0.1")
        XCTAssertEqual(result.config.auto_refresh_interval, 120)
        XCTAssertEqual(result.config.router_password, "sample-legacy-secret")
        XCTAssertEqual(result.warnings.count, 1)
        guard case .keychainMigrationFailed(let reason) = result.warnings[0] else {
            return XCTFail("Expected keychainMigrationFailed, got \(result.warnings)")
        }
        XCTAssertTrue(reason.contains("Anahtar Zinciri kapalı"))
        XCTAssertTrue(result.warningMessage?.contains("Anahtar Zinciri") == true)
        XCTAssertNil(passwords.password)
        XCTAssertEqual(passwords.saveCount, 1)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), legacy)

        let saveTarget = AppConfig(
            router_ip: "10.0.0.99",
            router_password: "sample-new-secret",
            auto_refresh_interval: 30,
            auto_refresh_on_startup: false,
            main_window_on_startup: "hidden",
            theme_mode: "dark"
        )
        XCTAssertThrowsError(try store.save(saveTarget)) { error in
            guard case ConfigStoreError.keychainSaveFailed = error else {
                return XCTFail("Expected keychainSaveFailed, got \(error)")
            }
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), legacy)
    }

    func testKeychainReadFailureDuringMigrationKeepsLegacyFileIntactAndReportsError() throws {
        let url = configURL()
        let legacy = legacyConfigJSON(password: "sample-legacy-secret")
        try writeRawConfig(legacy, to: url)
        let passwords = InMemoryPasswordStore()
        passwords.setReadError("Anahtar Zinciri kilitli")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertEqual(result.config.router_password, "sample-legacy-secret")
        XCTAssertEqual(result.warnings.count, 1)
        guard case .keychainReadFailed(let reason) = result.warnings[0] else {
            return XCTFail("Expected keychainReadFailed, got \(result.warnings)")
        }
        XCTAssertTrue(reason.contains("Anahtar Zinciri kilitli"))
        XCTAssertEqual(passwords.saveCount, 0)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), legacy)
    }

    func testMissingConfigLoadsDefaultsAndKeychainPassword() {
        let url = configURL()
        let passwords = InMemoryPasswordStore(password: "sample-existing-secret")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.config.router_ip, "192.168.0.1")
        XCTAssertEqual(result.config.router_password, "sample-existing-secret")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - Permissions and round-trip

    func testSaveCreates0600FileIn0700DirectoryAndRoundTripsWithoutPasswordOnDisk() throws {
        let url = configURL()
        let passwords = InMemoryPasswordStore(password: "sample-old-secret")
        let store = ConfigStore(configURL: url, passwordStore: passwords)
        let config = AppConfig(
            router_ip: "192.168.0.1",
            router_password: "sample-router-secret",
            auto_refresh_interval: 90,
            auto_refresh_on_startup: false,
            main_window_on_startup: "hidden",
            theme_mode: "dark"
        )

        try store.save(config)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("router_password"))
        XCTAssertFalse(text.contains("sample-router-secret"))
        let object = try configObject(at: url)
        XCTAssertNil(object["router_password"])
        XCTAssertEqual(passwords.password, "sample-router-secret")
        XCTAssertEqual(passwords.saveCount, 1)
        XCTAssertEqual(try permissions(at: url), 0o600)
        XCTAssertEqual(try permissions(at: temporaryDirectory), 0o700)

        let dataBeforeLoad = try Data(contentsOf: url)
        let result = store.load()

        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.config, config)
        XCTAssertEqual(try Data(contentsOf: url), dataBeforeLoad)
    }

    func testSaveTightensExistingFilePermissionsWithoutChangingInjectedDirectory() throws {
        let url = configURL()
        try writeRawConfig(legacyConfigJSON(password: ""), to: url, directoryPermissions: 0o755)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        let passwords = InMemoryPasswordStore()
        let store = ConfigStore(configURL: url, passwordStore: passwords)
        let config = AppConfig(
            router_ip: "192.168.0.1",
            router_password: "sample-router-secret",
            auto_refresh_interval: 120,
            auto_refresh_on_startup: false,
            main_window_on_startup: "hidden",
            theme_mode: "dark"
        )

        try store.save(config)

        XCTAssertEqual(try permissions(at: url), 0o600)
        XCTAssertEqual(try permissions(at: temporaryDirectory), 0o755)
    }

    func testDefaultConfigDirectoryIsRecognizedForPrivatePermissions() {
        XCTAssertTrue(AppConfig.isDefaultConfigDirectory(AppConfig.defaultConfigURL().deletingLastPathComponent()))
        XCTAssertFalse(AppConfig.isDefaultConfigDirectory(temporaryDirectory))
    }

    // MARK: - Unknown password state after transient Keychain read failure

    func testTransientKeychainReadFailureDoesNotDeleteStoredPasswordOnSave() throws {
        let url = configURL()
        let passwords = InMemoryPasswordStore(password: "sample-real-secret")
        passwords.setReadError("geçici kilit")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let loadResult = store.load()
        XCTAssertFalse(loadResult.passwordStateKnown)
        XCTAssertEqual(loadResult.config.router_password, "")
        XCTAssertEqual(loadResult.warnings.count, 1)
        guard case .keychainReadFailed = loadResult.warnings[0] else {
            return XCTFail("Expected keychainReadFailed, got \(loadResult.warnings)")
        }

        // The transient failure clears before the user presses Save in Settings.
        passwords.setReadError(nil)
        var editedConfig = loadResult.config
        editedConfig.router_ip = "10.0.0.99"
        editedConfig.theme_mode = "dark"

        XCTAssertThrowsError(try store.save(editedConfig)) { error in
            guard case ConfigStoreError.passwordStateUnknown = error else {
                return XCTFail("Expected passwordStateUnknown, got \(error)")
            }
            XCTAssertTrue(error.localizedDescription.contains("yeniden girin"))
        }

        XCTAssertEqual(passwords.password, "sample-real-secret")
        XCTAssertEqual(passwords.deleteCount, 0)
        XCTAssertEqual(passwords.saveCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        // Once the user explicitly enters a new password, saving must be allowed.
        editedConfig.router_password = "sample-new-secret"
        try store.save(editedConfig)
        XCTAssertEqual(passwords.password, "sample-new-secret")
        XCTAssertEqual(passwords.deleteCount, 0)

        let loaded = store.load()
        XCTAssertTrue(loaded.passwordStateKnown)
        XCTAssertEqual(loaded.config.router_password, "sample-new-secret")
        XCTAssertEqual(loaded.config.router_ip, "10.0.0.99")
        XCTAssertTrue(loaded.warnings.isEmpty)
    }

    func testTransientKeychainReadFailureWithLegacyPlaintextDoesNotOverwriteCurrentPassword() throws {
        let url = configURL()
        let legacy = legacyConfigJSON(password: "stale-legacy-secret")
        try writeRawConfig(legacy, to: url)
        let passwords = InMemoryPasswordStore(password: "sample-real-keychain-secret")
        passwords.setReadError("geçici kilit")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let loadResult = store.load()
        XCTAssertFalse(loadResult.passwordStateKnown)
        XCTAssertEqual(loadResult.config.router_password, "stale-legacy-secret")
        XCTAssertEqual(loadResult.warnings.count, 1)
        guard case .keychainReadFailed = loadResult.warnings[0] else {
            return XCTFail("Expected keychainReadFailed, got \(loadResult.warnings)")
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), legacy)

        passwords.setReadError(nil)
        var editedConfig = loadResult.config
        editedConfig.router_ip = "10.0.0.99"

        XCTAssertThrowsError(try store.save(editedConfig)) { error in
            guard case ConfigStoreError.passwordStateUnknown = error else {
                return XCTFail("Expected passwordStateUnknown, got \(error)")
            }
        }

        XCTAssertEqual(passwords.password, "sample-real-keychain-secret")
        XCTAssertEqual(passwords.saveCount, 0)
        XCTAssertEqual(passwords.deleteCount, 0)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), legacy)

        editedConfig.router_password = "sample-new-secret"
        try store.save(editedConfig)
        XCTAssertEqual(passwords.password, "sample-new-secret")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("router_password"))
        XCTAssertFalse(text.contains("stale-legacy-secret"))
    }

    func testSavingEmptyPasswordDeletesKeychainItem() throws {
        let url = configURL()
        let passwords = InMemoryPasswordStore(password: "sample-old-secret")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        try store.save(AppConfig(router_password: ""))

        XCTAssertNil(passwords.password)
        XCTAssertEqual(passwords.deleteCount, 1)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("router_password"))
        XCTAssertEqual(store.load().config.router_password, "")
    }

    // MARK: - Malformed and unreadable config files

    func testMalformedConfigIsNotOverwrittenAndReportsWarning() throws {
        let url = configURL()
        let malformed = "{\"router_ip\": \"192.168.0.1\", \"router_password\": "
        try writeRawConfig(malformed, to: url)
        let passwords = InMemoryPasswordStore(password: "sample-existing-secret")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertEqual(result.config.router_ip, AppConfig.default.router_ip)
        XCTAssertEqual(result.config.auto_refresh_interval, AppConfig.default.auto_refresh_interval)
        XCTAssertEqual(result.config.router_password, "sample-existing-secret")
        XCTAssertEqual(result.warnings, [.malformedConfig])
        XCTAssertTrue(result.warningMessage?.contains("bozuk") == true)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), malformed)
        XCTAssertEqual(passwords.saveCount, 0)
    }

    func testUnreadableConfigIsNotOverwrittenAndReportsWarning() throws {
        let url = configURL()
        let original = legacyConfigJSON(password: "")
        try writeRawConfig(original, to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        let passwords = InMemoryPasswordStore()
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        let result = store.load()

        XCTAssertEqual(result.config, .default)
        XCTAssertEqual(result.warnings.count, 1)
        guard case .configReadFailed = result.warnings[0] else {
            return XCTFail("Expected configReadFailed, got \(result.warnings)")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
        XCTAssertEqual(passwords.saveCount, 0)
    }

    // MARK: - Save failures

    func testSaveFailurePropagatesAndRollsBackKeychain() throws {
        let blockedDirectory = temporaryDirectory.appendingPathComponent("blocked")
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try Data("not a directory".utf8).write(to: blockedDirectory)
        let url = blockedDirectory.appendingPathComponent("config.json")
        let passwords = InMemoryPasswordStore(password: "sample-old-secret")
        let store = ConfigStore(configURL: url, passwordStore: passwords)
        let updated = AppConfig(
            router_ip: "10.0.0.99",
            router_password: "sample-new-secret",
            auto_refresh_interval: 30,
            auto_refresh_on_startup: false,
            main_window_on_startup: "hidden",
            theme_mode: "dark"
        )

        XCTAssertThrowsError(try store.save(updated)) { error in
            guard case ConfigStoreError.configSaveFailed = error else {
                return XCTFail("Expected configSaveFailed, got \(error)")
            }
            XCTAssertTrue(error.localizedDescription.contains("kaydedilemedi"))
        }

        XCTAssertEqual(passwords.password, "sample-old-secret")
        XCTAssertEqual(passwords.saveCount, 2) // new password write + rollback write
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testKeychainSaveFailureDoesNotWriteConfigFile() throws {
        let url = configURL()
        let original = legacyConfigJSON(password: "")
        try writeRawConfig(original, to: url)
        let passwords = InMemoryPasswordStore(password: "sample-old-secret")
        passwords.setSaveError("Anahtar Zinciri reddetti")
        let store = ConfigStore(configURL: url, passwordStore: passwords)
        let updated = AppConfig(
            router_ip: "10.0.0.99",
            router_password: "sample-new-secret",
            auto_refresh_interval: 30,
            auto_refresh_on_startup: false,
            main_window_on_startup: "hidden",
            theme_mode: "dark"
        )

        XCTAssertThrowsError(try store.save(updated)) { error in
            guard case ConfigStoreError.keychainSaveFailed(let reason) = error else {
                return XCTFail("Expected keychainSaveFailed, got \(error)")
            }
            XCTAssertTrue(reason.contains("Anahtar Zinciri reddetti"))
        }

        XCTAssertEqual(passwords.password, "sample-old-secret")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
    }

    func testKeychainReadFailureDuringSaveDoesNotWriteConfigFile() throws {
        let url = configURL()
        let original = legacyConfigJSON(password: "")
        try writeRawConfig(original, to: url)
        let passwords = InMemoryPasswordStore(password: "sample-old-secret")
        passwords.setReadError("Anahtar Zinciri kilitli")
        let store = ConfigStore(configURL: url, passwordStore: passwords)

        XCTAssertThrowsError(try store.save(AppConfig(router_password: "sample-new-secret"))) { error in
            guard case ConfigStoreError.keychainSaveFailed = error else {
                return XCTFail("Expected keychainSaveFailed, got \(error)")
            }
        }

        XCTAssertEqual(passwords.saveCount, 0)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
    }
}
