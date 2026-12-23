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
import 'package:baocode/base/mouse_navigation.dart';
import 'package:baocode/chat/agent_view.dart';
import 'package:baocode/chat/chat_feed.dart';
import 'package:baocode/chat/chat_keys.dart' show ChatKeys, ChatKeyTarget;
import 'package:baocode/keybindings/chat_keybindings.dart'
    show ChatCommandIds, ChatContextKeys;
import 'package:baocode/chat/panels/interaction_panel.dart'
    show InteractionPanel;
import 'package:baocode/kernel/kernel_types.dart' as interaction;
import 'package:baocode/chat/session_links.dart';
import 'package:baocode/chat/side_panel/file_link.dart'
    show FileLineRange, FileLink;
import 'package:baocode/chat/side_panel/file_preview.dart'
    show FilePreviewTextButton;
import 'package:baocode/ide/host_paths.dart' show hostPathsFor;
import 'package:baocode/ide/markdown/markdown_preview.dart'
    show IdeMarkdownPreview, isMarkdownPath;
import 'package:baocode/chat/panels/activity_strip.dart';
import 'package:baocode/chat/widgets/markdown_view.dart' show MarkdownView;
import 'package:baocode/chat/panels/goal_panel.dart';
import 'package:baocode/chat/panels/todo_panel.dart';
import 'package:baocode/chat/todo_board.dart';
import 'package:baocode/chat/widgets/agent_step.dart';
import 'package:baocode/chat/chat_history_view.dart';
import 'package:baocode/chat/widgets/user_message_bubble.dart'
    show UserMessageBubble, UserMessageEditMorph, UserMessageViewer;
import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/chat/chat_session.dart'
    show ChatSession, ComposerMessage, UserPlace, ModelSettingChoice;
import 'package:baocode/kernel/agent_kernel.dart' show KernelChoiceKind;
import 'package:baocode/chat/composer/kernel_option_text.dart';
import 'package:baocode/chat/composer/composer.dart';
import 'package:baocode/chat/composer/composer_embeds.dart'
    show
        ComposerImageChip,
        ComposerTokenChip,
        ComposerTokenEmbed,
        ComposerCodeChip,
        ComposerCodeEmbed,
        ComposerPastedTextChip,
        ComposerPastedTextEmbed;
import 'package:baocode/chat/composer/composer_files.dart'
    show
        ComposerFile,
        fileReferenceText,
        parseFileReference,
        CodeReference,
        PastedText,
        AppendedText,
        codeAppendix,
        CopiedCode,
        splitCodeAppendix;
import 'package:baocode/chat/composer/suggestion_menu.dart'
    show SuggestionMenu, SuggestionMatch, rankSuggestions;
import 'package:baocode/chat/composer/composer_mock_data.dart'
    show Suggestion, SuggestionKind, fuzzyMatch;
import 'package:baocode/customize/agent_plugins_pane.dart'
    show PluginDetailFrame, PluginDetailHero, PluginSectionHeading;
import 'package:baocode/customize/plugins_view.dart' show CompactSearchField;
import 'package:baocode/chat/floating/floating_layer.dart' show FloatingLayer;
import 'package:baocode/chat/panels/limit_reset_panel.dart' show resetTime;
import 'package:baocode/models/codex/codex_quota_format.dart'
    show quotaWindowName, quotaLabelBeforeText, quotaResets;
import 'package:baocode/theme/theme_optical_widgets.dart'
    show
        OpticalControlSurface,
        OpticalControlTier,
        OpticalDialogSurface,
        OpticalAmbientBackdrop;
import 'package:baocode/theme/theme_surface_style.dart' show ThemeSurfaceStyle;
import 'package:baocode/kernel/plugins/plugin_model_ref.dart'
    show parsePluginGroupId, parsePluginModelRef, pluginDefaultModelId;
import 'package:baocode/chat/composer/session_model_picker.dart'
    show ModelPickerRailOrderSetting;
import 'package:baocode/models/model_provider.dart' show builtinProviderId;
import 'package:baocode/chat/composer/file_drop.dart';
import 'package:baocode/chat/widgets/image_thumbnails.dart'
    show ImageThumbnails, showImageGallery;
import 'package:baocode/chat/widgets/hover_scroll_text.dart';
import 'package:baocode/chat/side_panel/file_link_menu.dart'
    show ChatItemMenu, chatMenuActionsAt;
import 'package:baocode/chat/composer/composer_picker.dart';
import 'package:baocode/chat/composer/composer_draft.dart';
import 'package:baocode/chat/composer/pickers_row.dart';
import 'package:baocode/chat/widgets/assistant_text.dart';
import 'package:baocode/chat/widgets/content_image.dart'
    show ChatImage, ToolImages, toolImages, imagePixelSize;
import 'package:baocode/ide/ide_list.dart';
import 'package:baocode/ide/ide_hover.dart';
import 'package:baocode/kernel/kernel_types.dart'
    show
        KernelOption,
        KernelOptionGroup,
        KernelTask,
        KernelTaskKind,
        GoalState,
        KernelGoal,
        ContextUsage,
        ContextSegment,
        RateLimitWindow,
        UsageStats;
import 'package:baocode/chat/widgets/context_meter.dart';
import 'package:baocode/chat/panels/context_usage_panel.dart';
import 'package:baocode/chat/panels/queue_panel.dart';
import 'package:baocode/ide/ide_command_center.dart';
import 'package:baocode/workspace/open_in_editor_button.dart';
import 'package:baocode/workspace/back_to_chat_button.dart';
import 'package:baocode/workspace/window_header/header_menu.dart';
import 'package:baocode/workspace/window_header/header_menu_bar.dart';
import 'package:baocode/ide/ide_modal.dart';
import 'package:baocode/ide/ide_notifications.dart';
import 'package:baocode/notifications/attention_host.dart';
import 'package:baocode/notifications/attention_settings.dart';
import 'package:baocode/notifications/notification_sound.dart';
import 'package:baocode/settings/pages/notifications_page.dart';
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
import 'package:baocode/sidebar/sidebar.dart'
    show
        Sidebar,
        SidebarGrouping,
        SidebarIconButton,
        StatusIndicator,
        relativeTime;
import 'package:baocode/sidebar/sidebar_attention.dart'
    show SidebarAttentionButton, collectAgentAttention;
import 'package:baocode/chat/floating/floating_placement.dart';
import 'package:baocode/chat/floating/floating_registry.dart';
import 'package:baocode/chat/widgets/hover_builder.dart';
import 'package:baocode/theme/svg_icons.dart' show SvgIcons;
import 'package:baocode/workspace/pin_window_button.dart';
import 'package:baocode/settings/pages/settings_widgets.dart';
import 'package:baocode/settings/pages/settings_dropdown.dart';
import 'package:baocode/ide/ide_menu.dart'
    show
        IdeMenuAction,
        IdeMenuColors,
        IdeMenuEntry,
        IdeMenuSeparator,
        IdeMenuButton,
        ideMenuGroups,
        showIdeMenu;
import 'package:baocode/theme/material_file_icons.dart'
    show FileIcon, FolderIcon;
import 'package:baocode/ide/ide_code_editor.dart'
    show IdeCodeEditor, IdeCodeEditorState;
import 'package:baocode/ide/ide_code_diff.dart' show IdeCodeDiff;
import 'package:bao_editor/monaco/flutter/editor_surface_controller.dart'
    show EditorSurfaceController;
import 'package:baocode/ide/ide_status_bar.dart'
    show IdeLanguageNames, IdeStatusBar, IdeStatusBarItem;
import 'package:baocode/ide/editor_word_wrap.dart';
import 'package:baocode/ide/editor_minimap_setting.dart';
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
import 'package:baocode/chat/chat_word_wrap.dart';
import 'package:baocode/chat/widgets/code_citation.dart' show ChatWrapScope;
import 'package:baocode/chat/widgets/chat_minimap.dart';
import 'package:baocode/sidebar/sidebar_times.dart';

import 'client.dart';
import 'notifications.dart';
import 'remote_file_links.dart';
import 'screen.dart';
import 'updates.dart';

import 'package:baocode/workspace/editor_launcher.dart' show openExternal;

part 'chat.dart';
part 'composer_input.dart';
part 'composer_files.dart';
part 'composer_suggestions.dart';
part 'remote_quota.dart';
part 'bot_chat.dart';
part 'group_chat.dart';
part 'remote_interaction.dart';
part 'chat_progress.dart';
part 'linked_chats.dart';
part 'background_tasks.dart';
part 'sidebar.dart';
part 'workspace_header.dart';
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
    FileDrops.listen();
    if (Platform.isWindows) WindowControls.handleWindowEvents();
    if (Platform.isMacOS && kReleaseMode) {
      await WindowControls.channelFor(0)
          .invokeMethod<void>('waitForPreviousInstance');
    }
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
    notices.notify(IdeSeverity.error, describe(e));
  }
}

Widget tool(IconData icon, String tip, VoidCallback? action) =>
    IdeActionButton(icon: icon, tooltip: tip, onPressed: action);
Widget label(String text) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
const gap = SizedBox(height: 16, width: 12);
TextStyle get mono => AppFonts.uiCodeStyle(13);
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
            child: IdeNotificationsScope(notifications: notices, child: child!),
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
    notices.hideCenter();
    settingsKey.currentState?.choose(page);
    setState(() {
      settingsTarget = page;
      devices = true;
    });
  }

  void updateChanged() {
    final updates = c.updates;
    final release = updates.release;
    if (!mounted || release == null) return;
    final failure = switch (updates.status) {
      UpdateStatus.installFailed => ui('安装未完成，请到设置中重试或手动安装。'),
      UpdateStatus.readOnlyInstall => ui(
        '当前位置不可写，请将 BaoClient 移到可写目录，重新打开后再更新。',
      ),
      UpdateStatus.corrupt => ui('安装包已丢失或校验失败，请重新检查更新。'),
      _ => null,
    };
    if (failure != null) {
      notices.notify(
        IdeSeverity.error,
        failure,
        primary: [
          IdeNotificationAction(ui('查看'), () => openSettings(_Section.updates)),
        ],
      );
      return;
    }
    if (notifiedVersion == release.tag ||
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
      sticky: updates.canInstall,
      primary: [
        if (updates.canInstall)
          IdeNotificationAction(ui('安装并重启'), () {
            if (updates.release?.tag == release.tag && updates.canInstall) {
              unawaited(updates.installAndRestart());
            } else {
              openSettings(_Section.updates);
            }
          }),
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
    attention = ClientNotifications(c, ChannelAttentionHost.instance, select);
    c.addListener(changed);
    navigation.sync(c);
    c.updates.addListener(updateChanged);
    c.store.preferences.addListener(preferencesChanged);
    preferencesChanged();
    if (c.store.last case final id? when c.store.autoConnect) {
      devices = false;
      c.connect(id, retry: true);
    }
  }

  late final ClientNotifications attention;
  void changed() {
    if (!mounted) return;
    navigation.sync(c);
    if (!c.online) pendingSearch = null;
    if (fastIde &&
        (dockKey != c.selection ||
            c.state?.projects.any((p) => p.id == c.project) != true)) {
      fastIde = false;
    }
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
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    attention.update(
      viewingChat:
          wasOnline &&
          (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
          !devices &&
          !skills &&
          !fastIde &&
          !searching &&
          ModalRoute.isCurrentOf(context) == true,
    );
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
          setState(() => c.discovered(a));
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
    navigation.dispose();
    attention.dispose();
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
  // Island changes its widget hierarchy when previewing an optical theme.
  // Reparent the live conversation instead of recreating its editor and feed.
  final conversationKey = GlobalKey();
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
  FileLineRange? previewRange;
  int previewRevision = 0;
  String filter = '全部';
  SidebarGrouping grouping = SidebarGrouping.project;
  String? panelName;

  String? dockKey;
  double sidebarWidth = 260;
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
  void searchAgents() => guard(() => showPalette(filter: SearchFilter.agents));
  void setSearching(bool value) => setState(() => searching = value);
  void showSkills() {
    scaffold.currentState?.closeDrawer();
    if (fastIde) closeDock();
    setState(() => skills = !skills);
  }

  void toggleRail() {
    if (fastIde) return closeDock();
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

  String get primaryKey => Platform.isMacOS ? '⌘' : 'Ctrl+';
  String get ideShortcut => Platform.isMacOS ? '⌃⌘I' : 'Ctrl+Alt+I';

  List<HeaderMenuItem> commands(HeaderMenu section) {
    final l = AppLocalizations.of(context)!;
    HeaderMenuItem command(
      String label,
      VoidCallback? fn, {
      bool checked = false,
      String? shortcut,
    }) => HeaderMenuItem(
      label,
      onSelected: fn,
      checked: checked,
      shortcut: shortcut,
    );
    HeaderMenuItem edit(String label, String id, String key) => command(
      label,
      () => WindowControls.runEditCommand(id),
      shortcut: '$primaryKey$key',
    );
    return switch (section) {
      HeaderMenu.file => [
        command(
          ui('新对话'),
          c.online ? newChat : null,
          shortcut: '${primaryKey}N',
        ),
        command(
          ui('打开项目'),
          c.online ? () => select(() async => c.leave()) : null,
        ),
        if (c.project != null && c.online)
          command(ui('项目文件'), () => side('文件')),
        const HeaderMenuItem.rule(),
        command(ui('设备管理'), manageDevices, shortcut: '$primaryKey,'),
        if (Platform.isWindows) const HeaderMenuItem.rule(),
        if (Platform.isWindows)
          command(
            l.menuCloseWindow,
            () => WindowControls.windowCommand('close'),
            shortcut: 'Alt+F4',
          ),
        if (Platform.isWindows)
          command(
            ui('退出 BaoClient'),
            () => WindowControls.windowCommand('quit'),
          ),
      ],
      HeaderMenu.edit => [
        edit(l.commonUndo, 'undo', 'Z'),
        edit(l.commonRedo, 'redo', Platform.isMacOS ? '⇧Z' : 'Y'),
        const HeaderMenuItem.rule(),
        edit(l.commonCut, 'cut', 'X'),
        edit(l.commonCopy, 'copy', 'C'),
        edit(l.commonPaste, 'paste', 'V'),
        const HeaderMenuItem.rule(),
        edit(l.commonSelectAll, 'selectAll', 'A'),
        const HeaderMenuItem.rule(),
        command(
          ui('搜索项目和对话'),
          c.online ? searchChats : null,
          shortcut: '${primaryKey}P',
        ),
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
        if (fastIde) ...[
          command(l.menuBackToChat, closeDock, shortcut: ideShortcut),
          command(
            l.menuWordWrap,
            EditorWordWrap.toggle,
            checked: EditorWordWrap.on.value,
          ),
          command(
            l.menuMinimap,
            EditorMinimap.toggle,
            checked: EditorMinimap.on.value,
          ),
        ] else ...[
          if (!skills && !devices)
            command(
              l.menuWordWrap,
              ChatWordWrap.toggle,
              checked: ChatWordWrap.on.value,
            ),
          command(
            !hidden && !narrow ? l.menuHideSidebar : l.menuShowSidebar,
            toggleRail,
            shortcut: '${primaryKey}B',
          ),
          if (c.project != null)
            command(l.cmdChatOpenIde, openFastIde, shortcut: ideShortcut),
          if (!skills)
            command(
              l.menuContextPanel,
              c.update?.context == null ? null : toggleContext,
              checked: contextKey == c.selection,
            ),
        ],
        command(
          l.cmdChatSearchAgents,
          searchAgents,
          shortcut: Platform.isMacOS ? '⇧⌘F' : 'Ctrl+Shift+F',
        ),
        if (Platform.isWindows)
          command(l.menuKeepOnTop, togglePin, checked: pinned),
        command(
          ui('更改与任务'),
          c.online && c.update != null ? () => side('更改与任务') : null,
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

  final navigation = _ChatNavigation();
  bool _fastIde = false;
  bool get fastIde => _fastIde;
  set fastIde(bool value) {
    if (!value) notices.hideCenter();
    _fastIde = value;
  }

  double dockWidth = 600;
  void manageDevices() {
    notices.hideCenter();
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
      builder: (_) => withToasts(
        ScreenView(
          peer,
          notify: toast,
          deviceName: c.target?.name ?? '',
          caption: Platform.isWindows ? caption(context) : null,
        ),
      ),
    );
  });

  void startProject(String project) {
    setState(() {
      filter = '全部';
      skills = false;
      folded.remove(switch (grouping) {
        SidebarGrouping.project => 'project-$project',
        SidebarGrouping.time => 'today',
        SidebarGrouping.status => 'idle',
      });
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
            title: ui('新对话 · 选择项目'),
            maxWidth: 460,
            maxHeight: 460,
            bodyPadding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final p in projects)
                  ControlRow(
                    leading: Icon(Codicons.folder, color: AppColors.textMuted),
                    title: label(p.name),
                    subtitle: p.path.isEmpty ? null : label(p.path),
                    onTap: () => Navigator.pop(x, p.id),
                  ),
              ],
            ),
          ),
        );
        if (mounted && id != null && c.online && device == c.device) {
          startProject(id);
        }
      });
    }
  }

  void openFastIde() {
    if (c.project == null) return;
    setState(() {
      skills = false;
      fastIde = true;
      dockKey = c.selection;
      panelName = '文件';
      previewPath = null;
      previewRange = null;
    });
  }

  void openChatFile(RemoteFileTarget file) {
    final changes = c.update?.changes ?? const [];
    final diff =
        file.diff && changes.any((change) => change['path'] == file.path);
    side(diff ? '变更' : '文件', path: file.path, range: file.range);
  }

  void side(String name, {String? path, FileLineRange? range}) {
    if (skills) setState(() => skills = false);
    if (name == '更改与任务') {
      guard(() => tasks(context, c));
      return;
    }
    if (c.project == null) return;
    if (!wide && !fastIde) {
      showIdeModal<void>(
        context,
        builder: (x) => IdeModal(
          width: 900,
          height: 660,
          island: true,
          bodyPadding: const EdgeInsets.all(5),
          child: RemotePanel(
            c,
            initialFile: path,
            initialRange: range,
            changes: name == '变更',
            onClose: () => Navigator.pop(x),
          ),
        ),
      );
      return;
    }
    setState(() {
      previewPath = path;
      previewRange = range;
      if (path != null) previewRevision++;
      panelName = name;
      dockKey = c.selection;
    });
  }

  void closeDock() => setState(() {
    fastIde = false;
    panelName = null;
    dockKey = null;
  });
  Widget dragArea() => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onDoubleTap: Platform.isWindows
        ? () => WindowControls.windowCommand('maximize')
        : null,
    onPanStart: Platform.isWindows
        ? (_) => WindowControls.windowCommand('move')
        : null,
    child: const SizedBox(height: AppMetrics.headerHeight),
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
  Widget withToasts(Widget child, {bool ide = false}) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (ide)
        Positioned(
          right: 8,
          left: 8,
          top: AppMetrics.headerHeight,
          bottom: 36,
          child: Align(
            alignment: Alignment.bottomRight,
            child: Material(
              type: MaterialType.transparency,
              child: IdeNotificationsCenter(notifications: notices),
            ),
          ),
        ),
      Positioned(
        right: 8,
        left: 8,
        top: AppMetrics.headerHeight,
        bottom: ide ? 36 : 12,
        child: Align(
          alignment: Alignment.bottomRight,
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              reverse: true,
              primary: false,
              child: IdeNotificationToasts(notifications: notices),
            ),
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => withToasts(
    ColoredBox(
      color: AppColors.sidebarSurface,
      child: OpticalAmbientBackdrop(child: workspace()),
    ),
    ide: fastIde && !devices && c.online,
  );

  Widget workspace() => LayoutBuilder(
    builder: (context, bounds) {
      narrow = bounds.maxWidth < 760;
      wide = bounds.maxWidth >= (hidden ? 790 : 1090);
      final manage = devices || !c.online;
      final optical = ThemeSurfaceStyle.current != null;
      if (manage) {
        return Scaffold(
          backgroundColor: optical ? Colors.transparent : AppColors.code,
          body: Column(
            children: [
              SizedBox(
                height: AppMetrics.headerHeight,
                child: Row(
                  children: [
                    Expanded(child: dragArea()),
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
      final panelVisible =
          !fastIde && panelName != null && dockKey == c.selection && wide;
      final project = c.state?.projects
          .where((p) => p.id == c.project)
          .firstOrNull;
      final name =
          c.state?.groups.where((g) => g.id == c.group).firstOrNull?.name ??
          c.state?.bots.where((b) => b.id == c.bot).firstOrNull?.name ??
          c.summary?.title;
      final u = c.update;
      final rail = Material(
        color: optical && !narrow
            ? Colors.transparent
            : AppColors.sidebarSurface,
        child: SizedBox(
          width: sidebarWidth,
          child: Column(
            children: [
              if (narrow)
                SizedBox(
                  height: AppMetrics.headerHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: tool(
                      Codicons.layoutSidebarLeft,
                      ui('收起侧栏'),
                      () => scaffold.currentState?.closeDrawer(),
                    ),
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
                      '${AppLocalizations.of(context)!.cmdOpenSettings} ($primaryKey,)',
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
          SingleActivator(
            LogicalKeyboardKey.keyF,
            control: !mac,
            meta: mac,
            shift: true,
          ): searchAgents,
          if (!fastIde)
            SingleActivator(LogicalKeyboardKey.keyB, control: !mac, meta: mac):
                toggleRail,
          SingleActivator(
            LogicalKeyboardKey.keyP,
            control: !mac,
            meta: mac,
            shift: true,
          ): searchChats,
          if (project != null)
            SingleActivator(
              LogicalKeyboardKey.keyI,
              control: true,
              alt: !mac,
              meta: mac,
            ): fastIde
                ? closeDock
                : openFastIde,
          if (Platform.isWindows) ...{
            const SingleActivator(
              LogicalKeyboardKey.arrowLeft,
              alt: true,
            ): () =>
                navigate(true),
            const SingleActivator(
              LogicalKeyboardKey.arrowRight,
              alt: true,
            ): () =>
                navigate(false),
          } else ...{
            SingleActivator(
              LogicalKeyboardKey.minus,
              control: true,
              alt: !mac,
            ): () =>
                navigate(true),
            const SingleActivator(
              LogicalKeyboardKey.minus,
              control: true,
              shift: true,
            ): () =>
                navigate(false),
          },
          SingleActivator(LogicalKeyboardKey.keyN, control: !mac, meta: mac):
              newChat,
          SingleActivator(LogicalKeyboardKey.comma, control: !mac, meta: mac):
              manageDevices,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: scaffold,
            backgroundColor: optical ? Colors.transparent : null,
            appBar: workspaceHeader(bounds.maxWidth, expanded, project),
            drawer: narrow && !fastIde
                ? Drawer(
                    width: sidebarWidth,
                    backgroundColor: AppColors.sidebarSurface,
                    surfaceTintColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(IdeModal.cornerRadius),
                      ),
                      side: BorderSide(color: AppColors.partBorder),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: rail,
                  )
                : null,
            body: workspaceBody(
              project: project,
              children: [
                if (expanded) ...[
                  rail,
                  sash(true),
                ] else
                  const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    children: [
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
                                                child: HoverScrollText(
                                                  name ??
                                                      (c.project == null
                                                          ? ui('工作区')
                                                          : ui('新对话')),
                                                  style: TextStyle(
                                                    color:
                                                        AppColors.textPrimary,
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w500,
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
                                                  : KeyedSubtree(
                                                      key: conversationKey,
                                                      child: Chat(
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
                                                        onFiles: () =>
                                                            side('文件'),
                                                        onOpenFile:
                                                            openChatFile,
                                                      ),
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
                                    initialRange: previewRange,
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
                            child: DefaultTextStyle.merge(
                              style: TextStyle(
                                fontSize: 12,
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
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: IdeHover(
                                          message: project.path.isEmpty
                                              ? project.name
                                              : project.path,
                                          child: label(
                                            project.branch ?? project.name,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (project == null) const Spacer(),
                                  if (!manage && u?.quota != null)
                                    Flexible(
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: RemoteQuota(
                                          c,
                                          onTick: contextKey == c.selection
                                              ? () => setState(() {})
                                              : null,
                                          onOpen: () {
                                            if (contextKey == c.selection) {
                                              toggleContext();
                                            }
                                          },
                                        ),
                                      ),
                                    ),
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
                style: SettingsText.title,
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
                    c.code!.replaceAll('   ', '  '),
                    contextMenuBuilder: ideInputMenu,
                    style: SettingsText.path.copyWith(
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 2,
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
                        ? 'Retrying in $seconds s. Check the network and Mobile settings on the host.'
                        : '$seconds 秒后自动重连。请检查网络及对方电脑的手机连接设置。',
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
                        onPressed: c.retryNow,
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
  Widget projects() {
    final state = c.state!;
    final l10n = AppLocalizations.of(context)!;
    final projects = {for (final p in state.projects) p.id: p};
    final groups = _sidebarGroups(c, grouping, filter, l10n);
    final collapsible = {
      for (final g in groups)
        if (g.project == null || projects.length > 1) g.id,
    };
    List<SidebarMenuItem> projectMenu(ProjectInfo p) => menuItems(
      {
        'new': ui('新对话'),
        (p.pinned == true ? 'unpin' : 'pin'): p.pinned == true
            ? l10n.sidebarUnpin
            : l10n.sidebarPin,
        'copy': l10n.workspaceCopyPath,
        'hide': l10n.sidebarRemoveFromList,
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
    );
    Future<void> sessionAction(SessionSummary s, String a) async {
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
    }

    void openSession(SessionSummary s) => select(() => c.open(s.id, s.project));
    final expand = collapsible.every(folded.contains);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, AppMetrics.contentInset, 8, 6),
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
          Codicons.plug,
          ui('技能'),
          showSkills,
          selected: skills,
        ),
        Sidebar.navigation(Codicons.deviceDesktop, ui('远程屏幕'), screen),
        const SizedBox(height: 4),
        _agentsBar(
          context,
          c,
          grouping,
          filter,
          openSession,
          onGroup: (value) => setState(() => grouping = value),
          onFilter: (value) => setState(() => filter = value),
          expand: expand,
          toggleAll: collapsible.length < 2
              ? null
              : () => setState(() {
                  if (expand) {
                    folded.removeAll(collapsible);
                  } else {
                    folded.addAll(collapsible);
                  }
                }),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              for (final g in groups) ...[
                _groupHeader(
                  c,
                  g,
                  projectMenu,
                  startProject,
                  collapsed:
                      collapsible.contains(g.id) && folded.contains(g.id),
                  onToggle: !collapsible.contains(g.id)
                      ? null
                      : () => setState(() {
                          if (!folded.add(g.id)) folded.remove(g.id);
                        }),
                ),
                if (!collapsible.contains(g.id) || !folded.contains(g.id)) ...[
                  if (g.draft)
                    IdeListRow(
                      selected: true,
                      keepSelectionActive: true,
                      builder: (_, _) => Padding(
                        padding: const EdgeInsets.only(left: 28, right: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(l10n.sidebarNewAgent, style: small),
                            ),
                            Text(l10n.sidebarTimeNow, style: small),
                          ],
                        ),
                      ),
                    ),
                  for (final s in g.sessions)
                    _sessionRow(
                      c,
                      s,
                      l10n,
                      projectName: g.project == null
                          ? projects[s.project]?.name
                          : null,
                      selected: !skills && c.session == s.id,
                      onOpen: () => openSession(s),
                      onAction: (value) => sessionAction(s, value),
                    ),
                ],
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
