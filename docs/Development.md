# 配置与开发

[返回首页](../README.md) · [Web 采集、扩展屏与手机适配评估](WebCapture.md)

## 修改手机体验

把 `WindowProfiles.json` 与应用放在同一目录。主机会读取有效更新，配置校验失败时保留上一份有效设置。建议先运行预检，在当前应用上确认操作范围后再应用。

| 配置 | 作用 |
| --- | --- |
| `reconnectMinutes` | 后台断线后的等待时间，受单次会话时限约束 |
| `stream` | 帧率上限、运动画质、静止后高清帧延时 |
| `defaults.layout` | 通用布局、窄屏和横屏覆盖项 |
| `overrides` | 按 macOS Bundle ID 设置窗口宽度、视区和手势 |
| `apps` | ChatGPT、Antigravity 等应用的侧栏触发方式和几何参数 |

预检用下面的命令。它们会运行配置和触摸回归，通过后给出结果。需要写入时，在对应命令尾部加 `--apply`。调整画质也可以双击 `PocketMac-Tune.command`。

```sh
python3 -I -B Tests/tune_window.py preset weak
python3 -I -B Tests/tune_window.py stream '{"phoneScroll":false}'
python3 -I -B Tests/tune_window.py com.apple.finder '{"minWidth":560}'
```

`MotionPresets.json` 提供日常、弱网和原版三组预设。普通桌面日常模式目标上限为 30 帧，紧凑扩展屏可选 60 帧档，弱网为 24 帧，实际流畅度受屏幕分辨率、网络和手机解码能力影响。

## 离线检查

需要 Swift、Node.js 和 Python 3。以下流程只在 `.build` 下生成候选应用和测试文件，不替换项目根目录的应用，也不会发起远程控制。

```sh
./DesktopWeb/build.command --stage
/bin/zsh Tests/verify-profiles.command --check-phone-compat --check-feishu --check-tracking
/bin/zsh Tests/verify-recovery.command
POCKETMAC_APP=.build/PocketMac-Web.app /bin/zsh Tests/verify-mobile.command
```

如果根目录的主机已启动且开启局域网，可执行 `./PocketMac-Check.command`。本机端口为 HTTP 48765 和 WebSocket 48767，局域网端口为 HTTP 48766 和 WebSocket 48768。它只访问本机已有监听地址，不扫描网络。延迟数据只反映本机网络栈。真实手机手势、无线画质和系统授权需要在设备上验证。

### 单独测试滚动编码

这个对照测试只用程序生成的文字网格，不会创建显示器或采集桌面。详细条件和图形自检入口见[采集评估](WebCapture.md)。

~~~sh
mkdir -p .build/cache
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx15.2" -module-cache-path .build/cache -parse-as-library DesktopWeb/Frames.swift DesktopWeb/PhonePatch.swift DesktopWeb/RenderSettings.swift Tests/ScrollBench.swift -o .build/ScrollBench
.build/ScrollBench
~~~

## 打包通用版

执行 `./DesktopWeb/release.command`，脚本会独立编译 arm64 与 x86_64，合并并进行本地临时签名。解压回验通过后，ZIP 和 SHA-256 文件位于 `.build/releases/`。脚本不会替换已安装的主机，不会执行 Apple 公证或上传操作。

## 代码索引

| 位置 | 职责 |
| --- | --- |
| `DesktopWeb/WebHost.swift`、`DirectAccess.swift` | Mac 面板、连接确认、共享状态、暂停恢复 |
| `Sources/`、`DesktopWeb/Transport.swift` | 物理网卡选择、本地 HTTP 与 WebSocket |
| `DesktopWeb/Frames.swift`、`PhonePatch.swift`、`RenderSettings.swift` | 屏幕帧编码和动态参数 |
| `DesktopWeb/Focus.swift`、`WindowProfiles.swift`、`WindowReader.swift` | 窗口识别、聚焦、配置和按需阅读 |
| `DesktopWeb/Controls.swift`、`Client/` | 输入、手机触摸、键盘与浏览器显示 |
| `DesktopWeb/Artwork/` | 图标原稿和多尺寸 ICNS 封装 |
| `Tests/` | 离线回归、本机检查和独立辅助测试窗口 |

提交改动时请说明测试设备、窗口模式、预期和实际结果。不要提交真实会话、配对链接、私有配置、应用包或本机日志。
