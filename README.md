# 🚀 RouterCheck (Native macOS)

A native macOS management and diagnostics app for ZTE mobile 4G/5G routers (MF286R, MC801A, MU5001, etc.), written entirely in Swift and SwiftUI.

---

## ✨ Features

- **100% Native Swift & SwiftUI**: Runs directly on macOS APIs without Electron, Node, or external web wrappers.
- **Pure Swift ZTE Client (`ZTEClient`)**:
  - `URLSession`-based, with automatic cookie management (shared `HTTPCookieStorage`) and ZTE `goform` protocol support.
  - Base64-encoded authentication (`LOGIN_MULTI_USER`) and session verification.
  - ATS (App Transport Security) configuration for plain-HTTP local-network router access.
- **Live Signal Display**:
  - Grading for RSRP (dBm) and SINR (dB) values (Excellent / Good / Fair / Poor) and visual meters.
  - Minimum, Average, and Maximum statistics.
  - Cell ID (with one-click copy) and EARFCN display.
  - Live sparkline history (last 50 samples).
- **Live Speeds**:
  - Live download and upload speeds.
  - Smooth trend sparkline charts.
  - Total session data transfer.
- **Network & Device Information**:
  - WAN IP, LAN IP, netmask, DHCP status, WiFi MAC, and connected client count.
  - Live PPP status with one-click PPP disconnect/connect.
  - Monthly total data, download, upload, and connection duration.
  - Hardware and software versions, IMEI, MSISDN, and unread SMS count.
- **Cell Recovery**:
  - Guided recovery workflow that disconnects PPP, switches to 3G (`Only_WCDMA`), returns to automatic mode (`NETWORK_auto`), and reconnects while showing progress and allowing cancellation.
- **macOS Menu Bar Support**:
  - Live status in the menu bar (for example, `🌐 4G   ⚡ 18.0 dB   📍 CID 123456`; missing SINR falls back to `-- dB` and missing Cell ID to `--`).
  - Popover with a signal bar, key metrics, manual refresh, opening the main window, starting Cell Recovery, and quitting the app.
- **Settings Panel**:
  - Router IP/Host and password configuration. Accepted host formats: IPv4 (`192.168.0.1`), hostname (`router.local`), optional port (`192.168.0.1:8080`), or IPv6 (`[fe80::1]` / `[fe80::1]:8080`, with plain `fe80::1` normalized to bracketed form). Surrounding whitespace and a trailing slash are trimmed; schemes (`http://`), paths, queries, fragments, userinfo (`@`), and whitespace/control characters are rejected. Invalid hosts are shown inline and are not saved. If a persisted host is invalid, it is kept visible for correction and no network requests are made until it is fixed.
  - Adjustable automatic polling interval in minutes: range 1–1440 minutes with quick presets 1, 2, 5, 10, 15, and 30 minutes (legacy millisecond values are migrated automatically).
  - Theme selection (System, Dark, Light), auto-refresh on startup toggle, and main-window visibility on startup toggle.
  - Settings are persisted at `~/Library/Application Support/RouterCheck/config.json`.

---

## 🛠️ Developer and Build Commands

### Requirements
- macOS 14.0+ (Sonoma, Sequoia, or later)
- Xcode Command Line Tools or Swift 6+

### Available Commands (`Makefile`)

```bash
# 1. Show the help menu
make help

# 2. Build in Debug mode and launch in the background
make run

# 3. Run in the foreground with live terminal logs
make run-fg

# 4. Terminate the running app
make stop

# 5. Build in Debug or Release mode
make build      # Debug
make release    # Release
make app        # Release and .app bundle (build/RouterCheck.app)

# 6. Create a distribution package (.zip and .sha256)
make package    # dist/Router-Check-v<version>-macOS.zip

# 7. Install into macOS /Applications
make install

# 8. Stream live macOS system logs
make logs

# 9. Clean build cache and outputs
make clean
```

Note: `make clean` removes `.build/` and `build/` and then builds the Debug bundle again; there is no clean-only Make target.

### Version Management and Releasing

Releases are owner/maintainer-only, run from `main` (or the explicitly configured `RELEASE_BRANCH`), and follow Semantic Versioning. Push releases require an `origin` remote and abort before writing anything if `origin` is missing or cannot be reached for the remote-tag check. The release script refuses non-release branches and existing local or remote tags, aborts if the release commit or tag verification fails, never force-pushes tags, and skips GitHub Release creation/attachment when no distribution assets exist.

Before a real release, the release operator must reconcile `CHANGELOG.md`'s `## [Unreleased]` entries during an owner-approved release. Either remove that reconciled section before running a Make target, or pass `--reconcile-unreleased` directly to `scripts/release.sh` to confirm the owner-approved reconciliation (the script then removes the Unreleased block before prepending the new release notes). Real releases fail while `## [Unreleased]` exists without that confirmation.

```bash
# Simulate a version bump; writes no files, commits, or tags and makes no GitHub changes
make release-dry-run

# Release a patch version (e.g. 1.0.0 -> 1.0.1)
make release-patch

# Release a minor version (e.g. 1.0.0 -> 1.1.0)
make release-minor

# Release a major version (e.g. 1.0.0 -> 2.0.0)
make release-major

# Release a specific version
make release-publish VERSION=1.2.0

# Or run the script directly with explicit Unreleased reconciliation confirmation:
./scripts/release.sh patch --reconcile-unreleased
```

---

## 🍏 macOS Installation and Gatekeeper Note

Because this open-source app is ad-hoc signed without an Apple Developer ID certificate, macOS may show a "Developer cannot be verified" warning on first launch.

To open the app, run the following command in Terminal:
```bash
xattr -cr "/Applications/Router Check.app"
```
*Alternatively, go to **System Settings ➔ Privacy & Security** and click **Open Anyway**.*

---

## 📄 License

This project is open source under the [MIT License](LICENSE). For details, see [LICENSE](LICENSE) and [CHANGELOG.md](CHANGELOG.md).
