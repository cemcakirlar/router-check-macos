# AGENTS.md

Guidance for contributors and coding agents working in the Router Check for macOS repository.

## 1. Project Overview

Router Check is a native macOS menu-bar and desktop dashboard app for monitoring and diagnosing ZTE 4G/5G mobile routers over their local web (`goform`) API. It is written entirely in Swift and SwiftUI, with no Electron, Node.js, or web wrapper.

Main capabilities implemented in the codebase:

- Live cellular signal monitoring: RSRP (dBm) and SINR (dB), signal grades, min/avg/max statistics, receiving-cell ID, EARFCN, and sparkline history (last 50 samples).
- Live download/upload speed, session traffic counters, and monthly data usage and connection duration.
- Network and device information: WAN/LAN IP, netmask, DHCP state, WiFi MAC, connected client count, PPP status with connect/disconnect actions, hardware/software versions, IMEI, MSISDN, and unread SMS count.
- Cell recovery workflow: disconnect PPP, verify disconnect, switch bearer to 3G (`Only_WCDMA`), wait for 3G registration, switch to `NETWORK_auto`, wait for 4G/LTE/5G registration, reconnect PPP, verify connection. Cancellation restores `NETWORK_auto` and reconnects if the bearer was changed.
- macOS menu bar extra with a dynamic status label and rich popover, a main dashboard window, and a settings sheet (router host, router password, polling interval in minutes, auto-refresh at startup, main window visibility at startup, appearance theme).

### Supported routers and scope

- The client targets ZTE `goform` endpoints (`goform_get_cmd_process`, `goform_set_cmd_process`) over plain HTTP and logs in with `LOGIN_MULTI_USER` as user `admin`, using a Base64-encoded password. Cookies are handled with a shared `HTTPCookieStorage`.
- `ZTEClient.standardCommands` defines the telemetry command list actually requested. There is no per-router-model branching in the client.
- The README names ZTE MF286R, MC801A, and MU5001 as examples. A code comment in `RouterStore` notes an empty `network_provider` as an example case on MF286R that triggers a re-login and refetch.
- Other router vendors and unverified ZTE models are not supported by the current code. Do not claim compatibility beyond what the client code or tests demonstrate.
- This repository contains only this native macOS app. Do not mix changes from unrelated apps or repositories into a work item.

## 2. Tech Stack and Requirements

- **Language and toolchain:** Swift 6 (`swift-tools-version: 6.0`), macOS 14.0+ deployment target, Swift Package Manager executable target. No Xcode project file is used.
- **Frameworks:** SwiftUI, Observation (`@Observable`), AppKit (app delegate, window management, appearance, pasteboard), Foundation/`URLSession`, CryptoKit (MD5 for the ZTE `AD` token derivation). No third-party dependencies are declared in `Package.swift`.
- **Build requirements:** macOS 14+, Xcode Command Line Tools or Swift 6+ toolchain. Scripts are bash and use `make`, `git`, `swift`, `codesign`, `ditto`, `shasum`, `xattr`, `open`, `pgrep`, `killall`, and `log` (unified logging), plus `lsregister` from CoreServices for install registration. `gh` (GitHub CLI) is optional and only needed to publish GitHub Releases and to open or manage pull requests.
- **Automated checks:** none exist today. There is no test target, no lint/format configuration, and no CI workflow.

## 3. Repository Map

```text
.
├── Package.swift                  # SwiftPM manifest: macOS 14+, executable target RouterCheck
├── Makefile                       # Developer, packaging, install, and release entry points
├── VERSION                        # Current SemVer version string (source of truth for builds)
├── BUILD_NUMBER                   # Current integer build number
├── CHANGELOG.md                   # Keep a Changelog history; normal PRs add entries under "## [Unreleased]"
├── README.md                      # English user-facing documentation
├── LICENSE                        # MIT License
├── Resources/
│   └── AppIcon.icns               # App icon copied into the generated .app bundle
├── scripts/
│   ├── build.sh                   # swift build + .app assembly + generated Info.plist + ad-hoc signing
│   ├── run.sh                     # Stops old instance, optionally builds, launches app or foreground binary
│   ├── stop.sh                    # Terminates running RouterCheck processes
│   ├── package.sh                 # Release build + staging + zip + SHA-256 under dist/
│   ├── install.sh                 # Release build + copy to /Applications or ~/Applications + launch
│   ├── logs.sh                    # Streams unified macOS logs for RouterCheck
│   └── release.sh                 # Version bump, changelog, package, commit, annotated tag, push, GitHub Release
├── .vscode/launch.json            # VS Code Swift launch configurations (Debug/Release)
├── .gitignore                     # Ignores build outputs, dist/, metadata, and local secrets
└── Sources/RouterCheck/
    ├── RouterCheck.swift          # @main App, Window scene, MenuBarExtra, AppDelegate
    ├── Models/
    │   ├── AppConfig.swift        # Codable configuration model and JSON persistence
    │   ├── RouterData.swift       # Telemetry response model and computed metric helpers
    │   └── SignalGrade.swift      # RSRP/SINR grading thresholds and colors
    ├── Services/
    │   ├── ZTEClient.swift        # Actor wrapping ZTE goform HTTP API, login, commands, AD token
    │   └── WindowManager.swift    # Main window show/hide/close behavior and WindowAccessor bridge
    ├── ViewModels/
    │   └── RouterStore.swift      # @MainActor @Observable app state, polling, auth, PPP, cell recovery
    ├── Utils/
    │   └── Formatters.swift       # Speed, byte, and duration formatting helpers
    └── Views/
        ├── DashboardView.swift
        ├── HeaderView.swift
        ├── MenuBarPopoverView.swift
        ├── NetworkInfoCardView.swift
        ├── SignalCardView.swift
        ├── SpeedCardView.swift
        ├── SystemInfoCardView.swift
        ├── SettingsSheetView.swift
        └── Components/
            ├── CellRecoveryBannerView.swift
            ├── SignalMeterView.swift
            └── SparklineView.swift
```

Key entry points: [Makefile](Makefile), [Package.swift](Package.swift), [VERSION](VERSION), [BUILD_NUMBER](BUILD_NUMBER), [CHANGELOG.md](CHANGELOG.md), [README.md](README.md), and [LICENSE](LICENSE).

Generated outputs are ignored by Git: `.build/`, `build/RouterCheck.app`, `dist/`, `.swiftpm/`, and `DerivedData/`. Never commit build artifacts, archives, checksums, or local config files.

## 4. Build, Run, Package, Install, and Release Commands

All Makefile targets are thin wrappers around `scripts/*.sh`. Use the repository root as the working directory.

| Command | What it actually does |
| --- | --- |
| `make` / `make help` | Prints the target list (default goal). |
| `make build` | Runs `scripts/build.sh --debug`: `swift build -c debug`, assembles `build/RouterCheck.app`, copies `Resources/AppIcon.icns`, writes `Contents/Info.plist` from `VERSION` and `BUILD_NUMBER`, and ad-hoc signs the bundle. |
| `make release` | Runs `scripts/build.sh --release`: same as `make build` with `swift build -c release`. |
| `make app` | Depends on `release`; there is no extra step because `build.sh` already assembles the `.app` bundle. |
| `make run` | Runs `scripts/run.sh`: stops any running `RouterCheck`, builds Debug, and opens `build/RouterCheck.app`. |
| `make run-fg` | Runs `scripts/run.sh --foreground`: stops the old instance, builds Debug, and runs the bundle binary in the foreground with console output. |
| `make stop` | Runs `scripts/stop.sh`: sends SIGTERM to processes named `RouterCheck`, then SIGKILL after about 3 seconds if still running. |
| `make package` | Runs `scripts/package.sh`: Release build with version from `VERSION`, stages `Router Check.app` under `.build/staging`, re-signs ad-hoc, clears quarantine, creates `dist/Router-Check-v<version>-macOS.zip` with `ditto`, and writes `dist/Router-Check-v<version>-macOS.zip.sha256` (`shasum -a 256`). |
| `make install` | Runs `scripts/install.sh --release`: stops the app, builds Release, copies to `/Applications/Router Check.app` (or `~/Applications` if `/Applications` is not writable), replaces any previous installation, re-signs ad-hoc, clears quarantine, registers with LaunchServices, and launches the app. Side-effectful on the local machine; do not run during normal PR verification. |
| `make logs` | Runs `scripts/logs.sh`: `log stream` filtered to the `RouterCheck` process/image. |
| `make clean` | Runs `scripts/build.sh --clean`. Note: the script deletes `.build/` and `build/` and then continues to build and assemble a Debug bundle. There is no clean-only Make target. |
| `make release-dry-run` | Runs `scripts/release.sh [patch] --dry-run` (or uses `VERSION=<x.y.z>` when supplied). Simulates the release without writing any files or changing state: no release-notes file under `.build/`, no `VERSION`/`BUILD_NUMBER`/`CHANGELOG.md` writes, no commit, no tag, no push, and no GitHub action. |
| `make release-patch` / `release-minor` / `release-major` | Runs `scripts/release.sh patch|minor|major`. Maintainer/owner only; see Release Rules. |
| `make release-publish VERSION=<x.y.z>` | Runs `scripts/release.sh <x.y.z>` (defaults to `patch` when `VERSION` is omitted). Maintainer/owner only. |

Additional script options not exposed through the Makefile:

- `scripts/build.sh`: `--release`/`-r`, `--debug`/`-d`, `--clean`/`-c`, `--version`/`-v <version>` (overrides the `Info.plist` version), `--help`.
- `scripts/run.sh`: `--release`/`-r`, `--debug`/`-d`, `--foreground`/`-f`, `--no-build`/`-n`, `--help`.
- `scripts/install.sh`: `--release`/`-r`, `--debug`/`-d`, `--user`/`-u` (`~/Applications`), `--no-launch`, `--help`.
- `scripts/package.sh`: `--clean`/`-c`, `--version`/`-v <version>`, `--help`.
- `scripts/release.sh`: `patch|minor|major|<X.Y.Z>`, `--dry-run`, `--no-push`, `--skip-build`, `--allow-dirty`, `--reconcile-unreleased`, `--help`. The `RELEASE_BRANCH` environment variable overrides the release branch name (default `main`).

Direct commands:

- `swift build -c debug` and `swift build -c release` compile the executable but do not create `build/RouterCheck.app`, `Info.plist`, or the app icon; use `make build` or `make release` when the bundle matters.
- `swift test` is not available because the package has no test target.
- `scripts/build.sh` generates `Info.plist` with bundle identifier `com.routercheck.macos`, executable `RouterCheck`, display name `Router Check`, minimum system version `14.0`, and `NSAppTransportSecurity` with `NSAllowsArbitraryLoads = true`.

## 5. Conventions

### Language

- Source comments, documentation, commit messages, and pull request text are in English.
- User-facing UI strings are predominantly Turkish, alongside standard technical abbreviations and units (for example RSRP, SINR, dBm, MIN/AVG/MAX, IP, LAN, DL/UL). Error messages shown to users (such as `ZTEError`, `ConnectionStatus`, and `RecoveryStep` titles) are also Turkish. Existing exceptions in the code: `HeaderView` displays the English tagline "Live Diagnostic Dashboard", and `SignalGrade` defines the English grade labels "Excellent", "Good", "Fair", and "Poor" that appear in `SignalCardView` and `MenuBarPopoverView`. Leave these existing English strings untouched in unrelated tasks.
- All documentation (`README.md`, `AGENTS.md`, `CHANGELOG.md`, and any other docs) must be written in English only. Do not write Turkish or multilingual documentation unless the owner explicitly requests it in that work item. Do not mix languages within a file you touch. If an existing file does not follow the rule, note in the PR that it is an existing file left untouched for a separate task.

### Swift and SwiftUI style

- Match the existing structure and naming: models in `Models/`, networking/window services in `Services/`, app state and business logic in `ViewModels/RouterStore.swift`, formatting in `Utils/Formatters.swift`, views in `Views/`, and small reusable views in `Views/Components/`. Keep changes inside this layout unless the task requires otherwise.
- Swift 6 concurrency is enabled by the toolchain version. Keep `RouterStore` isolated to `@MainActor`, keep `ZTEClient` as an `actor`, and keep model types `Sendable` (`Codable` structs/enums). Use `async`/`await` and structured `Task` usage; do not introduce completion-handler networking or block the main actor. Existing `DispatchQueue.main.async` use in the appearance helper is a legacy exception; prefer main-actor isolation in new code.
- Use the Observation framework style already in place: `@Observable` classes, `@Bindable var store: RouterStore` in views, and `@Environment` for SwiftUI actions. Do not introduce `ObservableObject`/`@Published` mixes.
- SwiftUI is the default for UI. Use AppKit only where the app already bridges to it (app delegate, `NSWindow`/`WindowManager`, `NSAppearance`, `NSPasteboard`, app termination). Use SF Symbols as the existing views do; the only bundled asset is `Resources/AppIcon.icns`.
- Prefer small view structs and extracted subviews over very large `body` implementations. Preserve existing design tokens and shared components (`SignalGrade.color`, `SignalMeterView`, `SparklineView`, `Formatters`) instead of duplicating thresholds or formatting logic.
- `RouterData` and `AppConfig` stored properties use snake_case names to match router JSON and config keys, while Swift types and methods use camelCase. Do not rename persisted or decoded keys without a backward-compatible migration.
- Keep the executable target and `Package.swift` minimal. Adding dependencies, targets, or tools is owner-required and requires explicit approval.
- No formatter or linter is configured. Follow the four-space indentation, existing spacing, `public` access style, and nearby code patterns.

### Configuration and preferences

- App settings are stored as a pretty-printed, sorted-keys JSON file at `~/Library/Application Support/RouterCheck/config.json` (under the user's Application Support directory, `RouterCheck/config.json`). The directory is created on demand; saves are atomic. There is no `UserDefaults`-based settings store.
- `AppConfig` fields: `router_ip`, `router_password`, `auto_refresh_interval`, `auto_refresh_on_startup`, `main_window_on_startup`, `theme_mode`.
- Defaults in `AppConfig.init`: private-LAN router host defined in code, empty password, polling interval `1` minute, auto-refresh at startup `true`, main window `"visible"`, theme `"system"`. The polling interval is an integer in **minutes**, clamped to at least `1`; settings UI allows `1...1440` minutes with presets `1, 2, 5, 10, 15, 30`.
- Backward compatibility: `AppConfig.load()` migrates legacy millisecond interval values greater than `60` by dividing by `60000` and saving the config again. Preserve this compatibility pattern when touching the config model; missing or malformed config files fall back to defaults.
- `theme_mode` supports `"system"`, `"light"`, and `"dark"`; `main_window_on_startup` uses `"visible"` or `"hidden"`. Keep these string values consistent across `AppConfig`, `RouterStore`, `SettingsSheetView`, and `WindowManager`.

### Commits

- Use Conventional Commits: `type(scope): summary`, for example `feat(menubar): ...`, `fix(window): ...`, `docs(agents): ...`, `style(menubar): ...`.
- `scripts/release.sh` generates `CHANGELOG.md` from commit subjects since the previous tag. It groups `feat*` under Features, `fix*` under Bug Fixes, `perf*`/`refactor*` under Performance & Refactoring, `chore*`/`docs*`/`build*`/`ci*`/`test*`/`style*` under Maintenance & Tooling, and everything else under Other Changes. It skips subjects starting with `chore(release)` or `chore: release`. Before a real release, reconcile `## [Unreleased]` during an owner-approved release and either remove it or pass `--reconcile-unreleased` (see Release Rules).
- **Changelog maintenance:** every notable merged PR/change must update `CHANGELOG.md` under `## [Unreleased]`, using Keep a Changelog categories consistent with the `scripts/release.sh` grouping (Features, Bug Fixes, Performance & Refactoring, Maintenance & Tooling, Other Changes). Normal PRs must not bump `VERSION` or `BUILD_NUMBER`, add a `## [vX.Y.Z]` release heading, create or push tags, or run release commands.
- Keep the release commit subject format `chore(release): vX.Y.Z` so future releases skip it correctly.
- Make focused commits with clear subjects; do not mix unrelated changes in one branch or PR.

## 6. Security Guardrails

### Router credentials and configuration

- The router password is stored in plaintext in the user's `~/Library/Application Support/RouterCheck/config.json`. It is not stored in Keychain and is not encrypted at rest. The settings UI uses `SecureField`, which only masks input on screen.
- Never commit `config.json` or any file containing real router settings. Never paste router passwords, config contents, cookies, session tokens, or `AD` token material into issues, pull requests, chat, logs, screenshots, or test fixtures.
- Do not add default credentials or real user-specific hosts. Keep the existing empty default password behavior.
- Router telemetry includes private data such as IMEI, MSISDN, WAN/LAN IP and MAC addresses, cell ID, and provider details. Treat all of it as private user data: scrub screenshots and logs before attaching them to a PR, and never add captured real responses as fixtures.
- Do not add analytics, telemetry, crash reporting, or external network endpoints. The app's only network target is the user-configured router host.

### Local-network scope

- `ZTEClient` communicates only with the user-configured host via plain HTTP (`http://<host>/goform...`) on the local network, with 5-second request/resource timeouts and a shared `HTTPCookieStorage` cookie jar. Keep this scope; do not scan or probe other machines, contact cloud services, or add router-side endpoints beyond what is needed for the task.
- Login sends the password Base64-encoded in a form POST to the router (`LOGIN_MULTI_USER`, user `admin`). That is protocol encoding, not encryption or a secret-storage mechanism. MD5 is used only to derive the ZTE `AD` token from router-provided values; do not reuse it for credential storage.
- The router host string is interpolated directly into request URLs (`http://\(host)/goform...`); `updateHost` only trims whitespace and resets the session when the value changes. If you touch host handling, keep URL construction validated and avoid unintended scheme/path injection.

### ATS, entitlements, and signing

- `scripts/build.sh` generates an `Info.plist` with `NSAppTransportSecurity` -> `NSAllowsArbitraryLoads = true` because ZTE routers serve plain HTTP. Treat this as an intentional, owner-approved setting for local router communication. Do not remove, weaken, or broaden ATS, and do not add new security exceptions in a normal PR without explicit owner approval.
- The build uses ad-hoc code signing (`codesign --force --deep --sign -`) and suppresses signing failures (`|| true`). There is no Developer ID identity, notarization, entitlements file, hardened runtime configuration, or App Sandbox setup in this repository. Do not modify signing identities, certificates, provisioning profiles, keychains, or notarization; do not introduce entitlements or sandbox changes without explicit owner approval.
- Never disable or weaken Gatekeeper/quarantine handling beyond what the existing scripts already do, and never run signing or security-related commands that alter the user's keychain or identities.

### Secrets in Git and GitHub

- Never commit secrets, tokens, API keys, passwords, private network details, or personal identifiers. `.gitignore` covers `.env`, `.env.*`, `*.secret`, `*.key`, and `.netrc`, but that is not a substitute for review.
- If a secret is accidentally exposed, stop and report it to the maintainer; do not rewrite shared history, force-push, or delete tags on your own.

## 7. Testing and Verification

### What exists today

- There are no automated tests: `Package.swift` defines only the `RouterCheck` executable target, there is no `Tests/` directory, and `swift test` is not configured.
- There is no linter, formatter check, or CI workflow (no `.github/workflows` directory).
- When reporting results, state honestly that no automated checks exist. Never write that tests or checks passed unless they actually ran.

### Expected evidence per change

- **Code changes:** run `make build` (Debug) or `make release` (Release) and confirm success; run `git diff --check` for whitespace errors. Example compile-only check: `swift build -c debug`. Do not run `make install`, `make package`, or any release target as part of normal PR checks unless the work item specifically requires it.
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

- **No automated tests, lint, or CI.** `Package.swift` has a single executable target and there is no `.github/` directory. PR evidence must rely on local build commands and manual verification.
- **No Xcode project.** `swift build` only compiles the binary; the `.app` bundle and `Info.plist` are assembled by `scripts/build.sh`, and signing is ad-hoc with errors ignored via `|| true`. Gatekeeper warnings on first launch are expected; the README documents the `xattr -cr` workaround.
- **ATS and sandbox posture:** generated `Info.plist` enables `NSAllowsArbitraryLoads` for plain-HTTP local router access, and there is no App Sandbox or entitlements file. Do not change either silently.
- **Plaintext credential storage:** the router password lives in plaintext in `~/Library/Application Support/RouterCheck/config.json`; this is not Keychain-backed. Treat that file as secret and treat displayed telemetry (IMEI, MSISDN, IPs, MACs, cell ID) as private data.
- **`make clean` is not clean-only:** `scripts/build.sh --clean` removes `.build/` and `build/` and then continues to build and bundle a Debug app.
- **`make install` modifies the local machine:** it terminates any running `RouterCheck` process, removes and replaces `/Applications/Router Check.app` (or `~/Applications/Router Check.app`), clears quarantine attributes, and launches the app. `make package` writes `dist/` archives and `.build/staging`. Avoid both in routine PR checks.
- **Release script guards:** `scripts/release.sh` refuses non-release branches, refuses existing local/remote target tags, aborts if the release commit or tag verification fails, pushes tags without `--force`, and skips GitHub Release creation/attachment when no release assets exist. Release targets are owner/maintainer-only and require explicit owner instruction for each release.
- **Changelog reconciliation:** `scripts/release.sh` generates a new `## [vX.Y.Z]` section from commit subjects and does not synthesize `## [Unreleased]`. A real release fails while `## [Unreleased]` exists unless `--reconcile-unreleased` is passed after owner-approved reconciliation; without that flag the release operator must remove/reconcile the section first. With the flag, the script removes the Unreleased block before prepending the new section so duplicate or stale entries are not left behind. `--dry-run` writes nothing.
- **Host and auth behavior:** `ZTEClient` sends plain HTTP requests to `http://<host>/goform...` with no TLS; login uses a hardcoded `admin` username and Base64-encoded password. `RouterStore.refresh()` re-authenticates when `network_provider` is missing or empty, which is a compatibility heuristic for some routers. Preserve these behaviors unless the task explicitly changes them.
- **Config compatibility:** `AppConfig` decodes a fixed set of snake_case keys; adding non-optional fields or changing interval units can break existing user configs or misread legacy values. Update the load/migration path carefully and keep defaults safe.
