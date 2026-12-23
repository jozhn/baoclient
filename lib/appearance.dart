import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:baocode/chat/chat_width.dart';
import 'package:baocode/chat/chat_word_wrap.dart';
import 'package:baocode/chat/edit_detail.dart';
import 'package:baocode/chat/message_times.dart';
import 'package:baocode/chat/reply_scroll.dart';
import 'package:baocode/chat/user_message_style.dart';
import 'package:baocode/chat/widgets/chat_minimap.dart';
import 'package:baocode/chat/widgets/pixel_loader.dart';
import 'package:baocode/chat/widgets/reply_image.dart' show ReplyImageBranding;
import 'package:baocode/ide/editor_minimap_setting.dart';
import 'package:baocode/ide/editor_word_wrap.dart';
import 'package:baocode/ide/ide_color_theme_picker.dart';
import 'package:baocode/ide/ide_quick_input.dart';
import 'package:baocode/ide/terminal/terminal_colors.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/sidebar/sidebar_times.dart';
import 'package:baocode/theme/app_theme.dart';
import 'package:baocode/theme/code_font.dart';
import 'package:baocode/theme/linux_code_fonts.dart';
import 'package:baocode/theme/pixel_snapped_text_scaler.dart';
import 'package:baocode/theme/ui_zoom.dart';
import 'package:baocode/theme/window_blur.dart';
import 'package:baocode/theme/workbench_theme.dart';

import 'client.dart';

final appearanceChanges = Listenable.merge([
  CodeFont.families,
  LinuxCodeFonts.resolved,
  CodeFont.size,
  CodeFont.ligatures,
  WindowBlur.enabled,
  ChatWidth.current,
  ChatMinimap.enabled,
  SidebarTimes.shown,
  EditDetail.current,
  EditorMinimap.on,
]);

Future<void> loadAppearance(LinkStore store) async {
  final settings = store.appearance;
  await settings.load();
  // Preserve previous BaoClient choices on the first run with this page.
  if (!File(settings.path).existsSync()) {
    await settings.writeText(jsonAppearance(store));
  }
  Object? read(String key) => settings[key];
  ChatWidth.follow(settings, () => read(ChatWidth.settingKey));
  ChatWordWrap.follow(settings);
  UserMessageStyle.follow(settings, () => read(UserMessageStyle.settingKey));
  EditDetail.follow(settings, () => read(EditDetail.settingKey));
  ReplyScroll.keep(settings, () => read(ReplyScroll.settingKey));
  ChatMinimap.follow(settings, read);
  PixelLoaderRole.follow(settings, read);
  WindowBlur.follow(settings, () => read(WindowBlur.settingKey));
  SidebarTimes.follow(settings, () => read(SidebarTimes.settingKey));
  MessageTimes.follow(settings, () => read(MessageTimes.settingKey));
  ReplyImageBranding.follow(
    settings,
    () => read(ReplyImageBranding.settingKey),
  );
  CodeFont.follow(settings, read);
  EditorWordWrap.follow(settings);
  EditorMinimap.follow(settings);
  await LinuxCodeFonts.start();
  final themes = WorkbenchThemeService.instance;
  themes.storage = store;
  themes.restore(
    setting: store.theme,
    autoDetectColorScheme: store.autoDetectColorScheme,
    preferredLightColorTheme: store.preferredLightColorTheme,
    preferredDarkColorTheme: store.preferredDarkColorTheme,
  );
  await themes.initialize();
  void terminalPreview() {
    terminalColorTheme.value = TerminalColorTheme.resolve(
      themeColors.get,
      type: themeColors.type,
      inEditor: true,
    );
  }

  terminalPreview();
  themes.addListener(terminalPreview);
}

Future<void> resetAppearanceSizes(LinkStore store) async {
  await store.appearance.update(CodeFont.uiScaleSettingKey, null);
  await store.appearance.update(CodeFont.sizeSettingKey, null);
}

String jsonAppearance(LinkStore store) => jsonEncode({
  CodeFont.sizeSettingKey: store.codeSize.round(),
  CodeFont.uiScaleSettingKey: (store.fontScale * 100).round().clamp(
    CodeFont.minUiScale,
    CodeFont.maxUiScale,
  ),
});

class AppearanceWindow extends StatelessWidget {
  const AppearanceWindow({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: CodeFont.uiScale,
    child: child,
    builder: (context, percent, child) {
      final zoom = percent / 100;
      final media = UiZoom.zoomed(MediaQuery.of(context), zoom);
      TextScaler snap(TextScaler scale) => Platform.isWindows
          ? PixelSnappedTextScaler(scale, media.devicePixelRatio)
          : scale;
      return SystemTextScale(
        scaler: snap(
          zoom == 1
              ? media.textScaler
              : TextScaler.linear(media.textScaler.scale(1) / zoom),
        ),
        child: MediaQuery(
          data: media.copyWith(textScaler: snap(media.textScaler)),
          child: UiZoom(scale: zoom, child: child),
        ),
      );
    },
  );
}

Future<void> pickTheme(
  BuildContext context,
  ValueChanged<Object> onError,
) async {
  final key = GlobalKey<IdeQuickInputState>();
  final pick = ideColorThemePick(
    WorkbenchThemeService.instance,
    l10n: AppLocalizations.of(context),
    onError: onError,
  );
  final nav = Navigator.of(context, rootNavigator: true);
  var closed = false;
  void close() {
    if (closed) return;
    closed = true;
    nav.pop();
  }

  bool handle(KeyEvent event) {
    final input = key.currentState;
    if (closed || input == null || event is KeyUpEvent) return false;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.escape:
        input.hide();
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        input.accept();
      case LogicalKeyboardKey.arrowUp:
        input.focus(IdeQuickPickFocus.previous);
      case LogicalKeyboardKey.arrowDown:
        input.focus(IdeQuickPickFocus.next);
      case LogicalKeyboardKey.pageUp:
        input.focus(IdeQuickPickFocus.previousPage);
      case LogicalKeyboardKey.pageDown:
        input.focus(IdeQuickPickFocus.nextPage);
      default:
        return false;
    }
    return true;
  }

  KeyEventResult handleKey(KeyEvent event) =>
      handle(event) ? KeyEventResult.handled : KeyEventResult.ignored;
  FocusManager.instance.addEarlyKeyEventHandler(handleKey);
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => Padding(
        padding: EdgeInsets.only(top: AppMetrics.titleBarHeight),
        child: IdeQuickInput.pick(key: key, pick: pick, onClose: close),
      ),
    );
  } finally {
    FocusManager.instance.removeEarlyKeyEventHandler(handleKey);
    closed = true;
    pick.onDidHide?.call();
  }
}
