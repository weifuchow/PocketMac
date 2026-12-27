# PocketMac

[中文](../README.md) · [Watch the 24-second demo](https://github.com/weifuchow/PocketMac/blob/main/docs/pocketmac.mp4) · [MIT](../LICENSE)

Control a Mac from a phone browser on the same trusted local network. The Swift host serves the web client directly. There is no account, mobile install, relay service or browser extension to set up.

[![Animated interface walkthrough with redacted connection details](pocketmac.gif)](https://github.com/weifuchow/PocketMac/blob/main/docs/pocketmac.mp4)

## Run locally

Use macOS 15.2 or newer with Git, Swift and a macOS 15.2+ SDK. Install Command Line Tools with `xcode-select --install` if needed.

```sh
git clone https://github.com/weifuchow/PocketMac.git
cd PocketMac
./DesktopWeb/build.command
open ./PocketMac-Web.app
```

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

The demo uses an animated interface and sample document. It contains no personal desktop footage. The user interface is in Simplified Chinese. For offline checks and profile examples, see the [development guide](Development.md).
