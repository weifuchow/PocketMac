<p align="center"><img src="DesktopWeb/Artwork/PocketMac.png" width="104" height="104" alt="PocketMac"></p>
<h1 align="center">PocketMac</h1>
<p align="center"><strong>把 Mac 装进口袋。用手机浏览器，操作同一局域网里的 Mac。</strong></p>
<p align="center">Control your Mac from a phone browser on a trusted local network. No mobile app or relay server required.</p>
<h2 align="center"><a href="https://github.com/weifuchow/PocketMac/releases/download/v0.26.2/PocketMac-Web-0.26.2-macOS-universal.zip">↓ 直接下载 Mac 版 · v0.26.2</a></h2>
<p align="center">macOS 15.2+　·　Apple 芯片与 Intel 通用 ZIP　·　无需编译</p>
<p align="center"><a href="https://github.com/weifuchow/PocketMac/releases/tag/v0.26.2">发布说明与 SHA-256</a>　·　<a href="docs/English.md">English</a>　·　<a href="LICENSE">MIT</a></p>
<p align="center">采用本地临时签名，未经 Apple 公证。首次打开可能出现开发者验证提示。</p>

[![ChatGPT、Antigravity 和飞书的手机适配演示，点击播放完整版](docs/pocketmac.gif)](https://weifuchow.github.io/PocketMac/)

<p align="center"><a href="https://weifuchow.github.io/PocketMac/"><strong>▶ 观看 30 秒演示</strong></a>　·　<a href="https://raw.githubusercontent.com/weifuchow/PocketMac/main/docs/pocketmac.mp4">下载 MP4</a>　·　<a href="docs/Development.md">配置与开发</a></p>

## 三款 Mac 应用的手机深度适配

| 应用 | 在手机上能做什么 |
| --- | --- |
| ChatGPT | 点「会话历史」打开侧栏，滚动查找以前的对话。点「话题内容」收起侧栏，切换时保持缩放比例。 |
| Antigravity | 用专门适配的侧栏按钮切换会话列表与话题正文，在手机上查看代码变更。 |
| 飞书 | 过滤重复的辅助窗口，聚焦主窗口。点「左侧列表」找消息，点「内容详情」看正文。 |

演示使用示例内容与界面动画，连接信息已打码。适配基于 Mac 窗口和控件布局，效果可能随应用版本、窗口宽度变化。

## 源码预览 · 0.30.0

想让 Mac 主屏继续工作，同时在手机上看另一个窗口，可以用实验性的「手机扩展屏」。在 Mac 上带入窗口，确认共享 PocketMac Mobile，手机浏览器就能单指滚动。只想查看一个窗口时，选「共享窗口」即可。扩展屏使用 macOS 私有接口，系统升级后可能失效。

上方免编译包仍是 0.26.2。新版功能需要[从源码构建](docs/Development.md)。查看[使用步骤、采集范围与实测数据](docs/WebCapture.md)。

## 免编译安装

1. [下载通用 ZIP](https://github.com/weifuchow/PocketMac/releases/download/v0.26.2/PocketMac-Web-0.26.2-macOS-universal.zip)，解压后把整个 `PocketMac` 文件夹移到「应用程序」。请保留应用旁边的两份 JSON 配置。
2. 打开文件夹中的 `PocketMac-Web.app`，无需安装 Xcode、Node.js 或手机 App。
3. 如果 macOS 提示无法验证开发者，请先核对来源和[校验文件](https://github.com/weifuchow/PocketMac/releases/download/v0.26.2/PocketMac-Web-0.26.2-macOS-universal.zip.sha256)。只有在确认可信时，再参考 [Apple 的说明](https://support.apple.com/zh-cn/102445)处理。无需关闭系统安全防护。

## 从手机连接

1. 手机和 Mac 接入同一可信局域网。打开 Mac 面板显示的局域网地址。如果面板仅显示本机地址，先点「开启局域网」。
2. 手机点「连接 Mac」，在 Mac 上核对四位数字再允许连接。iPhone 用户也可以在 Safari 里选择「分享 → 添加到主屏幕」。
3. 只看一个窗口，选「共享窗口」。要操作键鼠，选「共享屏幕」，通过系统选屏器选择屏幕，再在 Mac 面板上开启「允许该浏览器操作鼠标和键盘」。首次使用需要在 macOS 辅助功能中允许此应用。
4. 用完后在 Mac 上「断开」。若不再允许已配对设备直接接入，请关闭「测试直连」。

## 手机上怎么用

想看 Mac 上的一个窗口时，点「应用」选择它。竖屏下可以临时收窄 Mac 窗口，退出聚焦时会尝试恢复。要看桌面全貌，选「整个桌面」。

| 想做的事 | 手机上的操作 |
| --- | --- |
| 点击、滚动和放大 | 轻点选中，长按右键，单指滑动滚动，双指捏合缩放。放大后单指平移，双指滚动。 |
| 输入文字 | 先点 Mac 上的输入区，再打开「键盘」。使用网页上的 Mac 键盘、回车和组合键。输入法切换默认发送 Control + 空格。 |
| 切去别的 App | 返回原网页后尝试自动重连。默认等待 30 分钟，单次连接最长 1 小时。锁屏或主动断开会结束共享。 |

## 共享和访问范围

- **仅限可信局域网。** HTTP 和 WebSocket 均为明文。请勿转发端口到公网，也不要在公共网络中共享。手机访问 Mac 显示的地址，本机调试可打开 `http://127.0.0.1:48765/`。
- **测试直连默认开启。** 扫码链接仅可使用一次，有效期 3 分钟。已授权的新页面可以接管共享和键鼠。建议首次连接前关闭「测试直连」，这样每次连接都要在 Mac 上确认。
- **聚焦是显示和操作范围的调整。** 在整屏共享下，浏览器仍可能收到整个屏幕。共享前请关闭私人内容和通知。只需展示一个窗口时，请直接选择只读的「共享窗口」。
- **本地构建使用临时签名。** 重新编译后 macOS 可能要求重新授权。调整应用布局、等待时间和画质可编辑应用旁边的 `WindowProfiles.json`，无需重签。部分应用限制最小宽度，侧栏也会随应用版本变化。

## 从源码构建（可选）

如需修改程序，请安装 Git 和带 macOS 15.2 或更新 SDK 的 Swift 工具链。可用 `xcode-select --install` 安装命令行工具。

```sh
git clone https://github.com/weifuchow/PocketMac.git
cd PocketMac
./DesktopWeb/build.command
open ./PocketMac-Web.app
```

## 开发检查与反馈

开发检查需要 Node.js 和 Python 3。保持主机运行并开启局域网，在源码目录执行 `./PocketMac-Check.command`。它校验签名和网页资源，检查本机与局域网通道，并执行窗口、键盘和重连测试。检查不会配对、共享屏幕或输入文字。

[开发指南](docs/Development.md) 整理了离线测试、画质预设和目录结构。提交反馈时请注明 macOS、浏览器版本以及复现步骤，先遮盖地址、二维码、窗口内容和账号信息。

[MIT License](LICENSE) · © 2026 weifuchow
