<div align="center">

<img src="icon/macos/AppIcon256.png" width="128" alt="pile" />

# pile

**A quiet macOS menu bar window manager for centering, arranging, and switching windows on the current desktop.**

Swift 6 · SwiftPM · AppKit + SwiftUI · macOS 26+

[![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-blue?logo=apple)](#install)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](Package.swift)

[English](README.md) · [简体中文](README.zh-CN.md)

</div>

## What it does

- **Center** — Center the active window automatically, or resize it into one of up to five screen-relative presets. In the canvas, a preset pulls the active window out of the canvas and centers it.
- **Canvas** — Expand the current desktop into full-height scrolling columns with the active column centered. Cycle column widths (1/3, 1/2, 2/3) or toggle full width, merge columns into overlapping tab groups, and move windows in or out of groups without losing the canvas. New windows can join automatically (off by default) from Settings; collapse and expand again to collect windows that joined the desktop later.
- **Window switcher** — Hold the modifier and press Tab for a compact strip of every visible window on the current desktop. With a canvas open, canvas windows come first in column order and non-canvas windows follow; close or minimize windows directly from it.
- **Action feedback** — Every shortcut and canvas action shows a small tip at the bottom of the screen with its keys and result; edge cases such as the first or last column are reported too.
- **Native behavior** — Menu bar only, configurable modifier key, multiple displays and Spaces, adjustable animations, launch at login, and in-app Sparkle updates.

Every shortcut uses the same configurable modifier: **Option by default**, with Control and Shift available in Settings.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌥ + 1–5` | Center the active window at the matching preset size; in the canvas this detaches it from the canvas first |
| `⌥ + ·` | Expand or collapse the current desktop as a scrolling-column canvas |
| `⌥ + ⌘ + ← / →` | While expanded, focus the previous or next column |
| `⌥ + ⇧ + ← / →` | While expanded, move a column, join a neighboring tab group, or move the active tab out |
| `⌥ + ↑ / ↓` | Switch tabs inside the active tab group |
| `⌥ + T` | Merge the active column with the next column, or split the active tab out |
| `⌥ + .` | Cycle the active column width between 1/3, 1/2, and 2/3 |
| `⌥ + ⇧ + F` | Toggle the active column between full width (95%) and its previous width |
| `⌥ + Tab` | Open the window switcher |

While the switcher is open, Tab and the arrow keys move the selection. Return or releasing the modifier switches to the selected window; Esc, or clicking outside the strip, cancels. Hovering a window reveals its close and minimize buttons.

Centering and canvas actions need a focused standard window and a closed Settings window. The switcher works even on an empty desktop.

## Install

1. Download the latest build from [GitHub Releases](https://github.com/akira1ce/pile/releases).
2. Move `pile.app` into Applications. The current build is not notarized, so macOS may require right-clicking pile and choosing **Open** on first launch.
3. Follow the guide under **System Settings → Privacy & Security → Accessibility**.
4. Close Settings and use the shortcuts.

Window information and preferences stay on the Mac. Sparkle checks the signed update feed over HTTPS when update checks are enabled; the app does not collect window contents.

## Development

Requires macOS 26, Xcode 26, and Swift 6.

```bash
swift build
swift test
./Scripts/build-app.sh debug
open build/pile.app
```

Packaging and publishing are documented separately in the [release handbook](docs/releasing.md).

## Project layout

```text
Sources/
├─ App/
│  ├─ main.swift                       # NSApplication entry point
│  └─ AppController.swift              # Lifecycle, menus, permissions, shortcuts and coordination
├─ Layout/
│  ├─ CanvasManager.swift              # Space-keyed column state, layout, tabs and switching
│  ├─ CanvasTabBar.swift               # Non-activating tab strip panels for grouped columns
│  └─ WindowGeometry.swift             # Presets, screen geometry and column layout math
├─ WindowSystem/
│  ├─ Window.swift                     # Stable-ID model plus move, resize, focus, close and minimize
│  ├─ WindowFilter.swift               # Visible/current-Space filtering and auto-center eligibility
│  ├─ WindowState.swift                # Visibility, Space, focus and ordered change events
│  ├─ WindowAnimator.swift             # Shared AX frame animation and enhanced-UI suppression
│  ├─ WindowScreens.swift              # Current Spaces and screen coordinate helpers
│  ├─ WindowSystem.swift               # Startup, permission checks and AX request setup
│  ├─ RunningApplicationsMonitor.swift # App launch, termination and activation-policy events
│  ├─ RunningApplicationPID.swift      # Reliable PID resolution for running applications
│  ├─ HSSkyLight.swift                 # Runtime-loaded Space metadata and membership queries
│  ├─ WindowStore/
│  │  ├─ WindowStore.swift             # Single window source, state updates and subscriptions
│  │  ├─ WindowStoreInbox.swift        # Ordered worker-to-main event handoff
│  │  ├─ AXAppWorker.swift             # Per-application AX queue, observer and window reads
│  │  ├─ AXEventThread.swift           # Dedicated run loop for Accessibility notifications
│  │  └─ WindowServerSnapshot.swift    # CGWindowList ordering, ownership and off-screen discovery
│  ├─ UIElement+Frame.swift            # Robust cross-screen size → position → size writes
│  ├─ AXSelfRequestGuard.swift         # Keeps requests to pile's own process on the main thread
│  ├─ AXMessagingTimeout.swift         # Bounded Accessibility request timeouts
│  ├─ OwnWindowNotifier.swift          # AX-equivalent notifications for pile's own windows
│  ├─ WindowRole.swift                 # Window role/subrole normalization
│  └─ WindowLogging.swift              # Window-core OSLog helpers
├─ Input/
│  ├─ HotKeyManager.swift              # Carbon shortcuts for presets and canvas navigation
│  └─ OptionTabMonitor.swift           # Session event tap for hold-to-switch and outside clicks
└─ Features/
   ├─ FocusSwitcher/
   │  ├─ FocusSwitcher.swift           # Switcher controller, live list and non-activating panel
   │  └─ FocusSwitcherView.swift       # Window strip, hover controls and close/minimize actions
   ├─ Settings/
   │  ├─ SettingsView.swift            # Preferences UI
   │  ├─ PreferencesStore.swift        # Validated preference persistence
   │  └─ LaunchAtLogin.swift           # SMAppService login item
   ├─ Onboarding/
   │  └─ PermissionOnboardingView.swift # Accessibility permission guide
   └─ Updates/
      └─ UpdateController.swift       # Sparkle lifecycle and update menu integration
Tests/
└─ pileTests/
   └─ WindowStateTests.swift           # Visibility, filtering, activation and layout regressions
```

## Limitations

- Canvas and switcher lists include visible standard windows; minimized, fullscreen, and non-standard windows are excluded.
- Canvas expansion is horizontal; columns fill 95% of the usable height and width presets use 95% for full width. Some applications constrain their own window size or refuse off-screen positions.
- Applications that reject Accessibility resizing, minimizing, or closing remain untouched.

## Support MAOMAO 🐱

pile is free and open source. If it makes your desktop a little tidier, you can buy my cat MAOMAO a can of wet food 🐱.

Or just star the repo, share it, or file an issue.

<p>
  <img src="site/assets/support-alipay.jpg" width="220" alt="Alipay QR code">
  <img src="site/assets/support-wechat.jpg" width="220" alt="WeChat Pay QR code">
</p>

Feel free to leave your GitHub handle in the note so I can add you to the list. Supporters are listed in the [support section](https://akira1ce.github.io/pile/#support) on the website.

## Acknowledgements

- [Hammerspoon 2](https://github.com/Hammerspoon/hammerspoon) — pile's window store and Accessibility window operations are adapted from Hammerspoon 2's window core (MIT). Ported files keep their source notes and license copy in [docs/refactor/Hammerspoon2-LICENSE.txt](docs/refactor/Hammerspoon2-LICENSE.txt).
- [OmniWM](https://github.com/OmniNull/OmniWM) — the Niri-style scrolling columns, column width presets, full-width toggle, and tab groups are inspired by OmniWM's design and interaction model. Pile reimplements them independently and copies no OmniWM code.
