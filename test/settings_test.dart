import 'dart:convert';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baoclient/updates.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/notifications/attention_settings.dart';
import 'package:baocode/theme/app_theme.dart' show AppFonts;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _SkillsController extends Controller {
  _SkillsController(super.store);

  @override
  Future<Json> call(String method, [Json params = const {}]) async => {
    'items': [
      {'kind': 'skill', 'name': 'alpha'},
      {'kind': 'skill', 'name': 'beta'},
    ],
  };
}

void main() {
  late Directory dir;
  late File file;
  late LinkIdentity key;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('baoclient-prefs-');
    file = File('${dir.path}/devices.json');
    key = LinkIdentity.generate();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('preferences survive a restart without changing saved hosts', () {
    final id = LinkIdentity.generate().id;
    final store = LinkStore(file, key);
    store.hosts[id] = const DeviceInfo(
      name: 'Desktop',
      system: 'Windows',
      kind: 'windows',
    );
    store
      ..last = id
      ..theme = 'Bao Dark'
      ..language = 'en'
      ..codeSize = 16
      ..fontScale = 1.15
      ..autoConnect = false
      ..updateMode = UpdateMode.manual
      ..lastChecked = DateTime.utc(2026, 1, 1)
      ..discoverNearby = false
      ..confirmScreen = true
      ..notificationsEnabled = false
      ..notifyWhen = NotifyWhen.always
      ..notificationSound = NotificationSoundValue.none
      ..notifyInput = false
      ..notifyDone = false
      ..notifyBots = false
      ..privateNotifications = true
      ..savePreferences();
    expect(store.preferences.value, 1);
    final loaded = LinkStore.read(file, key);
    expect(loaded.hosts[id]?.name, 'Desktop');
    expect(loaded.last, id);
    expect(loaded.theme, 'Bao Dark');
    expect(loaded.language, 'en');
    expect(loaded.codeSize, 16);
    expect(loaded.fontScale, 1.15);
    expect(loaded.autoConnect, isFalse);
    expect(loaded.updateMode, UpdateMode.manual);
    expect(loaded.lastChecked!.toUtc(), DateTime.utc(2026, 1, 1));
    expect(loaded.discoverNearby, isFalse);
    expect(loaded.confirmScreen, isTrue);
    expect(loaded.notificationsEnabled, isFalse);
    expect(loaded.notifyWhen, NotifyWhen.always);
    expect(loaded.notificationSound, NotificationSoundValue.none);
    expect(loaded.notifyInput, isFalse);
    expect(loaded.notifyDone, isFalse);
    expect(loaded.notifyBots, isFalse);
    expect(loaded.privateNotifications, isTrue);
    expect(file.readAsStringSync(), isNot(contains(encodeKey(key.privateKey))));
  });

  test('old pairing records load and invalid scales are bounded', () {
    file.writeAsStringSync(jsonEncode({'hosts': {}, 'theme': 'Bao Light'}));
    final previous = LinkStore.read(file, key);
    expect(previous.fontScale, 1);
    expect(previous.discoverNearby, isTrue);
    expect(previous.autoConnect, isTrue);
    expect(previous.notificationsEnabled, isTrue);
    expect(previous.notifyWhen, NotifyWhen.unfocused);
    expect(previous.notificationSound, NotificationSoundValue.microwave);
    expect(previous.updateMode, UpdateMode.automatic);
    file.writeAsStringSync(
      jsonEncode({
        'preferences': {'codeSize': -3, 'fontScale': 400, 'language': 'xx'},
      }),
    );
    final bounded = LinkStore.read(file, key);
    expect(bounded.fontScale, 1.3);
    expect(bounded.codeSize, 10);
    expect(bounded.language, 'zh');
  });

  testWidgets('skill search waits for committed input and clears immediately', (
    tester,
  ) async {
    final c = _SkillsController(LinkStore(file, key))
      ..state = LinkState.fromJson({'device': <String, Object?>{}});
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(body: SkillsPage(c, onClose: () {})),
      ),
    );
    await tester.pumpAndSettle();
    final field = tester
        .widget<EditableText>(find.byType(EditableText))
        .controller;
    field.value = const TextEditingValue(
      text: 'alpha',
      composing: TextRange(start: 0, end: 5),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('beta'), findsOneWidget);
    field.clearComposing();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('beta'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('beta'), findsNothing);
    field.clear();
    await tester.pump();
    expect(find.text('beta'), findsOneWidget);
  });

  testWidgets(
    'phone drawer closes outside and shows the resolved system language',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 650));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.localesTestValue = [const Locale('zh')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final c = Controller(LinkStore(file, key)..language = 'system');
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: SettingsView(
              c: c,
              pairing: () => const Text('pairing'),
              onBack: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final open = find.byKey(const ValueKey('settings-open-navigation'));
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(360, 300));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'language');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('Follow System (简体中文)'), findsOneWidget);
    },
  );

  testWidgets('search, switches, theme, narrow layout, and back', (
    tester,
  ) async {
    final store = LinkStore(file, key);
    final c = Controller(store);
    final host = LinkIdentity.generate().id;
    store.hosts[host] = const DeviceInfo(
      name: 'MY-PC',
      kind: 'windows',
      system: 'Windows',
    );
    c.online = true;
    c.device = host;
    bool back = false;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: SettingsView(
            c: c,
            pairing: () => const Text('pairing-body'),
            onBack: () => back = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('MY-PC'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, '指纹');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-appearance')), findsNothing);
    Future<void> select(String id) async {
      final open = find.byKey(const ValueKey('settings-open-navigation'));
      if (open.evaluate().isNotEmpty) {
        await tester.tap(open);
        await tester.pumpAndSettle();
      }
      final item = find.byKey(ValueKey('settings-$id'));
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await select('security');
    expect(find.text('端到端加密'), findsOneWidget);
    await tester.tap(find.text('局域网发现'));
    await tester.pumpAndSettle();
    expect(LinkStore.read(file, key).discoverNearby, isFalse);
    expect(find.byKey(const ValueKey('settings-size')), findsNothing);
    for (final keyword in [
      '字号',
      '主题',
      '代码字号',
      'font size',
      'theme',
      'Text size',
    ]) {
      await tester.enterText(find.byType(EditableText).first, keyword);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-appearance')), findsOneWidget);
    }
    await select('appearance');
    expect(find.text('颜色主题'), findsOneWidget);
    expect(find.text('对话宽度'), findsOneWidget);
    expect(find.text('对话缩略图'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(520, 450));
    await tester.pumpAndSettle();
    expect(find.text('外观'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-open-navigation')));
    await tester.pumpAndSettle();
    expect(find.text('外观'), findsNWidgets(2));
    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
    final nav = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('settings-appearance')),
        matching: find.text('外观'),
      ),
    );
    expect(nav.style!.fontSize, 13);
    expect(nav.style!.fontWeight, FontWeight.normal);
    await tester.enterText(find.byType(EditableText).first, '语言');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-appearance')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-language')), findsNothing);
    expect(back, isFalse);
    await select('language');
    expect(find.text('显示语言'), findsOneWidget);
    await select('notices');
    expect(find.text('系统通知'), findsOneWidget);
    await tester.ensureVisible(find.text('等待处理'));
    await tester.tap(find.text('等待处理'));
    await tester.pumpAndSettle();
    expect(store.notifyInput, isFalse);
    await tester.ensureVisible(find.text('我没在看它时'));
    await tester.tap(find.text('我没在看它时'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('总是'));
    await tester.pumpAndSettle();
    expect(store.notifyWhen, NotifyWhen.always);
    await tester.ensureVisible(find.text('微波炉“叮”'));
    await tester.tap(find.text('微波炉“叮”'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('无'));
    await tester.pumpAndSettle();
    expect(
      LinkStore.read(file, key).notificationSound,
      NotificationSoundValue.none,
    );
    await tester.drag(find.text('提示音'), const Offset(0, 500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('系统通知'));
    await tester.pumpAndSettle();
    expect(LinkStore.read(file, key).notificationsEnabled, isFalse);
    await select('updates');
    expect(find.text('当前版本'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    await tester.ensureVisible(find.text('自动检查并下载'));
    await tester.tap(find.text('自动检查并下载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅手动检查'));
    await tester.pumpAndSettle();
    expect(LinkStore.read(file, key).updateMode, UpdateMode.manual);
    await select('about');
    expect(find.text('github.com/jozhn/baoclient'), findsOneWidget);
    expect(find.text(key.id), findsOneWidget);
    final version = tester.widget<Text>(find.textContaining('版本 '));
    expect(version.style!.fontFamily, AppFonts.mono);
    await select('pair');
    expect(find.text('pairing-body'), findsOneWidget);
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    expect(back, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.binding.setSurfaceSize(null);
    c.dispose();
  });
}
