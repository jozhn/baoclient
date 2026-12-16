# <img src="assets/app_icon.png" width="36" alt=""> BaoClient

[English](README.md) · **简体中文**

**换一台电脑，接着用 [BaoCode](https://github.com/baocode-dev/baocode) 里的同一段对话。**

在工作站上启动编程任务，出门后用笔记本打开 BaoClient，就能继续提问、处理权限请求、查看智能体改过的文件，决定哪些修改要保留。项目、智能体和模型配置都留在工作站上。

**[下载 v0.1.2](#下载-baoclient)** · [配对两台电脑](#配对两台电脑) · [审查变更](#审查变更) · [从源码构建](#从源码构建) · [下载 BaoCode](https://baocode.dev/zh/download)

![浅色主题下的 BaoClient。左侧是项目和会话，中间讨论累计爬升的计算，右侧打开了远端的 TypeScript 文件。](docs/screenshots/workspace-zh.png)

*截图由 Windows 版 BaoClient 的 Flutter 界面渲染，使用示例项目、对话和用量数据。*

## 下载 BaoClient

在控制端安装 BaoClient。被控端需要运行 [BaoCode](https://baocode.dev/zh/download)。下表通过 Cloudflare 镜像提供下载。如果下载失败，可改用 [GitHub Releases](https://github.com/jozhn/baoclient/releases/latest)。

| 系统 | 安装包 | 压缩包 |
| --- | --- | --- |
| Windows x64 | [安装程序](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-windows-x64-setup.exe) | [便携版 ZIP](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-windows-x64-portable.zip) |
| Windows ARM64 | [安装程序](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-windows-arm64-setup.exe) | [便携版 ZIP](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-windows-arm64-portable.zip) |
| macOS · Apple 芯片和 Intel | [通用版 DMG](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-macos-universal.dmg) | [应用 ZIP](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-macos-universal.zip) |
| Linux x64 | [DEB](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-linux-amd64.deb) | [tar.gz](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-linux-amd64.tar.gz) |
| Linux ARM64 | [DEB](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-linux-arm64.deb) | [tar.gz](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-linux-arm64.tar.gz) |

多数 Intel 和 AMD 电脑选 **x64**。Windows 便携版请完整解压后运行 `BaoClient.exe`。Mac 上打开 DMG，拖入「应用程序」。Debian 和 Ubuntu 用户可直接选择 DEB。

**v0.1.2** · [更新说明](https://github.com/jozhn/baoclient/releases/tag/v0.1.2) · [SHA-256 校验文件](https://dl.bytegame.net/releases/v0.1.2/SHA256SUMS.txt)

Windows 和 Linux 安装包未签名。macOS 应用使用临时签名，未经 Apple 公证。首次打开时，系统可能提示无法验证开发者。

## 配对两台电脑

| 电脑 | 准备工作 |
| --- | --- |
| **被控端** · 运行项目的电脑 | 安装支持 Link v2 的 BaoCode，打开项目，配置好智能体或模型。连接期间保持 BaoCode 运行。 |
| **控制端** · 你手边的电脑 | 运行 Windows、macOS 或 Linux 版 BaoClient。可以直接使用被控端已安装的 Claude Code。 |

1. **在被控端**打开 BaoCode 的「设置 → 手机」，开启「允许手机连接」，依次点击「显示二维码 → 复制链接」。BaoClient 和手机端共用这套配对流程。
2. **在控制端**进入 BaoClient 的「配对新电脑」，粘贴链接，点击「连接电脑」。也可以直接打开二维码截图。两台电脑在同一局域网时，保持被控端二维码可见，就能从「附近的电脑」里选择它。
3. **逐组核对两边的四组安全码**。完全相同再点击「一致，完成配对」。如果通过附近发现发起配对，还需要在被控端点击「允许」。安全码有任何差异都应取消。
4. 从侧边栏选择已有会话，或点击「新对话」。可以保存多台电脑的配对记录，通过设备菜单切换，每次连接一台。

请妥善保管配对链接和二维码。左下角会显示连接方式和往返延迟。Bao Link 使用 iroh 建立端到端加密连接，优先直连，需要时经中继转发。

<details>
<summary>配对信息保存在什么地方？</summary>

Windows 将控制端密钥保存在凭据管理器的 `baoclient/link-v2` 条目中。macOS 和 Linux 将密钥写入应用支持目录下的 `identity` 文件，权限为 `0600`。`devices.json` 记录已配对的电脑、连接地址、偏好设置和本机已读进度，不保存一次性配对令牌。

</details>

## 审查变更

示例里的徒步应用把起点海拔也算成了爬升，导致结果多出 840 米。先打开「文件」阅读计算逻辑，再切到「变更」对照修改前后的代码。你可以保留算法修复，单独撤销另一个文件的改动。

![深色主题下的变更面板。红绿差异标出了海拔计算逻辑的变化，可以对单个文件或整个会话执行保留和撤销。](docs/screenshots/review-zh.png)

文件预览为只读。「变更」列出当前会话中尚未处理的修改。Git 历史、暂存、提交、推送和交互式终端仍在被控端操作。后台任务的输出可以在「查看 → 更改与任务」里查看。

## 跟进编程任务

- **对话与审批**　实时查看回复，回答追问，允许或拒绝操作，也可以停止正在进行的任务。点击已完成一轮的摘要行，即可展开执行步骤。
- **原位编辑**　点击已发送的消息直接修改。重新发送会替换原消息，并丢弃后续对话。按 <kbd>Esc</kbd> 取消，底部输入框的草稿会单独保留。
- **模型与权限**　从被控端提供的模型中选择。将鼠标放在当前模型上，可以查看可用的上下文大小、推理强度和 Fast 开关。新增服务商需要在被控端配置。
- **文件与图片**　可以添加本机附件、用 `@` 引用项目文件，或把远端文件下载到本机。右侧栏可在文件树、预览和变更之间切换。
- **远程屏幕**　默认只读。需要操作键鼠时，先在被控端的 BaoCode 授权，再开启 BaoClient 的「键鼠」开关。剪贴板文本仅在你主动操作时传输。

### 上下文和用量

点击右下角的圆环，查看当前对话占用了多少上下文。面板按类别列出 Token 数量及其占已用量的比例。只有被控端提供有效的套餐数据时，才会显示套餐用量。

![输入框上方的上下文面板，展示系统提示词、规则、工具和对话消息的占比，以及不同时间窗口的套餐用量。](docs/screenshots/usage-zh.png)

回复底部按可用数据展示耗时、生成速度、预估费用和 Token 数量。把鼠标放在耗时上，可以查看回复结束时间。

## 搜索和外观

用 <kbd>Ctrl</kbd> + <kbd>P</kbd>（macOS 用 <kbd>⌘</kbd> + <kbd>P</kbd>）搜索对话标题、已加载的消息、当前项目文件、操作和设置。选择一条消息可定位到对应对话。打开「技能」可按项目查看插件、MCP、技能和子智能体，所有条目均为只读。

![搜索浮层按智能体、文件、操作和设置筛选结果。](docs/screenshots/search-zh.png)

<details>
<summary>查看外观设置</summary>

在「设置 → 外观」中切换主题，调整界面大小、代码字号、对话宽度和缩略图位置。

![外观页展示颜色主题、消息样式、回复滚动和对话缩略图选项。](docs/screenshots/appearance-zh.png)

</details>

## 连接问题

| 遇到的情况 | 处理方法 |
| --- | --- |
| 「附近的电脑」里找不到被控端 | 确认两台电脑在同一局域网，并已开启局域网发现。如果网络限制 mDNS，直接粘贴配对链接。 |
| 配对链接过期 | 在被控端重新生成二维码，复制新链接。 |
| 在家能连接，换个网络就连不上 | 检查被控端的中继设置。如果选择「仅直连」，控制端所在的网络必须能访问被控端地址。 |
| 想撤销某台电脑的访问权限 | 在线时解除配对，或在被控端的「设置 → 手机」中移除该设备。离线移除本地记录后，被控端的授权仍然有效。 |

在 Windows 上，关闭窗口会让 BaoClient 收入系统托盘并保持连接。右键点击托盘图标，选择「显示」恢复窗口，选择「退出」结束进程。

## 更新

**设置 → 更新** 会展示 [GitHub Releases](https://github.com/jozhn/baoclient/releases) 的更新说明。BaoClient 默认在启动时立即检查更新，之后每 30 分钟检查一次，发现新版本时自动下载适合本机的安装包。

BaoClient 优先使用 `dl.bytegame.net` 镜像，先验证更新清单的 Ed25519 签名，再按清单中的 SHA-256 校验安装包。镜像不可用或验证失败时，BaoClient 会直接从 GitHub 获取版本信息、安装包和 SHA-256 校验值。

下载完成后，在更新提示或 **设置 → 更新** 中点击 **安装并重启**。BaoClient 会再次校验安装包，在原位置更新并自动重新打开。取消系统授权后，已下载的包会保留，可稍后重试。

- Windows 安装版和便携版均可原地更新，便携版保留便携模式。
- macOS 使用应用 ZIP，校验应用标识、版本和代码签名。请先把应用从磁盘映像移到可写目录。系统需要授权时，选择 BaoClient 所在的文件夹。仅有 DMG 的版本需手动安装。
- Linux DEB 版通过系统授权安装，需要 `pkexec` 和 `dpkg`。便携版使用相应架构的 tar.gz，请将应用解压到单独的可写目录。

选择 **仅手动检查** 可自行决定何时检查与下载，选择 **关闭** 可停用检查。

## 从源码构建

准备 Git、Flutter **3.47.5**（Dart **3.13.4**）和 rustup，通过 rustup 安装 Rust **1.97.1**。各平台的原生依赖见[桌面构建工作流](.github/workflows/baoclient.yml)。Windows x64 已在本机验证，macOS 和 Linux 仍需在对应系统上验证。

| 目标平台 | 原生工具 | 发布产物 |
| --- | --- | --- |
| Windows x64 | Visual Studio 的「使用 C++ 的桌面开发」工作负载和 Windows SDK | `build/windows/x64/runner/Release/` |
| macOS 12 及以上 | Xcode | `build/macos/Build/Products/Release/BaoClient.app` |
| Linux x64 | Clang、CMake、Ninja、pkg-config、GTK 3 和 X11 开发库 | `build/linux/x64/release/bundle/` |

在仓库根目录执行以下命令。首次构建时，**先运行依赖准备脚本，再执行 `flutter pub get`**。

```sh
rustup toolchain install 1.97.1 --profile minimal
dart tool/prepare.dart
flutter pub get
flutter run -d windows
```

在 macOS 或 Linux 上，把 `windows` 换成 `macos` 或 `linux`。构建发布版时运行 `flutter build windows --release --no-tree-shake-icons`，同样替换目标平台。

[准备脚本](tool/prepare.dart)将 [BaoCode 的固定版本 8784ed65](https://github.com/baocode-dev/baocode/tree/8784ed654c97cc747cf82faa7c52162b200437c2) 检出到 `.build/bao/`，再应用[桌面适配补丁](tool/baocode.patch)。脚本优先读取本地 Git 历史，找不到时会从 GitHub 拉取。重新执行脚本会还原依赖目录，请将自己的修改保存在 Git 跟踪的源码或补丁里。

维护者也可在 [GitHub Actions](https://github.com/jozhn/baoclient/actions/workflows/baoclient.yml) 中选择 **Run workflow** 手动构建。推送和提交 PR 都不会触发打包。

### 测试与截图

```sh
dart analyze
flutter test
```

将环境变量 `BAOCODE_RELAY` 设为本机 [BaoCode 中继程序](https://github.com/baocode-dev/relay)的绝对路径，即可额外验证强制经过中继的连接。[主机集成测试](test/link_host_test.dart)使用 BaoCode 的 LinkHost 和模拟工作区，验证配对、对话、重连与解除配对。

在 Windows 上运行 `flutter test tool/readme_screenshots.dart` 可以重新生成中英文截图。[截图脚本](tool/readme_screenshots.dart)使用本机字体和示例数据，运行时不会连接你已配对的电脑。

## 源码与许可

可以从[桌面入口](lib/main.dart)、[连接与配对](lib/client.dart)、[对话](lib/chat.dart)、[文件与变更](lib/remote_panel.dart)或[远程屏幕](lib/screen.dart)开始阅读。

BaoClient 是基于 [BaoCode](https://github.com/baocode-dev/baocode) 开发的社区桌面控制器，复用了原版工作区组件、Bao Link 和屏幕共享功能。项目采用 [GNU 通用公共许可证第 3 版](LICENSE)，第三方组件保留各自的许可证。
