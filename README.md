# <img src="assets/app_icon.png" width="36" alt=""> BaoClient

**English** · [简体中文](README_CN.md)

**Continue a [BaoCode](https://github.com/baocode-dev/baocode) session from another computer.**

Start a coding task on your workstation, then open the same conversation on your laptop. You can answer an approval request, inspect the files the agent changed, and decide what to keep. The project, agent, and model configuration stay on the workstation.

**[Download v0.1.2](#download-baoclient)** · [Pair two computers](#pair-two-computers) · [Review changes](#review-changes) · [Build from source](#build-from-source) · [Get BaoCode](https://baocode.dev/download)

![BaoClient in Bao Light. The project sidebar, a conversation about elevation gain, and the remote TypeScript file appear side by side.](docs/screenshots/workspace-en.png)

*BaoClient on Windows. The screenshots use the app’s own Flutter widgets with a sample project, conversations, and usage data.*

## Download BaoClient

Install BaoClient on the computer you want to work from. Run [BaoCode](https://baocode.dev/download) on the host. The links below use the Cloudflare mirror. If a download fails, use [GitHub Releases](https://github.com/jozhn/baoclient/releases/latest).

| Platform | Installer | Archive |
| --- | --- | --- |
| Windows x64 | [Setup EXE](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-windows-x64-setup.exe) | [Portable ZIP](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-windows-x64-portable.zip) |
| Windows ARM64 | [Setup EXE](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-windows-arm64-setup.exe) | [Portable ZIP](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-windows-arm64-portable.zip) |
| macOS · Apple silicon and Intel | [Universal DMG](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-macos-universal.dmg) | [App ZIP](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-macos-universal.zip) |
| Linux x64 | [DEB](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-linux-amd64.deb) | [tar.gz](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-linux-amd64.tar.gz) |
| Linux ARM64 | [DEB](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-linux-arm64.deb) | [tar.gz](https://dl.bytegame.net/releases/v0.1.2/BaoClient-0.1.2-linux-arm64.tar.gz) |

Most Intel and AMD PCs use **x64**. For portable Windows builds, extract the entire ZIP before running `BaoClient.exe`. On a Mac, open the DMG and drag BaoClient into Applications. Debian and Ubuntu users can install the DEB.

**v0.1.2** · [Release notes](https://github.com/jozhn/baoclient/releases/tag/v0.1.2) · [SHA-256 checksums](https://dl.bytegame.net/releases/v0.1.2/SHA256SUMS.txt)

Windows and Linux packages are unsigned. The macOS app has an ad hoc signature and has not been notarized by Apple. Your system may warn that it cannot verify the developer.

## Pair two computers

| Computer | What you need |
| --- | --- |
| **Host** · where the code runs | BaoCode with Link v2, an open project, and a working agent or model. Leave BaoCode running. |
| **Client** · where you want to work | BaoClient for Windows, macOS, or Linux. You can use the host’s Claude Code installation without installing it again here. |

1. **On the host**, open **Settings → Mobile**, enable **Allow Phones to Connect**, then select **Show QR Code → Copy Link**. BaoClient uses the same pairing flow as the phone app.
2. **In BaoClient**, open **Pair a computer**. Paste the link and select **Connect**, or open a screenshot of the QR code. On the same network, you can also select the host under **Nearby computers** while its QR code is visible.
3. **Compare all four groups of digits** on both screens. If they match, select **Codes match, pair**. Nearby pairing also requires approval on the host. Cancel if the codes differ.
4. Open a conversation in the sidebar or choose **New Chat**. Use the device menu to switch computers. BaoClient remembers multiple hosts and connects to one at a time.

Keep pairing links and QR images private. The lower-left corner shows the connection type and round-trip time. Bao Link uses end-to-end encryption over iroh, with a direct path when available and a relay when needed.

<details>
<summary>Where BaoClient stores your pairing</summary>

Windows stores the client key in Credential Manager under `baoclient/link-v2`. macOS and Linux use an `identity` file with permissions `0600` in the application support directory. The `devices.json` file records paired computers, connection hints, preferences, and local read markers. It excludes the one-time pairing token.

</details>

## Review changes

In this example, a hiking app counts the trail’s starting altitude as a climb. Open **Files** to read the implementation, then **Changes** to compare the agent’s patch with the original. You can keep the fix in one file and undo a separate edit in another.

![BaoClient in Bao Dark. The Changes panel shows the original and modified elevation calculation, with actions for one file or the entire chat.](docs/screenshots/review-en.png)

The file viewer is read-only. **Changes** lists pending edits from the current conversation. Use the host for Git history, staging, commits, pushes, and interactive terminals. Background task output is available under **View → Changes and tasks**.

## Follow a task through to completion

- **Conversations.** Watch replies stream in, answer questions, approve or deny actions, and stop a running turn. Click a completed turn’s summary to expand its steps.
- **Inline editing.** Click a sent message to edit it in place. Resending replaces that message and discards later conversation turns. Press <kbd>Esc</kbd> to cancel. Your draft in the bottom composer stays separate.
- **Models and permissions.** Pick a model offered by the host. Hover over the selected model to see its available context sizes, reasoning levels, and Fast setting. Configure new providers on the host.
- **Files and images.** Attach a local file, mention a project file with `@`, or download a remote file. The file tree and preview share the right panel with Changes.
- **Remote screen.** Start in view-only mode. To use your keyboard and mouse, grant permission in BaoCode and enable control in BaoClient. Clipboard text moves only when you request it.

### Context and usage

Click the ring in the lower-right corner to see how much context the conversation uses. The panel shows each category’s token count and share of the used context. Plan limits appear only when the host reports them.

![Context usage in BaoClient. The panel breaks down system instructions, rules, tools, and messages and shows the available plan usage windows.](docs/screenshots/usage-en.png)

The reply footer shows elapsed time, token speed, estimated cost, and token count when available. Hover over the duration for the completion time.

## Search and appearance

Press <kbd>Ctrl</kbd> + <kbd>P</kbd> (<kbd>⌘</kbd> + <kbd>P</kbd> on macOS) to search conversation titles, loaded messages, files in the current project, actions, and settings. Select a message to open its conversation. **Skills** lets you browse plugins, MCP servers, skills, and subagents by project in a read-only view.

![The search palette shows recent conversations, file search, actions, and settings.](docs/screenshots/search-en.png)

<details>
<summary>See appearance settings</summary>

Open **Settings → Appearance** to choose a theme, adjust interface and code font sizes, or change the chat width and minimap position.

![Appearance settings for the color theme, message style, reply scrolling, and chat minimap.](docs/screenshots/appearance-en.png)

</details>

## Connection tips

| If you see this | Try this |
| --- | --- |
| The host is missing from Nearby computers | Check that both machines are on the same LAN and that discovery is enabled. Use a pairing link if the network blocks mDNS. |
| A pairing link has expired | Generate a new QR code on the host and copy its new link. |
| Pairing works at home but fails elsewhere | Check the host’s relay settings. Direct-only mode needs an address reachable from the client’s network. |
| You want to revoke access | Unpair while connected, or remove the client from **Settings → Mobile** on the host. Removing an offline record locally leaves the host’s authorization in place. |

On Windows, closing the window keeps BaoClient connected in the system tray. Select **Show** to reopen it or **Exit** to quit.

## Updates

**Settings → Updates** shows release notes from [GitHub Releases](https://github.com/jozhn/baoclient/releases). By default BaoClient checks at startup and every 30 minutes, then downloads the installer for your platform when an update is available.

BaoClient first checks the `dl.bytegame.net` mirror. It verifies the update manifest’s Ed25519 signature and checks the installer’s SHA-256 against the signed manifest. If the mirror is unavailable or verification fails, BaoClient gets the release and its SHA-256 checksum directly from GitHub.

Click **Install and restart** in the download notification or **Settings → Updates**. BaoClient verifies the download again, updates in place and reopens. If you cancel a system authorization prompt, the download stays available for another attempt.

- Windows supports installed and portable copies. Portable copies stay portable.
- macOS uses the app ZIP and checks the bundle identifier, version and code signature. Move BaoClient off the disk image into a writable folder first. If prompted, select the folder containing BaoClient to grant access. DMG-only releases require manual installation.
- Linux DEB installations use `pkexec` and `dpkg` with system authorization. Portable copies use the matching tar.gz archive and need a dedicated writable directory.

Choose **Check manually** to check and download on demand, or **Off** to disable checks.

## Build from source

Use Git, Flutter **3.47.5** with Dart **3.13.4**, and Rust **1.97.1** via rustup. The [desktop build workflow](.github/workflows/baoclient.yml) lists the native dependencies for each platform. Windows x64 has been tested locally. The macOS and Linux targets still need verification on those systems.

| Target | Native tools | Release output |
| --- | --- | --- |
| Windows x64 | Visual Studio with Desktop development with C++ and the Windows SDK | `build/windows/x64/runner/Release/` |
| macOS 12+ | Xcode | `build/macos/Build/Products/Release/BaoClient.app` |
| Linux x64 | Clang, CMake, Ninja, pkg-config, GTK 3 and X11 development libraries | `build/linux/x64/release/bundle/` |

From the repository root, prepare the dependency **before** running `flutter pub get`.

```sh
rustup toolchain install 1.97.1 --profile minimal
dart tool/prepare.dart
flutter pub get
flutter run -d windows
```

Replace `windows` with `macos` or `linux` for your platform. For a release build, run `flutter build windows --release --no-tree-shake-icons` with the same target substitution.

The [preparation script](tool/prepare.dart) checks out [BaoCode at 8784ed65](https://github.com/baocode-dev/baocode/tree/8784ed654c97cc747cf82faa7c52162b200437c2) into `.build/bao/` and applies the [desktop integration patch](tool/baocode.patch). It uses local Git history when available and otherwise fetches the pinned revision from GitHub. Keep your own changes in the tracked source and patch files. Running the script again restores the dependency checkout.

Maintainers can also select **Run workflow** in [GitHub Actions](https://github.com/jozhn/baoclient/actions/workflows/baoclient.yml). Pushes and pull requests do not trigger packaging.

### Tests and screenshots

```sh
dart analyze
flutter test
```

Set `BAOCODE_RELAY` to the absolute path of a local [BaoCode relay](https://github.com/baocode-dev/relay) executable to include the relay-only connection test. The [host integration test](test/link_host_test.dart) exercises pairing, chat, reconnection, and unpairing against BaoCode’s LinkHost with a mock workspace.

To regenerate the English and Chinese screenshots on Windows, run `flutter test tool/readme_screenshots.dart`. The [renderer](tool/readme_screenshots.dart) uses local fonts and sample data. It does not connect to your paired computers.

## Source and license

Start with [the desktop app](lib/main.dart), [connection and pairing](lib/client.dart), [chat](lib/chat.dart), [files and changes](lib/remote_panel.dart), or [remote screen](lib/screen.dart).

BaoClient is a community desktop companion built on [BaoCode](https://github.com/baocode-dev/baocode). It reuses BaoCode’s workbench components, Bao Link, and screen sharing support. See the [GNU General Public License v3.0](LICENSE). Third-party components retain their own licenses.
