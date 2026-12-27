# pico-connect-macos

[中文文档](README_ZH.md)

Native macOS (Apple Silicon & Intel) rewrite of [xkeyC/pico-connect-linux](https://github.com/xkeyC/pico-connect-linux) — an open-source, lightweight PICO Connect desktop streaming server compatible with **PICO Connect v20.6.x** and **v10.6.x** on PICO 4 Ultra, PICO 4 Pro, PICO 4, PICO Neo 3, and PICO Space Pro.

Built purely with **Swift 6.1** and native macOS frameworks — zero external Swift Package dependencies, zero Electron/Chrome bloat.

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

### Menu Bar App

```bash
# Build local PICO Connect.app bundle into dist/
make app
open "dist/PICO Connect.app"
```

> **Downloading from GitHub Releases**: Releases are ad-hoc signed. If macOS Gatekeeper warns that `PICO Connect.app` is damaged or from an unidentified developer on first launch, run once:
> ```bash
> xattr -cr "/Applications/PICO Connect.app"
> ```
> (Locally built apps via `make app` do not have the quarantine attribute and do not need `xattr -cr`.)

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
