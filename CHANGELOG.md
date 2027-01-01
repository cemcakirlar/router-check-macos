# Changelog

All notable changes to the Router Check for macOS project will be documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [v1.2.1] - 2027-01-01

### 🔧 Maintenance & Tooling
- chore(router): remove the unused `ConfirmationSource.popover` case and update store confirmation tests to the main-window source (#49)

---

### 🍏 macOS Installation & Gatekeeper Note
Because this open-source build is distributed outside the Mac App Store without a paid Apple Developer ID, macOS Gatekeeper may show a warning (*"Apple could not verify..."*) on first launch.

**To open the app, run the command in Terminal that matches where the app is installed.**

For `/Applications`:
```bash
xattr -cr "/Applications/Router Check.app"
```

For `~/Applications` (use `$HOME`, because `~` is not expanded inside quotes):
```bash
xattr -cr "$HOME/Applications/Router Check.app"
```
*Alternatively, open **System Settings ➔ Privacy & Security** and click **Open Anyway**.*



## [v1.2.0] - 2027-01-01

### 🚀 Features
- feat(ui): show the app version from `Info.plist` in the menu bar popover and main window footers, and reuse the helper in the About panel
- feat(settings): redesign the settings sheet as a four-tab window (`Genel`, `Başlangıç`, `Router`, `Hakkında`) with the same draft save/cancel behavior, validation, and save blocking

### 🐛 Bug Fixes
- fix(menubar): remove the cell recovery action from the menu bar popover; confirmed recovery could not start from the popover, so recovery now starts only from the main window (#43)

## [v1.1.2] - 2026-12-30

### 🐛 Bug Fixes
- fix(auth): restore automatic login when network_provider is missing (#42) (`5149454`)

---

### 🍏 macOS Installation & Gatekeeper Note
Because this open-source build is distributed outside the Mac App Store without a paid Apple Developer ID, macOS Gatekeeper may show a warning (*"Apple could not verify..."*) on first launch.

**To open the app, run the command in Terminal that matches where the app is installed.**

For `/Applications`:
```bash
xattr -cr "/Applications/Router Check.app"
```

For `~/Applications` (use `$HOME`, because `~` is not expanded inside quotes):
```bash
xattr -cr "$HOME/Applications/Router Check.app"
```
*Alternatively, open **System Settings ➔ Privacy & Security** and click **Open Anyway**.* 



## [v1.1.1] - 2026-12-30

### 🐛 Bug Fixes
- fix(a11y): add accessibility labels, readable fonts, and copy feedback (#36) (`d338a8f`)
- fix(ui): show missing data honestly and clarify sparkline history (#35) (`b58da0b`)
- fix(ux): sanitize error messages, prevent overflow, and improve connection guidance (#34) (`f8e5ed0`)
- fix(net): harden telemetry decoding and session-expiry detection (#33) (`7557c25`)
- fix(auth): make Logout persistent by stopping automatic re-login (#32) (`2bc7729`)

### ⚡ Performance & Refactoring
- refactor: deduplicate metrics, remove force unwraps, and type config modes (#37) (`d1a6817`)

### 🔧 Maintenance & Tooling
- docs(release): show both install paths in generated Gatekeeper notes (#40) (`187a556`)
- docs: align install, setup, recovery, and contributor docs with current behavior (#39) (`dfc9d21`)
- chore(build): verify signatures, generate Info.plist safely, separate clean (#38) (`f88e8f9`)

---

### 🍏 macOS Installation & Gatekeeper Note
Because this open-source build is distributed outside the Mac App Store without a paid Apple Developer ID, macOS Gatekeeper may show a warning (*"Apple could not verify..."*) on first launch.

**To open the app, run the command in Terminal that matches where the app is installed.**

For `/Applications`:
```bash
xattr -cr "/Applications/Router Check.app"
```

For `~/Applications` (use `$HOME`, because `~` is not expanded inside quotes):
```bash
xattr -cr "$HOME/Applications/Router Check.app"
```
*Alternatively, open **System Settings ➔ Privacy & Security** and click **Open Anyway**.* 



## [v1.1.0] - 2026-12-28

### 🐛 Bug Fixes
- fix(net): clear session cookies for ported/IPv6 hosts and host changes (`f4de0ac`)
- fix(net): validate and normalize router host before URL construction (`0e2f0f2`)
- fix(state): make polling and config lifecycle cancellation-safe (`791be6f`)
- fix(release): fail before mutations when origin remote check fails (`a28a300`)
- fix(release): harden release script and document Unreleased reconciliation (`ebe8828`)
- fix(state): lock controls during reconnect and reset session after old refresh finishes (`affb576`)
- fix(state): mark stale or paused data and reconnect immediately after host or password changes (`1049d16`)
- fix(settings): block Settings save and entry during in-flight actions (`25573d9`)
- fix(ui): surface action errors, confirm destructive actions, and disable busy controls (`144b0b3`)
- fix(security): preserve Keychain password when read state is unknown and scope directory permissions (`2cac146`)
- fix(security): protect router password with Keychain and surface config errors (`74b4306`)
- fix(settings): block config saves during recovery and cleanup retry (`6e0d3a0`)
- fix(recovery): wait for in-flight login and keep cleanup retry visible in popover (`8b46d6a`)
- fix(recovery): tighten cancellation, refresh serialization, and cleanup UI (`296576e`)
- fix(net): percent-encode login and ZTE form fields (`c20fdb5`)
- fix(recovery): restore router state after Cell Recovery failure, cancel, or quit (`ae2afd6`)
- fix(config): preserve polling intervals above 60 minutes (`044799e`)
- fix(window): stop snapping resized windows back to default size (`5a792c5`)

### 🔧 Maintenance & Tooling
- test(recovery): add recovery state-machine and store tests (`0135794`)
- test(net): add test target and form encoding tests (`cfadeca`)
- test(config): add test target and config persistence tests (`f32a489`)
- docs: add unreleased changelog entries and release/tag gate (`d00e422`)
- docs: translate README to English and require English-only docs (`e4c903e`)
- docs(agents): fix review findings in AGENTS.md (`2e4908d`)

### 📦 Other Changes
- Merge pull request #31 from cemcakirlar/task/host-validation (`4d64271`)
- Merge pull request #30 from cemcakirlar/task/polling-lifecycle (`a00791e`)
- Merge pull request #29 from cemcakirlar/task/release-hardening (`5026ad3`)
- Merge pull request #28 from cemcakirlar/task/freshness-reconnect (`000f074`)
- Merge pull request #27 from cemcakirlar/task/action-safety (`cb86e5b`)
- Merge pull request #26 from cemcakirlar/task/config-security (`e9c4ab4`)
- Merge pull request #24 from cemcakirlar/task/recovery-cleanup (`df3ba0f`)
- Merge remote-tracking branch 'origin/main' into task/recovery-cleanup (`70fbf2a`)
- Merge pull request #25 from cemcakirlar/task/login-form-encoding (`147c910`)
- Merge remote-tracking branch 'origin/main' into task/recovery-cleanup (`f90a733`)
- Merge remote-tracking branch 'origin/main' into task/login-form-encoding (`6b87bb2`)
- Merge pull request #23 from cemcakirlar/task/config-interval-range (`31eb612`)
- Merge remote-tracking branch 'origin/main' into task/config-interval-range (`85f8ea8`)
- Merge pull request #22 from cemcakirlar/task/window-snap (`1ba42f5`)
- Merge pull request #3 from cemcakirlar/task/changelog-policy (`e774004`)
- Merge pull request #2 from cemcakirlar/task/english-docs (`005d8fc`)
- Merge pull request #1 from cemcakirlar/task/agents-md (`d5ec774`)

---

### 🍏 macOS Installation & Gatekeeper Note
Because this open-source build is distributed outside the Mac App Store without a paid Apple Developer ID, macOS Gatekeeper may show a warning (*"Apple could not verify..."*) on first launch.

**To open the app, run this single command in Terminal:**
```bash
xattr -cr "/Applications/Router Check.app"
```
*Alternatively, open **System Settings ➔ Privacy & Security** and click **Open Anyway**.* 



## [v1.0.1] - 2026-09-24

### 🚀 Features
- feat(header): convert login and logout buttons to icon buttons (`4e1e06b`)
- feat(settings): replace startup window dropdown with toggle switch (`f41c274`)
- feat(menubar): implement rich popover window and dynamic status label (`9465d28`)
- feat(dashboard): convert stats to vertical rows and harmonize card layouts (`384796c`)
- feat(tooling): add license, changelog, developer scripts, and makefile workflow (`dbaec03`)

### 🐛 Bug Fixes
- fix(window): fit dashboard window size snugly to content cards (`7608629`)

### 🔧 Maintenance & Tooling
- style(menubar): refine status item icons and spacing (`d46b965`)
- chore(git): enhance .gitignore with macOS system and metadata patterns (`2b9a592`)

---

### 🍏 macOS Installation & Gatekeeper Note
Because this open-source build is distributed outside the Mac App Store without a paid Apple Developer ID, macOS Gatekeeper may show a warning (*"Apple could not verify..."*) on first launch.

**To open the app, run this single command in Terminal:**
```bash
xattr -cr "/Applications/Router Check.app"
```
*Alternatively, open **System Settings ➔ Privacy & Security** and click **Open Anyway**.* 



## [v1.0.0] - 2026-09-24

### 🚀 Features
- **license**: Open-sourced under the MIT License
- **app**: Initial release of Router Check native macOS menu bar and desktop application (`7f1b5d2`)
- **zte-client**: Pure Swift `URLSession` ZTE client with cookie jar management, Base64 authentication, and goform API support (`7f1b5d2`)
- **signal-monitor**: Real-time RSRP / SINR cellular signal strength monitoring, rating levels, and min/avg/max statistics (`7f1b5d2`)
- **traffic-stats**: Live download/upload speed gauges, sparkline trend graphs, and session traffic counters (`7f1b5d2`)
- **network-info**: WAN/LAN IP discovery, DHCP state, WiFi MAC, connected clients, PPP connect/disconnect controls, and device metadata (`7f1b5d2`)
- **menu-bar**: macOS Menu Bar Extra support with dynamic signal status summary and quick controls (`7f1b5d2`)
- **config**: Persistent JSON settings for router host, credentials, and configurable polling intervals (`7f1b5d2`)
- **automation & tooling**: Developer Makefile, build, package, install, logs, and automated release scripts

---

### 🍏 macOS Installation & Gatekeeper Note
Because this open-source build is distributed outside the Mac App Store without a paid Apple Developer ID, macOS Gatekeeper may show a warning (*"Apple could not verify..."*) on first launch.

**To open the app, run this single command in Terminal:**
```bash
xattr -cr "/Applications/Router Check.app"
```
*Alternatively, open **System Settings ➔ Privacy & Security** and click **Open Anyway**.* 
