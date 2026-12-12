# Capsomnia

<p align="center">
  <img src="resources/CapsomniaIcon.svg" alt="Capsomnia icon" width="128" height="128">
</p>

<p align="center">
  <a href="https://www.producthunt.com/products/capsomnia?embed=true&amp;utm_source=badge-top-post-badge&amp;utm_medium=badge&amp;utm_campaign=badge-capsomnia" target="_blank" rel="noopener noreferrer"><img alt="Capsomnia - Caps Lock keeps your Mac awake, even with the lid closed | Product Hunt" width="250" height="54" src="https://api.producthunt.com/widgets/embed-image/v1/top-post-badge.svg?post_id=1200286&amp;theme=light&amp;period=daily&amp;t=1785049257617"></a>
</p>

<p align="center">
  <a href="https://github.com/fuji-mak/Capsomnia/releases/latest/download/Capsomnia.pkg"><img alt="Download Capsomnia.pkg" src="https://img.shields.io/badge/Download-Capsomnia.pkg-b7ff3c?style=for-the-badge&labelColor=111111"></a>
  <a href="https://capsomnia.com/"><img alt="Website" src="https://img.shields.io/badge/Website-Open-b7ff3c?style=for-the-badge&labelColor=111111"></a>
</p>

<p align="center">
  <a href="https://github.com/fuji-mak/Capsomnia/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/fuji-mak/Capsomnia/ci.yml?branch=main&style=flat-square&label=CI&labelColor=111111&color=b7ff3c"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-b7ff3c?style=flat-square&labelColor=111111">
  <img alt="Swift 5.9+" src="https://img.shields.io/badge/Swift-5.9%2B-b7ff3c?style=flat-square&labelColor=111111">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-b7ff3c?style=flat-square&labelColor=111111"></a>
</p>

Current version: `4.3.5`

[日本語 README](README.ja.md) · [简体中文 README](README.zh-Hans.md) · [한국어 README](README.ko.md)

Capsomnia is a small macOS menu bar app that turns Caps Lock into a physical keep-awake switch for closed-lid MacBook work.

Turn Caps Lock on when local work should keep running. Turn Caps Lock off when you want normal sleep behavior back.

Capsomnia responds faster to Caps Lock key presses and handles rapid switches between Japanese and English input more reliably.

It is useful for AI agents, mobile access, and other long-running or remote work.

Capsomnia does not collect telemetry or require an account. Network use is limited to an optional daily update check that reads GitHub's public release information (off switch in Advanced Settings), downloading installers from GitHub when you choose to update or install CLI & Skill, local gateway probes when "Keep hotspot connected" is enabled, and SSID-filtered Wi-Fi scans and association when "Connect automatically when offline" is enabled. Capsomnia sends no telemetry, identifiers, or personal data.

When “Use Computer Use and similar tools” is enabled, an optional “Lock when lid opens” checkbox appears beneath it. It is off by default and locks the Mac after a closed-to-open lid transition is detected while Capsomnia is on. The settings header indicator shows confirmed ON in glowing green, OFF in gray, and failure or unknown state in red. Lid-open locking is detected after opening; it does not guarantee that screen contents are never briefly visible.

<p align="center">
  <img src="resources/caps-lock-on.jpg" alt="Caps Lock light on" width="560">
</p>

<p align="center">
  <em>When this tiny light is on, your Mac stays awake.</em>
</p>

## Quick Start

Requirements:

- Signed upstream package: Apple silicon Mac with macOS 14 or later
- Source install: Apple silicon Mac with macOS 14 or later, or Intel Mac with macOS 13.5 or later
- Administrator access during installation

Install the signed package:

1. Download `Capsomnia.pkg` from [GitHub Releases](https://github.com/fuji-mak/Capsomnia/releases/latest).
2. Open the package and follow the installer.

Release packages are signed with Developer ID and notarized by Apple. The package installs `Capsomnia.app` in `/Applications`, installs the signed native privileged sleep-control helper, adds a narrow sudoers rule, and starts the LaunchAgent. Capsomnia opens after installation and starts automatically at login afterward.

The package build and install scripts are public in [`scripts/build-pkg.sh`](scripts/build-pkg.sh) and [`scripts/notarize-pkg.sh`](scripts/notarize-pkg.sh).

## CLI & Skill

In **Advanced Settings → Download Capsomnia CLI & Skill**, confirm **Install** in the dialog to add both tools.
Capsomnia downloads the package and installs it after macOS authentication,
then shows a completion dialog. There are no agent or folder choices. The app's own package
contains only the app and its helper; `Capsomnia-Tools.pkg`, published in the cpsm
repository, adds the optional tools.

- **[cpsm](https://github.com/fuji-mak/cpsm)**: Capsomnia CLI and common `capsomnia`
  Skill. Requires this app; one-shot timers and explicit off include sleep.
- **[MacReady](https://github.com/fuji-mak/MacReady)**: independent read-only Mac
  state CLI and `macready` Skill. Does not require the app.

The app downloads the signed and notarized Tools package from the cpsm GitHub release.
Skills are shared in `~/.agents/skills/`, with automatic Claude Code links.
Normal CLI usage stays local. [Distribution and compatibility](docs/distribution.md).

## Build From Source

Developer source installation supports Apple silicon Macs on macOS 14 or later and Intel Macs on macOS 13.5 or later. It requires Swift 5.9 or later, included with Xcode 15 or later:

```sh
git clone https://github.com/fuji-mak/Capsomnia.git
cd Capsomnia
./scripts/install.sh
```

CI builds and tests with Xcode 16.0 and the runner's default Xcode in Swift 5 language mode. Swift 5.9 itself is no longer continuously tested because GitHub retired its macOS 14 runners.

The source installer builds `Capsomnia.app` locally, places it in `~/Applications/`, installs the restricted helper and sudoers rule, and starts a user LaunchAgent. The signed and notarized release package remains Apple silicon-only and requires macOS 14 or later.

## What It Does

- Prevent all-caps typing (optional): when Capsomnia is on, Caps Lock no longer forces uppercase input. Shift still types uppercase letters.
- Caps Lock on: keeps AI agents and other work from being interrupted when the MacBook lid is closed. Remote operation through tools such as Codex Mobile remains possible. The Caps Lock light physically shows the current state.
- Custom toggle shortcut: turn Capsomnia on or off with another key combination even if Caps Lock is assigned elsewhere. The green Caps Lock light continues to show the current state.
- Auto-off timer (optional): choose a preset from 15 minutes to 8 hours or a custom duration from 1 minute to 24 hours. When time expires, Capsomnia turns off and releases sleep prevention. It immediately sleeps the Mac only if the lid is closed; an open or unknown lid state cancels the immediate sleep request.
- Caps Lock off: restores normal sleep behavior.
- Display behavior: by default, closing the lid puts the display to sleep while work keeps running. Enable "Keep display awake" to keep the display session available after the macOS idle time or closing the lid, so remote UI operation such as Computer Use can continue. While the lid is closed in this mode, Capsomnia temporarily lowers only the built-in display to minimum brightness to reduce power use and heat, then restores the exact previous brightness when the lid opens. External displays are not changed.
- Quitting the app restores normal sleep behavior.

Capsomnia is useful for long-running local jobs, AI coding agents, SSH sessions, builds, downloads, and unattended scripts.

## Usage Notes

- Ensure sufficient airflow and use a stable power source.
- Closed-lid use while sleep prevention is active may increase heat and battery consumption.
- Do not rely on Capsomnia for critical jobs or as a substitute for backups.
- The auto-off timer explicitly puts the Mac to sleep when it expires with the lid closed. Save work and choose a duration long enough for the task to finish.
- Turn Caps Lock off after use and confirm that normal sleep behavior has returned.
- Use Capsomnia at your own risk. Compatibility is not guaranteed for every Mac, macOS version, or environment.

## Settings

Open **Advanced Settings > Network Settings** to manage hotspot maintenance and automatic Wi-Fi connection. "Keep hotspot connected" is off by default. While Capsomnia is on, it sends one small probe per minute to a recognized hotspot gateway, including iPhone Personal Hotspot, to help prevent idle disconnections. The probes stay on the local network and may slightly increase the phone's battery use.

To use "Connect automatically when offline", enter the name of the Wi-Fi network you want to join, save its password in your login Keychain, and grant Location access to let CoreWLAN find the network. Auto-connect is off by default. While Capsomnia is on, losing an identified ordinary Wi-Fi connection for five seconds with no other route and Wi-Fi power still on triggers a targeted scan and association. Failed attempts retry after 5, 10, 20, then 30 seconds (five attempts total, within two minutes). While the Mac stays offline, Capsomnia uses the **Offline retry interval (seconds)** setting. Enter any whole number of seconds starting at 1. The default is 60 seconds. The first scan is due that long after the route is lost, or as soon as the quick retries end if they run longer. The interval starts again after each attempt ends. Credential and permission errors pause monitoring until settings change. Recovery, Caps Lock off, Wi-Fi power off, sleep, opt-out, and configuration or credential edits cancel pending work. A healthy Wi-Fi path prevents joining. If automatic reconnection stops or the network recovers during the final Wi-Fi check, the current attempt can still proceed. Capsomnia cancels later retries.

Passwords are saved and forgotten only through explicit Settings actions. Automatic Keychain reads run without prompts. A locked Keychain or another build's access restrictions produce a visible failure; Capsomnia does not delete unreadable credentials. The secure password field clears after Save and when the window closes. Passwords never go through the CLI, process arguments, UserDefaults, logs, or status. The CLI can change `auto-connect-hotspot` and `hotspot-ssid` through its existing `settings set` commands.

To wake a nearby iPhone's Personal Hotspot, use the supported native setting on **macOS 26 or later**. Open **Wi-Fi Settings > Ask to join hotspots > Automatic**. Use the same Apple Account or Family Sharing, and keep Wi-Fi and Bluetooth enabled. This system setting works even when Capsomnia is off and requires no hotspot password. Capsomnia's Wi-Fi Settings link helps set it up. CoreWLAN reconnect requires the registered Wi-Fi network to be visible to a scan. Full phone wake and connection behavior has not been verified end to end in this implementation.

The reconnect behavior and login Keychain prompt handling adapt Insomnia's MIT-licensed source. Its full copyright and permission notice is included in the app as `Insomnia-MIT-LICENSE`.

On first launch, Capsomnia explains how the Caps Lock switch works and lets you choose:

- whether to show the menu bar dot
- whether to prevent all-caps typing while Capsomnia is on
- English, Japanese, Simplified Chinese, Korean, or French

"Open at login" is enabled by default and does not appear in initial setup. Open Capsomnia again later to use the two day-to-day controls directly: the opt-in "Keep display awake" setting and the optional auto-off timer. "Keep display awake" is off by default, so closing the lid normally puts the display to sleep. The timer is also off by default. Each time Capsomnia is enabled, the selected duration starts from the beginning; the restart button resets the current countdown. Advanced Settings contains the less frequently changed menu bar, all-caps prevention, language, login, lid-closed Caps Lock guard, and global shortcut options, plus an optional "Hide the Caps Lock indicator" toggle. This uses an undocumented system-wide macOS feature flag, may affect other text-cursor indicators, and takes effect after restarting the Mac. Capsomnia shows a reminder until the restart happens. It saves the previous target value before changing it and restores that value when the toggle is turned off or Capsomnia is uninstalled. "Show menu bar icon" remains independent when "Prevent all-caps typing" is enabled. If the icon is hidden, a red dot appears temporarily when an error occurs.

The menu bar menu keeps the same day-to-day controls close at hand: choose Off or a timer preset, see the remaining time while it runs, open the custom timer editor, and toggle "Keep display awake" without opening Settings. Menu bar visibility and language remain in Settings.

macOS Accessibility permission is required only when "Prevent all-caps typing" is enabled. Capsomnia installs a local Core Graphics event filter that removes only the Caps Lock modifier from keyboard events; it does not store keyboard input or send it anywhere. If permission is missing or the filter stops, the menu bar dot turns red and the app retries capitalization prevention. Awake mode and the running timer continue independently, including normal ON/OFF controls and timer expiry. Caps Lock may affect typing until the filter recovers. When this setting is disabled, Accessibility permission is not required and Capsomnia only checks the local Caps Lock state every 250 milliseconds.

You can open Capsomnia from `/Applications/Capsomnia.app` after package installation, from `~/Applications/Capsomnia.app` after source installation, or from the menu bar item while it is visible.

## Why Not `caffeinate`?

`caffeinate` is useful for preventing idle sleep while your Mac is open. Closing a MacBook lid is different: normal `caffeinate` assertions do not reliably keep local jobs running in closed-lid use.

Capsomnia keeps work running in closed-lid use the same way it would while the lid is open. The yellow-green Caps Lock light makes that state visible.

## Update

For package installs, download and run the latest package from [GitHub Releases](https://github.com/fuji-mak/Capsomnia/releases/latest).

For source installs, update from an existing clone:

```sh
cd Capsomnia
git pull
./scripts/install.sh
```

The install script overwrites the app bundle, helper, sudoers rule, and LaunchAgent with the current version.

## Uninstall

For package installs:

```sh
/Applications/Capsomnia.app/Contents/Resources/uninstall.sh
```

For source installs:

```sh
~/Applications/Capsomnia.app/Contents/Resources/uninstall.sh
```

From a source clone, this is equivalent:

```sh
./scripts/uninstall.sh
```

The uninstaller unloads the LaunchAgent, stops Capsomnia, removes `Capsomnia.app` from `/Applications` or `~/Applications`, removes the helper and sudoers rule, restores normal sleep behavior, and restores the Caps Lock indicator setting captured before Capsomnia changed it. Administrator authentication may be required.

## Security Model

Capsomnia's menu bar app does not run as root. System sleep settings require elevated privileges, so Capsomnia uses a small fixed native helper through passwordless `sudo`. The helper is a compiled executable and does not invoke a shell or load shell startup files.

Package-installed app files, the helper, and the system LaunchAgent are owned by `root:wheel`. The packaged helper is also signed with the same Developer ID as the app. Capsomnia verifies the actual `SleepDisabled` state after every change and every ten seconds afterward. If the helper cannot apply a change, the state cannot be verified, or the setting drifts, the menu bar dot turns red and Capsomnia retries after five seconds instead of showing the requested state as active. The red error dot appears temporarily even if the menu bar icon is normally hidden.

When "Prevent all-caps typing" is disabled, Capsomnia does not request Input Monitoring or inspect keyboard events. When it is enabled, a local active Core Graphics event filter uses Accessibility permission only to remove `.maskAlphaShift` and suppress the Caps Lock modifier-change event. It does not log event contents, persist them, or send them over the network. Capsomnia still reads the physical Caps Lock state every 250 milliseconds to control sleep.

macOS may show "Taketo Fujimaki" instead of "Capsomnia" for an existing cached background-item registration. This is the LaunchAgent that starts Capsomnia at login and restarts it after crashes. Disabling it can stop automatic startup and crash recovery.

If Capsomnia is force-killed while crash recovery is disabled or unavailable, the last system sleep setting can remain active. Use the manual recovery command below to restore normal sleep behavior.

The app invokes these privileged commands:

```sh
sudo -n /Library/PrivilegedHelperTools/capsomnia-pmset on
sudo -n /Library/PrivilegedHelperTools/capsomnia-pmset off
sudo -n /Library/PrivilegedHelperTools/capsomnia-pmset display-sleep
sudo -n /Library/PrivilegedHelperTools/capsomnia-pmset indicator-hide
sudo -n /Library/PrivilegedHelperTools/capsomnia-pmset indicator-show
sudo -n /Library/PrivilegedHelperTools/capsomnia-pmset indicator-restore
```

The sudoers rule is limited to those six exact commands. The helper only accepts `on`, `off`, `display-sleep`, `indicator-hide`, `indicator-show`, and `indicator-restore`. The first three only call:

```sh
/usr/bin/pmset -a disablesleep 1
/usr/bin/pmset -a disablesleep 0
/usr/bin/pmset displaysleepnow
```

The indicator modes only edit the fixed file `/Library/Preferences/FeatureFlags/Domain/UIKit.plist`. Hiding saves the original presence and value of `redesigned_text_cursor.Enabled` in a root-owned `0600` backup before writing the override. Showing restores it, while uninstall-only `indicator-restore` does nothing when Capsomnia has no backup. Unrelated flags are preserved, and unreadable or malformed plist data causes the operation to fail without replacing or deleting the file. This is an undocumented macOS feature flag and may affect other text-cursor indicators.

After an auto-off timer has successfully turned Caps Lock off and confirmed `SleepDisabled=0`, the app rechecks that the lid is closed before running `/usr/bin/pmset sleepnow` directly as the current user. This immediate sleep request does not use `sudo` and does not expand the helper or sudoers permissions.

## Logs and Troubleshooting

Logs are written to:

```text
~/Library/Logs/Capsomnia/
```

Check whether sleep is disabled:

```sh
pmset -g | grep SleepDisabled
```

Restore normal sleep manually:

```sh
sudo pmset -a disablesleep 0
```

Restart the LaunchAgent:

```sh
launchctl bootout "gui/$(id -u)" /Library/LaunchAgents/com.github.fuji-mak.capsomnia.plist
launchctl bootstrap "gui/$(id -u)" /Library/LaunchAgents/com.github.fuji-mak.capsomnia.plist
```

For source installs, use `$HOME/Library/LaunchAgents/com.github.fuji-mak.capsomnia.plist` instead.

Capsomnia's LaunchAgent restarts the app after a crash or other unsuccessful exit. On startup, Capsomnia reads the current Caps Lock state and reapplies the matching sleep setting. Normal Quit still exits cleanly and does not restart the app.

Check the helper permissions:

```sh
sudo -n -l /Library/PrivilegedHelperTools/capsomnia-pmset on \
  /Library/PrivilegedHelperTools/capsomnia-pmset off \
  /Library/PrivilegedHelperTools/capsomnia-pmset display-sleep \
  /Library/PrivilegedHelperTools/capsomnia-pmset indicator-hide \
  /Library/PrivilegedHelperTools/capsomnia-pmset indicator-show \
  /Library/PrivilegedHelperTools/capsomnia-pmset indicator-restore
```

If the helper permission check fails, run `./scripts/install.sh` again. Capsomnia checks the Caps Lock state every 250 milliseconds, so the menu bar dot may update by up to roughly a quarter second after the physical LED changes.

## Project Status

Capsomnia 1.0.0 is the first stable public release. See [CHANGELOG.md](CHANGELOG.md) for release history and [SECURITY.md](SECURITY.md) for vulnerability reporting.

## License

MIT
