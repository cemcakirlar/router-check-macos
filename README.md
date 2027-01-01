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
  - Cell ID (with one-click copy and copy confirmation) and EARFCN display.
  - Live sparkline history (last 50 samples).
- **Live Speeds**:
  - Live download and upload speeds.
  - Smooth trend sparkline charts.
  - Total session data transfer.
- **Network & Device Information**:
  - WAN IP, LAN IP, netmask, DHCP status, WiFi MAC, and connected client count.
  - Live PPP status with PPP connect and disconnect controls (disconnecting asks for confirmation).
  - Monthly total data, download, upload, and connection duration.
  - Hardware and software versions, IMEI, MSISDN, and unread SMS count.
- **Cell Recovery**:
  - Guided recovery workflow that disconnects PPP, switches to 3G (`Only_WCDMA`), returns to automatic mode (`NETWORK_auto`), and reconnects while showing progress and allowing cancellation. See [Cell Recovery Behavior](#cell-recovery-behavior) for cancellation, failure, and cleanup details.
- **macOS Menu Bar Support**:
  - Live status in the menu bar while connected (for example, `🌐 4G   ⚡ 18.0 dB   📍 CID 123456`). The network type is shown as reported by the router; a missing network type or Cell ID falls back to `--`, and a missing SINR falls back to `-- dB`.
  - Separate status labels while Cell Recovery is running, while connecting or logging in, after an error, and while offline.
  - Popover with a signal bar, key metrics, manual refresh, opening the main window, starting Cell Recovery, the app version from `Info.plist` in the footer next to Quit, and quitting the app. When the app is not connected, the popover also offers retry (or login after logout) and Settings.
- **Version Display**:
  - The menu bar popover footer and the main window footer show the app version read from the bundled `Info.plist` (`v<version> (<build>)` and `Router Check v<version> (<build>)`); the About panel shows the version and build.
- **Settings Panel**:
  - The settings sheet has a header with the `Ayarlar` title and a close (`xmark`) button, and four tabs: **Genel** (appearance theme picker and polling interval), **Başlangıç** (startup toggles with short captions), **Router** (host and password), and **Hakkında** (app icon, name, version, description, and MIT license).
  - Router IP/Host and password configuration in the **Router** tab. Accepted host formats: IPv4 (`192.168.0.1`), hostname (`router.local`), optional port (`192.168.0.1:8080`), or IPv6 (`[fe80::1]` / `[fe80::1]:8080`, with plain `fe80::1` normalized to bracketed form). Surrounding whitespace and a trailing slash are trimmed; schemes (`http://`), paths, queries, fragments, userinfo (`@`), and whitespace/control characters are rejected. Invalid hosts are shown inline and are not saved. If a persisted host is invalid, it is kept visible for correction and no network requests are made until it is fixed.
  - Adjustable automatic polling interval in minutes in the **Genel** tab: range 1–1440 minutes with quick presets 1, 2, 5, 10, 15, and 30 minutes. A stored value above 1440 is treated as legacy milliseconds and converted automatically.
  - Theme selection (System, Dark, Light) with live preview in the **Genel** tab; canceling reverts the preview. Auto-refresh on startup and main-window visibility toggles live in the **Başlangıç** tab.
  - The **Hakkında** tab shows the app icon, the `Router Check` name, the version and build from `Info.plist` (for example `Sürüm 1.1.2 (Build 5)`), a short Turkish description, and the MIT license line.
  - Editing uses a draft: changes are applied only with **Kaydet** and discarded with **İptal**, the close button, or Esc.
  - The router password is stored in the macOS Keychain. All other settings are persisted at `~/Library/Application Support/RouterCheck/config.json`.
  - A plaintext password left in an older `config.json` is migrated to the Keychain on launch and removed from the file. If the Keychain already holds a password, that one is kept. If the Keychain cannot be read or the migration fails, the old file is left unchanged and a warning is shown.

---

## 🧭 First-Run Setup

The app interface is mostly Turkish. The controls below are described in English.

1. Connect your Mac to the same network as the router and launch Router Check. On a fresh install the app immediately tries the default host `192.168.0.1` with an empty password.
2. Open Settings. If that first attempt fails, the dashboard shows an error banner with a button that opens Settings and a retry button. While the app is offline with no data and no error (and you have not logged out), the dashboard shows a setup hint with the same Settings button.
3. Enter the router host without `http://` (for example `192.168.0.1`) and the router's admin password. The app always logs in as the `admin` user.
4. Optionally adjust the polling interval, then save. Changing the host or password makes the app reconnect right away.

### Opening Settings

- Press `Cmd+,` or choose the Settings item in the app menu. This also brings the main window forward.
- Click the gear button in the dashboard header.
- Use the Settings button in a dashboard setup, error, or configuration warning banner, or in the menu bar popover while the app is not connected.

Unsaved edits stay in a draft until you press **Kaydet** (Enter). **İptal** (Esc) or the header close button discards the draft and reverts any live theme preview. Settings cannot be saved while Cell Recovery or a cleanup retry is running; the reason is shown next to the disabled Save button. Most Settings entry points are also disabled while an action is in progress, a confirmation is open, or the app is reconnecting after a settings change.

### Polling Interval

- The default interval is 1 minute. You can enter any whole number from 1 to 1440 minutes or pick a preset (1, 2, 5, 10, 15, or 30). Out-of-range values are clamped when saved.
- A new interval takes effect on save when automatic polling is running.
- The startup auto-refresh toggle applies the next time the app launches. To pause or resume polling now, use the pause/play button in the dashboard header.
- The dashboard marks paused or stale data and dims it. Missing telemetry values generally appear as `--`.

### Starting with the Main Window Hidden

Turn off the startup option that opens the main window so the app starts in the menu bar without showing the window. Closing the main window also hides it and keeps the app running. To bring the window back:

- Click the menu bar item and choose the main window button in the popover.
- Click the app's Dock icon.
- Press `Cmd+,` while the app is active to show the window and open Settings.

### Logging Out

Logging out from the dashboard header asks for confirmation, stops automatic polling, clears the displayed data, and blocks automatic login. The saved password stays in the Keychain. Log in again from the header or the popover. After a successful login, polling resumes if it was running before logout. Saving a different host or password also ends the logged-out state and reconnects once, but polling stays paused until you start it. The logged-out state lasts only until the app quits.

---

## Cell Recovery Behavior

Starting Cell Recovery from the dashboard header or the menu bar popover asks for confirmation. Automatic polling is paused while it runs. If the app is not connected and cannot establish a connection first, recovery stops with an error before sending any recovery command.

The workflow disconnects PPP, confirms the disconnect, switches to 3G (`Only_WCDMA`), waits for 3G registration, switches to automatic mode (`NETWORK_auto`), waits for 4G/LTE/5G registration, reconnects PPP, and confirms the connection. Each wait has a limited number of attempts.

- **Cancellation:** Use the cancel button in the dashboard recovery banner; the popover has no cancel button. Cancellation takes effect at the next checkpoint, after the current request or wait finishes. If you cancel before the disconnect step starts, no recovery or cleanup commands are sent. Otherwise the app runs cleanup. After a successful cancellation the banner disappears.
- **Failure:** A failed command or a timeout stops the workflow and runs cleanup. If cleanup succeeds, the banner shows the error and can be dismissed.
- **Cleanup:** Cleanup sends two commands: set the bearer to `NETWORK_auto`, then connect PPP. Both are sent even if recovery stopped before the bearer was changed, and the second is attempted even if the first fails. Cleanup always targets automatic mode and a connected PPP session; it does not restore a different mode or a disconnected state that was in use before recovery. Success means the router accepted both commands. Cleanup itself does not wait to confirm that the connection is back, so check the PPP status afterwards.
- **Cleanup retry:** If either cleanup command fails, the banner reports the failure and offers a restore button in both the dashboard and the popover. This state cannot be dismissed, and a new recovery cannot start until a retry succeeds. The retry repeats the same two commands. If you change the router host in this state, the retry goes to the new host.
- **Quitting:** While recovery or a cleanup retry is running, a normal quit is blocked with an alert. Wait for it to finish, or cancel recovery first. Quitting is allowed after a cleanup failure. Recovery state is kept only in memory, so the retry option is gone after the app quits.
- **Forced termination:** Force quitting, a crash, or the termination signals sent by `make stop` (also used by `make run` and `make install`) can end the app without the quit guard or cleanup. The router may be left disconnected or in 3G mode; use the router's web interface to restore it.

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

# 7. Install into /Applications (falls back to ~/Applications)
make install

# 8. Stream live macOS system logs
make logs

# 9. Clean build cache and outputs
make clean
```

`make clean` removes `.build/` and `build/` without rebuilding. Running `./scripts/build.sh --clean` on its own does the same. To clean and then rebuild, combine it with an explicit configuration, for example `./scripts/build.sh --release --clean`.

Run the unit tests with Swift Package Manager (there is no Make target for tests):

```bash
swift test
```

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

`make install` runs `scripts/install.sh --release`. The script stops any running instance, builds the app, and installs it to `/Applications/Router Check.app`. If `/Applications` is not writable, the script prints a warning and falls back to `~/Applications/Router Check.app`. To choose that location directly, run:

```bash
./scripts/install.sh --user
```

The script prints the final install path when it finishes. If you downloaded a release archive, extract it and move `Router Check.app` to either location.

Because this open-source app is ad-hoc signed without an Apple Developer ID certificate, macOS may show a "Developer cannot be verified" warning on first launch.

To open the app, run the command in Terminal that matches where the app is installed.

For `/Applications`:

```bash
xattr -cr "/Applications/Router Check.app"
```

For `~/Applications` (use `$HOME`, because `~` is not expanded inside quotes):

```bash
xattr -cr "$HOME/Applications/Router Check.app"
```

*Alternatively, go to **System Settings ➔ Privacy & Security** and click **Open Anyway**.*

---

## 📄 License

This project is open source under the [MIT License](LICENSE). For details, see [LICENSE](LICENSE) and [CHANGELOG.md](CHANGELOG.md).
