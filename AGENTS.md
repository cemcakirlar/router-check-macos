# AGENTS.md

Guidance for contributors and coding agents working in the Router Check for macOS repository.

## 1. Project Overview

Router Check is a native macOS menu-bar and desktop dashboard app for monitoring and diagnosing ZTE 4G/5G mobile routers over their local web (`goform`) API. It is written entirely in Swift and SwiftUI, with no Electron, Node.js, or web wrapper.

Main capabilities implemented in the codebase:

- Live cellular signal monitoring: RSRP (dBm) and SINR (dB), signal grades, min/avg/max statistics, receiving-cell ID, EARFCN, and sparkline history (last 50 samples).
- Live download/upload speed, session traffic counters, and monthly data usage and connection duration.
- Network and device information: WAN/LAN IP, netmask, DHCP state, WiFi MAC, connected client count, PPP status with connect/disconnect actions, hardware/software versions, IMEI, MSISDN, and unread SMS count.
- Cell recovery workflow (`CellRecoveryWorkflow`, driven by `RouterStore`): disconnect PPP, verify disconnect, switch bearer to 3G (`Only_WCDMA`), wait for 3G registration, switch to `NETWORK_auto`, wait for 4G/LTE/5G registration, reconnect PPP, verify connection. See [Cell recovery cleanup](#cell-recovery-cleanup) for the cancellation, failure, quit, and retry behavior.
- macOS menu bar extra with a dynamic status label and rich popover (including the app version in its footer), a main dashboard window with a slim right-aligned version footer, and a four-tab settings sheet (`Genel`, `Başlangıç`, `Router`, `Hakkında`) for the appearance theme, polling interval in minutes, auto-refresh at startup, main window visibility at startup, router host, router password, and app version/about information.

### Supported routers and scope

- The client targets ZTE `goform` endpoints (`goform_get_cmd_process`, `goform_set_cmd_process`) over plain HTTP and logs in with `LOGIN_MULTI_USER` as user `admin`, using a Base64-encoded password. Cookies are handled with a shared `HTTPCookieStorage`.
- `ZTEClient.standardCommands` defines the telemetry command list actually requested. There is no per-router-model branching in the client.
- The README names ZTE MF286R, MC801A, and MU5001 as examples. After a successful telemetry fetch, a missing or empty `network_provider` triggers one re-login and refetch even when other public fields are present; see [Session, re-login, and logout](#session-re-login-and-logout).
- Other router vendors and unverified ZTE models are not supported by the current code. Do not claim compatibility beyond what the client code or tests demonstrate.
- This repository contains only this native macOS app. Do not mix changes from unrelated apps or repositories into a work item.

### Cell recovery cleanup

- **Start:** the dashboard header requires confirmation (the menu bar popover has no recovery action). `RouterStore.startCellRecovery()` stops polling, waits for in-flight refresh and login work, and, if not connected, performs one refresh. If that does not connect, the result is `.failed` and no recovery commands are sent.
- **Cancellation:** `abortCellRecovery()` only sets a flag that the workflow checks between steps, so the current request or sleep finishes first. The cancel control exists only in `CellRecoveryBannerView`. Cancelling before the disconnect step sends no recovery or cleanup commands. A cancellation whose cleanup succeeds (or was not needed) returns to `.idle`, which hides the banner.
- **Failure:** a thrown command error or an exhausted verification loop ends the workflow. If cleanup succeeds, the result is a dismissible `.failed` state.
- **Cleanup:** once the disconnect step has been entered, any cancellation or failure calls `CellRecoveryWorkflow.restoreNetwork(using:)`. It always sends `NETWORK_auto` and then a PPP connect, even if the bearer was never changed, and attempts the connect even when the bearer command fails. It does not record or restore the pre-recovery bearer or PPP state. Success only means both commands were accepted; cleanup does not poll to verify registration or the PPP connection. Afterwards `RouterStore` resumes polling or performs one refresh.
- **Cleanup retry:** if either command fails, the state becomes `.cleanupFailed`. It cannot be dismissed and blocks a new recovery. `retryRecoveryCleanup()` repeats the same two commands; success moves to `.completed` and failure stays in `.cleanupFailed`. Settings can be saved in this state, and a later retry targets the currently configured host.
- **Quit:** `AppDelegate.applicationShouldTerminate` uses `RecoveryTerminationGuard` to cancel a normal quit while recovery or a cleanup retry is active (`isRecoveryOperationActive`). It does not run cleanup on quit. Quitting is allowed in `.cleanupFailed`. Recovery state is in memory only. The app installs no signal handler, so forced termination, crashes, and the signals sent by `scripts/stop.sh` are not covered by this guard or by cleanup.

### Session, re-login, and logout

- **Session expiry:** when a refresh fails with `ZTEError.notLoggedIn` (mapped by `ZTEClient.classifyTelemetryResponseError`), `RouterStore` logs in and refetches once.
- **Missing `network_provider`:** after a successful telemetry fetch, if `network_provider` is nil or empty (including whitespace-only) and the user has not explicitly logged out, `RouterStore` logs in once and refetches. Public fields such as `network_type`, `cr_version`, `imei`, `ppp_status`, or unread SMS count can arrive without a session and are not treated as proof of login. If the post-login refetch still has an empty provider, the store surfaces the existing session error (`ZTEError.sessionNotEstablished`) and does not mark the refresh as connected. If that one re-login itself fails, later polls keep the original login error and do not replace it with the session error. Later polls do not repeat that re-login until a non-empty provider arrives or the guard is reset by an explicit login, a logout, or a host/password change.
- **Logout:** the UI requires confirmation. `RouterStore.logout()` invalidates and cancels in-flight refresh and polling before calling the client. `ZTEClient.logout()` sends `LOGOUT` on a best-effort basis and always resets the local session. The store then sets `isLoggedOut`, stops polling, and clears telemetry, history, and errors. While logged out, refresh and polling are blocked and no automatic login happens. The flag is in memory only and the stored password is kept.
- **Resuming after logout:** a successful explicit `login()` clears the flag and resumes polling if it was active before logout. Saving a changed host or password also clears the flag and performs one reconnect refresh, but leaves polling stopped. Other settings changes keep the logged-out state.

## 2. Tech Stack and Requirements

- **Language and toolchain:** Swift 6 (`swift-tools-version: 6.0`), macOS 14.0+ deployment target, Swift Package Manager executable target `RouterCheck` and test target `RouterCheckTests`. No Xcode project file is used.
- **Frameworks:** SwiftUI, Observation (`@Observable`), AppKit (app delegate, window management, appearance, pasteboard), Foundation/`URLSession`, CryptoKit (MD5 for the ZTE `AD` token derivation), Security (Keychain password storage), XCTest (unit tests). No third-party dependencies are declared in `Package.swift`.
- **Build requirements:** macOS 14+, Xcode Command Line Tools or Swift 6+ toolchain. Scripts are bash and use `make`, `git`, `swift`, `plutil`, `codesign`, `ditto`, `shasum`, `xattr`, `open`, `pgrep`, `killall`, and `log` (unified logging), plus `lsregister` from CoreServices for install registration. `gh` (GitHub CLI) is optional and only needed to publish GitHub Releases and to open or manage pull requests.
- **Automated checks:** XCTest unit tests in the `RouterCheckTests` target, run locally with `swift test`. There is no lint/format configuration and no CI workflow.

## 3. Repository Map

```text
.
├── Package.swift                  # SwiftPM manifest: macOS 14+, executable RouterCheck, tests RouterCheckTests
├── Makefile                       # Developer, packaging, install, and release entry points
├── VERSION                        # Current SemVer version string (source of truth for builds)
├── BUILD_NUMBER                   # Current integer build number
├── CHANGELOG.md                   # Keep a Changelog history; normal PRs add entries under "## [Unreleased]"
├── README.md                      # English user-facing documentation
├── LICENSE                        # MIT License
├── Resources/
│   └── AppIcon.icns               # App icon copied into the generated .app bundle
├── scripts/
│   ├── build.sh                   # swift build + .app assembly + plutil Info.plist + verified ad-hoc signing; clean
│   ├── run.sh                     # Stops old instance, optionally builds, launches app or foreground binary
│   ├── stop.sh                    # Terminates running RouterCheck processes
│   ├── package.sh                 # Release build + staging + zip + SHA-256 under dist/
│   ├── install.sh                 # Release build + copy to /Applications or ~/Applications + launch
│   ├── logs.sh                    # Streams unified macOS logs for RouterCheck
│   └── release.sh                 # Version bump, changelog, package, commit, annotated tag, push, GitHub Release
├── .vscode/launch.json            # VS Code Swift launch configurations (Debug/Release)
├── .gitignore                     # Ignores build outputs, dist/, metadata, and local secrets
├── Sources/RouterCheck/
│   ├── RouterCheck.swift          # @main App, Window scene, MenuBarExtra, AppDelegate, Settings command
│   ├── Models/
│   │   ├── AppConfig.swift        # Codable configuration model, ThemeMode/StartupVisibility, JSON file I/O
│   │   ├── RouterData.swift       # Telemetry response model, lossy decoding, computed metric helpers
│   │   └── SignalGrade.swift      # RSRP/SINR grading thresholds and labels (Foundation only)
│   ├── Services/
│   │   ├── CellRecoveryWorkflow.swift # Recovery state machine, cleanup, RouterClient protocols, quit guard
│   │   ├── ConfigStore.swift      # Config load/save, Keychain migration, and config warnings/errors
│   │   ├── FormURLEncoder.swift   # Percent-encoding for ZTE form POST bodies
│   │   ├── KeychainPasswordStore.swift # PasswordStore protocol and Keychain implementation
│   │   ├── ZTEClient.swift        # Actor wrapping ZTE goform HTTP API, login, commands, AD token
│   │   └── WindowManager.swift    # Main window show/hide/close behavior and WindowAccessor bridge
│   ├── ViewModels/
│   │   ├── RouterStore.swift      # @MainActor @Observable app state, polling, auth, PPP, recovery state
│   │   └── SettingsDraft.swift    # Settings tab metadata and draft state, validation, save/cancel logic
│   ├── Utils/
│   │   ├── AppVersion.swift       # Bundled version/build formatting for the popover and main window footers and the About panel
│   │   ├── CopyFeedbackState.swift # Transient copy confirmation state
│   │   ├── ErrorPresentation.swift # User-facing error messages and sanitized technical details
│   │   ├── Formatters.swift       # Speed, byte, duration, placeholder, and menu bar label helpers
│   │   ├── MetricStats.swift      # Shared min/avg/max summaries and gauge percentages
│   │   └── RouterHostValidator.swift # Router host validation and normalization
│   └── Views/
│       ├── DashboardView.swift
│       ├── HeaderView.swift
│       ├── MenuBarPopoverView.swift
│       ├── NetworkInfoCardView.swift
│       ├── SignalCardView.swift
│       ├── SignalGrade+Color.swift # Adaptive light/dark SwiftUI colors for SignalGrade
│       ├── SpeedCardView.swift
│       ├── SystemInfoCardView.swift
│       ├── SettingsSheetView.swift # Settings sheet shell: header, tab selection, error banner, save/cancel footer
│       ├── Settings/
│       │   ├── GeneralSettingsTab.swift # Genel tab: appearance theme picker and polling interval controls
│       │   ├── StartupSettingsTab.swift # Başlangıç tab: startup auto-refresh and main window toggles
│       │   ├── RouterSettingsTab.swift # Router tab: host field with validation/help and password SecureField
│       │   └── AboutSettingsTab.swift # Hakkında tab: app icon, name, AppVersion display, description, MIT license
│       └── Components/
│           ├── CellRecoveryBannerView.swift
│           ├── SignalMeterView.swift
│           └── SparklineView.swift
└── Tests/RouterCheckTests/        # XCTest suites; RecoveryTestSupport.swift holds shared mocks and clocks
```

Key entry points: [Makefile](Makefile), [Package.swift](Package.swift), [VERSION](VERSION), [BUILD_NUMBER](BUILD_NUMBER), [CHANGELOG.md](CHANGELOG.md), [README.md](README.md), and [LICENSE](LICENSE).

Generated outputs are ignored by Git: `.build/`, `build/RouterCheck.app`, `dist/`, `.swiftpm/`, and `DerivedData/`. Never commit build artifacts, archives, checksums, or local config files.

## 4. Build, Run, Package, Install, and Release Commands

All Makefile targets are thin wrappers around `scripts/*.sh`. Use the repository root as the working directory.

| Command | What it actually does |
| --- | --- |
| `make` / `make help` | Prints the target list (default goal). |
| `make build` | Runs `scripts/build.sh --debug`: validates `VERSION` and `BUILD_NUMBER`, runs `swift build -c debug`, assembles `build/RouterCheck.app`, copies `Resources/AppIcon.icns`, generates `Contents/Info.plist` with `plutil`, ad-hoc signs the bundle, and verifies the signature. |
| `make release` | Runs `scripts/build.sh --release`: same as `make build` with `swift build -c release`. |
| `make app` | Depends on `release`; there is no extra step because `build.sh` already assembles the `.app` bundle. |
| `make run` | Runs `scripts/run.sh`: stops any running `RouterCheck`, builds Debug, and opens `build/RouterCheck.app`. |
| `make run-fg` | Runs `scripts/run.sh --foreground`: stops the old instance, builds Debug, and runs the bundle binary in the foreground with console output. |
| `make stop` | Runs `scripts/stop.sh`: sends SIGTERM to processes named `RouterCheck`, then SIGKILL after about 3 seconds if still running. |
| `make package` | Runs `scripts/package.sh`: Release build with version from `VERSION`, stages `Router Check.app` under `.build/staging`, re-signs ad-hoc and verifies the signature, clears quarantine, creates `dist/Router-Check-v<version>-macOS.zip` with `ditto`, and writes `dist/Router-Check-v<version>-macOS.zip.sha256` (`shasum -a 256`). |
| `make install` | Runs `scripts/install.sh --release`: stops the app, builds Release, copies to `/Applications/Router Check.app` (or `~/Applications` if `/Applications` is not writable), replaces any previous installation at that path, re-signs ad-hoc and verifies the signature, clears quarantine, registers with LaunchServices, and launches the app. Side-effectful on the local machine; do not run during normal PR verification. |
| `make logs` | Runs `scripts/logs.sh`: `log stream` filtered to the `RouterCheck` process/image. |
| `make clean` | Runs `scripts/build.sh --clean-only`: deletes `.build/` and `build/` and exits without rebuilding. |
| `make release-dry-run` | Runs `scripts/release.sh [patch] --dry-run` (or uses `VERSION=<x.y.z>` when supplied). Simulates the release without writing any files or changing state: no release-notes file under `.build/`, no `VERSION`/`BUILD_NUMBER`/`CHANGELOG.md` writes, no commit, no tag, no push, and no GitHub action. |
| `make release-patch` / `release-minor` / `release-major` | Runs `scripts/release.sh patch\|minor\|major`. Maintainer/owner only; see Release Rules. |
| `make release-publish VERSION=<x.y.z>` | Runs `scripts/release.sh <x.y.z>` (defaults to `patch` when `VERSION` is omitted). Maintainer/owner only. |

Additional script options not exposed through the Makefile:

- `scripts/build.sh`: `--release`/`-r`, `--debug`/`-d`, `--clean`/`-c`, `--clean-only`, `--version`/`-v <version>` (overrides the `Info.plist` version), `--help`. `--clean-only` always removes `.build/` and `build/` and exits. `--clean` does the same when no `--debug` or `--release` is given; combined with one of them (for example `--release --clean`), it cleans and then builds.
- `scripts/run.sh`: `--release`/`-r`, `--debug`/`-d`, `--foreground`/`-f`, `--no-build`/`-n`, `--help`.
- `scripts/install.sh`: `--release`/`-r`, `--debug`/`-d`, `--user`/`-u` (`~/Applications`), `--no-launch`, `--help`.
- `scripts/package.sh`: `--clean`/`-c` (cleans before the Release build by forwarding `--clean` alongside `--release`), `--version`/`-v <version>`, `--help`.
- `scripts/release.sh`: `patch|minor|major|<X.Y.Z>`, `--dry-run`, `--no-push`, `--skip-build`, `--allow-dirty`, `--reconcile-unreleased`, `--help`. The `RELEASE_BRANCH` environment variable overrides the release branch name (default `main`).

Direct commands:

- `swift build -c debug` and `swift build -c release` compile the executable but do not create `build/RouterCheck.app`, `Info.plist`, or the app icon; use `make build` or `make release` when the bundle matters.
- `swift test` runs the `RouterCheckTests` unit tests. There is no Makefile target for tests.
- `scripts/build.sh` rejects a version that is not in `X.Y.Z` form (an optional suffix is allowed) or a non-integer build number, then generates `Info.plist` with `plutil -create`/`plutil -insert` and checks it with `plutil -lint -s`. The plist has bundle identifier `com.routercheck.macos`, executable `RouterCheck`, display name `Router Check`, minimum system version `14.0`, and `NSAppTransportSecurity` with `NSAllowsArbitraryLoads = true`.
- `scripts/build.sh`, `scripts/package.sh`, and `scripts/install.sh` verify the ad-hoc signature with `codesign --verify --deep --strict` and exit with an error if signing or verification fails.

## 5. Conventions

### Language

- Source comments, documentation, commit messages, and pull request text are in English.
- User-facing UI strings are predominantly Turkish, alongside standard technical abbreviations and units (for example RSRP, SINR, dBm, MIN/AVG/MAX, IP, LAN, DL/UL). Error messages shown to users (such as `ZTEError`, `ConnectionStatus`, and `RecoveryStep` titles) are also Turkish. Existing English and bilingual exceptions in the code:
  - `HeaderView`: the English tagline "Live Diagnostic Dashboard".
  - `SignalGrade`: the English grade labels "Excellent", "Good", "Fair", and "Poor", shown in `SignalCardView` and `MenuBarPopoverView`.
  - `SpeedCardView`: bilingual download and upload labels that append "(Download)" and "(Upload)" to the Turkish words, plus bilingual session labels that pair the Turkish word for session with "DL:" and "UL:".
  - `NetworkInfoCardView`: the English label "Netmask", the label "WiFi MAC", a bilingual connected PPP status that appends "(Connected)" to the Turkish word, and a bilingual WiFi clients label.
  - `MenuBarPopoverView`: a bilingual cell label that appends "(Cell ID)" to the Turkish word, a bilingual quality label that pairs "SNR" with the Turkish word, and the "EARFCN:" prefix.
  - `SystemInfoCardView`: bilingual hardware and software labels that pair the Turkish words with "/ HW" and "/ FW", plus the "DL:" and "UL:" prefixes. The selected network mode is shown as the raw router value.
  - `Formatters`: English-style duration suffixes `h`, `m`, and `s` (for example `1h 02m 03s`) and the "CID" prefix in the menu bar label.
  - Other existing strings of the same kind: "Cell ID:" and bilingual "Cell ID" copy tooltips and accessibility text in `SignalCardView`, "Router IP / Host" in `RouterSettingsTab`, and the version strings from `AppVersion.swift`: the popover and main window footers use `compactDisplay` (for example `v1.1.2 (5)`) with Turkish accessibility labels, the standard About panel uses `applicationVersion` plus `aboutBuildLabel` (`Build 5`), so macOS renders the localized label (for example `Sürüm 1.1.2 (Build 5)` on a Turkish system), and the settings Hakkında tab uses `aboutDisplay` (`Sürüm 1.1.2 (Build 5)`).

  Leave these existing English strings untouched in unrelated tasks.
- All documentation (`README.md`, `AGENTS.md`, `CHANGELOG.md`, and any other docs) must be written in English only. Do not write Turkish or multilingual documentation unless the owner explicitly requests it in that work item. Do not mix languages within a file you touch. If an existing file does not follow the rule, note in the PR that it is an existing file left untouched for a separate task.

### Swift and SwiftUI style

- Match the existing structure and naming: models in `Models/`, networking, persistence, recovery workflow, and window services in `Services/`, app state and business logic in `ViewModels/RouterStore.swift`, formatting in `Utils/Formatters.swift` and other shared helpers in `Utils/`, views in `Views/`, small reusable views in `Views/Components/`, and unit tests in `Tests/RouterCheckTests/`. Keep changes inside this layout unless the task requires otherwise.
- Swift 6 concurrency is enabled by the toolchain version. Keep `RouterStore` isolated to `@MainActor`, keep `ZTEClient` as an `actor`, and keep model types `Sendable` (`Codable` structs/enums). Use `async`/`await` and structured `Task` usage; do not introduce completion-handler networking or block the main actor. Existing `DispatchQueue.main.async` use in the appearance helper is a legacy exception; prefer main-actor isolation in new code.
- Use the Observation framework style already in place: `@Observable` classes, `@Bindable var store: RouterStore` in views, and `@Environment` for SwiftUI actions. Do not introduce `ObservableObject`/`@Published` mixes.
- SwiftUI is the default for UI. Use AppKit only where the app already bridges to it (app delegate, `NSWindow`/`WindowManager`, `NSAppearance`, `NSPasteboard`, app termination). Use SF Symbols as the existing views do; the only bundled asset is `Resources/AppIcon.icns`.
- Prefer small view structs and extracted subviews over very large `body` implementations. Preserve existing design tokens and shared components (`SignalGrade.color`, `SignalMeterView`, `SparklineView`, `Formatters`) instead of duplicating thresholds or formatting logic.
- `RouterData` and `AppConfig` stored properties use snake_case names to match router JSON and config keys, while Swift types and methods use camelCase. Do not rename persisted or decoded keys without a backward-compatible migration.
- Keep the executable target and `Package.swift` minimal. Adding dependencies, targets, or tools is owner-required and requires explicit approval.
- No formatter or linter is configured. Follow the four-space indentation, existing spacing, `public` access style, and nearby code patterns.

### Configuration and preferences

- Non-secret app settings are stored as a pretty-printed, sorted-keys JSON file at `~/Library/Application Support/RouterCheck/config.json` (under the user's Application Support directory, `RouterCheck/config.json`). The directory is created on demand with mode `0700`; saves are atomic (temporary file with mode `0600`, then rename). There is no `UserDefaults`-based settings store.
- `ConfigStore` is the production load/save path and coordinates the JSON file with the Keychain-backed password. `AppConfig.load(from:)` is a file-only helper for legacy callers that silently falls back to defaults and does not touch the Keychain.
- `AppConfig` fields: `router_ip`, `router_password`, `auto_refresh_interval`, `auto_refresh_on_startup`, `main_window_on_startup`, `theme_mode`. `router_password` is held in memory only; it is decoded if present in a legacy file but never encoded. The other five keys are required when decoding.
- Defaults in `AppConfig.init`: private-LAN router host defined in code, empty password, polling interval `1` minute, auto-refresh at startup `true`, main window `"visible"`, theme `"system"`. The polling interval is an integer in **minutes**, clamped to `1...1440` (`AppConfig.sanitizedRefreshIntervalMinutes`); the settings UI offers presets `1, 2, 5, 10, 15, 30`.
- Backward compatibility: stored interval values in `1...1440` are minutes. `ConfigStore.load()` treats a value greater than `1440` as legacy milliseconds, divides it by `60000`, clamps the result to `1...1440`, and writes normalized values back. Preserve this compatibility pattern when touching the config model.
- **Load errors:** a missing config file uses defaults without a warning. An unreadable or malformed file also uses defaults, adds a `configReadFailed` or `malformedConfig` warning, and is left untouched until the user saves settings. A valid persisted host is normalized; an invalid one is kept for correction with an `invalidHost` warning, and `RouterStore` makes no requests until it is fixed. Warnings surface in `RouterStore.configErrorMessage`.
- **Password migration:** when a legacy file contains `router_password`, a non-empty existing Keychain password wins; otherwise a non-empty legacy password is written to the Keychain. The file is then rewritten without that key. If the Keychain read or the migration write fails, the legacy password is used for the session, a warning is added, and the file is not rewritten.
- **Save errors:** `ConfigStore.save(_:)` validates the host and clamps the interval, then updates the Keychain (an empty password deletes the item) before writing the file. Keychain failures throw `keychainSaveFailed`. If the file write fails, it makes a best-effort rollback of the Keychain item and throws `configSaveFailed`. If the Keychain could not be read at load time, saving throws `passwordStateUnknown` unless the user entered a new, non-empty password. A failed save leaves the in-memory config unchanged.
- `theme_mode` supports `"system"`, `"light"`, and `"dark"`; `main_window_on_startup` uses `"visible"` or `"hidden"`. The persisted fields remain strings, exposed through the typed `ThemeMode` and `StartupVisibility` enums via `AppConfig.themeMode` (unknown values read as `.system`) and `AppConfig.startupVisibility` (unknown values read as `.visible`). Keep these string values consistent across `AppConfig`, `RouterStore`, `SettingsDraft`, the settings tabs (`Views/Settings/`), and `WindowManager`.

### Commits

- Use Conventional Commits: `type(scope): summary`, for example `feat(menubar): ...`, `fix(window): ...`, `docs(agents): ...`, `style(menubar): ...`.
- `scripts/release.sh` generates `CHANGELOG.md` from commit subjects since the previous tag. It groups `feat*` under Features, `fix*` under Bug Fixes, `perf*`/`refactor*` under Performance & Refactoring, `chore*`/`docs*`/`build*`/`ci*`/`test*`/`style*` under Maintenance & Tooling, and everything else under Other Changes. It skips subjects starting with `chore(release)` or `chore: release`. Before a real release, reconcile `## [Unreleased]` during an owner-approved release and either remove it or pass `--reconcile-unreleased` (see Release Rules).
- **Changelog maintenance:** every notable merged PR/change must update `CHANGELOG.md` under `## [Unreleased]`, using Keep a Changelog categories consistent with the `scripts/release.sh` grouping (Features, Bug Fixes, Performance & Refactoring, Maintenance & Tooling, Other Changes). Normal PRs must not bump `VERSION` or `BUILD_NUMBER`, add a `## [vX.Y.Z]` release heading, create or push tags, or run release commands.
- Keep the release commit subject format `chore(release): vX.Y.Z` so future releases skip it correctly.
- Make focused commits with clear subjects; do not mix unrelated changes in one branch or PR.

## 6. Security Guardrails

### Router credentials and configuration

- The router password is stored in the macOS Keychain as a generic password item (service `com.routercheck.macos`, account `router-password`) through `KeychainPasswordStore`, and `AppConfig` never encodes it to `config.json`. A legacy `config.json` can still contain a plaintext password until migration succeeds. The settings UI uses `SecureField`, which only masks input on screen.
- Never commit `config.json` or any file containing real router settings. Never paste router passwords, config contents, cookies, session tokens, or `AD` token material into issues, pull requests, chat, logs, screenshots, or test fixtures.
- Do not add default credentials or real user-specific hosts. Keep the existing empty default password behavior.
- Router telemetry includes private data such as IMEI, MSISDN, WAN/LAN IP and MAC addresses, cell ID, and provider details. Treat all of it as private user data: scrub screenshots and logs before attaching them to a PR, and never add captured real responses as fixtures.
- Do not add analytics, telemetry, crash reporting, or external network endpoints. The app's only network target is the user-configured router host.

### Local-network scope

- `ZTEClient` communicates only with the user-configured host via plain HTTP (`http://<host>/goform...`) on the local network, with 5-second request/resource timeouts and a shared `HTTPCookieStorage` cookie jar. Keep this scope; do not scan or probe other machines, contact cloud services, or add router-side endpoints beyond what is needed for the task.
- Login sends the password Base64-encoded in a form POST to the router (`LOGIN_MULTI_USER`, user `admin`). That is protocol encoding, not encryption or a secret-storage mechanism. MD5 is used only to derive the ZTE `AD` token from router-provided values; do not reuse it for credential storage.
- `RouterHostValidator.normalize(_:)` validates the router host before it is saved and before every request URL is built (`http://\(validatedHost)/goform...`). It accepts IPv4 addresses, ASCII hostnames, and IPv6 addresses (normalized to bracketed form), each with an optional port in `1...65535`. It trims surrounding whitespace and one trailing slash, lowercases hostnames and IPv6 addresses, and rejects schemes, paths, queries, fragments, userinfo, backslashes, and embedded whitespace or control characters. It checks syntax only and does not restrict hosts to private address ranges. `updateHost` normalizes the value and, when it changes, clears cookies for the old host and resets the session; an invalid value is retained there but rejected when a request is built. If you touch host handling, keep URL construction validated and avoid unintended scheme/path injection.

### ATS, entitlements, and signing

- `scripts/build.sh` generates an `Info.plist` with `NSAppTransportSecurity` -> `NSAllowsArbitraryLoads = true` because ZTE routers serve plain HTTP. Treat this as an intentional, owner-approved setting for local router communication. Do not remove, weaken, or broaden ATS, and do not add new security exceptions in a normal PR without explicit owner approval.
- The build uses ad-hoc code signing (`codesign --force --deep --sign -`) followed by `codesign --verify --deep --strict`; signing or verification failures abort the script. There is no Developer ID identity, notarization, entitlements file, hardened runtime configuration, or App Sandbox setup in this repository. Do not modify signing identities, certificates, provisioning profiles, keychains, or notarization; do not introduce entitlements or sandbox changes without explicit owner approval.
- Never disable or weaken Gatekeeper/quarantine handling beyond what the existing scripts already do, and never run signing or security-related commands that alter the user's keychain or identities.

### Secrets in Git and GitHub

- Never commit secrets, tokens, API keys, passwords, private network details, or personal identifiers. `.gitignore` covers `.env`, `.env.*`, `*.secret`, `*.key`, and `.netrc`, but that is not a substitute for review.
- If a secret is accidentally exposed, stop and report it to the maintainer; do not rewrite shared history, force-push, or delete tags on your own.

## 7. Testing and Verification

### What exists today

- `Package.swift` defines the `RouterCheckTests` test target alongside the `RouterCheck` executable target. The XCTest suites live in `Tests/RouterCheckTests/` and run with `swift test`. They use injected test doubles (a mock `RouterClient`, stub `URLProtocol` classes, an in-memory `PasswordStore`, and temporary config files) and do not need a real router or the real Keychain.
- There is no linter, formatter check, or CI workflow (no `.github/workflows` directory).
- When reporting results, state honestly which checks ran. Never write that tests or checks passed unless they actually ran.

### Expected evidence per change

- **Code changes:** run `swift test` and report the result; run `make build` (Debug) or `make release` (Release) and confirm success; run `git diff --check` for whitespace errors. Example compile-only check: `swift build -c debug`. Do not run `make install`, `make package`, or any release target as part of normal PR checks unless the work item specifically requires it.
- **Script changes:** run `bash -n scripts/<script>.sh` (or all scripts) for syntax, and exercise the script with `--help` or in a disposable working tree where safe. Do not invoke release or install paths against the real project state just to test.
- **UI or behavior changes:** build and launch the app with `make run` or `make run-fg`, then verify the affected screens and flows manually. End-to-end verification requires a reachable ZTE router on the local network and valid credentials; use local-only values and never attach them to a PR. If no router is available, record the limitation as `not run — no router available`.
- **Documentation changes:** verify every relative link, command, path, and flag against the actual repository files. QA is generally not required for docs-only changes; reviewer inspection plus command/link checks is the expected evidence.
- **Privacy:** before attaching screenshots or logs, remove or mask credentials, router host addresses, WAN/LAN IPs, MAC addresses, IMEI, MSISDN, cell ID, and any other personal data.

Every PR must list each command run with its result. Any check not run must be written as `not run — <reason>`.

## 8. GitHub Workflow

- **Branching:** never commit or push directly to `main`. One work item uses one branch named `task/<slug>` created from an up-to-date `main` (`git fetch origin`, then branch from `origin/main`), and one pull request against `main`.
- **Keep branches clean:** one active uncommitted work item at a time. Do not mix unrelated tasks in a branch or PR. Do not force-push `main` or shared branches; update your own task branch with normal commits, and only use `--force-with-lease` on your own branch if allowed and nobody else has commits on it.
- **Pull request body:** include these sections:
  - **Goal:** what problem the change solves.
  - **Changes:** files and areas touched.
  - **Risk:** `Risk: routine` or `Risk: owner-required`, with the touched areas.
  - **Evidence:** every command run with its result; every unrun check as `not run — <reason>`; manual verification notes; screenshots for UI changes when visual access exists and data is scrubbed.
  - **Risks / follow-ups:** known limitations or separate follow-up items.
- Open the PR as a draft while work is incomplete or required checks have not run. Do not mark it ready while required checks are unrun unless the maintainer explicitly waives them for lightweight work.

### Review and QA expectations

- Reviewers read the diff, verify commands and links, check security and privacy guardrails, and report findings in one numbered list, each naming the commit it applies to.
- The contributor answers each finding as `fixed (<commit>)` or `not fixed (<reason>)`; fixes are new commits on the same branch, not a new PR. The reviewer marks each item closed or open. Do not push to another contributor's branch unless the maintainer explicitly hands it over.
- QA is required when visible UI, layout, copy, or user-visible behavior changes and a visual surface is available; it is not required for docs-only changes, tests, scripts, or behavior-preserving refactors where reviewer reading plus command evidence is sufficient. State the reason in the work item/PR when QA is not required.
- Reproducible correctness, data-loss, recovery, or misleading-error findings are fixed in the same PR and verified by the reviewer; optional style nits become separate issues.

### CI policy (manual only)

- No CI workflow exists. Never add, modify, or trigger CI on your own.
- If the owner requests CI, it must use `workflow_dispatch` only (no `push` or `pull_request` automatic triggers), and CI/tooling changes are owner-required. Local commands remain the primary evidence.

### Risk-based merge policy

- `Risk: routine` changes (ordinary small fixes, UI copy/styles, tests, internal docs that do not change repository rules, behavior-preserving refactors within the existing architecture) may be merged by the maintainer once required checks/evidence pass, review is closed with no open findings, QA passes when required, and the branch is current.
- `Risk: owner-required` changes always wait for the owner's explicit approval per PR or a recorded batch delegation. This includes repository rules such as this `AGENTS.md`, CI workflows, signing/entitlements/ATS/security/privacy changes, dependencies and major upgrades, deployment or release tooling, breaking or broad API/contract/architecture changes, schema/data changes, failed or unrun required checks, failed QA, open findings, conflicts, and unclear cases. When in doubt, classify as `owner-required`.
- Only the maintainer/owner merges PRs. Contributors never merge their own PRs.
- **Release and tag gate:** no release (`make release-patch`, `make release-minor`, `make release-major`, `make release-publish`, `make release-dry-run`, or any direct `scripts/release.sh` run), no `VERSION`/`BUILD_NUMBER` bump, no local or remote Git tag, and no GitHub Release may be created unless the owner explicitly instructs that release. Approval of an ordinary PR or normal work never implies release or tag approval.

## 9. Release Rules

- **Explicit owner instruction required:** no release (no `make release-patch`, `make release-minor`, `make release-major`, `make release-publish`, `make release-dry-run`, or any direct `scripts/release.sh` run), no `VERSION`/`BUILD_NUMBER` bump, no local or remote Git tag, and no GitHub Release may be created unless the owner explicitly instructs that release. Approval of an ordinary PR or normal work never implies release or tag approval.
- **Changelog maintenance in normal PRs:** every notable merged PR/change must update `CHANGELOG.md` under `## [Unreleased]` using Keep a Changelog categories consistent with the `scripts/release.sh` grouping. Normal PRs must not bump `VERSION`/`BUILD_NUMBER`, add a `## [vX.Y.Z]` release heading, create tags, or run release commands.
- The project follows Semantic Versioning (`MAJOR.MINOR.PATCH`). `VERSION` holds the version string and `BUILD_NUMBER` holds an incrementing integer build number; `scripts/release.sh` is the only writer for both. Do not edit them by hand in normal PRs.
- Releases are created with `make release-patch`, `make release-minor`, `make release-major`, or `make release-publish VERSION=<x.y.z>`, which call `scripts/release.sh`. Only the owner/maintainer runs release commands, only when the owner explicitly instructs that release, from `main` after the release PR is merged. The script also refuses to run unless the current branch matches `RELEASE_BRANCH` (default `main`); this branch guard applies to dry runs too.
- Actual `scripts/release.sh` behavior:
  1. Preflight: requires `git`, `swift`, `ditto`, and `shasum`; warns if `gh` is missing; refuses a dirty worktree unless `--dry-run` or `--allow-dirty` is passed; fails unless the current branch equals `${RELEASE_BRANCH:-main}`; for real push releases requires an `origin` remote and fails before any writes if the remote tag lookup (`git ls-remote`) fails; fails if the target local tag already exists, and for a real push release also if that tag exists on `origin`; for real releases fails while `CHANGELOG.md` contains `## [Unreleased]` unless `--reconcile-unreleased` is passed.
  2. Computes the new version from `VERSION`/`BUILD_NUMBER` (SemVer bump or explicit version) and increments `BUILD_NUMBER`.
  3. Parses Conventional Commit subjects since the previous tag and builds release notes in memory. In non-dry-run it writes `.build/release-notes-v<version>.md` and prepends a new `## [v<version>]` section to `CHANGELOG.md` unless that version already exists; with `--reconcile-unreleased` it removes the existing `## [Unreleased]` block before prepending so no duplicate or stale section remains. `--dry-run` writes no release-notes file and makes no changelog change.
  4. Updates `VERSION` and `BUILD_NUMBER` (skipped in `--dry-run`).
  5. Runs `scripts/package.sh --version <version>` unless `--skip-build` or `--dry-run`.
  6. Stages `VERSION`, `BUILD_NUMBER`, and `CHANGELOG.md`, runs `git commit -m "chore(release): vX.Y.Z"` (a failed commit aborts before tag creation), refuses an existing tag, creates an annotated tag `vX.Y.Z`, and verifies that the tag points at the release commit.
  7. Unless `--no-push` or `--dry-run`: pushes the current branch and the tag normally (never force-pushes tags and never deletes/recreates existing tags); if `gh` is available and at least one asset under `dist/` exists, creates or updates the GitHub Release `Router Check vX.Y.Z` with `gh`, attaching only the present assets (zip and/or `.sha256`); if no assets exist, it skips GitHub Release creation/attachment cleanly with a message. Without a remote or with `--no-push`, it prints manual push/release commands.
- **Release handoff / Unreleased reconciliation (owner-approved step):** before a real release, the release operator reviews the `CHANGELOG.md` `## [Unreleased]` entries against the generated release notes and reconciles stale or duplicate entries under owner approval. Either remove the reconciled `## [Unreleased]` section before running the Make target, or pass `--reconcile-unreleased` to `scripts/release.sh` to confirm that owner-approved reconciliation; the script then removes the Unreleased block before prepending `## [vX.Y.Z]`. If `## [Unreleased]` is still present and `--reconcile-unreleased` is not passed, a real release fails before writing files. Normal PRs leave `## [Unreleased]` in place, and `--dry-run` never writes or removes anything.
- Policy: never force-push `main`; the release script never deletes, recreates, overwrites, or force-pushes tags. Do not run release commands except as an explicit owner/maintainer release action with owner instruction. If a release step fails or a tag needs correction, stop and let the owner decide.
- Release artifacts under `dist/` and `.build/` are gitignored and must never be committed. The current release uses ad-hoc signing, so published builds may trigger Gatekeeper warnings; do not change signing or notarization as part of a release fix without owner approval.

## 10. Known Pitfalls and Current Gaps

Only verified facts from the repository:

- **No lint or CI.** Unit tests run only locally with `swift test`, and there is no `.github/` directory. PR evidence must rely on local test and build commands and manual verification.
- **No Xcode project.** `swift build` only compiles the binary; the `.app` bundle and `Info.plist` (via `plutil`) are assembled by `scripts/build.sh`, and signing is ad-hoc with `codesign --verify --deep --strict` verification that fails the build on error. Gatekeeper warnings on first launch are expected; the README documents the `xattr -cr` workaround for both install locations.
- **ATS and sandbox posture:** generated `Info.plist` enables `NSAllowsArbitraryLoads` for plain-HTTP local router access, and there is no App Sandbox or entitlements file. Do not change either silently.
- **Credential storage:** the router password is Keychain-backed, but `~/Library/Application Support/RouterCheck/config.json` from an older version can still hold a plaintext password if migration has not succeeded. Treat that file as secret and treat displayed telemetry (IMEI, MSISDN, IPs, MACs, cell ID) as private data.
- **`--clean` depends on its companions:** `make clean` (`--clean-only`) and a bare `scripts/build.sh --clean` only remove `.build/` and `build/`. Passing `--debug` or `--release` together with `--clean` cleans and then rebuilds.
- **`make install` modifies the local machine:** it terminates any running `RouterCheck` process, removes and replaces `/Applications/Router Check.app` (or `~/Applications/Router Check.app`), clears quarantine attributes, and launches the app. `make package` writes `dist/` archives and `.build/staging`. Avoid both in routine PR checks.
- **Release script guards:** `scripts/release.sh` refuses non-release branches, refuses existing local/remote target tags, aborts if the release commit or tag verification fails, pushes tags without `--force`, and skips GitHub Release creation/attachment when no release assets exist. Release targets are owner/maintainer-only and require explicit owner instruction for each release.
- **Changelog reconciliation:** `scripts/release.sh` generates a new `## [vX.Y.Z]` section from commit subjects and does not synthesize `## [Unreleased]`. A real release fails while `## [Unreleased]` exists unless `--reconcile-unreleased` is passed after owner-approved reconciliation; without that flag the release operator must remove/reconcile the section first. With the flag, the script removes the Unreleased block before prepending the new section so duplicate or stale entries are not left behind. `--dry-run` writes nothing.
- **Host and auth behavior:** `ZTEClient` sends plain HTTP requests to `http://<host>/goform...` with no TLS; login uses a hardcoded `admin` username and Base64-encoded password. After a successful telemetry fetch, `RouterStore` re-authenticates once when `network_provider` is missing or empty, even if other public fields are present, with a guard against repeated re-login. Public fields are not proof of login. A still-empty provider after a successful login surfaces the session error path. If that one re-login fails, later polls keep the original login error. Preserve these behaviors unless the task explicitly changes them.
- **Config compatibility:** `AppConfig` decodes a fixed set of snake_case keys; adding non-optional fields or changing interval units can break existing user configs or misread legacy values. A decoding failure makes `ConfigStore` fall back to defaults with a warning. Update the load/migration path in `ConfigStore` (and the legacy `AppConfig.load(from:)` helper) carefully and keep defaults safe.
- **Recovery cleanup is best-effort:** cleanup sends `NETWORK_auto` and a PPP connect without verifying the resulting connection, and the quit guard covers only normal termination. Do not describe it as guaranteed restoration.
