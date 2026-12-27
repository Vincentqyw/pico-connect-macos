<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo-dark-theme.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/logo-light-theme.png">
    <img src="docs/logo-light-theme.png" alt="PICO Connect macOS 图标" width="128" />
  </picture>
</p>

# pico-connect-macos

[English README](README.md)

基于 [xkeyC/pico-connect-linux](https://github.com/xkeyC/pico-connect-linux) 的原生 macOS（Apple Silicon / Intel）重写版本。这是一个轻量、开源的 PICO Connect 桌面串流服务端，兼容 **PICO Connect v20.6.x** 与 **v10.6.x**（支持 PICO 4 Ultra、PICO 4 Pro、PICO 4、PICO Neo 3、PICO Space Pro）。

完全使用 **Swift 6.1** 与 macOS 原生系统框架编写，零第三方 Swift 包依赖。

<p align="center">
  <img src="docs/menubar-screenshot.png" alt="PICO Connect macOS 菜单栏界面" width="340" />
</p>

## 核心特性

- **完整兼容 PICO Connect 线缆协议（v20.6.7 & 10.6.x）**
  - UDP 局域网广播发现（端口 `61375`、`61537`、`61735`）+ macOS 原生 Bonjour/mDNS（`_picoxrss2._tcp.`）
  - 基于 `Network.framework` 的多路复用 TCP 传输（默认端口 `56137`），支持 `TCP_NODELAY`、`PRC1` 透明重连握手、控制/音频高优先级队列、视频帧过期清理（`120ms`）与自动 IDR 关键帧同步
  - 完整 Channel 0 `ps_rpc` 握手、`AllocateSwitchChannelEvent`、`ResetConnectPermissionEvent`、`KeepAlive`（5s）和 `ClockSync`（3s）
  - 同时支持新版 60 字节 `PicoDynamicHeader` 与旧版 48 字节 `Pico4Dynamic` 视频帧头，响应头显 `[0xBD, 0x01]` 关键帧请求
- **macOS 原生采集、硬件编码与虚拟屏**
  - **ScreenCaptureKit**：低延迟物理屏/虚拟屏采集 + 系统音频采集（48 kHz `s16le` 立体声 PCM，每帧 10ms / 1920 字节）
  - **VideoToolbox**：Apple 硬件加速低延迟 H.265（HEVC）/ H.264（AVC）编码，每个 IDR 关键帧前自动注入 VPS/SPS/PPS（Annex-B）
  - **CGVirtualDisplay**：通过 Objective-C 动态桥接创建、动态调整分辨率和移除 macOS 虚拟显示器
- **远程键鼠控制与剪贴板同步**
  - **CoreGraphics (`CGEvent`)**：支持指针移动、左键点击、拖拽、长按右键、滚轮，以及完整键盘键位映射（原生 macOS Carbon 键码直通，同时兼容 Windows VK / Android / evdev 键码）
  - **NSPasteboard**：双向剪贴板文本同步（带回声抑制）
- **CLI 命令行与 SwiftUI 菜单栏应用**
  - `pico-connect-macos`：无界面命令行守护进程
  - `PicoConnectMenuBar`：原生 macOS 菜单栏状态与控制面板

> **关于 SteamVR / DP-VR 的说明**：Valve 已停止维护 macOS 版 SteamVR，且 macOS 不提供 DRM Direct Mode 接口。本项目专注于桌面多屏串流，并在头显探测 `GetSteamVRStateRequest` 时优雅返回不支持状态。

## 环境要求

- macOS 14.0 (Sonoma) 或更高版本（推荐 Apple Silicon）
- Swift 6.0+ / Xcode Command Line Tools
- 需要在 **系统设置 → 隐私与安全性** 中授予以下权限：
  - **录屏与系统录音**：用于 ScreenCaptureKit 屏幕与系统声音采集
  - **辅助功能**：用于通过 `CGEvent` 注入远程鼠标与键盘事件

## 编译与测试

```bash
swift build -c release
swift test
```

## 使用方式

### 命令行 (CLI)

```bash
# 查看已检测到的显示器及虚拟屏支持情况
.build/release/pico-connect-macos --list-displays

# 启动服务端（默认端口 56137，HEVC 60fps 60Mbps）
.build/release/pico-connect-macos

# 自定义编码、帧率、解锁高码率并在启动时创建 1080p 虚拟屏
.build/release/pico-connect-macos --codec h265 --fps 90 --bitrate 120000 --unlock-bitrate --virtual-display

# 主动连接指定 IP 的 PICO 头显
.build/release/pico-connect-macos --connect 192.168.1.100:56137
```

### 菜单栏应用（推荐，一键解决 macOS 录屏权限反复弹窗）

macOS 15 / 26 对无固定证书的 ad-hoc 签名应用校验很严格，容易在连接时反复弹出「录屏与系统录音」授权框。推荐使用内置的一键脚本自动生成本地代码签名证书（`PICO Connect Local Dev`）并完成编译与签名：

```bash
git clone https://github.com/Vincentqyw/pico-connect-macos.git
cd pico-connect-macos
./Packaging/setup_local_cert.sh
cp -R "dist/PICO Connect.app" /Applications/
open "/Applications/PICO Connect.app"
```

首次启动按面板提示授予一次 **录屏与系统录音** 和 **辅助功能** 权限并重启 App 即可。之后每次运行 `make app` 会自动复用该证书，不再丢权限。

> **从 GitHub Releases 下载 `.dmg` / `.zip` 安装**：
> 1. 将 `PICO Connect.app` 拖入 `/Applications`。
> 2. 由于 CI 产物为免费 ad-hoc 签名（未经过 Apple 公证），首次打开前需在终端执行一次清除下载隔离属性：
>    ```bash
>    xattr -cr "/Applications/PICO Connect.app"
>    ```
> 3. 如果在 macOS 15/26 上授权后仍反复提示录屏权限，建议直接用上面的 `./Packaging/setup_local_cert.sh` 本地签名。

### 音频输出模式

- **仅头显（`--audio-output headset`，默认）**：音频推流到 PICO 头显，同时自动静音 Mac 本机扬声器；断开连接或退出时自动恢复原声音状态。
- **同时输出（`--audio-output both`）**：Mac 与头显同时出声。
- **仅电脑（`--audio-output mac` / `--no-audio`）**：不向头显推音频，仅由 Mac 播放。

### 指针与输入控制

已在真实 **PICO Space Pro（代号 `swan`，型号 B3110）** 上验证可用：

- **手柄**：头显指针以绝对坐标发送 `MotionEvent` / `MultiMotionEvent`。悬停移动 Mac 光标；轻点/扳机为左键单击；按住并移动为左键拖拽；按住不动后松开（≥ 450ms）为右键单击。手柄 **A / X** 作为按住状态的鼠标右键（在桌面 EventStream 通道处理，迁移自 `pico-connect-linux`）。多指 `MultiMotionEvent` 按 Linux 原版取 `action_index` 指向的 pointer（无效时取第一个）。
- **头显虚拟键盘与 Mac 本机键鼠**：`InputDeviceEvent` 键鼠注入（Carbon/Windows/Android/evdev 键码）和本机键鼠均正常工作。

#### PICO Space Pro 裸手手势：头显固件限制（不是本项目注入问题）

这不是 macOS 注入或辅助功能权限问题。我们已将 `game.handTracking` 设为 `true`，并在真实 Space Pro 桌面串流时实测：抬手并捏合期间，头显**完全没有发送任何 `MotionEvent`、`MultiMotionEvent` 或 `HandJointLocationsEvent`**。日志中只看到两类输入：头显虚拟键盘发出的 `InputDeviceEvent` 按键（手势射线被头显自己的界面消费），以及会话启动时两条 `ControllerButtonEvent(active=false)`。在串流会话确认建立后额外发送 `ChangeHandTrackingStateEvent` / `ChangeHandInteractiveFlagEvent` / 实时 `ChangeConfigEvent` 也无效。

Linux 原版在 [issue #4](https://github.com/xkeyC/pico-connect-linux/issues/4) 中记录了同一限制：Space Pro 在桌面串流时，手势射线不会向 PC 发送指针数据。原版的裸手手势（掌心向上捏合呼出 Dashboard、稳定捏合点击、One Euro 平滑）位于 **SteamVR 驱动**中，而不属于桌面输入链路；macOS 没有 SteamVR，因此这部分驱动无法直接迁移。只有 PICO 后续在固件/PICO 互联中开放桌面手部数据后，裸手控制才可能生效。

<p align="center">
  <img src="docs/pico-space-pro-headset.png" alt="在 PICO Space Pro 中看到的 PICO Connect macOS 菜单面板" width="380" />
  <br/>
  <sub>PICO Space Pro 实机画面：菜单面板显示已连接 Space Pro，并提示桌面串流不会收到裸手手势指针数据。</sub>
</p>

下面这些指针映射模式只对真正会发送指针事件的头显/固件有意义，无法凭 PC 端代码凭空生成头显没有发出的手势：

- **直接射线模式（`direct`，默认，与 `pico-connect-linux` 行为一致）**：Linux 兼容的绝对指针，内置裸手 EMA 防抖滤波 + 两段式捏合防漂移锁定。
- **间接触控板模式（`trackpad`，可选，实验性）**：
  - 悬停不乱跳光标：手自然放下或轻微晃动不会拉走 Mac 光标，像隔空触控板一样操作。
  - **捏合滑动**：相对移动 Mac 光标（带加速度曲线，可在菜单栏 **Speed** 滑块或 `--trackpad-sensitivity` 调节速度）。
  - **轻捏一下**：左键单击（快速轻捏两下 = 双击）。
  - **双击捏住拖动**（轻捏松开后 350ms 内再次捏住并移动）：左键拖拽（拖窗口、选文字）。
  - **长捏不动（≥ 450ms）**：右键单击。
- **多指手势（仅 `trackpad` 模式）**：
  - **双指轻点**：立即右键。
  - **双指同向拖动**：macOS 像素级平滑滚动（支持上下与左右）。
  - **双指张合（捏放）**：缩放页面（`⌘+` / `⌘-`）。
  - **三指滑动**：左右切换桌面空间（`Ctrl+Left/Right`），上滑调度中心 Mission Control（`Ctrl+Up`），下滑应用窗口 App Exposé（`Ctrl+Down`）。

`game.handTracking = true` 仍作为默认连接配置保留（与官方 App/Linux 一致，`--no-hand-tracking` 可关闭），但它只声明支持手部追踪，不能迫使 Space Pro 在桌面模式下转发手部数据。菜单栏应用启动后会自动开始服务，日志持久化到 `~/Library/Logs/PICO Connect/pico-connect-macos.log`（带时间戳）；从终端用 `PICO_INPUT_TRACE=1` 启动时可记录每一条输入事件，便于排查。

## 开源归属与许可证

本项目改写自 [xkeyC/pico-connect-linux](https://github.com/xkeyC/pico-connect-linux)，遵循 **AGPL-3.0-or-later** 开源协议，详见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)。
