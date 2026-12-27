<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo-dark-theme.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/logo-light-theme.png">
    <img src="docs/logo-light-theme.png" alt="PICO Connect macOS logo" width="128" />
  </picture>
</p>

# pico-connect-macos

[中文文档](README_ZH.md)

Native macOS (Apple Silicon & Intel) rewrite of [xkeyC/pico-connect-linux](https://github.com/xkeyC/pico-connect-linux) — an open-source, lightweight PICO Connect desktop streaming server compatible with **PICO Connect v20.6.x** and **v10.6.x** on PICO 4 Ultra, PICO 4 Pro, PICO 4, PICO Neo 3, and PICO Space Pro.

Built purely with **Swift 6.1** and native macOS frameworks — zero external Swift Package dependencies, zero Electron/Chrome bloat.

<p align="center">
  <img src="docs/menubar-screenshot.png" alt="PICO Connect macOS Menu Bar" width="340" />
</p>

## Features

- **Wire-Compatible PICO Connect Protocol (v20.6.7 & 10.6.x)**
  - UDP broadcast discovery (`61375`, `61537`, `61735`) + Bonjour/mDNS (`_picoxrss2._tcp.`)
  - Multiplexed TCP transport (port `56137`) with `TCP_NODELAY`, `PRC1` reconnect hello, priority control/audio queuing, and stale video frame purging (`120ms`) with automatic IDR keyframe resync
  - Full Channel 0 `ps_rpc` handshake, `AllocateSwitchChannelEvent`, `ResetConnectPermissionEvent`, `KeepAlive` (5s), and `ClockSync` (3s)
  - Both Modern 60-byte `PicoDynamicHeader` and Legacy 48-byte `Pico4Dynamic` video packet framing + `[0xBD, 0x01]` HMD keyframe feedback
- **Native macOS Capture, Hardware Encoding & Virtual Displays**
  - **ScreenCaptureKit** display + system audio capture (48 kHz `s16le` stereo PCM in 10ms / 1920B frames)
  - **VideoToolbox** hardware-accelerated low-latency H.265 (HEVC) and H.264 (AVC) encoding with inline VPS/SPS/PPS before every IDR keyframe
  - **CGVirtualDisplay** dynamic Objective-C bridge for creating, resizing, and removing macOS virtual monitors on demand
- **Remote Input & Clipboard**
  - **CoreGraphics (`CGEvent`)** mouse move, click, drag, long-press right-click, scroll, and full keyboard injection (native macOS Carbon `kInputDeviceKeyboardApple`, plus Windows VK, Android AKEYCODE, and Linux evdev translation)
  - **NSPasteboard** bidirectional clipboard sync with echo suppression
- **CLI & Native SwiftUI Menu Bar App**
  - `pico-connect-macos` command-line daemon
  - `PicoConnectMenuBar` lightweight macOS menu bar UI

> **Note on SteamVR / DP-VR**: SteamVR for macOS was discontinued by Valve and macOS does not expose DRM direct-mode leasing. SteamVR probes (`GetSteamVRStateRequest`) are answered cleanly so desktop streaming works without interruption.

## Requirements

- macOS 14.0 (Sonoma) or later (Apple Silicon recommended)
- Swift 6.0+ / Xcode Command Line Tools
- macOS Privacy Permissions (granted in **System Settings → Privacy & Security**):
  - **Screen & System Audio Recording** — for ScreenCaptureKit display & audio capture
  - **Accessibility** — for remote mouse & keyboard control via `CGEvent`

## Build & Test

```bash
swift build -c release
swift test
```

## Usage

### CLI

```bash
# List detected displays and verify CGVirtualDisplay support
.build/release/pico-connect-macos --list-displays

# Start server (default port 56137, HEVC 60fps 60Mbps)
.build/release/pico-connect-macos

# Custom codec, FPS, unlocked bitrate, and startup virtual display
.build/release/pico-connect-macos --codec h265 --fps 90 --bitrate 120000 --unlock-bitrate --virtual-display

# Actively dial a PICO headset IP
.build/release/pico-connect-macos --connect 192.168.1.100:56137
```

### Menu Bar App (Recommended — Avoids Repeated macOS Permission Prompts)

On macOS 15+, ad-hoc signed apps can lose **Screen Recording** and **Accessibility** permissions or re-prompt repeatedly. Run the included one-command setup script to create a local trusted code-signing certificate (`PICO Connect Local Dev`), build `PICO Connect.app`, and sign it permanently:

```bash
git clone https://github.com/Vincentqyw/pico-connect-macos.git
cd pico-connect-macos
./Packaging/setup_local_cert.sh
cp -R "dist/PICO Connect.app" /Applications/
open "/Applications/PICO Connect.app"
```

Then grant **Screen & System Audio Recording** and **Accessibility** once when prompted and relaunch the app. Subsequent rebuilds (`make app`) automatically reuse `PICO Connect Local Dev` so permissions stay intact.

> **Installing from GitHub Releases (`.dmg` / `.zip`)**:
> 1. Drag `PICO Connect.app` to `/Applications`.
> 2. Because CI releases are ad-hoc signed (not Apple notarized), remove the browser quarantine attribute once:
>    ```bash
>    xattr -cr "/Applications/PICO Connect.app"
>    ```
> 3. If macOS still re-prompts for Screen Recording on macOS 15/26, re-sign `/Applications/PICO Connect.app` with a local certificate using `./Packaging/setup_local_cert.sh`.

### Audio Output Modes

- **Headset Only (`--audio-output headset`, default)**: Streams 48 kHz stereo audio to the PICO headset and automatically mutes Mac speakers while streaming (restores automatically on disconnect/quit).
- **Both (`--audio-output both`)**: Plays on both Mac and headset.
- **Mac Only (`--audio-output mac` / `--no-audio`)**: Keeps audio on Mac speakers/headphones only.

### Pointer & Input Control

Verified working on a real **PICO Space Pro (`swan`, B3110)**:

- **Controllers**: the headset pointer sends absolute `MotionEvent` / `MultiMotionEvent` coordinates. Hover moves the Mac cursor; a quick tap/trigger is a left click; press + move is a left-button drag; holding still before release (≥ 450 ms) is a right click. Controller **A / X** is a held right mouse button (handled on the desktop EventStream channel, migrated from `pico-connect-linux`). Multi-pointer events use the `action_index` pointer (falling back to the first), exactly like Linux.
- **Headset keyboard and physical Mac mouse/keyboard**: `InputDeviceEvent` injection (Carbon/Windows/Android/evdev keycodes) and normal local Mac input work unchanged.

#### Bare-hand gestures on PICO Space Pro: firmware limitation

This is not a macOS injection or Accessibility-permission problem. We enabled `game.handTracking = true` and tested on a real Space Pro while streaming desktop: raising hands and pinching produced **no `MotionEvent`, `MultiMotionEvent`, or `HandJointLocationsEvent`** from the headset at all. The only input seen was the virtual keyboard's `InputDeviceEvent` key events (the headset's own UI consumed the hand ray) and two idle `ControllerButtonEvent(active=false)` packets. Explicit `ChangeHandTrackingStateEvent` / `ChangeHandInteractiveFlagEvent` / live `ChangeConfigEvent` probes after the streaming session was confirmed did not change this.

The upstream Linux project documents the same limitation in [issue #4](https://github.com/xkeyC/pico-connect-linux/issues/4): on Space Pro, the hand ray sends no pointer data to the PC during desktop streaming. Its bare-hand gestures (palm-up pinch dashboard, steady pinch clicks, One Euro smoothing) live in the **SteamVR driver**, not in desktop input; SteamVR has no macOS build, so that driver cannot be migrated to this app. Remove the controllers and expect bare-hand desktop control on Space Pro to work only if PICO later forwards hand-ray data in a firmware/PICO Connect update.

<p align="center">
  <img src="docs/pico-space-pro-headset.png" alt="PICO Connect macOS menu panel seen inside PICO Space Pro" width="380" />
  <br/>
  <sub>Inside PICO Space Pro: the menu panel reports a connected Space Pro and explains that bare-hand pointer data is not forwarded during desktop streaming.</sub>
</p>

The pointer mapping modes below therefore only work on headsets/firmware that actually emit pointer events; they cannot synthesize gestures the headset never sends:

- **Direct Ray (`direct`, default — matches `pico-connect-linux`)**: Linux-compatible absolute pointer with EMA anti-jitter smoothing and two-stage pinch-slop locking.
- **Indirect Trackpad (`trackpad`, optional — experimental)**:
  - Hand hover does not jump the cursor — rest your hand comfortably and use it like an air trackpad.
  - **Pinch & slide**: Move Mac cursor smoothly with acceleration (adjustable via the **Speed** slider / `--trackpad-sensitivity`).
  - **Quick pinch**: Left click (double quick pinch = double click).
  - **Double-pinch & drag** (tap, then immediately pinch-hold and slide): Left-button drag (move windows / select text).
  - **Long pinch (≥ 450ms)**: Right click.
- **Multi-Finger Gestures (trackpad mode only)**:
  - **Two-finger tap**: Instant right click.
  - **Two-finger drag**: Smooth macOS pixel scrolling (vertical & horizontal).
  - **Two-finger pinch in/out**: Zoom (`⌘+` / `⌘-`).
  - **Three-finger swipe**: Left/Right switches Spaces (`Ctrl+Left/Right`), Up opens Mission Control (`Ctrl+Up`), Down opens App Exposé (`Ctrl+Down`).

`game.handTracking = true` remains the default connection config (matching the official app and Linux; `--no-hand-tracking` disables it), but it only advertises hand-tracking support and cannot make Space Pro forward hand data in desktop mode. The menu bar app starts its server automatically on launch and writes timestamped logs to `~/Library/Logs/PICO Connect/pico-connect-macos.log`; set `PICO_INPUT_TRACE=1` when launching from a shell to log every input event.

## Architecture

| Subsystem | `pico-connect-linux` | `pico-connect-macos` |
|---|---|---|
| Capture | PipeWire / KWin / X11 | `ScreenCaptureKit` (`SCStream`) |
| Encoder | GStreamer / VAAPI / NVENC | `VideoToolbox` (`VTCompressionSession`) |
| Virtual Display | KWin DBus / EVDI / wlroots | `CGVirtualDisplay` (`CGVirtualDisplayBridge`) |
| Input Injection | `/dev/uinput` / Wayland / XTEST | `CoreGraphics` (`CGEvent`) |
| Audio | `pw-cat` / PipeWire | `ScreenCaptureKit` audio → 48kHz s16le PCM |
| Clipboard | Wayland / X11 | `AppKit` (`NSPasteboard`) |
| Network / mDNS | Tokio / Avahi / mdns-sd | `Network.framework` + `NetService` (Bonjour) |
| UI | egui / tray | SwiftUI `MenuBarExtra` + CLI |

## Attribution & License

Derived from [xkeyC/pico-connect-linux](https://github.com/xkeyC/pico-connect-linux). Licensed under **AGPL-3.0-or-later** — see [LICENSE](LICENSE) and [NOTICE](NOTICE).
