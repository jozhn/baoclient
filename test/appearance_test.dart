import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/appearance.dart';
import 'package:baoclient/client.dart';
import 'package:baocode/chat/chat_width.dart';
import 'package:baocode/chat/chat_word_wrap.dart';
import 'package:baocode/chat/edit_detail.dart';
import 'package:baocode/chat/message_times.dart';
import 'package:baocode/chat/reply_scroll.dart';
import 'package:baocode/chat/user_message_style.dart';
import 'package:baocode/chat/widgets/chat_minimap.dart';
import 'package:baocode/chat/widgets/pixel_loader.dart';
import 'package:baocode/chat/widgets/reply_image.dart';
import 'package:baocode/ide/editor_minimap_setting.dart';
import 'package:baocode/ide/editor_word_wrap.dart';
import 'package:baocode/sidebar/sidebar_times.dart';
import 'package:baocode/theme/code_font.dart';
import 'package:baocode/theme/window_blur.dart';
import 'package:baocode/theme/workbench_theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('fresh Windows profiles use BaoCode editor font size', (
    tester,
  ) async {
    final store = LinkStore(File('unused'), LinkIdentity.generate());
    expect(store.codeSize, 14);
    expect(store.codeSize, CodeFont.defaultSize);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  test('migrate, apply, and reload BaoCode appearance values', () async {
    final dir = Directory.systemTemp.createTempSync('bao-appearance-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/devices.json');
    final key = LinkIdentity.generate();
    final store = LinkStore(file, key)
      ..fontScale = 1.15
      ..codeSize = 16
      ..theme = 'Bao Light'
      ..save();
    await loadAppearance(store);
    expect(CodeFont.uiScale.value, 115);
    expect(CodeFont.size.value, 16);
    final theme = WorkbenchThemeService.instance;
    expect(theme.colorThemeId, 'Bao Light');
    expect(theme.colorThemes.length, greaterThan(3));
    await theme.setColorTheme('Bao Dark', preview: true);
    expect(LinkStore.read(file, key).theme, 'Bao Light');
    await theme.restoreColorThemePreview();
    await theme.setColorTheme('Bao Dark');
    expect(LinkStore.read(file, key).theme, 'Bao Dark');
    await theme.setPreferredLightColorTheme('Bao Light');
    await theme.setPreferredDarkColorTheme('Bao Dark');
    await theme.setColorTheme('__auto__');
    final second = LinkStore.read(file, key);
    expect(second.autoDetectColorScheme, isTrue);
    expect(second.preferredLightColorTheme, 'Bao Light');
    expect(second.preferredDarkColorTheme, 'Bao Dark');
    final values = <String, Object>{
      ChatWidth.settingKey: 'full',
      ChatWordWrap.settingKey: true,
      UserMessageStyle.settingKey: 'sticky',
      EditDetail.settingKey: 'card',
      ReplyScroll.settingKey: 'start',
      ChatMinimap.sideKey: 'right',
      ChatMinimap.glassKey: 0.5,
      ChatMinimap.elasticityKey: 'bouncy',
      ChatMinimap.settingKey: false,
      MessageTimes.settingKey: false,
      SidebarTimes.settingKey: false,
      ReplyImageBranding.settingKey: false,
      WindowBlur.settingKey: true,
      PixelLoaderRole.agent.styleKey: 'circle',
      PixelLoaderRole.subagent.speedKey: 2.0,
      CodeFont.familySettingKey: 'Consolas',
      CodeFont.ligaturesSettingKey: true,
      CodeFont.terminalSizeSettingKey: 17,
      EditorWordWrap.settingKey: 'on',
      EditorMinimap.settingKey: false,
    };
    for (final e in values.entries) {
      await store.appearance.update(e.key, e.value);
    }
    expect(ChatMinimap.enabled.value, isFalse);
    await loadAppearance(second);
    expect(ChatWidth.current.value, double.infinity);
    expect(ChatWordWrap.on.value, isTrue);
    addTearDown(ChatWordWrap.reset);
    expect(UserMessageStyle.current.value, UserMessageStyle.sticky);
    expect(EditDetail.current.value, EditDetail.card);
    expect(ReplyScroll.current.value, ReplyScroll.start);
    expect(MessageTimes.shown.value, isFalse);
    expect(SidebarTimes.shown.value, isFalse);
    expect(WindowBlur.enabled.value, isTrue);
    expect(ReplyImageBranding.shown.value, isFalse);
    expect(ChatMinimap.side.value, ChatMinimapSide.right);
    expect(ChatMinimap.glass.value, .5);
    expect(ChatMinimap.elasticity.value, ChatMinimapElasticity.bouncy);
    expect(PixelLoaderRole.agent.style.value, PixelLoaderStyle.circle);
    expect(PixelLoaderRole.subagent.speed.value, 2);
    expect(CodeFont.families.value.first, 'Consolas');
    expect(CodeFont.terminalSize.value, 17);
    expect(CodeFont.ligatures.value, isTrue);
    expect(EditorWordWrap.on.value, isTrue);
    expect(EditorMinimap.on.value, isFalse);
    expect(CodeFont.uiScale.value, 115);
    await resetAppearanceSizes(second);
    expect(CodeFont.uiScale.value, CodeFont.defaultUiScale);
    expect(CodeFont.size.value, CodeFont.defaultSize);
    expect(CodeFont.families.value.first, 'Consolas');
    expect(CodeFont.terminalSize.value, 17);
    expect(second.appearance[CodeFont.sizeSettingKey], isNull);
    expect(second.appearance[CodeFont.uiScaleSettingKey], isNull);
    store.appearance.dispose();
    second.appearance.dispose();
    theme.storage = null;
  });
  testWidgets('window zoom changes both layout and physical pixel scale', (
    tester,
  ) async {
    CodeFont.uiScale.value = 125;
    addTearDown(() => CodeFont.uiScale.value = 100);
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(800, 600)),
        child: AppearanceWindow(child: SizedBox()),
      ),
    );
    final child = tester.element(find.byType(SizedBox));
    expect(MediaQuery.sizeOf(child).width, 640);
    expect(MediaQuery.devicePixelRatioOf(child), 1.25);
  });
}
