part of 'main.dart';

extension _InfoPages on _SettingsViewState {
  Future<void> openTarget(String target) async {
    if (!await openExternal(target) && mounted) {
      toast(tr('无法打开 $target', 'Could not open $target'));
    }
  }

  Widget aboutPage() {
    final host = repository.substring('https://'.length);
    SettingsRow link(
      String label,
      String description,
      String url, {
      bool star = false,
    }) => SettingsRow(
      label: label,
      description: description,
      trailing: IdeButton(
        label: star
            ? tr('去 GitHub 点 Star', 'Star on GitHub')
            : tr('打开', 'Open'),
        secondary: !star,
        icon: star ? Codicons.star : null,
        onPressed: () => openTarget(url),
      ),
    );
    return SettingsPage(
      title: title(_Section.about),
      lead: Padding(
        padding: const EdgeInsets.fromLTRB(8, 18, 8, 0),
        child: Row(
          children: [
            Image.asset(
              'assets/app_icon.png',
              width: 72,
              height: 72,
              filterQuality: FilterQuality.high,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'BaoClient',
                        style: SettingsText.title.copyWith(fontSize: 17),
                      ),
                      Text(
                        '${tr("版本", "Version")} $appVersion ($buildNumber)',
                        style: TextStyle(
                          color: AppColors.textFaint,
                          fontSize: 12,
                          fontFamily: AppFonts.mono,
                          fontFamilyFallback: AppFonts.monoFallbacks,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr(
                      '在另一台电脑上连接 BaoCode，继续对话、审查变更或查看远程屏幕。',
                      'Connect to BaoCode on another computer to continue chats, review changes, and view its screen.',
                    ),
                    style: SettingsText.lead,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr(
                      'BaoClient 免费开源。如果它对你有帮助，欢迎在 GitHub 上点个 Star。',
                      'BaoClient is free and open source. If you find it useful, give it a star on GitHub.',
                    ),
                    style: SettingsText.description,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      children: [
        SettingsCard(
          children: [
            link(
              'GitHub',
              '$host · ${tr("免费开源，GPL-3.0 许可证", "Open source, GPL-3.0 license")}',
              repository,
              star: true,
            ),
            link(tr('官网', 'Website'), host, repository),
            link(
              tr('更新日志', 'Changelog'),
              tr('查看每个版本的更新内容', 'See what changed in each release.'),
              '$repository/releases',
            ),
            link(
              tr('反馈问题', 'Report an issue'),
              tr(
                '在 GitHub 上提交问题，或查看已有反馈',
                'Open an issue on GitHub or browse existing reports.',
              ),
              '$repository/issues',
            ),
            SettingsRow(
              label: tr('设备 ID', 'Device ID'),
              below: [
                SelectableText(
                  prefs.key.id,
                  style: SettingsText.path,
                  contextMenuBuilder: ideInputMenu,
                ),
              ],
              trailing: IdeButton(
                label: tr('复制', 'Copy'),
                icon: Codicons.copy,
                secondary: true,
                onPressed: () => guard(() async {
                  await Clipboard.setData(ClipboardData(text: prefs.key.id));
                  if (mounted) toast(tr('设备 ID 已复制', 'Device ID copied'));
                }),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget updatesPage() => ListenableBuilder(
    listenable: c.updates,
    builder: (context, _) {
      final service = c.updates;
      final release = service.release;
      final options = {
        UpdateMode.automatic: tr('自动检查并下载', 'Check and download automatically'),
        UpdateMode.manual: tr('仅手动检查', 'Check manually'),
        UpdateMode.none: tr('关闭', 'Off'),
      };
      final date = service.lastChecked;
      final material = MaterialLocalizations.of(context);
      final stamp = date == null
          ? tr('尚未检查', 'Never checked')
          : '${tr("上次检查", "Last checked")}  ${material.formatMediumDate(date)} ${material.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
      return SettingsPage(
        title: title(_Section.updates),
        description: tr(
          '优先使用 $updateHost 镜像，验证更新清单的签名和安装包的 SHA-256。镜像不可用或验证失败时改用 GitHub。',
          'BaoClient verifies the manifest signature and installer SHA-256 from the $updateHost mirror. If the mirror is unavailable or verification fails, it uses GitHub.',
        ),
        children: [
          SettingsCard(
            children: [
              SettingsRow(
                label: tr('当前版本', 'Current version'),
                description: '${service.version} · $stamp',
                trailing: IdeButton(
                  label: tr('检查更新', 'Check for updates'),
                  icon: Codicons.refresh,
                  secondary: true,
                  onPressed: service.busy || service.mode == UpdateMode.none
                      ? null
                      : service.check,
                ),
              ),
              updateStatusRow(service),
            ],
          ),
          SettingsCard(
            children: [
              SettingsRow(
                label: tr('更新方式', 'Update mode'),
                description: tr(
                  '自动模式在启动时立即检查，之后每 30 分钟检查一次，下载后由你安装。',
                  'Automatic checks run at startup and every 30 minutes. You choose when to install.',
                ),
                trailing: SettingsDropdown(
                  current: options[service.mode]!,
                  semanticLabel: tr('更新方式', 'Update mode'),
                  entries: () => [
                    for (final item in options.entries)
                      IdeMenuAction(
                        item.value,
                        checked: service.mode == item.key,
                        onSelected: () {
                          save(() => prefs.updateMode = item.key);
                          service.setMode(item.key);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (release != null || service.version == '0.1.0')
            SettingsGroup(
              title:
                  '${release?.version ?? service.version} ${tr("更新内容", "release notes")}',
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: SelectableText(
                    release == null
                        ? tr(
                            '远程连接\n通过配对链接或二维码连接另一台电脑，在局域网直连或经中继访问 BaoCode。\n\n'
                                '对话与项目\n继续已有对话，查看上下文用量、项目文件与变更，也可以打开远程屏幕。\n\n'
                                '桌面设置\n提供浅色与深色主题、中英文界面、通知和 GitHub 更新检查。',
                            'Remote access\nPair with a link or QR code and connect to BaoCode directly or via a relay.\n\n'
                                'Conversations and projects\nContinue chats, check context usage, review files and changes, and view the remote screen.\n\n'
                                'Desktop settings\nChoose light or dark themes, English or Chinese, notifications, and GitHub update checks.',
                          )
                        : release.notes.isEmpty
                        ? tr('此版本未提供更新说明。', 'No release notes provided.')
                        : release.notes.replaceAll(
                            RegExp(r'^#{1,6} +', multiLine: true),
                            '',
                          ),
                    style: SettingsText.description,
                    contextMenuBuilder: ideInputMenu,
                  ),
                ),
              ],
            ),
        ],
      );
    },
  );

  Widget updateStatusRow(ClientUpdates service) {
    final version = service.release?.version;
    final status = service.status;
    final text = switch (status) {
      UpdateStatus.idle =>
        service.mode == UpdateMode.none
            ? tr('更新已关闭。', 'Updates are off.')
            : tr(
                '点击“检查更新”获取最新版本信息。',
                'Check for updates to get the latest release information.',
              ),
      UpdateStatus.checking => tr('正在检查更新…', 'Checking for updates…'),
      UpdateStatus.empty => tr(
        'GitHub 上暂未发布正式版本。',
        'No stable release has been published on GitHub yet.',
      ),
      UpdateStatus.current => tr(
        'BaoClient 已是最新版本。',
        'BaoClient is up to date.',
      ),
      UpdateStatus.available => tr(
        '发现新版本 $version。',
        'BaoClient $version is available.',
      ),
      UpdateStatus.unsupported => tr(
        '$version 暂无适用于本机的安装包。',
        'No compatible installer for $version is available.',
      ),
      UpdateStatus.downloading =>
        service.percent == 100
            ? tr('正在校验安装包…', 'Verifying download…')
            : tr(
                '正在下载 $version · ${service.percent}%',
                'Downloading $version · ${service.percent}%',
              ),
      UpdateStatus.ready => tr(
        '$version 已下载并通过 SHA-256 校验。',
        '$version downloaded and verified with SHA-256.',
      ),
      UpdateStatus.installing => tr(
        '正在安装更新，请按系统提示授权。完成后将自动重启 BaoClient…',
        'Installing the update. Approve any system prompts. BaoClient will restart when ready…',
      ),
      UpdateStatus.readOnlyInstall => ui(
        '当前位置不可写，请将 BaoClient 移到可写目录，重新打开后再更新。',
      ),
      UpdateStatus.installFailed => tr(
        '安装未完成。请重试或打开下载目录手动安装。',
        'Installation did not finish. Retry or open the download folder to install manually.',
      ),
      UpdateStatus.failed => tr(
        '无法获取更新，请检查网络连接后重试。',
        'Could not retrieve the update. Check your connection and try again.',
      ),
      UpdateStatus.rateLimited => tr(
        'GitHub 请求次数已达上限，请稍后重试。',
        'GitHub rate limit reached. Try again later.',
      ),
      UpdateStatus.unverified => tr(
        '$version 缺少有效的 SHA-256 校验值，已停止下载。',
        'No valid SHA-256 checksum for $version. Download stopped.',
      ),
      UpdateStatus.corrupt => tr(
        '校验失败，已丢弃本次下载，请重新检查。',
        'Verification failed. Download discarded. Check again to retry.',
      ),
      UpdateStatus.storage => tr(
        '无法保存更新，请检查可用空间和写入权限。',
        'Cannot save the update. Check free space and write permissions.',
      ),
    };
    return SettingsRow(
      label: text,
      description: status == UpdateStatus.ready
          ? service.canInstall
                ? tr(
                    '点击后将退出 BaoClient，安装完成后自动重新打开。',
                    'BaoClient will quit and reopen automatically after installation.',
                  )
                : tr(
                    '退出 BaoClient 后手动安装 ${service.release!.installer!.name}',
                    'Quit BaoClient before installing ${service.release!.installer!.name}',
                  )
          : null,
      trailing: switch (status) {
        UpdateStatus.rateLimited || UpdateStatus.failed => IdeButton(
          label: tr('查看发布页', 'View releases'),
          secondary: true,
          onPressed: () => openTarget('$repository/releases'),
        ),
        UpdateStatus.available => IdeButton(
          label: tr('下载更新', 'Download'),
          onPressed: service.download,
        ),
        UpdateStatus.ready ||
        UpdateStatus.installFailed ||
        UpdateStatus.readOnlyInstall => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (service.canInstall) ...[
              tool(
                Codicons.folderOpened,
                tr('打开下载目录', 'Show in folder'),
                () => openTarget(service.directory.path),
              ),
              const SizedBox(width: 6),
              IdeButton(
                label: tr('安装并重启', 'Install and restart'),
                onPressed: service.installAndRestart,
              ),
            ] else
              IdeButton(
                label: tr('打开下载目录', 'Show in folder'),
                onPressed: () => openTarget(service.directory.path),
              ),
          ],
        ),
        UpdateStatus.unsupported || UpdateStatus.unverified => IdeButton(
          label: tr('查看发布页', 'View release'),
          secondary: true,
          onPressed: () => openTarget(service.release!.url),
        ),
        _ => null,
      },
    );
  }
}
