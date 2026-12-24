<div align="center">

<img src="icon/macos/AppIcon256.png" width="128" alt="pile" />

# pile

**Four shortcuts to tidy up the windows on your current desktop — center, canvas, switch**

Swift 6 · SwiftPM · AppKit + SwiftUI · macOS 26+

[![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-blue?logo=apple)](#build--run)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](Package.swift)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-0A84FF)](#architecture)

[English](README.md) · [简体中文](README.zh-CN.md)

</div>

## Features

- 🎯 **Presets** — Center the focused window at a preset size with the modifier plus a number key. Three presets by default, up to five; width and height are set as screen percentages
- 🗂 **Horizontal canvas** — `⌥ + ·` gathers every visible standard window on the current desktop into a centered stack, then spreads them into a horizontal canvas strip with a shared gap while keeping each window's size. The active window stays centered and neighbors can extend off-screen. Press again to collapse around the current active window
- ↔️ **Canvas switching** — While expanded, `⌥ + ⌘ + ← / →` slides the previous or next window to the center and focuses it; rapid presses retarget smoothly. Clicking a window, using the Dock, opening a URL, or pressing `⌥ + Tab` also recenters the expanded canvas on the activated window
- ⇥ **Window switcher** — Hold the modifier and press Tab for a horizontal strip in the center of the screen, so you pick a window directly instead of cycling. Hover reveals close / minimize buttons; when a canvas is expanded the strip also lists off-screen canvas windows and recenters your pick; the panel uses Liquid Glass
- 🖥 **Menu bar app** — No Dock icon, no main window. Trigger every action, check status, and open Settings from the menu
- ⌨️ **Configurable shortcuts** — All shortcuts share one modifier (⌥ / ⌃ / ⇧, default ⌥) and re-register immediately when changed
- 🚀 **Launch at login** — Powered by `SMAppService`. When launched at login it stays quietly in the menu bar
- ⬆️ **In-app updates** — Sparkle checks GitHub releases; review the release notes and confirm download, installation and restart. Automatic checks can be disabled in About
- 🖥 **Multiple displays & desktops** — Window lists follow the Spaces currently displayed; canvas state is stored by real Space ID so switching back restores canvas switching and unrelated desktops stay untouched
- ✨ **Smooth animation** — Windows ease into new positions and sizes with the same three-step `setFrame` sequence. Can be disabled in Settings
- 🧭 **First-run guide** — Walks through the accessibility permission on first launch; the official website has interactive demos of every shortcut

### Shortcuts

All shortcuts use the modifier from Settings (⌥ by default).

| Shortcut | Action |
| --- | --- |
| `⌥ + 1–5` | Center the focused window at the matching preset size |
| `⌥ + ·` | Collapse / expand the current desktop as a horizontal canvas |
| `⌥ + ⌘ + ← / →` | While expanded, slide the previous / next window to the center and focus it |
| `⌥ + Tab` | Open the window switcher and pick a window |

After the switcher opens:

| Action | Effect |
| --- | --- |
| Hold `⌥` and press `Tab` / `⇧ + Tab` | Move the highlight forward / backward |
| `←` / `→` | Move the highlight |
| `Return` | Switch to the highlighted window |
| `Esc` | Cancel |
| Release `⌥` | Switch to the highlighted window |
| Click an icon | Switch to that window |
| Left-click outside the switcher | Cancel; the click still reaches the window underneath |

> Centering and canvas actions require a focused standard window and a closed Settings window; `⌥⌘←/→` is only registered while a canvas is expanded; `⌥ + Tab` works even on an empty desktop.

## Build & Run

Requires **macOS 26+** and **Xcode 26+** (Swift 6).

```bash
# One-time release setup: create the Sparkle update key in the login keychain
./Scripts/setup-updates.sh

# Debug build, output in build/pile.app
./Scripts/build-app.sh debug
open build/pile.app

# Release build
./Scripts/build-app.sh release
```

You can also build with SwiftPM directly:

```bash
swift build
```

### Package a DMG

```bash
./Scripts/build-dmg.sh
# Output: build/pile-<version>.dmg
```

The script builds a Release app, lays out the drag-to-install window, and signs the app with a fixed Apple Development certificate. The build machine needs the certificate and its private key. Set `PILE_SIGN_IDENTITY` to another certificate's SHA-1 fingerprint to override the default. The build is not notarized; right-click the icon and choose "Open" the first time. To use Launch at Login, move pile.app into Applications first.

Sparkle and its helpers are embedded and signed with the same certificate. The first setup creates a separate EdDSA key under the keychain account `com.akira1ce.pile` and records only its public key in `Resources/Info.plist`. Keep a secure backup of the private key: future updates must use the original key. Setup reuses an existing key and rejects a key that differs from the app's public key. Other developers can compile with the committed public key; publishing updates requires the original private key.

### Publish an update

See the [release and in-app update handbook (Chinese)](docs/releasing.md) for the step-by-step release workflow.

1. Increase both version fields in `Resources/Info.plist` and add `docs/releases/<version>.md`.
2. Run `./Scripts/build-dmg.sh release`. It generates the DMG and stages a signed feed in `build/updates/appcast.xml`; release notes are embedded.
3. Commit and push the release source.
4. Run `./Scripts/release.sh`. It creates the GitHub Release at the version tag, uploads `build/pile-<version>.dmg`, waits for the asset, then runs `publish-updates.sh` to verify signatures and update `site/appcast.xml`.
5. The script commits and pushes the updated feed to `main`; the existing Pages workflow deploys it to `https://akira1ce.github.io/pile/appcast.xml`. If you uploaded the release manually, run `./Scripts/publish-updates.sh` instead and commit the feed yourself.

If your release tag includes `v`, set it when packaging: `PILE_RELEASE_TAG=v1.2.0 ./Scripts/build-dmg.sh release`. Upload first, then promote the feed, so users are only notified once the signed archive is available. Do not hand-edit a generated signed feed. The initial empty feed is signed during setup and reports no new updates.

The first version containing Sparkle needs one manual installation. Subsequent releases can be installed inside pile. Automatic checks are enabled by default; downloading and installation require confirmation. System profiling and silent installation are disabled.

### Accessibility after an update

The build script uses the same certificate across builds to keep the signing identity stable. Keep the signing certificate, bundle identifier, and installation path consistent across updates. Moving from the earlier ad-hoc builds to certificate signing may require granting accessibility access again once.

If an updated app reports no access, quit pile, remove its old entry under System Settings → Privacy & Security → Accessibility, add `/Applications/pile.app` again, and relaunch it. Keep the installed app in Applications and verify that access is retained when installing the next build.

### First run

1. Launch pile and follow the guide to enable it under System Settings → Privacy & Security → Accessibility
2. After granting access, Settings opens automatically
3. Close Settings and the centering / pile shortcuts become available

## How it works & permissions

- **Accessibility** — Reads window position, size, and minimized state through `AXUIElement`, and moves, resizes, closes, minimizes, focuses, and raises windows. Without access the shortcuts are unavailable and the menu offers a guide
- **Window discovery** — A persistent `WindowStore` combines CGWindowList, per-app AX workers and SkyLight Space membership. Filters read that single store; off-screen windows on the current Space remain visible
- **Global shortcuts** — Presets and `·` use Carbon `RegisterEventHotKey`; `⌥ + ⌘ + ← / →` is registered only while a canvas is expanded; `⌥ + Tab` needs press / release semantics, so it goes through a session-level `CGEvent` tap that is re-enabled automatically if the system disables it
- **Switcher panel** — A non-activating `NSPanel` (`.nonactivatingPanel`, `popUpMenu` level, joins all spaces) that never steals focus; hovering and clicking do not change system focus either
- **Canvas state** — Each expanded desktop is stored by its real Space ID and display UUID. Collapsing reads the active window's live AX frame; switching back to a Space restores its canvas without guessing from window signatures
- **Focus tracking** — Per-app `AXObserver` workers update the shared store for window focus, application activation, hiding and quitting. Activated windows center on their screen, while an expanded canvas shifts as a group to keep the active window centered
- **Local window management** — Window information and preferences stay on the Mac. Sparkle uses HTTPS to check the update feed and download releases; it does not send system profiles

## Architecture

The app uses a single SwiftPM executable target. Source files are grouped by responsibility; feature-specific UI and support code stay together.

```
Sources/
├─ App/
│  ├─ main.swift                       # NSApplication entry point
│  └─ AppController.swift              # Lifecycle, menu bar, permissions, shortcut and window coordination
├─ Layout/
│  ├─ CanvasManager.swift              # Space-keyed horizontal canvas state and switching
│  └─ WindowGeometry.swift             # Screen geometry, presets, canvas slot math
├─ WindowSystem/
│  ├─ Window.swift                     # Stable-ID window model and operations
│  ├─ WindowFilter.swift               # Visible/current-Space filter and sorting
│  ├─ WindowState.swift                # Visibility, Space, focus and event ordering
│  ├─ WindowStore/
│  │  ├─ WindowStore.swift             # Single window source and subscriptions
│  │  ├─ AXAppWorker.swift             # Per-app AX queue and observer
│  │  ├─ AXEventThread.swift           # Dedicated AX notification run loop
│  │  ├─ WindowServerSnapshot.swift    # CGWindowList and off-screen discovery
│  │  └─ WindowStoreInbox.swift        # Ordered worker-to-main event delivery
│  ├─ RunningApplicationsMonitor.swift # Launch, termination and activation policy
│  ├─ HSSkyLight.swift                 # Runtime-loaded Space queries
│  ├─ WindowScreens.swift              # Current Spaces and screen coordinate helpers
│  ├─ WindowAnimator.swift             # Shared AX frame animation
│  └─ WindowSystem.swift               # Startup and Accessibility trust checks
├─ Input/
│  ├─ HotKeyManager.swift              # Carbon global hot keys (presets, canvas expand)
│  └─ OptionTabMonitor.swift           # CGEvent tap (keyboard and outside left-click cancellation)
└─ Features/
   ├─ FocusSwitcher/
   │  ├─ FocusSwitcher.swift           # Switcher controller, data model, non-activating panel
   │  └─ FocusSwitcherView.swift       # Liquid Glass window strip and hover actions
   ├─ Settings/
   │  ├─ SettingsView.swift            # Settings window (General / Presets / Expand / About)
   │  ├─ PreferencesStore.swift        # Preference persistence and validation (UserDefaults + Codable)
   │  └─ LaunchAtLogin.swift           # SMAppService login item
   ├─ Onboarding/
   │  └─ PermissionOnboardingView.swift # Accessibility permission onboarding
   └─ Updates/
      └─ UpdateController.swift       # Sparkle lifecycle, menu actions and update preferences
```

Window semantics and filter regressions live in `Tests/pileTests/WindowStateTests.swift`.

## Known limitations

- Minimized, fullscreen, and non-standard windows (dialogs, floating panels) are excluded from the canvas and the switcher
- Canvas expansion is horizontal only; windows may be parked on neighboring displays or clamped by apps that refuse off-screen positions
- The switcher and canvas operate on the current desktop across displays; with separate Spaces this is the union of each display's current Space
- No live window previews, per-app grouping, or switching across fullscreen spaces
- Some apps may refuse AX resizing, closing, or minimizing; pile leaves them untouched
