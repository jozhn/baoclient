import 'dart:io';

import 'package:baocode/chat/widgets/user_message_bubble.dart';

import 'package:baocode/chat/widgets/context_meter.dart';
import 'package:baocode/chat/widgets/assistant_text.dart';
import 'package:baocode/ide/ide_hover.dart';
import 'package:baocode/ide/ide_notifications.dart';
import 'package:baocode/chat/message_times.dart';
import 'package:baocode/chat/widgets/turn_footer.dart';
import 'package:baocode/chat/widgets/copy_button.dart';
import 'package:baocode/chat/widgets/fold_line.dart';
import 'package:baocode/chat/panels/context_usage_panel.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/search/search_palette.dart';
import 'package:baocode/ide/ide_switch.dart';
import 'package:baocode/ide/ide_find_widget.dart';
import 'package:baocode/ide/ide_quick_input.dart';

import 'package:flutter/gestures.dart';
import 'package:baocode/chat/panels/reply_suggestion_bar.dart';

import 'dart:ui' as ui;

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/theme/workbench_theme.dart';
import 'package:baocode/chat/chat_history_view.dart';
import 'package:baocode/chat/composer/composer_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class TestController extends Controller {
  TestController(super.store);
  int draftsStarted = 0;
  Json? edited, chosen;
  bool rewind = false;
  String? readPath;
  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    if (method == LinkMethods.files) {
      return {
        'paths': ['lib/command_search.dart', 'README.md'],
      };
    }
    if (method == LinkMethods.read) {
      readPath = params['path'];
      return {'text': 'remote file preview'};
    }
    if (method == LinkMethods.extensions) {
      return {
        'items': [
          {
            'kind': 'skill',
            'name': 'baocode-stash',
            'description': 'Keep ideas, bugs and to-dos in one inbox, with a Markdown file for each item.',
          },
          {
            'kind': 'skill',
            'name': 'baocode-usage',
            'description': 'Review model calls and costs for a conversation.',
          },
          {
            'kind': 'skill',
            'name': 'dashboard-tools',
            'project': 'dashboard',
            'scope': 'project',
          },
          {'kind': 'agent', 'name': 'test-runner'},
          {'kind': 'mcp', 'name': 'test-server', 'enabled': true},
          {
            'kind': 'plugin',
            'name': 'test-plugin',
            'scope': 'plugin',
            'enabled': false,
          },
        ],
      };
    }
    if (method == LinkMethods.choose) chosen = params;
    if (method == LinkMethods.edit) edited = params;
    if (method == LinkMethods.rewindPlan) {
      return {
        'files': [
          if (rewind) {'name': 'example.dart', 'outcome': 'restore'},
        ],
      };
    }
    if (method == LinkMethods.draft) {
      draftsStarted++;
      return {'session': 'new-$draftsStarted'};
    }
    if (method == LinkMethods.open) {
      update = LinkSessionUpdate.fromJson({
        'session': params['session'],
        'context': {'used': 0, 'window': 200000},
      });
      notifyListeners();
    }
    return {};
  }
}

void main() {
  test('plan usage requires real limits for the selected account', () {
    expect(planUsage(null), isNull);
    expect(
      planUsage({
        'accounts': [
          {'windows': []},
        ],
      }),
      isNull,
    );
    expect(
      planUsage({
        'accounts': [
          {
            'windows': [
              {'left': null, 'minutes': 300},
            ],
          },
        ],
      }),
      isNull,
    );
    final stats = planUsage({
      'accounts': [
        {
          'windows': [
            {'left': 57, 'minutes': 300},
          ],
        },
        {
          'current': true,
          'windows': [
            {'left': 88, 'minutes': 300},
            {'left': 42, 'minutes': 10080},
          ],
        },
      ],
    });
    expect(stats!.limits.map((w) => w.utilization), [.12, .58]);
  });
  testWidgets('desktop history, picker, color theme and split panel', (
    tester,
  ) async {
    final key = LinkIdentity.generate();
    final dir = Directory.systemTemp.createTempSync('baoclient-ui-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = TestController(LinkStore(File('${dir.path}/devices.json'), key));
    final capture = Platform.environment['BAO_CAPTURE'];
    final boundary = GlobalKey();
    final theme = WorkbenchThemeService.instance;
    theme.restore(setting: 'Bao Light');
    await tester.runAsync(() async {
      await theme.initialize();
      if (capture != null) {
        final family = await File('C:/Windows/Fonts/msyh.ttc').readAsBytes();
        for (final name in [
          'Ahem',
          'sans-serif',
          '-apple-system',
          'Roboto Medium',
          'Roboto',
          'Microsoft YaHei UI',
          'Segoe UI',
        ]) {
          await (FontLoader(
            name,
          )..addFont(Future.value(ByteData.sublistView(family)))).load();
        }
        final mono = await File('C:/Windows/Fonts/consola.ttf').readAsBytes();
        for (final name in [
          'JetBrains Mono',
          'Fira Code',
          'Consolas',
          'Cascadia Mono',
          'monospace',
          'Menlo',
          'Courier New',
          'SF Mono',
        ]) {
          await (FontLoader(
            name,
          )..addFont(Future.value(ByteData.sublistView(mono)))).load();
        }
        await (FontLoader('Segoe Fluent Icons')..addFont(
              Future.value(
                ByteData.sublistView(
                  await File('C:/Windows/Fonts/segmdl2.ttf').readAsBytes(),
                ),
              ),
            ))
            .load();
        for (final font in {
          'codicon': 'assets/codicons/codicon.ttf',
          'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
        }.entries) {
          await (FontLoader(
            font.key,
          )..addFont(rootBundle.load(font.value))).load();
        }
      }
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1220, 760);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(key: boundary, child: BaoApp(c, discover: false)),
    );
    c.device = key.id;
    c.online = true;
    c.target = const DeviceInfo(
      name: 'Studio PC',
      kind: 'windows',
      system: 'Windows',
    );
    c.route = const LinkPath(
      LinkPathKind.relay,
      rtt: Duration(milliseconds: 36),
    );
    c.state = LinkState.fromJson({
      'projects': [
        for (final name in ['BaoCode', 'dashboard', 'website'])
          {'name': name, 'id': name, 'branch': 'main'},
      ],
      'sessions': [
        for (final (i, t) in [
          '优化文件搜索体验',
          '补充快捷键和测试用例',
          '修复窗口布局',
          '导出每月统计报表',
          '增加分页功能',
          '更新首页文案',
        ].indexed)
          {
            'id': 's$i',
            'unread': i < 2,
            'project': i < 3
                ? 'BaoCode'
                : i < 5
                ? 'dashboard'
                : 'website',
            'title': t,
            'updated': DateTime.now()
                .subtract(Duration(minutes: 15 + i * 53))
                .millisecondsSinceEpoch,
          },
      ],
    });
    c.project = 'BaoCode';
    c.session = 's0';
    c.items = [
      {
        't': 'user',
        'text': '帮我优化文件搜索体验，大项目里输入关键词后会卡顿，顺便补一组回归测试。',
        'worked': 35000,
        'usage': {'in': 18000, 'out': 1400, 'cost': 0.81, 'speed': 36.78},
      },
      {'t': 'thinking', 'text': '检查索引', 'seconds': 3},
      {'t': 'text', 'text': '正在检查文件索引。'},
      {
        't': 'tool',
        'kind': 'read',
        'target': 'lib/search/index.dart',
        'status': 'succeeded',
      },
      {
        't': 'terminal',
        'command': 'flutter test test/search',
        'status': 'succeeded',
        'output': 'All tests passed',
      },
      {
        't': 'text',
        'text': '已把文件索引移到后台，搜索时只更新匹配结果。\n\n**这次调整了两处**\n\n- 输入时合并短时间内的重复请求。\n- 切换项目后丢弃旧的搜索结果。\n\n可以用下面的命令运行回归测试。\n\n```bash\nflutter test test/search\n```\n\n测试通过，覆盖了中文路径、空关键词和快速切换项目。',
        'suggest': ['继续优化缓存', '补充集成测试', '检查其他页面'],
        'at': DateTime.now().millisecondsSinceEpoch,
        'final': true,
      },
    ];
    c.update = LinkSessionUpdate.fromJson({
      'session': c.session,
      'context': {
        'used': 16284,
        'window': 200000,
        'compactAt': 180000,
        'parts': [
          {'part': 'system', 'tokens': 3284},
          {'part': 'tools', 'tokens': 4000},
          {'part': 'messages', 'tokens': 9000},
        ],
      },
      'changes': [
        {'path': 'lib/search/index.dart', 'added': 36, 'removed': 14},
      ],
      'choices': [
        {
          'kind': 'mode',
          'selected': 'agent',
          'options': [
            for (final id in ['agent', 'ask', 'plan'])
              {'id': id, 'label': '${id[0].toUpperCase()}${id.substring(1)}'},
          ],
        },
        {
          'kind': 'permission',
          'selected': 'bypassPermissions',
          'options': [
            for (final id in [
              'default',
              'acceptEdits',
              'dontAsk',
              'bypassPermissions',
            ])
              {'id': id, 'label': id},
          ],
        },
        {
          'kind': 'model',
          'selected': 'gpt',
          'options': [
            {
              'id': 'gpt',
              'label': 'GPT-6.3 Astra',
              'group': 'openai',
              'groupLabel': 'ChatGPT',
            },
          ],
        },
        {
          'kind': 'context',
          'selected': '1M',
          'options': [
            for (final id in [
              '200K',
              '256K',
              '300K',
              '400K',
              '500K',
              '800K',
              '1M',
            ])
              {'id': id, 'label': id},
          ],
        },
        {
          'kind': 'effort',
          'selected': 'High',
          'options': [
            for (final id in [
              'Disable',
              'Low',
              'Medium',
              'High',
              'X-High',
              'Max',
            ])
              {'id': id, 'label': id},
          ],
        },
        {
          'kind': 'fast',
          'options': [
            {'id': 'fast', 'label': 'Fast'},
          ],
        },
      ],
    });
    c.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byType(ChatHistoryView), findsOneWidget);
    final folded = find.byType(WorkFoldLine);
    expect(folded, findsOneWidget);
    expect(tester.widget<WorkFoldLine>(folded).expanded, isFalse);
    expect(find.byType(AssistantText), findsOneWidget);
    await tester.tapAt(tester.getTopLeft(folded) + const Offset(16, 9));
    await tester.pumpAndSettle();
    expect(tester.widget<WorkFoldLine>(folded).expanded, isTrue);
    expect(find.byType(AssistantText), findsNWidgets(2));
    await tester.tapAt(tester.getTopLeft(folded) + const Offset(16, 9));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantText), findsOneWidget);
    expect(find.byKey(const ValueKey('unread-s0')), findsNothing);
    expect(find.byKey(const ValueKey('unread-s1')), findsOneWidget);
    expect(c.isUnread(c.summary!), isFalse);
    final updated = c.summary!.toJson();
    expect(c.isUnread(SessionSummary.fromJson(updated)), isFalse);
    updated['updated'] = c.summary!.updatedAt.millisecondsSinceEpoch + 1;
    expect(c.isUnread(SessionSummary.fromJson(updated)), isTrue);
    expect(find.byType(ComposerPicker), findsNWidgets(3));
    Future<void> shot(String name) async {
      if (capture == null) return;
      await tester.runAsync(() async {
        final box =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await box.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$capture/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    }

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 180)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ReplySuggestionBar), findsOneWidget);
    void checkAlignment() {
      final left = tester.getTopLeft(find.byType(AssistantText).last).dx;
      final time = find.descendant(
        of: find.byType(TurnFooter),
        matching: find.text('35秒'),
      );
      expect(find.text('36.78 tok/s'), findsOneWidget);
      expect(find.text('19.40k tokens'), findsOneWidget);
      expect(find.text(r'$0.81'), findsOneWidget);
      final finished = DateTime.fromMillisecondsSinceEpoch(
        (c.items.last! as Map)['at'] as int,
      );
      expect(
        find.ancestor(
          of: time,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is IdeHover &&
                widget.message == MessageTimes.formatFull(finished),
          ),
        ),
        findsOneWidget,
      );
      final copy = find.descendant(
        of: find.byType(TurnFooter),
        matching: find.byType(CopyButton),
      );
      expect(tester.getTopLeft(copy).dx, closeTo(left, 0.1));
      expect(tester.getTopRight(copy).dx, lessThan(tester.getTopLeft(time).dx));
      final pill = find
          .descendant(
            of: find.byType(ReplySuggestionBar),
            matching: find.byType(AnimatedContainer),
          )
          .first;
      expect(tester.getTopLeft(pill).dx, closeTo(left, 0.1));
    }

    Future<void> checkToast(String variant) async {
      const message = '运行结束 · 优化文件搜索体验';
      var viewed = false;
      notices.notify(
        IdeSeverity.info,
        message,
        primary: [IdeNotificationAction('查看', () => viewed = true)],
      );
      await tester.pumpAndSettle();
      final body = find.text(message);
      final action = find.descendant(
        of: find.byType(IdeNotificationToasts),
        matching: find.text('查看'),
      );
      expect(body, findsOneWidget);
      expect(action, findsOneWidget);
      await shot('notification-$variant');
      for (final target in [body, action]) {
        final style = DefaultTextStyle.of(tester.element(target)).style;
        expect(style.decoration ?? TextDecoration.none, TextDecoration.none);
        expect(style.fontWeight, FontWeight.normal);
      }
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(viewed, isTrue);
      expect(body, findsNothing);
    }

    checkAlignment();
    await checkToast('light');
    await shot('alignment031');
    await tester.tap(find.text('搜索').first);
    await tester.pumpAndSettle();
    final palette = find.byType(SearchPalette);
    expect(palette, findsOneWidget);
    expect(find.text('最近的智能体'), findsOneWidget);
    await shot('search');
    final searchBox = find.descendant(
      of: palette,
      matching: find.byType(EditableText),
    );
    for (final keyword in ['字号', '主题', 'font size']) {
      await tester.enterText(searchBox, keyword);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: palette,
          matching: find.text('外观', findRichText: true),
        ),
        findsOneWidget,
      );
    }
    await tester.enterText(searchBox, '中文路径');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('对话内容'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(IdeFindWidget), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索').first);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: palette, matching: find.text('文件')));
    await tester.pumpAndSettle();
    await tester.enterText(searchBox, 'command_search');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(palette, findsNothing);
    expect(c.readPath, 'lib/command_search.dart');
    await tester.tap(
      find
          .descendant(
            of: find.byType(RemotePanel),
            matching: find.byIcon(Codicons.close),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('技能').first);
    await tester.pumpAndSettle();
    final page = find.byType(SkillsPage);
    expect(page, findsOneWidget);
    expect(find.text('baocode-stash'), findsOneWidget);
    expect(find.text('dashboard-tools'), findsNothing);
    expect(
      find.descendant(of: page, matching: find.byType(IdeSwitch)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: page,
        matching: find.byIcon(Icons.more_horiz_rounded),
      ),
      findsNothing,
    );
    await shot('skills');
    await tester.enterText(
      find.descendant(of: page, matching: find.byType(EditableText)),
      'costs',
    );
    await tester.pumpAndSettle();
    expect(find.text('baocode-stash'), findsNothing);
    await tester.enterText(
      find.descendant(of: page, matching: find.byType(EditableText)),
      '',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('baocode-stash'),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsNothing);
    await tester.tap(find.text('用户 + BaoCode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dashboard').last);
    await tester.pumpAndSettle();
    expect(find.text('dashboard-tools'), findsOneWidget);
    await tester.tap(find.descendant(of: page, matching: find.text('MCP')));
    await tester.pumpAndSettle();
    expect(find.text('test-server'), findsOneWidget);
    await tester.tap(find.text('技能').first);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    await tester.tap(find.text('Studio PC').last);
    await tester.pumpAndSettle();
    expect(find.text('设备管理'), findsOneWidget);
    expect(find.text('远程屏幕'), findsNWidgets(2));
    expect(find.text('项目文件'), findsNothing);
    expect(find.text('更改与任务'), findsNothing);
    await shot('devices032');
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Codicons.settingsGear).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-appearance')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('对话宽度'), findsOneWidget);
    await shot('appearance');
    final appearanceScroll = Scrollable.of(tester.element(find.text('对话宽度')))
        .position;
    for (var i = 0; i < 4; i++) {
      appearanceScroll.jumpTo(appearanceScroll.maxScrollExtent);
      await tester.pump();
    }
    expect(find.text('终端字号'), findsOneWidget);
    expect(find.text('界面大小'), findsOneWidget);
    expect(find.text('代码字号'), findsOneWidget);
    expect(find.text('重置字号'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await shot('appearance-fonts');
    appearanceScroll.jumpTo(0);
    await tester.pump();
    final modifier = Platform.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
    expect(find.byType(IdeQuickInput), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(IdeQuickInput), findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings-updates')));
    await tester.pumpAndSettle();
    expect(find.text('检查更新'), findsOneWidget);
    await shot('updates');
    await tester.tap(find.byKey(const ValueKey('settings-about')));
    await tester.pumpAndSettle();
    expect(find.text('设备 ID'), findsOneWidget);
    await shot('about');
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    final model = tester.widget<ComposerPicker>(
      find.byKey(const ValueKey('model')),
    );
    expect(model.label, 'GPT-6.3 Astra · 1M · High');
    final settings = model.settingsOf!(model.selected);
    expect(settings.length, 3);
    expect(settings.last.toggle, isTrue);
    settings.last.onSelected(settings.last.options.single);
    await tester.pumpAndSettle();
    expect(c.chosen, containsPair('option', 'fast'));
    expect(c.chosen, containsPair('kind', 'fast'));
    await tester.tap(find.byKey(const ValueKey('permission')));
    await tester.pumpAndSettle();
    expect(find.text('逐项批准'), findsOneWidget);
    await shot('permission030');
    await tester.tap(find.text('逐项批准'));
    await tester.pumpAndSettle();
    expect(c.chosen, containsPair('option', 'default'));
    await tester.tap(find.byKey(const ValueKey('mode')));
    await tester.pumpAndSettle();
    await shot('mode030');
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('model')));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.text('GPT-6.3 Astra').last));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await shot('model030');
    await mouse.removePointer();
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Later draft');
    await tester.tap(find.byType(UserMessageBubble).first);
    await tester.pumpAndSettle();
    expect(find.byType(InlineMessageEditor), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    await shot('edit030');
    final editor = find.byKey(const ValueKey('edit-sent-text'));
    await tester.enterText(editor, 'Replacement text');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.edited, containsPair('text', 'Replacement text'));
    expect(c.edited, containsPair('index', 0));
    expect(find.byType(InlineMessageEditor), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      'Later draft',
    );
    c.rewind = true;
    c.edited = null;
    await tester.tap(find.byType(UserMessageBubble).first);
    await tester.pumpAndSettle();
    await tester.enterText(editor, 'Take two');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.edited, isNull);
    expect(find.text('保留文件并重发'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('保留文件并重发'));
    await tester.pumpAndSettle();
    expect(c.edited, containsPair('revertFiles', false));
    expect(c.edited, containsPair('text', 'Take two'));
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pumpAndSettle();
    c.store.language = 'en';
    c.store.preferences.value++;
    await tester.pumpAndSettle();
    expect(find.text('Assistants and groups'), findsOneWidget);
    expect(find.text('Full access'), findsOneWidget);
    await shot('english030');
    c.store.language = 'zh';
    c.store.preferences.value++;
    await tester.pumpAndSettle();

    await tester.tap(find.text('继续优化缓存'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      '继续优化缓存',
    );
    await tester.enterText(find.byType(TextField).last, 'custom');
    await tester.pumpAndSettle();
    expect(find.byType(ReplySuggestionBar), findsNothing);
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('助手与群聊'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('新建群聊'), findsOneWidget);
    await shot('menu-light');
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    expect(find.text('新建群聊'), findsNothing);
    final composerBefore = tester.getRect(find.byType(TextField).last);
    final historyBefore = tester.getRect(find.byType(ChatHistoryView));
    await tester.tap(find.byType(ContextMeter));
    await tester.pumpAndSettle();
    expect(find.byType(ContextUsagePanel), findsOneWidget);
    final panel = tester.getRect(find.byType(ContextUsagePanel));
    expect(panel.left, lessThan(composerBefore.left));
    expect(panel.bottom, lessThan(composerBefore.top));
    expect(find.text('套餐用量'), findsNothing);
    expect(tester.getRect(find.byType(TextField).last), composerBefore);
    expect(
      tester.getRect(find.byType(ChatHistoryView)).height,
      lessThan(historyBefore.height),
    );
    expect(
      find.descendant(
        of: find.byType(ContextUsagePanel),
        matching: find.byIcon(Codicons.chevronDown),
      ),
      findsNothing,
    );
    expect(find.text('55%'), findsOneWidget);
    await shot('context024');
    c.update = LinkSessionUpdate.fromJson({
      ...c.update!.toJson(),
      'quota': {
        'accounts': [
          {
            'windows': [
              {'minutes': 300, 'left': 88},
              {'minutes': 10080, 'left': 42},
            ],
          },
        ],
      },
    });
    c.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('套餐用量'), findsOneWidget);
    expect(find.text('5-hour limit'), findsOneWidget);
    expect(tester.getRect(find.byType(TextField).last), composerBefore);
    await shot('limits024');
    await tester.tap(find.byType(ContextMeter));
    await tester.pumpAndSettle();
    expect(find.byType(ContextUsagePanel), findsNothing);
    await tester.tap(find.byIcon(Codicons.sourceControl).first);
    await tester.pumpAndSettle();
    expect(find.text('index.dart'), findsOneWidget);
    await tester.runAsync(() => theme.setColorTheme('Bao Dark'));
    await tester.pumpAndSettle();
    checkAlignment();
    await checkToast('dark');
    await tester.tap(find.byType(ContextMeter));
    await tester.pumpAndSettle();
    await shot('limits024-dark');
    await tester.tap(find.byType(ContextMeter));
    await tester.pumpAndSettle();
    expect(find.byType(ContextUsagePanel), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(
      find.text('优化文件搜索体验').first,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget);
    await shot('menu-dark');
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新对话').first);
    await tester.pumpAndSettle();
    expect(c.draftsStarted, 1);
    expect(c.session, 'new-1');
    expect(find.byType(EditableText), findsOneWidget);
    await tester.runAsync(() => theme.setColorTheme('Bao Light'));
    await tester.pumpAndSettle();
    await shot('draft');
    expect(find.text('加载更早的消息'), findsNothing);
    await tester.tap(find.text('文件').first);
    await tester.pumpAndSettle();
    expect(find.text('设备管理'), findsOneWidget);
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开项目').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新对话').first);
    await tester.pumpAndSettle();
    expect(find.text('新对话 · 选择项目'), findsOneWidget);
    await tester.tap(find.text('dashboard').last);
    await tester.pumpAndSettle();
    expect(c.project, 'dashboard');
    expect(c.session, 'new-2');
    await tester.pumpWidget(const SizedBox());
    await tester.binding.setSurfaceSize(null);
    c.dispose();
  });
}
