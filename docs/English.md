# PocketMac

[中文](../README.md) · [Watch the 30-second demo](https://weifuchow.github.io/PocketMac/) · [MIT](../LICENSE)

Control a Mac from a phone browser on the same trusted local network. The Swift host serves the web client directly. There is no account, mobile install, relay service or browser extension to set up.

**[Download PocketMac for macOS · v0.26.2](https://github.com/weifuchow/PocketMac/releases/download/v0.26.2/PocketMac-Web-0.26.2-macOS-universal.zip)** · [Release notes and SHA-256](https://github.com/weifuchow/PocketMac/releases/tag/v0.26.2)

Universal ZIP for Apple silicon and Intel, macOS 15.2 or newer. No compilation required. The app is signed locally and has not been notarized by Apple.

[![Animated interface walkthrough with redacted connection details](pocketmac.gif)](https://weifuchow.github.io/PocketMac/)

## Source preview · 0.30.0

The source tree adds an experimental phone-sized secondary display and improves read-only single-window capture. Select PocketMac Mobile on the Mac to share the entire secondary display. Use a one-finger swipe to scroll, then tap to stop momentum. The display uses a private macOS API that may change. The download above remains v0.26.2. See the [build instructions](#build-from-source-optional) and [capture notes and measurements](WebCapture.md).

## Three mobile layouts

- **ChatGPT** — Open conversation history and return to the current topic at the same zoom.
- **Antigravity** — Toggle the app's sidebar to browse conversations and inspect code changes.
- **Feishu** — Focus the main window and switch between the message list and the details pane.

The video uses illustrative content and masked connection information. Layouts can vary with the desktop app version and window size.

## Install and connect

[Download the ZIP](https://github.com/weifuchow/PocketMac/releases/download/v0.26.2/PocketMac-Web-0.26.2-macOS-universal.zip), unzip it and move the entire PocketMac folder to Applications. Keep both JSON files beside `PocketMac-Web.app`. Open the app. If macOS cannot verify the developer, check the download source and [checksum](https://github.com/weifuchow/PocketMac/releases/download/v0.26.2/PocketMac-Web-0.26.2-macOS-universal.zip.sha256) and follow [Apple's guidance](https://support.apple.com/102445) only if you trust the app.

1. On your Mac, turn off **测试直连** (test direct access) if you want to approve each connection. Make sure LAN access is enabled.
2. Visit the LAN URL shown by the host in your phone browser. Tap **连接 Mac**, match the four digits on both devices and approve the request on the Mac.
3. Select **共享窗口** for a single read-only window, or **共享屏幕** for a full display. Choose the source in the macOS system picker. To control the Mac, grant Accessibility to this build and explicitly enable mouse and keyboard control on the host.
4. In the full display view, tap **应用** to focus a window. Tap to click, hold for a secondary click and pinch to zoom. Use **键盘** for Mac keys. Return to **整个桌面** to leave focus mode.
5. Tap **断开** on the Mac to end sharing. Disable test direct access to revoke remembered devices.

## Before you share

- HTTP and WebSocket traffic is unencrypted. Use only a trusted LAN and never expose the ports to the internet. Close confidential content and notifications before sharing.
- Focus mode can resize a window and crop a full desktop stream in the browser. A connected browser may still receive the entire screen. Choose single-window sharing for read-only viewing of a selected window.
- Test direct access is enabled by default. A one-time invitation lasts three minutes. A previously approved page can take over an active session, including its permitted controls. Disable the toggle for per-connection approval.
- The host waits up to 30 minutes by default for a suspended page to reconnect, within a one-hour session limit. Locking the Mac ends the session.
- Builds are signed locally. macOS may request fresh permissions after a rebuild. Keep `WindowProfiles.json` next to the host app to tune window layouts and stream settings without recompiling.

The user interface is in Simplified Chinese. For offline checks and profile examples, see the [development guide](Development.md).

## Build from source (optional)

Use macOS 15.2 or newer with Git, Swift and a macOS 15.2+ SDK. Install Command Line Tools with `xcode-select --install` if needed.

```sh
git clone https://github.com/weifuchow/PocketMac.git
cd PocketMac
./DesktopWeb/build.command
open ./PocketMac-Web.app
```
