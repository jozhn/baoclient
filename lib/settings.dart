part of 'main.dart';

enum _Section {
  hosts(
    '已配对的电脑',
    'Paired computers',
    Codicons.deviceDesktop,
    '设备 连接 断开 移除 解除配对 relay',
  ),
  pair('配对新电脑', 'Pair a computer', Codicons.add, '二维码 链接 附近 局域网 qr code link'),
  security(
    '安全',
    'Security',
    Codicons.shield,
    '指纹 加密 屏幕 自动重连 fingerprint encryption',
  ),
  appearance(
    '外观',
    'Appearance',
    Codicons.symbolColor,
    '颜色主题 深色 浅色 缩略图 字体 字号 界面字号 界面大小 代码字号 终端字号 缩放 对话宽度 加载 动画 模糊 时间 '
        'light dark color theme minimap font size text size interface size code size terminal size zoom scale blur loader width',
  ),
  language('语言', 'Language', Codicons.globe, '系统 中文 英语 english'),
  notices(
    '通知',
    'Notifications',
    Codicons.bell,
    '系统通知 提醒 任务 隐私 助手 群聊 提示音 声音 试听 静音 alerts sound mute',
  ),
  updates(
    '更新',
    'Updates',
    Codicons.cloudDownload,
    '版本 下载 检查 安装 重启 日志 version download install restart release github',
  ),
  about('关于', 'About', Codicons.info, '官网 反馈 设备 ID GitHub website issues');

  const _Section(this.zh, this.en, this.icon, this.keywords);
  final String zh;
  final String en;
  final IconData icon;
  final String keywords;
  bool matches(String query) =>
      '$zh $en $keywords'.toLowerCase().contains(query);
}

/// The settings surface occupies the workspace below the native caption.
class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    this.initialSection,
    required this.c,
    required this.pairing,
    required this.onBack,
  });
  final Controller c;
  final String? initialSection;
  final Widget Function() pairing;
  final VoidCallback onBack;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  Controller get c => widget.c;
  LinkStore get prefs => c.store;
  final _search = TextEditingController();
  bool _collapsed = false;
  bool _drawerOpen = false;

  void toggleDrawer() => setState(() => _drawerOpen = !_drawerOpen);
  late _Section _section =
      _Section.values.asNameMap()[widget.initialSection] ??
      (prefs.hosts.isEmpty ? _Section.pair : _Section.hosts);
  String tr(String zh, String en) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
  String title(_Section item) => tr(item.zh, item.en);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void save(VoidCallback update) {
    setState(update);
    guard(() async => prefs.savePreferences());
  }

  void choose(_Section item) {
    setState(() {
      _drawerOpen = false;
      _section = item;
      _search.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final waiting = c.code != null || c.busy || c.retryIn != null;
    final current = waiting ? _Section.pair : _section;
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 720;
        if (!narrow) _drawerOpen = false;
        final body = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!narrow) ...[
              SizedBox(
                width: _collapsed ? 44 : 240,
                child: ColoredBox(
                  color: ThemeSurfaceStyle.current == null
                      ? AppColors.sidebarSurface
                      : Colors.transparent,
                  child: navigation(current, _collapsed, waiting),
                ),
              ),
              const VerticalDivider(),
            ],
            Expanded(
              child: Material(
                color: AppColors.code,
                child: Column(
                  children: [
                    if (narrow)
                      Row(
                        children: [
                          const SizedBox(width: 8),
                          KeyedSubtree(
                            key: const ValueKey('settings-open-navigation'),
                            child: tool(
                              Codicons.layoutSidebarLeftOff,
                              tr('展开设置', 'Expand settings'),
                              toggleDrawer,
                            ),
                          ),
                          if (c.online)
                            IdeBackButton(
                              label: tr('返回', 'Back'),
                              onTap: widget.onBack,
                            ),
                        ],
                      ),
                    if (c.error case final error?)
                      ControlRow(
                        leading: Icon(
                          Codicons.warning,
                          color: AppColors.caution,
                        ),
                        title: Text(error),
                        trailing: tool(
                          Codicons.close,
                          tr('关闭', 'Dismiss'),
                          () => setState(() => c.error = null),
                        ),
                      ),
                    Expanded(
                      child: KeyedSubtree(
                        key: ValueKey(current),
                        child: switch (current) {
                          _Section.hosts => hosts(),
                          _Section.pair => widget.pairing(),
                          _Section.security => security(),
                          _Section.appearance => appearance(),
                          _Section.language => language(),
                          _Section.notices => notifications(),
                          _Section.updates => updatesPage(),
                          _Section.about => aboutPage(),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
        return CallbackShortcuts(
          bindings: {
            if (_drawerOpen || c.online)
              const SingleActivator(LogicalKeyboardKey.escape): _drawerOpen
                  ? toggleDrawer
                  : widget.onBack,
          },
          child: Focus(
            autofocus: true,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeFocus(excluding: _drawerOpen, child: body),
                if (_drawerOpen) ...[
                  ModalBarrier(color: Colors.black26, onDismiss: toggleDrawer),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Material(
                      color: AppColors.sidebarSurface,
                      elevation: 8,
                      child: SizedBox(
                        width: (box.maxWidth - 20).clamp(0.0, 240.0),
                        child: FocusScope(
                          autofocus: true,
                          child: navigation(
                            current,
                            false,
                            waiting,
                            drawer: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget navigation(
    _Section current,
    bool collapsed,
    bool waiting, {
    bool drawer = false,
  }) {
    final matches = _Section.values.where(
      (item) => collapsed || item.matches(_search.text.trim().toLowerCase()),
    );
    final back = tr('返回', 'Back');
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: Row(
            children: [
              if (!collapsed)
                Expanded(
                  child: c.online
                      ? IdeBackButton(
                          label: back,
                          expand: true,
                          onTap: widget.onBack,
                        )
                      : Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            tr('设置', 'Settings'),
                            style: SettingsText.label,
                          ),
                        ),
                ),
              tool(
                collapsed
                    ? Codicons.layoutSidebarLeftOff
                    : Codicons.layoutSidebarLeft,
                collapsed
                    ? tr('展开设置', 'Expand settings')
                    : tr('收起设置', 'Collapse settings'),
                drawer
                    ? toggleDrawer
                    : () => setState(() => _collapsed = !collapsed),
              ),
            ],
          ),
        ),
        if (collapsed && c.online)
          tool(Codicons.arrowLeft, back, widget.onBack),
        if (!collapsed)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                IdeInputBox(
                  controller: _search,
                  placeholder: tr('搜索设置', 'Search settings'),
                  padding: const EdgeInsets.fromLTRB(30, 5, 6, 5),
                  radius: 6,
                  fontSize: 12.5,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (matches.isNotEmpty && !waiting) choose(matches.first);
                  },
                ),
                IgnorePointer(
                  child: SizedBox(
                    width: 30,
                    child: Icon(
                      Icons.search_rounded,
                      size: 15,
                      color: SettingsColors.iconTertiary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            children: [
              if (matches.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(9),
                  child: Text(
                    tr('没有匹配的设置', 'No matches'),
                    style: SettingsText.description,
                  ),
                ),
              for (final item in matches)
                Padding(
                  padding: EdgeInsets.only(
                    top: item == _Section.appearance ? 14 : 1,
                  ),
                  child: Semantics(
                    button: true,
                    selected: item == current,
                    child: IdeListRow(
                      key: ValueKey('settings-${item.name}'),
                      selected: item == current,
                      paintSelection: false,
                      height: 30,
                      tooltip: collapsed ? title(item) : null,
                      onTap: waiting ? null : () => choose(item),
                      builder: (_, hovered) => DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          color: item == current || hovered
                              ? SettingsColors.hover
                              : null,
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: collapsed ? 0 : 10,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                item.icon,
                                size: 15,
                                color: item == current
                                    ? SettingsColors.textPrimary
                                    : SettingsColors.iconTertiary,
                              ),
                              if (!collapsed) ...[
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    title(item),
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: item == current
                                          ? SettingsColors.textPrimary
                                          : SettingsColors.textSecondary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.normal,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget hosts() => SettingsPage(
    title: title(_Section.hosts),
    children: [
      SettingsCard(
        children: [
          for (final entry in prefs.hosts.entries)
            deviceRow(entry.key, entry.value),
          SettingsRow(
            label: title(_Section.pair),
            description: tr(
              '使用配对链接或二维码图片，也可以从附近的电脑中选择。',
              'Use a link, a QR image or a nearby computer.',
            ),
            onTap: () => choose(_Section.pair),
            trailing: IdeButton(
              icon: Codicons.add,
              label: tr('添加', 'Add'),
              onPressed: () => choose(_Section.pair),
            ),
          ),
        ],
      ),
      SettingsCard(
        children: [
          SettingsSwitchRow(
            label: tr('启动时自动连接', 'Connect on startup'),
            description: tr(
              '打开 BaoClient 时连接上次使用的电脑。',
              'Reconnect to the last computer when BaoClient starts.',
            ),
            value: prefs.autoConnect,
            onChanged: (value) => save(() => prefs.autoConnect = value),
          ),
        ],
      ),
    ],
  );

  Widget deviceRow(String id, DeviceInfo device) {
    final active = c.device == id && c.online;
    final path = active
        ? switch (c.route.kind) {
            LinkPathKind.lan => tr('局域网直连', 'Local network'),
            LinkPathKind.direct => tr('直连', 'Direct'),
            LinkPathKind.relay => tr('经中继', 'Relay'),
            _ => tr('已连接', 'Connected'),
          }
        : tr('未连接', 'Disconnected');
    final fingerprint = fingerprintOf(keyOfDeviceId(id)!);
    void connect() {
      if (active) {
        prefs.last = null;
        prefs.save();
        c.disconnect();
      } else {
        guard(() => c.connect(id, retry: true));
      }
    }

    return SettingsRow(
      label: device.name,
      description: [
        device.system,
        path,
        if (active && c.route.rtt != null) '${c.route.rtt!.inMilliseconds} ms',
      ].where((s) => s.isNotEmpty).join('  ·  '),
      below: [
        SelectableText(
          fingerprint,
          style: SettingsText.path,
          contextMenuBuilder: ideInputMenu,
        ),
        if (!device.direct && device.relays.isNotEmpty)
          Text(
            device.relays
                .map((r) => Uri.tryParse(r)?.host ?? r)
                .toSet()
                .join(', '),
            style: SettingsText.description,
          ),
      ],
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IdeButton(
            secondary: active,
            label: active ? tr('断开连接', 'Disconnect') : tr('连接', 'Connect'),
            onPressed: connect,
          ),
          const SizedBox(width: 6),
          menu(
            {
              'copy': tr('复制指纹', 'Copy fingerprint'),
              'delete': active ? tr('解除配对', 'Unpair') : tr('移除记录', 'Forget'),
            },
            (action) async {
              if (action == 'copy') {
                await Clipboard.setData(ClipboardData(text: fingerprint));
                return;
              }
              if (await confirm(
                context,
                device.name,
                active
                    ? tr(
                        '解除配对后，需要重新核对安全码才能连接。',
                        'You will need a new pairing code to connect again.',
                      )
                    : tr(
                        '仅移除本地记录。请在对方电脑上撤销授权。',
                        'This removes the local record. Revoke access on the other computer too.',
                      ),
                active ? tr('解除配对', 'Unpair') : tr('移除记录', 'Forget'),
              )) {
                await c.forget(id);
                if (mounted) setState(() {});
              }
            },
          ),
        ],
      ),
    );
  }

  Widget security() => SettingsPage(
    title: title(_Section.security),
    children: [
      SettingsCard(
        children: [
          SettingsRow(
            label: tr('本机指纹', 'This device’s fingerprint'),
            description: tr(
              '可在已配对电脑的「设置 → 手机」中核对。',
              'Compare with the entry in Settings → Mobile on the other computer.',
            ),
            below: [
              SelectableText(
                prefs.key.fingerprint,
                style: SettingsText.path,
                contextMenuBuilder: ideInputMenu,
              ),
            ],
            trailing: tool(
              Codicons.copy,
              tr('复制指纹', 'Copy fingerprint'),
              () =>
                  Clipboard.setData(ClipboardData(text: prefs.key.fingerprint)),
            ),
          ),
          SettingsRow(
            label: tr('端到端加密', 'End-to-end encryption'),
            description: tr(
              '直连和中继连接均由设备密钥验证。首次配对时，请逐组核对两端安全码。',
              'Direct and relay connections verify both device keys. Compare all four groups of the safety code when pairing.',
            ),
            trailing: Icon(
              Codicons.lock,
              size: 16,
              color: SettingsColors.textSecondary,
            ),
          ),
        ],
      ),
      SettingsCard(
        children: [
          SettingsSwitchRow(
            label: tr('局域网发现', 'Local discovery'),
            description: tr(
              '允许搜索同一网络中正在配对的电脑。关闭后仍可通过配对链接连接。',
              'Find computers pairing on this network. Pairing links work with discovery off.',
            ),
            value: prefs.discoverNearby,
            onChanged: (v) => save(() => prefs.discoverNearby = v),
          ),
          SettingsSwitchRow(
            label: tr('查看远程屏幕前确认', 'Confirm remote viewing'),
            description: tr(
              '每次打开远程屏幕时，先确认目标电脑。',
              'Ask before starting a screen session.',
            ),
            value: prefs.confirmScreen,
            onChanged: (v) => save(() => prefs.confirmScreen = v),
          ),
        ],
      ),
    ],
  );

  Widget appearance() => AppearanceSettingsPage(
    themes: WorkbenchThemeService.instance,
    changes: WorkbenchThemeService.instance,
    settings: prefs.appearance,
    sizeReset: SettingsRow(
      label: tr('重置字号', 'Reset sizes'),
      description: tr(
        '恢复默认的界面大小和代码字号。',
        'Restore the default interface and code sizes.',
      ),
      trailing: IdeButton(
        label: tr('重置', 'Reset'),
        secondary: true,
        onPressed: () => guard(() => resetAppearanceSizes(prefs)),
      ),
    ),
  );

  Widget language() {
    final system = basicLocaleListResolution(
      View.of(context).platformDispatcher.locales,
      AppLocalizations.supportedLocales,
    );
    final options = {
      'system': AppLocalizations.of(context)!
          .languageSettingsFollowSystemCurrent(switch (system.languageCode) {
            'zh' => '简体中文',
            'vi' => 'Tiếng Việt',
            _ => 'English',
          }),
      'zh': '简体中文',
      'en': 'English',
    };
    final label = tr('显示语言', 'Display language');
    return SettingsPage(
      title: title(_Section.language),
      children: [
        SettingsCard(
          children: [
            SettingsRow(
              label: label,
              description: tr(
                '语言切换立即生效，不会翻译对话内容。',
                'Applies immediately. Conversation content is unchanged.',
              ),
              trailing: SettingsDropdown(
                current: options[prefs.language]!,
                semanticLabel: label,
                entries: () => [
                  for (final e in options.entries)
                    IdeMenuAction(
                      e.value,
                      checked: prefs.language == e.key,
                      onSelected: () => save(() => prefs.language = e.key),
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  void setSound(String value) {
    if (!mounted) return;
    save(() => prefs.notificationSound = value);
    guard(() => NotificationSound.play(ChannelAttentionHost.instance, value));
  }

  Future<void> chooseSound() async {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: tr('提示音', 'Notification sound'),
          extensions: switch (Platform.operatingSystem) {
            'windows' => ['wav'],
            'macos' => ['wav', 'mp3', 'aiff', 'aif', 'caf', 'm4a'],
            _ => ['wav', 'ogg', 'oga'],
          },
        ),
      ],
    );
    if (file == null || !mounted) return;
    var path = file.path;
    if (Platform.isMacOS) {
      // A sandboxed app loses access to the selected file on restart.
      final dir = Directory(paths.join(prefs.file.parent.path, 'sounds'));
      await dir.create(recursive: true);
      final local = paths.join(dir.path, paths.basename(path));
      if (path != local) await File(path).copy(local);
      path = local;
    }
    setSound(path);
  }

  Widget notifications() {
    final l10n = AppLocalizations.of(context)!;
    final enabled = prefs.notificationsEnabled;
    final when = NotificationsSettingsPage.whenName(context, prefs.notifyWhen);
    final sound = prefs.notificationSound;
    String soundName(String value) =>
        NotificationsSettingsPage.soundName(context, value);
    IdeMenuAction choice(String value) => IdeMenuAction(
      soundName(value),
      checked: sound == value,
      onSelected: () => setSound(value),
    );
    return SettingsPage(
      title: title(_Section.notices),
      children: [
        SettingsCard(
          children: [
            SettingsSwitchRow(
              label: tr('系统通知', 'System notifications'),
              description: tr(
                '保持连接时，通过系统通知中心提醒你。',
                'Show desktop notifications while connected.',
              ),
              value: enabled,
              onChanged: (v) => save(() => prefs.notificationsEnabled = v),
            ),
          ],
        ),
        SettingsGroup(
          title: tr('通知事件', 'Notify me about'),
          children: [
            SettingsSwitchRow(
              label: tr('等待处理', 'Waiting for input'),
              description: l10n.notificationsEventNeedsInputDetail,
              enabled: enabled,
              value: prefs.notifyInput,
              onChanged: (v) => save(() => prefs.notifyInput = v),
            ),
            SettingsSwitchRow(
              label: tr('运行结束', 'Task finished'),
              description: tr(
                '智能体完成本轮任务时提醒。',
                'An agent completes its current turn.',
              ),
              enabled: enabled,
              value: prefs.notifyDone,
              onChanged: (v) => save(() => prefs.notifyDone = v),
            ),
            SettingsSwitchRow(
              label: tr('助手与群聊', 'Bots and groups'),
              description: tr('收到新的未读消息时提醒。', 'A new unread message arrives.'),
              enabled: enabled,
              value: prefs.notifyBots,
              onChanged: (v) => save(() => prefs.notifyBots = v),
            ),
          ],
        ),
        SettingsCard(
          children: [
            SettingsRow(
              label: l10n.notificationsWhen,
              description: tr(
                '选择是否也提醒正在前台查看的对话。',
                'Choose whether to notify you about the conversation in view.',
              ),
              trailing: SettingsDropdown(
                current: when,
                semanticLabel: l10n.notificationsWhenLabel(when),
                entries: () => [
                  for (final value in NotifyWhen.values)
                    IdeMenuAction(
                      NotificationsSettingsPage.whenName(context, value),
                      checked: value == prefs.notifyWhen,
                      onSelected: () => save(() => prefs.notifyWhen = value),
                    ),
                ],
              ),
            ),
            SettingsRow(
              label: l10n.notificationsSound,
              trailing: FutureBuilder(
                future: NotificationSound.systemSounds(),
                builder: (_, sounds) => Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    SettingsDropdown(
                      current: soundName(sound),
                      semanticLabel: l10n.notificationsSoundLabel(
                        soundName(sound),
                      ),
                      entries: () => [
                        choice(NotificationSoundValue.microwave),
                        choice(NotificationSoundValue.manOhYeah),
                        choice(NotificationSoundValue.gulpGulpGulpGulp),
                        choice(NotificationSoundValue.none),
                        if (sounds.data case final system?
                            when system.isNotEmpty) ...[
                          const IdeMenuSeparator(),
                          for (final name in system.keys)
                            choice(NotificationSoundValue.system(name)),
                        ],
                        const IdeMenuSeparator(),
                        if (NotificationSoundValue.isFile(sound)) choice(sound),
                        IdeMenuAction(
                          l10n.notificationsSoundChoose,
                          onSelected: () => guard(chooseSound),
                        ),
                      ],
                    ),
                    IdeButton(
                      label: l10n.notificationsSoundPlay,
                      icon: Codicons.play,
                      secondary: true,
                      onPressed: sound == NotificationSoundValue.none
                          ? null
                          : () => guard(
                              () => NotificationSound.play(
                                ChannelAttentionHost.instance,
                                sound,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
            SettingsSwitchRow(
              label: tr('隐藏通知详情', 'Hide notification details'),
              description: tr(
                '隐藏对话标题、助手名及群聊名称。',
                'Do not show conversation titles, bot names or group names.',
              ),
              value: prefs.privateNotifications,
              onChanged: (v) => save(() => prefs.privateNotifications = v),
            ),
          ],
        ),
      ],
    );
  }
}
