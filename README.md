<p align="center">
  <img src="docs/images/app-icon.png" width="128" alt="Mac Toolbox">
</p>

<h1 align="center">Mac Toolbox</h1>

<p align="center">
  A native macOS menu bar toolset, inspired by Parallels Toolbox.<br>
  Swift 6 · SwiftUI · ScreenCaptureKit · zero dependencies
</p>

<p align="center">
  <a href="https://github.com/shmebster/mactoolset/releases/latest"><img src="https://img.shields.io/github/v/release/shmebster/mactoolset?include_prereleases" alt="Release"></a>
  <a href="https://github.com/shmebster/mactoolset/actions/workflows/ci.yml"><img src="https://github.com/shmebster/mactoolset/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-blue" alt="macOS 15+">
</p>

<p align="center">
  <img src="docs/images/panel.png" width="340" align="top" alt="Mac Toolbox panel: running tools and launch tiles">
  <img src="docs/images/panel-options.png" width="340" align="top" alt="Mac Toolbox panel flipped to Sleep Timer options">
</p>

## Tools

| | Tool | What it does |
|---|---|---|
| ☕ | **Prevent Sleep** | Keeps your Mac (and optionally the display) awake for 15 min … 8 h, indefinitely, a custom duration, while a chosen app is open, or while the charger is connected. Can turn itself off when the battery runs low. |
| 🌙 | **Sleep Timer** | Puts the Mac to sleep, turns off the display, or shuts down after a set time. Extend a running timer by +5/15/30 min. |
| 🖥 | **Screen Recording** | Records the full screen or a selected area to HEVC `.mov`, with system audio, microphone, cursor and click highlighting. |
| 🪟 | **Window Recording** | Records a single window or a whole app (picked with the macOS system picker), with the same options. |
| 🎙 | **Audio Recording** | Records system audio, the microphone, or both (mixed into one track) to AAC `.m4a`. |
| 💧 | **Color Picker** | Picks a color anywhere on screen with the system magnifier and copies it as HEX, RGB, HSL or a SwiftUI `Color`. Keeps the last 12 colors. |
| 🗂 | **Network Shares** | Keeps SMB/AFP/NFS shares mounted: checks every minute and after wake. If a server doesn’t answer ping, it can bring up a chosen WireGuard profile first. |
| 🛡 | **WireGuard** | Imports WireGuard profiles (`.conf` or `.zip`) and brings tunnels up/down with `wg-quick`. Can be turned off in settings. |

The UI is in English and Russian. It follows the system language; you can override it in settings ⚙︎ → *Language*.

### Usage

- **Click a tile** to start the tool with your *last* settings — the last duration, the last recording mode, the last VPN profile (shown under the tile's name).
- **Hold a tile** (about 0.3 s) or click its **⋯** to flip the panel and see every option for that tool. Picking one starts the tool right away, becomes the new default and flips the panel back. The default option is outlined, the active one is filled.
- **Scroll over a tile** (mouse wheel or trackpad) to step its default option to the previous or next one — duration, recording mode, audio source, VPN profile — without starting anything.
- **Running tools** move to the top as cards with the time left or elapsed, a ⋯ button (options) and a stop button. Prevent Sleep and Sleep Timer can be extended right there; WireGuard shows its speed and traffic.
- Only one screen or window recording runs at a time.
- **Prevent Sleep** options have three tabs: *Time*, *App* (stay awake until the chosen app quits) and *Charging* (stay awake until you unplug; shown only on Macs with a battery). *Turn off when battery is below 20%* applies to every mode on battery power.
- **Network Shares:** add shares on the options side (`smb://server/share`, `server/share` or `\\server\share`). Network volumes that are already mounted but not in the list are offered as *+ name* chips — one click adds them. The tile is an on/off switch; while it is on, missing shares are mounted every minute, after wake and on *Check Now*. Passwords come from the keychain, so background mounts never show a dialog — if a share needs a password, click it once and save the password in the system prompt. For each share you can pick *If the server doesn’t respond → bring up WireGuard <profile>*: the server is checked with ICMP ping, and if it is silent the profile is connected first (only when no other tunnel is up; after a failed attempt it waits 10 minutes). Right-click a share to open it, unmount it, change the WireGuard action or delete it.
- **Color Picker:** click the tile, then click anywhere on screen (Esc cancels). The color goes to the clipboard in the selected format and shows in the menu bar for two seconds. Click a recent color on the options side to copy it again.
- **The menu bar icon** shows what's running: toolbox — nothing, cup — Prevent Sleep, moon — Sleep Timer, dot — recording. Next to it you see the time left (timers, in minutes) or the elapsed time (recordings). You can turn this off in settings ⚙︎.
- **Area recording:** drag across the screen; Esc or right-click cancels.
- **Window recording:** the macOS picker opens — click the window you want.
- **Stop a recording** with its stop button or the system recording indicator in the menu bar. The finished file is revealed in Finder.

- **WireGuard:** import profiles with *Import…* or by dropping `.conf`/`.zip` files onto the WireGuard options (hold the tile or click ⋯). Click a profile to connect (switching profiles drops the current tunnel first); clicking the tile reconnects the last one. Connecting and disconnecting ask for an administrator password, since `wg-quick` runs as root — or turn on *WireGuard without password* in settings ⚙︎ (asks once; see [ARCHITECTURE](docs/ARCHITECTURE.md#wireguard) for what it installs). While connected, the options side shows traffic and speed, the last handshake and the server address. Profiles marked ⚠︎ contain `PreUp`/`PostUp`/`PreDown`/`PostDown` commands, which also run as root — import only configs you trust. The tunnel stays up after you quit the app. If you don't need VPN, turn off *WireGuard module* in settings ⚙︎.

Recordings are saved to `~/Movies/Mac Toolbox` (video) and `~/Music/Mac Toolbox` (audio); both folders are one click away in the settings menu.

## Installation

1. Download `MacToolbox-*.dmg` from the [latest release](https://github.com/shmebster/mactoolset/releases/latest).
2. Open the DMG and drag **MacToolbox** to Applications.
3. The app is ad-hoc signed and not notarized, so macOS blocks it on first launch.
   Go to *System Settings → Privacy & Security* and click **Open Anyway**, or remove the quarantine flag:
   ```sh
   xattr -dr com.apple.quarantine /Applications/MacToolbox.app
   ```

The build is universal — it runs on both Apple Silicon and Intel Macs.

## Requirements

- macOS 15 Sequoia or later
- For WireGuard: [Homebrew](https://brew.sh) and `brew install wireguard-tools` (the card offers to install it)
- To build: Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Building from source

```sh
brew install xcodegen
git clone https://github.com/shmebster/mactoolset.git
cd mactoolset
make run
```

| Command | What it does |
|---|---|
| `make run` | generates the project, builds Debug and relaunches the app |
| `make build` | build only (output in `build/Build/Products/Debug/MacToolbox.app`) |
| `make strings` | builds and lists strings that have no English translation in `Localizable.xcstrings` |
| `make project` | only generates `MacToolbox.xcodeproj` for working in Xcode |
| `make dmg VERSION=0.2.0` | universal Release build, DMG and ZIP in `dist/` (same as CI) |
| `make clean` | removes `build/`, `dist/` and the generated project |

`MacToolbox.xcodeproj` is not checked in — `project.yml` is the source of truth.

## Permissions

| Permission | Asked when | Why |
|---|---|---|
| Screen & System Audio Recording | first screen, window or audio recording | ScreenCaptureKit |
| Microphone | first recording with the microphone | microphone capture |
| Automation → System Events | first shutdown by Sleep Timer | `shut down` via AppleScript |

Prevent Sleep, Color Picker, Network Shares, plus Sleep and Display in Sleep Timer, need no permissions.

> [!NOTE]
> Builds are ad-hoc signed, so macOS may ask for screen recording access again after an update or
> rebuild. If access gets stuck, remove Mac Toolbox from *System Settings → Privacy & Security →
> Screen & System Audio Recording* and grant it again.

## Releasing

1. Move the changes into a `## 0.2.0 — <date>` section in `CHANGELOG.md`.
2. Commit and tag:
   ```sh
   git tag v0.2.0
   git push origin main v0.2.0
   ```
3. The [`Release`](.github/workflows/release.yml) workflow builds a universal app, packages a DMG and ZIP
   (with `SHA256SUMS.txt`) and publishes a GitHub Release. The release notes come from that version's
   section in `CHANGELOG.md` plus install instructions. Versions with a hyphen (`v0.3.0-beta.1`) are
   published as pre-releases.

You can run a test build without publishing via *Actions → Release → Run workflow*; the files are
attached to the run as artifacts.

[`CI`](.github/workflows/ci.yml) checks that the project builds on every push to `main` and every PR.

## Documentation

- [Architecture and adding a new tool](docs/ARCHITECTURE.md) (Russian)
- [Changelog](CHANGELOG.md) (Russian)
