# WireDesk

用 Mac 管理自己的 Android 设备。打开一个窗口，选择要控制的手机，通过 USB 或同一可信网络启动 scrcpy。即使插着多台设备，也不用每次复制 ADB 序列号。

**开发阶段 · macOS 13+ · Android**　[协作与设计报告](docs/collaboration.md) · [本地 MCP 路线图](docs/local-mcp.md) · [真机验收清单](docs/verification.md) · [构建记录](https://github.com/realLeoKnox/WireDesk/actions/workflows/verify.yml)

WireDesk 起源于一台屏幕破损、电源键失灵的 Pixel 8 Pro。最初的目标很具体：手机重启后，坐在 Mac 前的人还有办法把它用起来吗？

| 入口 | 能做什么 | 前提 |
| --- | --- | --- |
| 设备列表 | 刷新 ADB 连接，查看授权状态，为多台设备分别启停投屏 | Android 已授权此 Mac |
| Pixel 快捷入口 | 自动选择 USB 或已配对的无线调试，支持只投屏和单次解锁 | 先在本机绑定一台 Pixel 8 Pro |
| 命令行 | 指定连接方式、保持实体屏亮起、检查锁屏、打开交互菜单 | Python 3，见下文 |

SwiftUI 负责设备列表和会话管理，画面显示在独立的 scrcpy 窗口中。Pixel 专用流程由随 Swift 包分发的 Python 助手执行。普通设备列表只提供投屏，不读取钥匙串。每 5 秒刷新设备列表。USB 和无线连接读到相同的有效序列号时合并显示，默认优先 USB，也可在投屏前手动选择。无法核实时分开显示。断线后需要重新启动投屏。

## 后续计划

[本地 MCP Server](docs/local-mcp.md) 将让 Mac 上的智能体读取已授权 Android 设备的控件树，按元素操作并核对结果。首个里程碑只读，默认不截图。当前版本尚未提供 MCP 服务。

## 在 Mac 上运行

### 直接使用应用

从 [GitHub Actions](https://github.com/realLeoKnox/WireDesk/actions/workflows/verify.yml) 打开成功构建，登录 GitHub 后在 Artifacts 中下载与 Mac 架构相符的压缩包。解压至看到 WireDesk.app，拖入「应用程序」。构建产物使用临时签名，未经 Apple 公证。如系统阻止启动，建议在本机从源码构建。

普通投屏只需要 Mac 已安装 ADB 和 scrcpy。Pixel 快捷入口另需 Python 3。可用 Homebrew 安装缺少的工具。

```sh
brew install --cask android-platform-tools
brew install scrcpy
```

### 从源码构建

需要 Xcode 15 或更新版本和 Swift 5.9+。

```sh
git clone https://github.com/realLeoKnox/WireDesk.git
cd WireDesk
bash Scripts/package.sh
open .build/WireDesk.app
```

首次连接时，在手机上启用 USB 调试并确认电脑授权。也可以用 Xcode 打开 `Package.swift`，选择 WireDesk 和 My Mac 后运行。选择侧栏中的手机，点击「开始投屏」。可独立唤醒、休眠、返回或回到主页。普通投屏无需绑定或保存 PIN。右下角「活动记录」可查看进程错误。

无线调试需要先在手机开发者选项中配对。用 `adb pair` 时填配对页的地址与端口，配对后在侧栏「无线连接」选择发现的 TLS 服务，或填写无线调试主页显示的 IPv4 地址与连接端口。两者可能不同。用 `adb mdns services` 检查广播，最终连接状态以 `adb devices -l` 为准。

## Pixel 8 Pro 快捷入口（实验性）

以下命令均在仓库根目录执行。先接上已授权的 USB 数据线。绑定时确认设备尾号，保持只有一台 Pixel 8 Pro 通过 USB 连接。其他型号可继续使用普通设备列表。

```sh
python3 Sources/WireDesk/wiredesk.py --bind
python3 Sources/WireDesk/wiredesk.py --mirror --screen-on
```

关闭旧投屏后再开始下一次会话。想使用单次解锁时，先运行无密码诊断，再按 macOS 钥匙串提示完成一次配置。

```sh
python3 Sources/WireDesk/wiredesk.py --check
python3 Sources/WireDesk/wiredesk.py --setup
```

以后可从窗口点击「解锁并投屏」，或执行一条命令：

```sh
python3 Sources/WireDesk/wiredesk.py
```

启动时优先 USB，其次复用现有无线连接或发现目标的 TLS 服务。默认关闭实体屏。已经解锁就保留当前应用。检测到锁屏后，助手尝试激活 scrcpy，发送回车、数字 PIN 和必要的确认回车。遇到焦点变化或状态异常会停止，不自动重试。macOS 可能另行请求钥匙串或控制权限。

| 参数 | 行为 |
| --- | --- |
| `--mirror` | 仅投屏，不自动输入 |
| `--screen-on` | 保持实体屏可见，首次测试推荐 |
| `--mode usb` / `--mode wifi` | 只选指定传输方式 |
| `--menu` | 保留旧版交互菜单，可手动唤醒或休眠 |
| `--check` | 以空格键测试输入路径，不读取 PIN |
| `--setup` | 新建或更新钥匙串条目 |

## 隐私与使用边界

- 仅用于自己控制并已配对的设备。请先审阅源码，使用可信的 Mac 与局域网。设备序列号用于选机，不能替代安全配对。
- 绑定信息位于本机 `~/Library/Application Support/WireDesk/device.local`。PIN 保存在登录钥匙串的 `Pixel8Pro-PIN` 项目中，账户为绑定序列号。重新绑定或删除仓库不会清理旧项目，可在「鑰匙圈存取」中手动删除。运行时 PIN 会短暂出现在助手进程内存中。
- 只在正常、空白的机主数字锁屏上使用自动输入。窗口名无法证明当前输入框为空。误触、SIM PIN、紧急拨号、其他用户或未知弹窗场景请选择「仅投屏」。没有实现后台持续解锁、无人值守恢复或断线无缝切换。
- 脚本和 Xcode 启动的应用可能分别需要 macOS 授权。只给可信程序必要的权限。不要在 issue、命令参数、截图或日志中提交 PIN、真实序列号和无线地址。

## 开发与验证

```sh
python3 -B -m unittest discover -s Tests -b
swift test
```

Python 测试模拟 ADB、焦点、钥匙串和按键发送。Swift 测试覆盖设备列表解析、连接合并、USB 优先与无线服务筛选。两者都无法代替真机测试。当前尚未完成 SwiftUI 与完整自动解锁的真机验收。

| 路径 | 内容 |
| --- | --- |
| [Sources/WireDesk](Sources/WireDesk) | SwiftUI 窗口、ADB 输出解析、进程管理和 Pixel 助手 |
| [Tests](Tests) | Python 模拟测试与 Swift XCTest |
| [docs](docs) | 协作记录、取舍与真机验证步骤 |

相关项目：[scrcpy](https://github.com/Genymobile/scrcpy) · [Android Debug Bridge](https://developer.android.com/tools/adb) · [GrapheneOS](https://grapheneos.org/features)。WireDesk 调用本机已安装的工具，仓库没有打包这些工具的二进制文件。
