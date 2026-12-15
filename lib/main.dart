import 'strings.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bao_link/bao_link_io.dart';
import 'package:bonsoir/bonsoir.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:baocode/base/smooth_scroll.dart' show BaoScrollBehavior;
import 'package:baocode/chat/chat_feed.dart';
import 'package:baocode/chat/chat_history_view.dart';
import 'package:baocode/chat/widgets/user_message_bubble.dart'
    show UserMessageBubble;
import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/chat/chat_session.dart'
    show ComposerMessage, UserPlace, ModelSettingChoice;
import 'package:baocode/kernel/agent_kernel.dart' show KernelChoiceKind;
import 'package:baocode/chat/composer/kernel_option_text.dart';
import 'package:baocode/chat/composer/composer.dart';
import 'package:baocode/chat/composer/composer_picker.dart';
import 'package:baocode/chat/composer/composer_draft.dart';
import 'package:baocode/chat/composer/pickers_row.dart';
import 'package:baocode/chat/widgets/assistant_text.dart';
import 'package:baocode/ide/ide_list.dart';
import 'package:baocode/ide/ide_hover.dart';
import 'package:baocode/kernel/kernel_types.dart'
    show
        KernelOption,
        KernelOptionGroup,
        ContextUsage,
        ContextSegment,
        RateLimitWindow,
        UsageStats;
import 'package:baocode/chat/widgets/context_meter.dart';
import 'package:baocode/chat/panels/context_usage_panel.dart';
import 'package:baocode/workspace/window_header/header_menu.dart';
import 'package:baocode/workspace/window_header/header_menu_bar.dart';
import 'package:baocode/ide/ide_modal.dart';
import 'package:baocode/ide/ide_notifications.dart';
import 'package:baocode/chat/widgets/pixel_loader.dart';
import 'package:baocode/ide/ide_switch.dart';
import 'package:baocode/ide/ide_back_button.dart' show IdeBackButton;
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/link/chat_codec.dart';
import 'package:baocode/sidebar/sidebar_menu.dart';
import 'package:baocode/chat/panels/reply_suggestion_bar.dart';
import 'package:baocode/ide/ide_input.dart';
import 'package:baocode/ide/ide_button.dart';
import 'package:baocode/ide/ide_dialog.dart';
import 'package:baocode/sidebar/sidebar.dart' show Sidebar, SidebarIconButton;
import 'package:baocode/workspace/pin_window_button.dart';
import 'package:baocode/settings/pages/settings_widgets.dart';
import 'package:baocode/settings/pages/settings_dropdown.dart';
import 'package:baocode/ide/ide_menu.dart' show IdeMenuAction;
import 'package:baocode/theme/material_file_icons.dart'
    show FileIcon, FolderIcon;
import 'package:baocode/ide/ide_code_editor.dart' show IdeCodeEditor;
import 'package:baocode/ide/ide_code_diff.dart' show IdeCodeDiff;
import 'package:bao_editor/monaco/flutter/editor_surface_controller.dart'
    show EditorSurfaceController;
import 'package:baocode/ide/ide_status_bar.dart' show IdeLanguageNames;
import 'package:baocode/models/model_brand.dart' show ModelBrand;
import 'package:flutter_svg/flutter_svg.dart' show SvgPicture;
import 'package:baocode/theme/workbench_theme.dart' hide ColorScheme;
import 'package:baocode/theme/app_theme.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/workspace/islands.dart';
import 'package:baocode/workspace/window_controls.dart';
import 'package:baocode/workspace/window_header/window_buttons.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart' as qr;
import 'package:diff_match_patch/diff_match_patch.dart' as dmp;

import 'package:path_provider/path_provider.dart';

import 'package:baocode/search/conversation_search.dart';
import 'package:baocode/search/search_palette.dart';
import 'package:baocode/ide/ide_quick_open.dart' show IdeFileIndex;
import 'package:baocode/ide/file_service.dart'
    show IdeFileService, IdeFileListing;
import 'package:baocode/workspace/workspace.dart'
    show PaletteAgent, Project, ThreadStatus;
import 'package:baocode/customize/customizations.dart';
import 'package:baocode/customize/customize_view.dart';
import 'package:baocode/workspace/workspace_page_header.dart';
import 'package:baocode/chat/widgets/scroll_edge_fade.dart';
import 'package:path/path.dart' as paths;

import 'appearance.dart';

import 'package:baocode/settings/pages/appearance_page.dart';
import 'package:baocode/chat/chat_width.dart';
import 'package:baocode/chat/widgets/chat_minimap.dart';
import 'package:baocode/sidebar/sidebar_times.dart';

import 'client.dart';
import 'screen.dart';
import 'updates.dart';

import 'package:baocode/workspace/editor_launcher.dart' show openExternal;

part 'chat.dart';
part 'choices.dart';
part 'inline_edit.dart';
part 'remote_panel.dart';
part 'settings.dart';
part 'search.dart';
part 'skills.dart';
part 'settings_info.dart';

part 'controls.dart';
part 'actions.dart';
part 'people.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (Platform.isWindows) WindowControls.handleWindowEvents();
    final themes = WorkbenchThemeService.instance;
    final store = await LinkStore.load(await getApplicationSupportDirectory());
    await loadAppearance(store);
    if (Platform.isWindows) {
      await syncFrameTheme();
      themes.addListener(syncFrameTheme);
    }
    final controller = Controller(store);
    runApp(BaoApp(controller));
    controller.updates.start();
  } catch (e) {
    runApp(
      MaterialApp(
        home: Scaffold(body: Center(child: SelectableText('无法读取本机身份\n$e'))),
      ),
    );
  }
}

Future<void> syncFrameTheme() async {
  try {
    await LinkStore.vault.invokeMethod<void>('frameDark', themeColors.dark);
  } on MissingPluginException {
    // A runner from before frame theme synchronization.
  }
}

final notices = IdeNotifications();
void toast(Object text) => notices.notify(IdeSeverity.info, '$text');
Future<void> guard(Future<void> Function() task) async {
  try {
    await task();
  } catch (e) {
    toast(describe(e));
  }
}

Widget tool(IconData icon, String tip, VoidCallback? action) =>
    IdeActionButton(icon: icon, tooltip: tip, onPressed: action);
Widget label(String text) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
const gap = SizedBox(height: 16, width: 12);
const mono = TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: ['Consolas', 'Menlo', 'DejaVu Sans Mono'],
  fontSize: 13,
);
const small = TextStyle(fontSize: 12);
const titleStyle = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
Color get accent => AppColors.accent;

class BaoApp extends StatelessWidget {
  const BaoApp(this.c, {super.key, this.discover = true});
  final Controller c;
  final bool discover;
  @override
  Widget build(BuildContext context) => WorkbenchThemeScope(
    restyle: appearanceChanges,
    builder: (context) {
      final original = buildAppTheme();
      final theme = original.copyWith(
        canvasColor: AppColors.windowCanvas,
        textTheme: original.textTheme.apply(
          fontFamily: Platform.isWindows ? 'Segoe UI' : null,
          fontFamilyFallback: Platform.isWindows
              ? AppFonts.windowsFallbacks
              : null,
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: AppColors.conversationSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        iconTheme: IconThemeData(color: AppColors.textMuted, size: 16),
        dividerTheme: DividerThemeData(
          color: AppColors.partBorder,
          space: 1,
          thickness: 1,
        ),
        splashFactory: NoSplash.splashFactory,
        inputDecorationTheme: const InputDecorationTheme(
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(8)),
          ),
        ),
      );
      return ListenableBuilder(
        listenable: c.store.preferences,
        builder: (context, _) => MaterialApp(
          title: 'BaoClient',
          debugShowCheckedModeBanner: false,
          theme: theme,
          themeAnimationDuration: Duration.zero,
          scrollBehavior: const BaoScrollBehavior(),
          builder: (ctx, child) => AppearanceWindow(
            child: Stack(
              children: [
                Positioned.fill(child: child!),
                Positioned(
                  right: 12,
                  bottom: 32,
                  left: 12,
                  child: Align(
                    alignment: Alignment.bottomRight,
                    // This overlay is outside the route's Scaffold. Give it
                    // the same text defaults as the rest of the workbench.
                    child: Material(
                      type: MaterialType.transparency,
                      child: IdeNotificationToasts(notifications: notices),
                    ),
                  ),
                ),
              ],
            ),
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: c.store.language == 'system'
              ? null
              : Locale(c.store.language),
          home: IslandStyle(on: true, child: Workbench(c, discover: discover)),
        ),
      );
    },
  );
}

String scan(Uint8List bytes) {
  final im = img.decodeImage(bytes);
  if (im == null) throw const FormatException();
  final source = qr.RGBLuminanceSource(
    im.width,
    im.height,
    im
        .convert(numChannels: 4)
        .getBytes(order: img.ChannelOrder.abgr)
        .buffer
        .asInt32List(),
  );
  final bitmap = qr.BinaryBitmap(qr.GlobalHistogramBinarizer(source));
  final reader = qr.QRCodeReader();
  try {
    return reader.decode(bitmap).text;
  } on qr.ReaderException {
    // For a tightly cropped QR export, sample the module grid directly
    // if the detector mistook part of the payload for a finder pattern.
    return reader
        .decode(
          bitmap,
          hints: qr.DecodeHints()..put(qr.DecodeHintType.pureBarcode),
        )
        .text;
  }
}

class Workbench extends StatefulWidget {
  const Workbench(this.c, {super.key, required this.discover});
  final Controller c;
  final bool discover;
  @override
  State<Workbench> createState() => _WorkbenchState();
}

class _WorkbenchState extends State<Workbench> with WidgetsBindingObserver {
  @override
  void didChangePlatformBrightness() {
    WorkbenchThemeService.instance.setPlatformBrightness(
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
  }

  DateTime? _chordStart;
  bool themeKeys(KeyEvent event) {
    if (event is! KeyDownEvent || ModalRoute.isCurrentOf(context) != true) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    final primary = Platform.isMacOS
        ? keys.isMetaPressed
        : keys.isControlPressed;
    if (!primary || keys.isAltPressed || keys.isShiftPressed) return false;
    if (event.logicalKey == LogicalKeyboardKey.keyK) {
      _chordStart = DateTime.now();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyT &&
        _chordStart != null &&
        DateTime.now().difference(_chordStart!) < const Duration(seconds: 3)) {
      _chordStart = null;
      chooseColorTheme();
      return true;
    }
    _chordStart = null;
    return false;
  }

  void chooseColorTheme() => guard(() => pickTheme(context, toast));

  Controller get c => widget.c;
  final invite = TextEditingController();
  BonsoirDiscovery? browser;
  late final AppLifecycleListener life;
  bool devices = true, hidden = false;
  final settingsKey = GlobalKey<_SettingsViewState>();
  _Section? settingsTarget;
  String? notifiedVersion;

  void openSettings(_Section page) {
    if (!mounted) return;
    settingsKey.currentState?.choose(page);
    setState(() {
      settingsTarget = page;
      devices = true;
    });
  }

  void updateChanged() {
    final updates = c.updates;
    final release = updates.release;
    if (!mounted ||
        release == null ||
        notifiedVersion == release.tag ||
        !const {
          UpdateStatus.ready,
          UpdateStatus.unsupported,
          UpdateStatus.unverified,
        }.contains(updates.status)) {
      return;
    }
    notifiedVersion = release.tag;
    final label = updates.status == UpdateStatus.ready
        ? ui('更新已下载')
        : ui('发现新版本');
    notices.notify(
      IdeSeverity.info,
      'BaoClient ${release.version} · $label',
      primary: [
        IdeNotificationAction(ui('查看'), () => openSettings(_Section.updates)),
      ],
    );
  }

  String discoveryStatus = '正在查找附近的电脑…';
  final folded = <String>{};
  final scaffold = GlobalKey<ScaffoldState>();
  bool narrow = false, wide = false;
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(themeKeys);
    life = AppLifecycleListener(onResume: c.resume);
    WidgetsBinding.instance.addObserver(this);
    c.addListener(changed);
    c.updates.addListener(updateChanged);
    c.store.preferences.addListener(preferencesChanged);
    preferencesChanged();
    if (c.store.last case final id? when c.store.autoConnect) {
      devices = false;
      c.connect(id, retry: true);
    }
  }

  LinkState? previous;
  void changed() {
    if (!mounted) return;
    if (!c.online) pendingSearch = null;
    revealMatch();
    if (!c.online || contextKey != c.selection || c.update?.context == null) {
      contextKey = null;
    }
    if (c.online && !wasOnline) {
      devices = false;
      skills = false;
      filter = '全部';
      closeDock();
      folded.clear();
      invite.clear();
      scaffold.currentState?.closeDrawer();
    }
    final current = c.state;
    if (c.store.notifyBots &&
        c.online &&
        wasOnline &&
        current != null &&
        previous != null &&
        current != previous) {
      final counts = {
        for (final b in previous!.bots) 'b${b.id}': b.unread,
        for (final g in previous!.groups) 'g${g.id}': g.unread,
      };
      for (final (id, n, name) in [
        for (final b in current.bots) ('b${b.id}', b.unread, b.name),
        for (final g in current.groups) ('g${g.id}', g.unread, g.name),
      ]) {
        if (n > (counts[id] ?? n)) {
          toast(
            c.store.privateNotifications
                ? ui('收到新消息')
                : '$name · ${ui('收到新消息')}',
          );
        }
      }
    }
    if (c.online &&
        wasOnline &&
        current != null &&
        previous != null &&
        current != previous) {
      final old = {for (final s in previous!.sessions) s.id: s.status};
      for (final session in current.sessions) {
        final before = old[session.id];
        if (before == null || before == session.status) continue;
        if ((c.store.notifyInput &&
                session.status == LinkSessionStatus.needsInput) ||
            (c.store.notifyDone &&
                session.status == LinkSessionStatus.idle &&
                before == LinkSessionStatus.running)) {
          final message = session.status == LinkSessionStatus.needsInput
              ? ui('等待处理')
              : ui('运行结束');
          final device = c.device;
          notices.notify(
            IdeSeverity.info,
            c.store.privateNotifications
                ? message
                : '$message · ${session.title}',
            primary: [
              IdeNotificationAction(ui('查看'), () {
                if (mounted &&
                    c.online &&
                    device == c.device &&
                    c.state!.sessions.any((s) => s.id == session.id)) {
                  select(() => c.open(session.id, session.project));
                }
              }),
            ],
          );
          break;
        }
      }
    }
    previous = current;
    wasOnline = c.online;
    setState(() {});
  }

  bool wasOnline = false;
  void preferencesChanged() {
    clientLanguage = c.store.language;
    if (!widget.discover) return;
    if (c.store.discoverNearby) {
      if (browser != null) return;
      discoveryStatus = '正在查找附近的电脑…';
      final instance = BonsoirDiscovery(type: LinkDiscovery.type);
      browser = instance;
      discover(instance);
    } else {
      final old = browser;
      browser = null;
      if (old != null && old.isReady) old.stop().ignore();
      c.nearby.clear();
      discoveryStatus = '局域网发现已关闭，可在安全设置中打开';
    }
  }

  Future<void> discover(BonsoirDiscovery discovery) async {
    try {
      await discovery.initialize();
      if (!mounted || browser != discovery) return;
      discovery.eventStream!.listen((e) {
        if (!mounted || browser != discovery) return;
        final s = e.service;
        if (s == null) return;
        if (e is BonsoirDiscoveryServiceFoundEvent) {
          s.resolve(discovery.serviceResolver).ignore();
          return;
        }
        if (e is BonsoirDiscoveryServiceLostEvent) {
          setState(() => c.nearby.removeWhere((k, v) => v.name == s.name));
          return;
        }
        final a = LinkAdvert.parse(
          name: s.name,
          port: s.port,
          attributes: s.attributes,
          addresses: s.hostAddresses,
        );
        if (a != null && a.addrs.isNotEmpty) {
          setState(() => c.nearby[a.id] = a);
          if (a.id == c.device && !c.online) c.resume();
        }
      }, onError: (_) => discoveryFailed());
      await discovery.start();
    } catch (_) {
      discoveryFailed();
    }
  }

  void discoveryFailed() {
    if (mounted) setState(() => discoveryStatus = '局域网发现不可用，请使用配对链接');
  }

  @override
  void dispose() {
    c.removeListener(changed);
    c.updates.removeListener(updateChanged);
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(themeKeys);
    life.dispose();
    invite.dispose();
    c.store.preferences.removeListener(preferencesChanged);
    final old = browser;
    browser = null;
    if (old != null && old.isReady) old.stop().ignore();
    super.dispose();
  }

  void select(Future<void> Function() action) {
    scaffold.currentState?.closeDrawer();
    setState(() {
      devices = false;
      skills = false;
    });
    guard(action);
  }

  bool skills = false;
  bool searching = false;
  final historyKey = GlobalKey();
  ({String id, String query})? pendingSearch;
  void revealMatch() {
    final hit = pendingSearch;
    if (hit == null || c.session != hit.id || c.items.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          c.session != hit.id ||
          pendingSearch != hit ||
          historyKey.currentState == null) {
        return;
      }
      pendingSearch = null;
      ChatHistoryView.find(historyKey, query: hit.query);
    });
  }

  final recentActions = <String>[];
  String? previewPath;
  int previewRevision = 0;
  String filter = '全部';
  String? panelName;

  String? dockKey;
  double sidebarWidth = 254;
  String? contextKey;
  Widget usageMeter(ContextUsage usage) => ContextMeter(
    usage: usage,
    active: contextKey == c.selection,
    labeled: true,
    tooltip: ui('上下文用量'),
    onTap: toggleContext,
  );
  bool pinned = false;
  void toggleContext() => setState(
    () => contextKey = contextKey == c.selection ? null : c.selection,
  );
  void searchChats() => guard(showPalette);
  void setSearching(bool value) => setState(() => searching = value);
  void showSkills() {
    scaffold.currentState?.closeDrawer();
    setState(() => skills = !skills);
  }

  void toggleRail() {
    if (narrow) {
      scaffold.currentState?.openDrawer();
      return;
    }
    setState(() => hidden = !hidden);
  }

  Future<void> togglePin() async {
    final result = await LinkStore.vault.invokeMethod<bool>('pin', !pinned);
    if (mounted && result == true) setState(() => pinned = !pinned);
  }

  List<HeaderMenuItem> commands(HeaderMenu section) {
    HeaderMenuItem command(
      String label,
      VoidCallback? fn, {
      bool checked = false,
    }) => HeaderMenuItem(label, onSelected: fn, checked: checked);
    return switch (section) {
      HeaderMenu.file => [
        command(ui('新对话'), c.online ? newChat : null),
        command(
          ui('打开项目'),
          c.online ? () => select(() async => c.leave()) : null,
        ),
        if (c.project != null && c.online)
          command(ui('项目文件'), () => side('文件')),
        const HeaderMenuItem.rule(),
        command(ui('设备管理'), () => setState(() => devices = true)),
        if (Platform.isWindows)
          command(ui('关闭窗口'), () => WindowControls.windowCommand('close')),
        if (Platform.isWindows)
          command(
            ui('退出 BaoClient'),
            () => WindowControls.windowCommand('quit'),
          ),
      ],
      HeaderMenu.edit => [
        command(ui('搜索项目和对话'), c.online ? searchChats : null),
        if (c.summary case final session?) ...[
          command(
            ui('重命名对话'),
            () => guard(() async {
              final name = await ask(context, ui('重命名'), session.title);
              if (name != null && name.trim().isNotEmpty) {
                await c.call(LinkMethods.rename, {
                  'session': session.id,
                  'title': name,
                });
              }
            }),
          ),
          command(
            ui('复制对话标题'),
            () => Clipboard.setData(ClipboardData(text: session.title)),
          ),
        ],
        if (c.online)
          command(ui('个人资料'), () => guard(() => people(context, c, 'me'))),
      ],
      HeaderMenu.view => [
        command(ui('侧边栏'), toggleRail, checked: !hidden && !narrow),
        command(
          ui('更改与任务'),
          c.online && c.update != null ? () => side('更改与任务') : null,
        ),
        command(
          ui('上下文用量'),
          c.update?.context == null ? null : toggleContext,
          checked: contextKey == c.selection,
        ),
        command(ui('远程屏幕'), c.online ? screen : null),
        const HeaderMenuItem.rule(),
        command(
          AppLocalizations.of(context)!.settingsSectionAppearance,
          () => openSettings(_Section.appearance),
        ),
      ],
      HeaderMenu.help => [
        command(
          ui('连接帮助'),
          () => showIdeDialog(
            context,
            message: ui('连接其他电脑'),
            detail: ui('在另一台电脑打开 BaoCode → 设置 → 手机，复制配对链接。两台电脑的安全码一致后确认。'),
            buttons: [ui('知道了')],
            type: IdeDialogType.info,
            cancel: null,
          ),
        ),
        command(ui('检查更新'), () => openSettings(_Section.updates)),
        command(ui('关于 BaoClient'), () => openSettings(_Section.about)),
      ],
    };
  }

  Widget deviceButton() => menu(
    {'manage': ui('设备管理'), if (c.online) 'screen': ui('远程屏幕')},
    (key) async {
      switch (key) {
        case 'manage':
          manageDevices();
        case 'screen':
          screen();
      }
    },
    trigger: Container(
      height: 22,
      constraints: const BoxConstraints(maxWidth: 143),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: themeColors['button.background'],
        borderRadius: BorderRadius.circular(5),
      ),
      child: IconTheme(
        data: IconThemeData(color: themeColors['button.foreground'], size: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Codicons.deviceDesktop),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                c.target?.name ?? ui('设备管理'),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: themeColors['button.foreground'],
                  fontSize: 12,
                  fontFamily: 'Segoe UI',
                ),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Codicons.chevronDown, size: 12),
          ],
        ),
      ),
    ),
  );
  double dockWidth = 600;
  void manageDevices() {
    scaffold.currentState?.closeDrawer();
    setState(() => devices = !devices);
  }

  void screen() => guard(() async {
    final peer = c.peer;
    if (c.store.confirmScreen &&
        !await confirm(
          context,
          ui('打开远程屏幕'),
          clientEnglish
              ? 'View the live desktop of ${c.target?.name}?'
              : '查看 ${c.target?.name} 的实时桌面？',
          ui('继续'),
        )) {
      return;
    }
    if (!mounted || !c.online || c.peer != peer) return;
    showDialog(
      context: context,
      animationStyle: AnimationStyle.noAnimation,
      builder: (_) => ScreenView(
        peer,
        notify: toast,
        deviceName: c.target?.name ?? '',
        caption: Platform.isWindows ? caption(context) : null,
      ),
    );
  });

  void startProject(String project) {
    setState(() {
      filter = '全部';
      skills = false;
      folded.remove(project);
      panelName = null;
    });
    select(() => c.draft(project));
  }

  void newChat() {
    if (c.creating != null) return;
    final projects = c.state!.projects;
    final current = projects.where((p) => p.id == c.project).firstOrNull;
    if (current != null || projects.length == 1) {
      startProject((current ?? projects.first).id);
    } else if (projects.isEmpty) {
      toast(ui('请先在对方电脑的 BaoCode 中打开一个项目'));
    } else {
      final device = c.device;
      guard(() async {
        final id = await showIdeModal<String>(
          context,
          builder: (x) => IdeModal(
            showCloseButton: false,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460, maxHeight: 460),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(ui('新对话 · 选择项目'), style: titleStyle),
                        ),
                        tool(Codicons.close, ui('关闭'), () => Navigator.pop(x)),
                      ],
                    ),
                    gap,
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final p in projects)
                            IdeListRow(
                              height: 42,
                              onTap: () => Navigator.pop(x, p.id),
                              builder: (_, _) => Row(
                                children: [
                                  gap,
                                  Icon(Codicons.folder, color: accent),
                                  gap,
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        label(p.name),
                                        Text(
                                          p.path,
                                          style: small.copyWith(
                                            color: AppColors.textMuted,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        if (mounted && id != null && c.online && device == c.device) {
          startProject(id);
        }
      });
    }
  }

  void side(String name, {String? path}) {
    if (skills) setState(() => skills = false);
    if (name == '更改与任务') {
      guard(() => tasks(context, c));
      return;
    }
    if (c.project == null) return;
    if (!wide) {
      showIdeModal<void>(
        context,
        builder: (x) => SizedBox(
          width: 900,
          height: 660,
          child: RemotePanel(
            c,
            initialFile: path,
            changes: name == '变更',
            onClose: () => Navigator.pop(x),
          ),
        ),
      );
      return;
    }
    setState(() {
      previewPath = path;
      if (path != null) previewRevision++;
      panelName = name;
      dockKey = c.selection;
    });
  }

  void closeDock() => setState(() {
    panelName = null;
    dockKey = null;
  });
  Widget dragArea() => Expanded(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: Platform.isWindows
          ? () => WindowControls.windowCommand('maximize')
          : null,
      onPanStart: Platform.isWindows
          ? (_) => WindowControls.windowCommand('move')
          : null,
      child: const SizedBox(height: AppMetrics.headerHeight),
    ),
  );
  Widget pinButton() =>
      PinWindowButton(pinned: pinned, onChanged: (_) => guard(togglePin));
  Widget caption(BuildContext context) {
    final hover = WindowControls.hoveredButtonOf(View.of(context).viewId);
    return MouseRegion(
      onHover: (e) {
        final index = (e.localPosition.dx / AppMetrics.windowButtonWidth)
            .floor()
            .clamp(0, 2);
        hover.value = WindowButton.values[index];
      },
      onExit: (_) => hover.value = null,
      child: const WindowButtons(
        minimizeKey: ValueKey('minimize'),
        maximizeKey: ValueKey('maximize'),
        closeKey: ValueKey('close'),
      ),
    );
  }

  Widget workCard(Widget child) => Island(
    color: AppColors.conversationSurface,
    child: Material(type: MaterialType.transparency, child: child),
  );
  Widget sash(bool left) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (e) => setState(() {
        if (left) {
          sidebarWidth = (sidebarWidth + e.delta.dx).clamp(205, 330);
        } else {
          dockWidth = (dockWidth - e.delta.dx).clamp(312, 900);
        }
      }),
      child: const SizedBox(width: Islands.gap, height: double.infinity),
    ),
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      narrow = bounds.maxWidth < 760;
      wide = bounds.maxWidth >= (hidden ? 790 : 1090);
      final manage = devices || !c.online;
      if (manage) {
        return Scaffold(
          backgroundColor: AppColors.code,
          body: Column(
            children: [
              SizedBox(
                height: AppMetrics.headerHeight,
                child: Row(
                  children: [
                    dragArea(),
                    if (Platform.isWindows) ...[pinButton(), caption(context)],
                  ],
                ),
              ),
              Expanded(
                child: SettingsView(
                  key: settingsKey,
                  initialSection: settingsTarget?.name,
                  c: c,
                  pairing: pairing,
                  onBack: () => setState(() {
                    settingsTarget = null;
                    devices = false;
                  }),
                ),
              ),
            ],
          ),
        );
      }
      final expanded = !narrow && !hidden;
      final width = expanded ? sidebarWidth : 0.0;
      final panelVisible = panelName != null && dockKey == c.selection && wide;
      final project = c.state?.projects
          .where((p) => p.id == c.project)
          .firstOrNull;
      final name =
          c.state?.groups.where((g) => g.id == c.group).firstOrNull?.name ??
          c.state?.bots.where((b) => b.id == c.bot).firstOrNull?.name ??
          c.summary?.title;
      final u = c.update;
      final rail = Material(
        color: AppColors.sidebarSurface,
        child: SizedBox(
          width: sidebarWidth,
          child: Column(
            children: [
              SizedBox(
                height: AppMetrics.headerHeight,
                child: Row(
                  children: [
                    const SizedBox(width: 6),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: HeaderMenuBar(
                          items: commands,
                          compact: sidebarWidth < 232,
                        ),
                      ),
                    ),
                    const SizedBox(width: 3),
                    tool(
                      Codicons.layoutSidebarLeft,
                      ui('收起侧栏'),
                      () => narrow
                          ? scaffold.currentState?.closeDrawer()
                          : setState(() => hidden = true),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              Expanded(child: projects()),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10),
                child: Divider(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 8, 5),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: manageDevices,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 4,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Codicons.deviceDesktop,
                                size: 16,
                                color: AppColors.textMuted,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      c.target?.name ?? ui('设备管理'),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: AppColors.text,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Row(
                                      children: [
                                        Icon(
                                          Codicons.circleFilled,
                                          size: 9,
                                          color: c.online
                                              ? const Color(0xff48a37d)
                                              : AppColors.textFaint,
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            '${c.status}${c.route.rtt == null ? '' : ' · ${c.route.rtt!.inMilliseconds} ms'}',
                                            style: TextStyle(
                                              color: AppColors.textMuted,
                                              fontSize: 11,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    tool(
                      Codicons.settingsGear,
                      AppLocalizations.of(context)!.cmdOpenSettings,
                      manageDevices,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      final usage = usageOf(u);
      final mac = Platform.isMacOS;
      return CallbackShortcuts(
        bindings: {
          SingleActivator(LogicalKeyboardKey.keyP, control: !mac, meta: mac):
              searchChats,
          SingleActivator(LogicalKeyboardKey.keyN, control: !mac, meta: mac):
              newChat,
          SingleActivator(LogicalKeyboardKey.comma, control: !mac, meta: mac):
              manageDevices,
          if (skills)
            const SingleActivator(LogicalKeyboardKey.escape): showSkills,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: scaffold,
            drawer: narrow ? Drawer(width: sidebarWidth, child: rail) : null,
            body: Row(
              children: [
                if (expanded) ...[
                  rail,
                  sash(true),
                ] else
                  const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    children: [
                      SizedBox(
                        height: AppMetrics.headerHeight,
                        child: Row(
                          children: [
                            if (!expanded && bounds.maxWidth > 560)
                              HeaderMenuBar(items: commands, compact: true),
                            if (!expanded)
                              tool(
                                Codicons.layoutSidebarLeftOff,
                                ui('展开侧栏'),
                                () => narrow
                                    ? scaffold.currentState?.openDrawer()
                                    : setState(() => hidden = false),
                              ),
                            dragArea(),
                            if (Platform.isWindows) pinButton(),
                            const SizedBox(width: 7),
                            if (bounds.maxWidth >= 500)
                              deviceButton()
                            else
                              tool(
                                Codicons.deviceDesktop,
                                ui('设备管理'),
                                manageDevices,
                              ),
                            const SizedBox(width: 6),
                            if (Platform.isWindows) caption(context),
                          ],
                        ),
                      ),
                      if (skills)
                        Expanded(child: SkillsPage(c, onClose: showSkills))
                      else ...[
                        Expanded(
                          child: Row(
                            children: [
                              Expanded(
                                child: workCard(
                                  Column(
                                    children: [
                                      SizedBox(
                                        height: 30,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  manage
                                                      ? ui('设备管理')
                                                      : name ??
                                                            (c.project == null
                                                                ? ui('工作区')
                                                                : ui('新对话')),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color:
                                                        AppColors.textPrimary,
                                                    fontSize: 12.5,
                                                    fontWeight: name == null
                                                        ? FontWeight.w400
                                                        : FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              if (!manage) ...[
                                                if (project != null)
                                                  tool(
                                                    panelVisible
                                                        ? Codicons
                                                              .layoutSidebarRight
                                                        : Codicons
                                                              .layoutSidebarRightOff,
                                                    ui('切换右侧栏'),
                                                    panelVisible
                                                        ? closeDock
                                                        : () => side('文件'),
                                                  ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                      if (c.creating != null)
                                        const PixelLoader.subagent(),
                                      if (c.error case final msg?)
                                        ControlRow(
                                          title: Text(
                                            msg,
                                            style: TextStyle(
                                              color:
                                                  IdeListColors.errorForeground,
                                            ),
                                          ),
                                          trailing: tool(
                                            Codicons.close,
                                            ui('关闭'),
                                            () =>
                                                setState(() => c.error = null),
                                          ),
                                        ),
                                      Expanded(
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Expanded(
                                              child:
                                                  c.session == null &&
                                                      c.bot == null &&
                                                      c.group == null
                                                  ? welcome()
                                                  : Chat(
                                                      c,
                                                      key: ValueKey(
                                                        c.selection,
                                                      ),
                                                      historyKey: historyKey,
                                                      usage:
                                                          contextKey ==
                                                              c.selection
                                                          ? usage
                                                          : null,
                                                      onCloseContext:
                                                          toggleContext,
                                                      onProject: startProject,
                                                      onFiles: () => side('文件'),
                                                    ),
                                            ),
                                            if (project != null &&
                                                !panelVisible)
                                              Padding(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                      0,
                                                      10,
                                                      12,
                                                      0,
                                                    ),
                                                child: Align(
                                                  alignment: Alignment.topRight,
                                                  child: RemoteRail(
                                                    c,
                                                    onFiles: () => side('文件'),
                                                    onChanges: () => side('变更'),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (panelVisible) ...[
                                sash(false),
                                SizedBox(
                                  width: dockWidth.clamp(
                                    312.0,
                                    (bounds.maxWidth - width - 412).clamp(
                                      312.0,
                                      900.0,
                                    ),
                                  ),
                                  child: RemotePanel(
                                    c,
                                    key: ValueKey((
                                      c.selection,
                                      previewRevision,
                                    )),
                                    initialFile: previewPath,
                                    changes: panelName == '变更',
                                    onClose: closeDock,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        SizedBox(
                          height: Islands.belowHeight,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: DefaultTextStyle(
                              style: TextStyle(
                                fontFamily: 'Segoe UI',
                                fontSize: 11.5,
                                color: AppColors.textMuted,
                              ),
                              child: Row(
                                children: [
                                  if (project != null) ...[
                                    Icon(
                                      project.branch == null
                                          ? Codicons.folder
                                          : Codicons.gitBranch,
                                      size: 13,
                                      color: AppColors.textMuted,
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: label(
                                        project.branch ?? project.name,
                                      ),
                                    ),
                                  ],
                                  if (project == null) const Spacer(),
                                  if (usage != null && !manage)
                                    usageMeter(usage),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: Islands.gap),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget pairing() {
    final pending = c.code != null || c.busy || c.retryIn != null;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(26),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 488),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Image.asset('assets/app_icon.png', width: 54),
              gap,
              Text(
                c.code != null
                    ? ui('核对安全码')
                    : c.retryIn != null
                    ? (clientEnglish
                          ? 'Unable to connect to ${c.target?.name}'
                          : '暂时无法连接 ${c.target?.name}')
                    : c.busy
                    ? (clientEnglish
                          ? 'Connecting to ${c.target?.name}'
                          : '正在连接 ${c.target?.name}')
                    : ui('配对新电脑'),
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w600,
                ),
              ),
              gap,
              if (pending) ...[
                if (c.code != null) ...[
                  Text(
                    clientEnglish
                        ? 'Compare each group with ${c.target?.name}. Cancel immediately if they differ.'
                        : '请与 ${c.target?.name} 上的安全码逐组核对。若不一致，请立即取消。',
                  ),
                  gap,
                  SelectableText(
                    c.code!,
                    style: mono.copyWith(
                      fontSize: 25,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  gap,
                  if (c.approval) Text(ui('确认后还需在对方电脑上点击「允许」。')),
                  gap,
                ],
                if (c.busy && c.code == null) ...[Text(c.phase), gap],
                if (c.retryIn case final seconds?) ...[
                  Text(
                    clientEnglish
                        ? 'Retrying every $seconds seconds. Close other instances and check Mobile settings on the host.'
                        : '已安排自动重连（间隔 $seconds 秒）。请确认其他版本的 BaoClient 已退出，对方电脑已启用手机连接。',
                  ),
                  gap,
                ],
                if (c.busy) const PixelLoader.subagent(),
                gap,
                Wrap(
                  spacing: 8,
                  children: [
                    if (c.retryIn != null)
                      IdeButton(
                        secondary: false,
                        onPressed: c.resume,
                        label: ui('立即重试'),
                      ),
                    if (c.code != null)
                      IdeButton(
                        secondary: false,
                        onPressed: c.busy ? null : c.confirm,
                        label: ui('一致，完成配对'),
                      ),
                    IdeButton(
                      secondary: true,
                      onPressed: c.disconnect,
                      label: ui('取消'),
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  ui('在另一台电脑上打开 BaoCode，进入「设置 → 手机」，点击「显示二维码」，然后复制配对链接。'),
                  style: TextStyle(height: 1.65),
                ),
                gap,
                Row(
                  children: [
                    Expanded(
                      child: IdeInputBox(
                        controller: invite,
                        placeholder: ui('粘贴 baocode://pair?…'),
                        radius: 8,
                        onSubmitted: (v) => guard(() => c.pair(v)),
                      ),
                    ),
                    tool(
                      Codicons.clippy,
                      ui('粘贴'),
                      () => guard(() async {
                        invite.text =
                            (await Clipboard.getData('text/plain'))?.text ?? '';
                      }),
                    ),
                  ],
                ),
                gap,
                Wrap(
                  spacing: 10,
                  children: [
                    IdeButton(
                      onPressed: () => guard(() => c.pair(invite.text)),
                      icon: Codicons.arrowRight,
                      label: ui('连接电脑'),
                    ),
                    IdeButton(
                      secondary: true,
                      onPressed: () => guard(() async {
                        final file = await openFile(
                          acceptedTypeGroups: [
                            XTypeGroup(
                              label: ui('二维码'),
                              extensions: ['png', 'jpg', 'jpeg', 'webp'],
                            ),
                          ],
                        );
                        if (file != null) {
                          try {
                            invite.text = await compute(
                              scan,
                              await file.readAsBytes(),
                            );
                          } catch (_) {
                            throw ui('未找到二维码，请使用清晰的截图');
                          }
                          await c.pair(invite.text);
                        }
                      }),
                      icon: Codicons.fileMedia,
                      label: ui('打开二维码图片'),
                    ),
                  ],
                ),
                const SizedBox(height: 32),
                const Divider(),
                gap,
                Text(ui('附近的电脑'), style: titleStyle),
                gap,
                if (!c.nearby.values.any((a) => a.pairing))
                  Text(ui(discoveryStatus), style: small),
                for (final a in c.nearby.values.where((a) => a.pairing))
                  ControlRow(
                    leading: const Icon(Codicons.deviceDesktop),
                    title: label(a.name),
                    trailing: Text(ui('配对')),
                    onTap: () => c.connect(a.id, advert: a),
                  ),
                const SizedBox(height: 36),
                Row(
                  children: [
                    const Icon(Codicons.lock, size: 14),
                    gap,
                    Expanded(
                      child: Text(
                        clientEnglish
                            ? 'End-to-end encrypted   ·   Fingerprint  ${c.store.key.fingerprint}'
                            : '端到端加密   ·   本机指纹  ${c.store.key.fingerprint}',
                        style: small,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget welcome() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 450),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              (clientEnglish
                  ? 'Connected to ${c.target?.name}'
                  : '已连接 ${c.target?.name}'),
              style: titleStyle,
            ),
            gap,
            Text(
              c.state!.projects.isEmpty
                  ? ui('请在对方电脑上打开一个项目。')
                  : ui('选择项目开始新对话，或从侧边栏继续已有对话。'),
            ),
            gap,
            for (final p in c.state!.projects)
              ControlRow(
                leading: const Icon(Codicons.folder),
                title: label(p.name),
                subtitle: label(p.path),
                trailing: const Icon(Codicons.add),
                onTap: () => startProject(p.id),
              ),
          ],
        ),
      ),
    ),
  );
  String ago(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return ui('刚刚');
    if (diff.inHours < 1) {
      return '${diff.inMinutes}${clientEnglish ? "m" : "分"}';
    }
    if (diff.inDays < 1) return '${diff.inHours}${clientEnglish ? "h" : "时"}';
    return '${diff.inDays}${clientEnglish ? "d" : "天"}';
  }

  Widget projects() {
    final state = c.state!;
    final groups = <String, List<SessionSummary>>{};
    for (final s in state.sessions) {
      if (filter == '运行中' && s.status != LinkSessionStatus.running ||
          filter == '待处理' && s.status != LinkSessionStatus.needsInput ||
          filter == '已置顶' && !s.pinned) {
        continue;
      }
      (groups[s.project] ??= []).add(s);
    }
    final projects = [...state.projects]
      ..sort((a, b) => (b.pinned == true ? 1 : 0) - (a.pinned == true ? 1 : 0));
    Widget header(ProjectInfo p) => menu(
      {
        'new': ui('新对话'),
        'pin': p.pinned == true ? ui('取消置顶') : ui('置顶项目'),
        'copy': ui('复制路径'),
        'hide': ui('从列表移除'),
      },
      (a) async {
        if (a == 'new') {
          startProject(p.id);
        } else if (a == 'copy') {
          await Clipboard.setData(ClipboardData(text: p.path));
        } else if (a == 'pin') {
          await c.call(LinkMethods.pinProject, {
            'project': p.id,
            'pinned': p.pinned != true,
          });
        } else if (await confirm(context, ui('移除项目'), p.path, ui('移除'))) {
          await c.call(LinkMethods.hideProject, {'project': p.id});
          if (c.project == p.id) c.leave();
        }
      },
      key: ValueKey('project-${p.id}'),
      row: (popup) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: IdeListRow(
          height: 26,
          tooltip: p.path,
          onTap: () => setState(() {
            if (!folded.add(p.id)) folded.remove(p.id);
          }),
          builder: (_, hover) => Row(
            children: [
              const SizedBox(width: 5),
              if (hover || folded.contains(p.id))
                Icon(
                  folded.contains(p.id)
                      ? Codicons.chevronRight
                      : Codicons.chevronDown,
                  size: 13,
                  color: AppColors.textMuted,
                )
              else
                const SizedBox(width: 2),
              Icon(
                p.pinned == true ? Codicons.pin : Codicons.folder,
                size: 14,
                color: AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  p.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.text,
                  ),
                ),
              ),
              if (hover || popup.isOpen) ...[
                tool(Codicons.add, ui('新对话'), () => startProject(p.id)),
                more(popup),
              ] else
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    '${groups[p.id]?.length ?? 0}',
                    style: TextStyle(fontSize: 11, color: AppColors.textFaint),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    Widget thread(ProjectInfo p, SessionSummary s) => menu(
      {
        'rename': ui('重命名'),
        'pin': s.pinned ? ui('取消置顶') : ui('置顶'),
        'archive': ui('归档'),
        'delete': ui('删除'),
      },
      (a) async {
        final params = <String, dynamic>{'session': s.id};
        if (a == 'rename') {
          final text = await ask(context, ui('重命名'), s.title);
          if (text == null || text.trim().isEmpty) return;
          params['title'] = text;
        }
        if (a == 'pin') params['pinned'] = !s.pinned;
        if (!mounted) return;
        if ((a == 'archive' || a == 'delete') &&
            !await confirm(
              context,
              a == 'archive' ? ui('归档对话') : ui('永久删除对话'),
              s.title,
              ui('确认'),
            )) {
          return;
        }
        await c.call(a, params);
        if ((a == 'archive' || a == 'delete') && c.session == s.id) {
          c.leave();
        }
      },
      key: ValueKey('session-${s.id}'),
      row: (popup) => IdeListRow(
        tooltip: s.title,
        selected: !skills && c.session == s.id,
        keepSelectionActive: true,
        onTap: () => select(() => c.open(s.id, p.id)),
        builder: (_, hover) {
          final active = !skills && c.session == s.id;
          final unread = c.isUnread(s);
          return Row(
            children: [
              SizedBox(
                width: 28,
                child: s.status == LinkSessionStatus.running
                    ? const Center(child: PixelLoader.agent(size: 12))
                    : s.status == LinkSessionStatus.needsInput
                    ? Icon(Codicons.bell, size: 13, color: AppColors.accent)
                    : s.pinned
                    ? const Icon(Codicons.pin, size: 12)
                    : unread
                    ? Icon(
                        Codicons.circleFilled,
                        key: ValueKey('unread-${s.id}'),
                        size: 11,
                        color: AppColors.accent,
                      )
                    : null,
              ),
              Expanded(
                child: Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: active || hover || unread
                        ? AppColors.text
                        : IdeListColors.foreground,
                  ),
                ),
              ),
              if (hover || popup.isOpen)
                more(popup)
              else if (SidebarTimes.shown.value)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: Text(
                    ago(s.updatedAt),
                    style: TextStyle(fontSize: 11, color: AppColors.textFaint),
                  ),
                ),
            ],
          );
        },
      ),
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Sidebar.newChatButton(newChat),
        ),
        Sidebar.navigation(
          Codicons.folderOpened,
          ui('打开项目'),
          () => select(() async {
            c.leave();
          }),
        ),
        Sidebar.navigation(
          Codicons.search,
          ui('搜索'),
          searchChats,
          selected: searching,
        ),
        Sidebar.navigation(
          Codicons.plug,
          ui('技能'),
          showSkills,
          selected: skills,
        ),
        Sidebar.navigation(Codicons.deviceDesktop, ui('远程屏幕'), screen),
        const Padding(
          padding: EdgeInsets.fromLTRB(10, 8, 10, 3),
          child: Divider(),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              menu(
                {
                  for (final key in ['全部', '运行中', '待处理', '已置顶']) key: ui(key),
                },
                (v) async => setState(() => filter = v),
                checked: filter,
                trigger: Row(
                  children: [
                    Text(
                      filter == '全部' ? ui('智能体') : ui(filter),
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                    const Icon(Codicons.chevronDown, size: 12),
                  ],
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      ui('按项目'),
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ),
              ),
              tool(
                Codicons.collapseAll,
                ui('展开或折叠全部'),
                () => setState(() {
                  if (folded.isEmpty) {
                    folded.addAll(projects.map((p) => p.id));
                  } else {
                    folded.clear();
                  }
                }),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              for (final p in projects)
                if (filter == '全部' || groups.containsKey(p.id)) ...[
                  header(p),
                  if (c.project == p.id &&
                      c.session != null &&
                      c.summary == null)
                    IdeListRow(
                      selected: true,
                      keepSelectionActive: true,
                      builder: (_, _) => Padding(
                        padding: const EdgeInsets.only(left: 28, right: 6),
                        child: Row(
                          children: [
                            Expanded(child: Text(ui('新对话'), style: small)),
                            Text(ui('刚刚'), style: small),
                          ],
                        ),
                      ),
                    ),
                  if (!folded.contains(p.id))
                    for (final s in groups[p.id] ?? <SessionSummary>[])
                      thread(p, s),
                ],
              const SizedBox(height: 10),
              const Divider(),
              menu(
                {'bot': ui('新建助手'), 'group': ui('新建群聊'), 'me': ui('个人资料')},
                (v) => people(context, c, v),
                row: (popup) => IdeListRow(
                  height: 30,
                  onTap: popup.open,
                  builder: (_, _) => Row(
                    children: [
                      const SizedBox(width: 8),
                      Expanded(child: Text(ui('助手与群聊'), style: small)),
                      more(popup),
                    ],
                  ),
                ),
              ),
              for (final b in state.bots)
                menu(
                  {
                    'bot': ui('编辑助手'),
                    'memory': ui('记忆'),
                    'clear': ui('清空对话'),
                    if (!b.assistant) 'delete': ui('删除助手'),
                  },
                  (v) => people(context, c, v, b: b),
                  key: ValueKey('bot-${b.id}'),
                  row: (popup) => contact(
                    b.name,
                    b.unread,
                    Codicons.hubot,
                    c.bot == b.id,
                    () => select(() => c.open(b.session, null, botId: b.id)),
                    popup,
                  ),
                ),
              for (final g in state.groups)
                menu(
                  {'group': ui('编辑群聊'), 'delete': ui('删除群聊')},
                  (v) => people(context, c, v, g: g),
                  key: ValueKey('group-${g.id}'),
                  row: (popup) => contact(
                    g.name,
                    g.unread,
                    Codicons.organization,
                    c.group == g.id,
                    () => select(() => c.openGroup(g.id)),
                    popup,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget contact(
    String name,
    int unread,
    IconData icon,
    bool selected,
    VoidCallback open,
    SidebarMenuState popup,
  ) => IdeListRow(
    selected: selected,
    onTap: open,
    height: 26,
    builder: (_, hover) => Row(
      children: [
        const SizedBox(width: 8),
        Icon(icon, size: 15, color: AppColors.textMuted),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: AppColors.text, fontSize: 12.5),
          ),
        ),
        if (hover || popup.isOpen)
          more(popup)
        else if (unread > 0)
          IdeTitleBadge(unread),
      ],
    ),
  );
}
