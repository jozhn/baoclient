# BaoClient

独立桌面控制器。基于 BaoCode 2.0.13 的公开源码（8784ed65），参考 Android 0.2.8 的安装包、配对协议和桌面实现。应用入口在 `lib/main.dart`。控制端不需要运行 Claude Code。被控电脑需要运行支持 Link v2 的 BaoCode，并配置好要使用的项目和模型。

## 开发入口

用 IDE 打开仓库根目录。主程序在 [lib/main.dart](lib/main.dart)，测试在 [test/](test/)，桌面平台工程分别在 [windows/](windows/)、[macos/](macos/) 和 [linux/](linux/)。

首次构建前，先运行 [依赖准备脚本](tool/prepare.dart)。脚本从本地 Git 历史或 GitHub 读取固定版本的 BaoCode，应用 [适配补丁](tool/baocode.patch)。Git 跟踪脚本和补丁，生成的 `.build/bao/` 可以重建。构建产物放在 `build/`。

```sh
dart tool/prepare.dart
flutter pub get
flutter run
```

## 0.3.2

回复底部的复制按钮放在最左侧。设备下拉菜单保留设备管理和远程屏幕，文件与变更从右侧栏打开。

## 0.3.0

在「设置 → 语言」中切换中文、英文或跟随系统。会话内容和远端文件名保留原文。输入框下方按原版显示模式、权限和模型，鼠标悬停当前模型可查看远端提供的上下文、推理强度和 Fast 选项。其他模型需先切换才能读取参数。可在「管理模型」中选择现有模型，新增模型和配置服务商需在被控电脑上完成。

点击已发送的消息即可原位编辑。Enter 重发会替换原消息并丢弃后续对话，Shift + Enter 换行，Esc 取消。需要选择是否回退文件时，选项直接显示在编辑框内。底部输入框的草稿独立保留。

## 0.2.9

在 Windows 远程屏幕中，拖动标题文字或空白处移动本机窗口，双击可在最大化与还原之间切换。右上角保留最小化、最大化和关闭按钮。关闭窗口会收起到托盘，左上角的返回按钮用于结束远程查看并回到对话。

## 0.2.7

对话右侧的「文件」和「变更」打开远端项目浏览、搜索、下载、只读预览和差异对比。保留和撤销只作用于此会话的待处理更改。被控端没有通过 Link 提供 Git 提交历史、暂存、提交推送或交互式终端。后台命令输出仍可在「查看 → 更改与任务」中查看。

设置按已配对的电脑、配对新电脑、安全、主题、语言、字号和通知分组，左上角返回当前会话。通知在应用内显示。设置和部分工作区组件支持中英文，少数自定义界面仍为中文。

回复耗时悬停可查看结束时间。速度、金额及 Token 数量依赖被控端的统计字段。遇到超长会话时，最多额外读取 10 页寻找最后一轮的起点，仍缺少数据的字段不显示。Windows 远程屏幕上方可拖动或双击，窗口四边和四角用于本机缩放。

## 0.2.5 托盘

Windows 下关闭窗口或按 Alt+F4 会收起到通知区域，保留对话和连接。单击图标、右键选择「显示」或再次运行程序都可以恢复窗口。右键选择「退出」或在文件菜单选择「退出 BaoClient」可结束进程。若通知区域暂时不可用，窗口会最小化到任务栏。

macOS 通过菜单栏图标显示或退出。Linux 需要桌面环境提供 GTK 3 托盘支持，没有托盘时按系统原有方式关闭。

## 0.2.4 界面更新

有最终回复的轮次会自动收起执行过程，点摘要行可展开或收起步骤。打开对话并加载消息后，客户端会按电脑、会话和更新时间保存本机已读进度。被控端的未读状态不受影响。消息底部的时间和推荐回复与正文左侧对齐。点击右下角的用量圆环可在输入框上方查看上下文面板。子项显示数量及其占已用量的百分比。仅当对方提供有效的当前账号额度时显示套餐用量。点击面板的关闭按钮或再次点击圆环即可收起。

直接引用本仓库的 BaoCode 桌面主题、会话历史、输入工具、侧栏控件和工作区布局。远程会话由 RemoteFeed 适配到原版 ChatHistoryView。相关适配保存在 tool/baocode.patch。

升级前退出旧版，启动新目录中的 BaoClient.exe，已有配对沿用原来的凭据和设备列表。窗口左下角切换主题或管理设备。顶部文件和更改工具在宽窗口中打开可调宽度的侧栏，窄窗口使用对话框。

## 首次连接

1. 控制端在 Windows 上解压完整目录，运行 BaoClient.exe。不要单独复制 exe。
2. 被控端进入 BaoCode 的「设置 → 手机」，开启连接，显示二维码并复制链接。请通过可信渠道传递链接，任何拿到它的人都可能申请配对。
3. 控制端粘贴链接，或选择二维码截图。同一网络也可从「附近的电脑」选择当前正在配对的电脑。
4. 逐组比对两端的四组安全码。全部相同再确认。附近发现方式还需要被控电脑点击允许。对方的手机列表将显示本机电脑名称和 BaoClient。
5. 从左侧选择项目旁的加号开启新对话，或点已有对话。Enter 发送，Shift + Enter 换行。顶部可查看项目文件、更改、任务、扩展和远程屏幕。屏幕默认只读，使用键鼠需要被控电脑授权，再打开控制端的键鼠开关。剪贴板按需传递文本。

左下角可返回设备管理，查看连接类型和往返时间。可保存多台电脑，每次连接一台。支持原版 iroh 直连、中继和自动重连。被控端只允许直连时需有可达地址。跨网时如果链接过期，重新显示二维码取新链接。局域网发现依赖 mDNS 和系统权限，可直接用链接配对。

Windows 私钥使用凭据管理器的 baoclient/link-v2 条目。macOS 和 Linux 私钥在应用支持目录的 identity 文件，权限 0600。devices.json 保存电脑公钥、名称和地址提示，不保存一次性令牌。在线解除配对会通知被控端，离线移除仅清理本地记录，需要在被控电脑上单独撤销授权。

## 构建

使用 Flutter 3.47.5、Dart 3.13.4、rustup 和 Rust 1.97.1。运行准备脚本需要 Git。脚本将固定版本的 BaoCode 依赖恢复到 .build/bao 并应用适配补丁，首次运行可能需要访问 GitHub。bao_iroh 的原生构建钩子会编译 Rust 库。Windows 使用 Visual Studio 桌面 C++ 工具和 Windows SDK。macOS 使用 Xcode，最低部署版本为 12.0。Linux 使用 GTK 3、clang、CMake、Ninja、pkg-config 及 X11 开发包，完整依赖见 .github/workflows/baoclient.yml。

在仓库根目录执行以下命令。

    dart tool/prepare.dart
    flutter pub get
    dart analyze
    flutter test

在当前系统上选择对应命令。

    flutter build windows --release --no-tree-shake-icons
    flutter build macos --release --no-tree-shake-icons
    flutter build linux --release --no-tree-shake-icons

Windows 输出在 build/windows/x64/runner/Release。macOS 输出在 build/macos/Build/Products/Release。Linux 输出在 build/linux/x64/release/bundle。GitHub Actions 的 baoclient 工作流可手动运行，产物未签名。

## 验证范围

在控制器测试前将 BAOCODE_RELAY 环境变量设为本地编译的 baocode-dev/relay 程序绝对路径，可额外验证强制经本地中继的连接。未设置时跳过这一项。在仓库根目录运行 flutter test test/link_host_test.dart 测试原版 LinkHost 与控制器的配对、会话收发、重连和解除配对，测试工作区使用模拟模型。

本次开发在 Windows x64 验证了上述测试与发布构建。实际跨公网连接、真实 Claude Code、远程视频与键鼠、其他桌面系统仍需实机验证。当前提供应用内提醒，未实现后台系统推送、摄像头扫码、远程修改显示分辨率或多机同时在线。扩展仅可查看。移动端仓库无法公开读取，未逐页核对 Android 行为。

上游项目和许可见 https://github.com/baocode-dev/baocode 和仓库根目录 LICENSE。
