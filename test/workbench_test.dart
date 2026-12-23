import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baocode/chat/widgets/content_image.dart' show StepThumbnails;
import 'package:baocode/chat/widgets/user_message_bubble.dart';

import 'package:baocode/chat/widgets/context_meter.dart';
import 'package:baocode/chat/widgets/assistant_text.dart';
import 'package:baocode/chat/widgets/pixel_loader.dart';
import 'package:baocode/ide/ide_notifications.dart';
import 'package:baocode/ide/ide_status_bar.dart' show IdeStatusBar;
import 'package:baocode/chat/composer/composer_embeds.dart'
    show ComposerImageChip;
import 'package:baocode/ide/ide_hover.dart' show IdeHover, IdeHoverBox;
import 'package:baocode/ide/ide_modal.dart' show IdeModal, IdeModalSurface;
import 'package:baocode/chat/widgets/turn_footer.dart';
import 'package:baocode/chat/widgets/copy_button.dart';
import 'package:baocode/chat/widgets/fold_line.dart';
import 'package:baocode/chat/panels/context_usage_panel.dart';
import 'package:baocode/chat/panels/queue_panel.dart';
import 'package:baocode/chat/panels/activity_strip.dart';
import 'package:baocode/chat/agent_view.dart';
import 'package:baocode/chat/widgets/agent_step.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/theme/code_font.dart';
import 'package:baocode/theme/material_file_icons.dart' show FileIcon;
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
import 'package:baocode/ide/ide_command_center.dart';
import 'package:baocode/workspace/open_in_editor_button.dart';
import 'package:baocode/workspace/back_to_chat_button.dart';
import 'package:baocode/theme/thickness_border.dart';
import 'package:baocode/theme/theme_optical_widgets.dart'
    show OpticalControlSurface, OpticalRunningBorder;
import 'package:baocode/theme/theme_surface_style.dart' show ThemeSurfaceStyle;
import 'package:baocode/chat/chat_word_wrap.dart';
import 'package:flutter_svg/flutter_svg.dart' show SvgPicture;
import 'package:flutter_test/flutter_test.dart';

class TestController extends Controller {
  TestController(super.store);
  int draftsStarted = 0;
  Completer<void>? opening;
  Completer<Json>? delivery;
  Json? edited, chosen, stopped;
  final queueCalls = <(String, Json)>[];
  bool cancelled = true;
  bool rewind = false;
  String? readPath;
  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    if (method == LinkMethods.cancelQueued ||
        method == LinkMethods.moveQueued ||
        method == LinkMethods.sendQueuedNow ||
        method == LinkMethods.sendGroup ||
        method == LinkMethods.send) {
      queueCalls.add((method, params));
      if (method == LinkMethods.send || method == LinkMethods.sendGroup) {
        if (delivery case final pending?) return pending.future;
        return {'session': session, 'turn': 'new'};
      }
      return {'cancelled': cancelled};
    }
    if (method == LinkMethods.files) {
      return {
        'paths': ['lib/command_search.dart', 'README.md'],
      };
    }
    if (method == LinkMethods.folder) {
      return switch (params['path']) {
        '' => {
          'folders': ['build', 'lib'],
          'files': ['README.md'],
        },
        'build' => {
          'folders': ['Release'],
          'files': ['build.log'],
        },
        'build/Release' => {
          'folders': [],
          'files': ['Demo.exe', 'app.ico', 'output.log'],
        },
        _ => {
          'folders': [],
          'files': ['command_search.dart'],
        },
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
    if (method == LinkMethods.stopTask) stopped = params;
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
    if (method == LinkMethods.openGroup) return {'messages': []};
    if (method == LinkMethods.open) {
      if (opening case final pending?) await pending.future;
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
    final partial = planUsage({
      'accounts': [
        {
          'windows': [
            {'left': 0, 'minutes': 300, 'resets': 1},
            {'left': 42, 'minutes': 10080},
          ],
        },
      ],
    });
    expect(partial!.limits.single.utilization, .58);
  });
  testWidgets('new chat shortcut accepts typing without clicking the input', (
    tester,
  ) async {
    final c = TestController(
      LinkStore(File('unused'), LinkIdentity.generate()),
    );
    addTearDown(c.dispose);
    await tester.runAsync(WorkbenchThemeService.instance.initialize);
    await tester.pumpWidget(BaoApp(c, discover: false));
    c.device = c.store.key.id;
    c.online = true;
    c.target = const DeviceInfo(
      name: 'Test',
      kind: 'windows',
      system: 'Windows',
    );
    c.state = LinkState.fromJson({
      'projects': [
        {'id': 'p', 'name': 'Project'},
      ],
    });
    await c.open('previous', 'p');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'keep this draft');
    final previous = c.selection;
    final opening = c.opening = Completer<void>();
    final modifier = Platform.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();
    expect(c.session, 'new-1');
    final editor = tester.widget<EditableText>(find.byType(EditableText));
    expect(editor.focusNode.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isTrue);
    tester.testTextInput.enterText('直接输入');
    await tester.pump();
    expect(c.update, isNull);
    opening.complete();
    await tester.pumpAndSettle();
    expect(c.update?.session, 'new-1');
    expect(editor.focusNode.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isTrue);
    expect(c.drafts[c.selection]!.text, '直接输入');
    expect(c.drafts[previous]!.text, 'keep this draft');
    editor.focusNode.unfocus();
    await tester.pumpAndSettle();
    c.notifyListeners();
    await tester.pumpAndSettle();
    expect(editor.focusNode.hasPrimaryFocus, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  for (final revised in [true, false]) {
    testWidgets(
      'late delivery after reopening a ${revised ? 'revised' : 'matching'} draft',
      (tester) async {
        final c = TestController(
          LinkStore(File('unused'), LinkIdentity.generate()),
        );
        addTearDown(c.dispose);
        await tester.runAsync(WorkbenchThemeService.instance.initialize);
        await tester.pumpWidget(BaoApp(c, discover: false));
        c.device = c.store.key.id;
        c.online = true;
        c.state = LinkState.fromJson({
          'projects': [
            {'id': 'p', 'name': 'Project', 'path': '/demo'},
          ],
        });
        Future<void> open(String id) async {
          await c.open(id, 'p');
          await tester.pumpAndSettle();
        }

        await open('one');
        final field = find.byType(TextField).last;
        final draft = c.drafts[c.selection]!;
        final delivery = c.delivery = Completer<Json>();
        await tester.enterText(field, 'first');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(tester.widget<TextField>(field).readOnly, isTrue);
        await open('two');
        await open('one');
        await tester.showKeyboard(field);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(c.queueCalls, hasLength(1));
        if (revised) {
          await tester.enterText(field, 'second @lib');
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(draft.attachments.single['path'], 'lib/command_search.dart');
        }
        c.delivery = null;
        delivery.complete({'session': 'one'});
        await tester.pumpAndSettle();
        expect(draft.sending, isFalse);
        expect(draft.text, revised ? 'second \uFFFC ' : '');
        expect(tester.widget<TextField>(field).controller!.text, draft.text);
        if (revised) {
          await open('two');
          await open('one');
          await tester.showKeyboard(field);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(c.queueCalls, hasLength(2));
          final next = c.queueCalls.last.$2;
          expect(next['text'], 'second @lib/command_search.dart');
          expect(next['mentions'], ['lib/command_search.dart']);
          expect(next['id'], isNot(c.queueCalls.first.$2['id']));
        }
        expect(draft.attachments, isEmpty);
        expect(draft.text, isEmpty);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('optical chat theme keeps the draft and toggles chat wrapping', (
    tester,
  ) async {
    final c = TestController(
      LinkStore(File('unused'), LinkIdentity.generate()),
    );
    addTearDown(c.dispose);
    final themes = WorkbenchThemeService.instance;
    await tester.runAsync(themes.initialize);
    await tester.pumpWidget(BaoApp(c, discover: false));
    c.device = c.store.key.id;
    c.online = true;
    c.target = const DeviceInfo(
      name: 'Test',
      kind: 'windows',
      system: 'Windows',
    );
    c.state = LinkState.fromJson({
      'projects': [
        {'id': 'p', 'name': 'Project'},
      ],
    });
    await c.open('s', 'p');
    await tester.pumpAndSettle();
    final field = find.byType(TextField).last;
    final original = tester.state(find.byType(Chat));
    final delivery = c.delivery = Completer<Json>();
    await tester.enterText(field, 'draft');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.runAsync(() => themes.setColorTheme('Obsidian Indigo'));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(Chat)), same(original));
    expect(tester.widget<TextField>(field).readOnly, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(c.queueCalls, hasLength(1));
    c.delivery = null;
    delivery.completeError(StateError('delayed failure'));
    await tester.pump();
    notices.clearAll();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).readOnly, isFalse);
    expect(ThemeSurfaceStyle.current, isNotNull);
    expect(find.byType(OpticalRunningBorder), findsOneWidget);
    expect(find.text('draft'), findsOneWidget);
    final initial = ChatWordWrap.on.value;
    await tester.tap(find.text('查看').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动换行'));
    await tester.pumpAndSettle();
    expect(ChatWordWrap.on.value, !initial);
    ChatWordWrap.set(initial);
    await tester.runAsync(() => themes.setColorTheme('Bao Light'));
    await tester.pumpAndSettle();
    expect(find.byType(OpticalRunningBorder), findsNothing);
    expect(find.text('draft'), findsOneWidget);
    await tester.showKeyboard(field);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.queueCalls, hasLength(2));
    expect(c.queueCalls.last.$2['id'], c.queueCalls.first.$2['id']);
    expect(c.drafts[c.selection]!.text, isEmpty);

    c.state = LinkState.fromJson({
      'groups': [
        {'id': 'g', 'name': 'Team'},
      ],
    });
    await c.openGroup('g');
    c.messages[1] = LinkGroupMessage.fromJson({
      'seq': 1,
      'from': linkGroupUser,
      'text': 'quoted',
    });
    c.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Codicons.reply));
    await tester.pumpAndSettle();
    expect(find.text('↪ quoted'), findsOneWidget);
    await tester.enterText(field, 'reply');
    await tester.runAsync(() => themes.setColorTheme('Obsidian Indigo'));
    await tester.pumpAndSettle();
    expect(find.text('↪ quoted'), findsOneWidget);
    await tester.showKeyboard(field);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.queueCalls.last.$1, LinkMethods.sendGroup);
    expect(c.queueCalls.last.$2['ref'], 1);
    expect(find.text('↪ quoted'), findsNothing);
    await tester.runAsync(() => themes.setColorTheme('Bao Light'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('title bar navigates visited chats and keeps the remote draft', (
    tester,
  ) async {
    final c = TestController(
      LinkStore(File('unused'), LinkIdentity.generate()),
    );
    await tester.runAsync(WorkbenchThemeService.instance.initialize);
    await tester.pumpWidget(BaoApp(c, discover: false));
    c.device = c.store.key.id;
    c.online = true;
    c.target = const DeviceInfo(
      name: 'Test',
      kind: 'windows',
      system: 'Windows',
    );
    void sessions(List<String> ids) {
      c.state = LinkState.fromJson({
        'projects': [
          {'id': 'p', 'name': 'Project', 'path': '/project'},
        ],
        'sessions': [
          for (final id in ids)
            {'id': id, 'project': 'p', 'title': id, 'updated': 100},
        ],
      });
      c.notifyListeners();
    }

    sessions(['one', 'two', 'three']);
    await c.open('one', 'p');
    await tester.pumpAndSettle();
    final center = find.byType(IdeCommandCenter);
    final back = find.descendant(
      of: center,
      matching: find.byIcon(Codicons.arrowLeft),
    );
    final forward = find.descendant(
      of: center,
      matching: find.byIcon(Codicons.arrowRight),
    );
    final state = tester.widget<IdeCommandCenter>(center).navigation!;
    expect(state.value, (back: false, forward: false));
    await tester.enterText(find.byType(TextField).last, 'unsent');
    await tester.tap(find.byKey(const ValueKey('session-two')));
    await tester.pumpAndSettle();
    expect(state.value, (back: true, forward: false));
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(c.session, 'one');
    expect(find.text('unsent'), findsOneWidget);
    expect(state.value, (back: false, forward: true));
    await tester.tap(forward);
    await tester.pumpAndSettle();
    expect(c.session, 'two');
    await tester.tapAt(
      const Offset(450, 180),
      buttons: kBackMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(c.session, 'one');
    await tester.tapAt(
      const Offset(450, 180),
      buttons: kForwardMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(c.session, 'two');
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(c.session, 'one');
    await tester.tap(find.text('Fast Ide'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('README.md')));
    await tester.pumpAndSettle();
    expect(c.readPath, 'README.md');
    await tester.tap(
      find.descendant(of: center, matching: find.text('Project')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SearchPalette>(find.byType(SearchPalette)).filter,
      SearchFilter.files,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackToChatButton));
    await tester.pumpAndSettle();
    expect(find.text('unsent'), findsOneWidget);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 490);
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    final files = find.descendant(
      of: find.byType(RemoteRail),
      matching: find.byIcon(Codicons.files),
    );
    await tester.tap(files);
    await tester.pumpAndSettle();
    final modal = find.byType(IdeModalSurface);
    expect(modal, findsOneWidget);
    final frame = tester.getRect(modal);
    expect(frame.left, greaterThanOrEqualTo(16));
    expect(frame.bottom, lessThan(490));
    expect(
      find.ancestor(
        of: find.byType(RemotePanel),
        matching: find.byType(IdeModal),
      ),
      findsOneWidget,
    );
    final heading = find.descendant(
      of: find.byType(RemotePanel),
      matching: find.text('Project'),
    );
    expect(
      find.ancestor(of: heading, matching: find.byType(IdeHover)),
      findsOneWidget,
    );
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.moveTo(tester.getCenter(heading));
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
    expect(find.byType(IdeHoverBox), findsOneWidget);
    await pointer.removePointer();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(RemotePanel), findsNothing);
    expect(find.text('unsent'), findsOneWidget);
    final longToast = notices.notify(
      IdeSeverity.info,
      '长通知内容用于验证滚动和按钮位置。' * 50,
      primary: [IdeNotificationAction('关闭通知', () {})],
    );
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(find.text('关闭通知')).dy, lessThan(490));
    await tester.tap(find.text('关闭通知'));
    await tester.pumpAndSettle();
    expect(notices.isToast(longToast), isFalse);
    expect(center, findsOneWidget);
    await tester.tap(find.descendant(of: center, matching: find.text('搜索')));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPalette), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    tester.view.reset();
    await tester.pumpAndSettle();
    await c.open('three', 'p');
    await tester.pumpAndSettle();
    expect(state.value, (back: true, forward: false));
    sessions(['two', 'three']);
    await tester.pumpAndSettle();
    expect(state.value, (back: false, forward: false));
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('bot messages surround folded tools and offer private replies', (
    tester,
  ) async {
    final c = TestController(
      LinkStore(File('unused'), LinkIdentity.generate()),
    );
    await tester.runAsync(WorkbenchThemeService.instance.initialize);
    await tester.pumpWidget(BaoApp(c, discover: false));
    c.device = c.store.key.id;
    c.online = true;
    c.state = LinkState.fromJson({
      'bots': [
        {'id': 'b', 'name': '小宝', 'session': 's'},
      ],
      'projects': [
        {'id': 'p', 'name': 'Project'},
      ],
      'sessions': [
        {
          'id': 'remote',
          'alias': 'permanent',
          'project': 'p',
          'title': 'Demo chat',
        },
      ],
    });
    await c.open('s', null, botId: 'b');
    c.items = [
      {'t': 'user', 'text': '帮我看看这个问题', 'worked': 49000},
      {'t': 'text', 'text': '<bot_say>我先看看原文。</bot_say>'},
      {'t': 'tool', 'kind': 'read', 'target': 'demo.txt'},
      {
        't': 'text',
        'text': '<bot_say>有可能。</bot_say>\n<bot_say>这是第二条消息。</bot_say>\n<bot_suggest>继续检查</bot_suggest><bot_suggest>还有别的原因吗？</bot_suggest>',
        'final': true,
      },
    ];
    c.notifyListeners();
    await tester.pumpAndSettle();
    final fold = find.byType(WorkFoldLine);
    expect(fold, findsOneWidget);
    expect(
      tester.widget<WorkFoldLine>(fold).worked,
      const Duration(seconds: 49),
    );
    expect(
      tester.getTopLeft(find.text('我先看看原文。')).dy,
      lessThan(tester.getTopLeft(fold).dy),
    );
    expect(
      tester.getTopLeft(fold).dy,
      lessThan(tester.getTopLeft(find.text('有可能。')).dy),
    );
    expect(find.text('这是第二条消息。'), findsOneWidget);
    expect(find.textContaining('<bot_'), findsNothing);
    await tester.enterText(find.byType(TextField).last, 'draft');
    await tester.pumpAndSettle();
    expect(find.text('继续检查'), findsNothing);
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pumpAndSettle();
    expect(find.text('还有别的原因吗？'), findsOneWidget);
    await tester.tap(find.text('继续检查'));
    await tester.pumpAndSettle();
    final request = c.queueCalls.single.$2;
    expect(request['text'], '继续检查');
    expect(request['bot'], 'b');
    expect(request['suggest'], true);
    c.items = [
      ...c.items,
      {'t': 'user', 'text': '继续检查'},
      {
        't': 'text',
        'text': '<bot_narrate>翻看记录</bot_narrate><bot_show_chat>permanent</bot_show_chat>',
        'final': true,
      },
    ];
    c.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('还有别的原因吗？'), findsNothing);
    expect(find.text('翻看记录'), findsOneWidget);
    final card = find.descendant(
      of: find.byType(ChatHistoryView),
      matching: find.text('Demo chat'),
    );
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(c.session, 'remote');
    expect(c.bot, isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets(
    'remote tool badges load and screenshots open without unfolding',
    (tester) async {
      final c = TestController(
        LinkStore(File('unused'), LinkIdentity.generate()),
      );
      await tester.runAsync(WorkbenchThemeService.instance.initialize);
      await tester.pumpWidget(BaoApp(c, discover: false));
      c.device = c.store.key.id;
      c.online = true;
      c.state = LinkState.fromJson({
        'projects': [
          {'id': 'p', 'name': 'Project'},
        ],
        'sessions': [
          {'id': 's', 'project': 'p', 'title': 'Browser', 'updated': 100},
        ],
      });
      await c.open('s', 'p');
      final png = File('assets/app_icon.png').readAsBytesSync();
      c.items = [
        {'t': 'user', 'text': 'Check the page', 'worked': 5000},
        {'t': 'tool', 'kind': 'web', 'tool': 'WebSearch', 'target': 'demo'},
        {
          't': 'tool',
          'kind': 'browser',
          'tool': 'browser_screenshot',
          'target': 'Page',
          'images': [
            {'type': 'image/png', 'data': base64Encode(png)},
          ],
        },
        {'t': 'text', 'text': 'Done', 'final': true},
      ];
      c.notifyListeners();
      await tester.pumpAndSettle();
      final badges = find.byType(StepWebIcons);
      expect(
        find.descendant(of: badges, matching: find.byType(SvgPicture)),
        findsNWidgets(2),
      );
      final bundle = DefaultAssetBundle.of(tester.element(badges));
      await tester.runAsync(() async {
        for (final path in [
          'icons/lucide-chrome.svg',
          'icons/ph-globe-simple.svg',
          'icons/mcp.svg',
          'model_icons/claude.svg',
          'provider_logos/antigravity.png',
        ]) {
          expect(
            (await bundle.load('assets/$path')).lengthInBytes,
            greaterThan(0),
          );
        }
      });
      final thumb = find.descendant(
        of: find.byType(StepThumbnails),
        matching: find.byType(Image),
      );
      expect(tester.getSize(thumb), const Size(32, 18));
      await tester.tap(thumb);
      await tester.pumpAndSettle();
      final preview = find.descendant(
        of: find.byType(InteractiveViewer),
        matching: find.byType(Image),
      );
      expect((tester.widget<Image>(preview).image as MemoryImage).bytes, png);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(
        tester.widget<WorkFoldLine>(find.byType(WorkFoldLine)).expanded,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'pasted images occupy the caret and survive typing, undo and draft restoration',
    (tester) async {
      final c =
          TestController(LinkStore(File('unused'), LinkIdentity.generate()))
            ..device = 'desktop'
            ..online = true
            ..target = const DeviceInfo(
              name: 'Studio',
              kind: 'windows',
              system: 'Windows',
            )
            ..session = 's'
            ..project = 'p'
            ..update = LinkSessionUpdate.fromJson({'session': 's'})
            ..state = LinkState.fromJson({
              'projects': [
                {'id': 'p', 'name': 'Project'},
              ],
            })
            ..items = [
              {'t': 'user', 'text': '[Image #2]'},
            ];
      addTearDown(c.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      const window = MethodChannel('baocode/window');
      final png = File('assets/app_icon.png').readAsBytesSync();
      var pasteNumber = 0;
      messenger.setMockMethodCallHandler(window, (call) async {
        if (call.method == 'readPasteboardImages') {
          return [
            {
              'type': 'image/png',
              'name': 'paste-${++pasteNumber}.png',
              'bytes': png,
            },
          ];
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(window, null));
      Future<void> show() async {
        await tester.pumpWidget(BaoApp(c, discover: false));
        c.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.byType(Chat), findsOneWidget);
      }

      Future<void> shortcut(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await show();
      final field = find.byType(TextField).last;
      final chips = find.descendant(
        of: field,
        matching: find.byType(ComposerImageChip),
      );
      final input = tester.widget<TextField>(field).controller!;
      await tester.tap(field);
      await tester.pumpAndSettle();
      await shortcut(LogicalKeyboardKey.keyV);
      expect(input.text, '\uFFFC ');
      expect(input.selection.extentOffset, 2);
      expect(tester.widget<ComposerImageChip>(chips).number, 3);
      await tester.enterText(field, '${input.text}前面替换后面');
      input.selection = const TextSelection(baseOffset: 4, extentOffset: 6);
      await shortcut(LogicalKeyboardKey.keyV);
      expect(input.text, '\uFFFC 前面 \uFFFC 后面');
      expect(input.selection.extentOffset, 7);
      expect(
        tester.getTopLeft(chips.first).dy,
        closeTo(tester.getTopLeft(chips.last).dy, 1),
      );
      await tester.pump(const Duration(milliseconds: 700));
      input.selection = const TextSelection.collapsed(offset: 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.widget<ComposerImageChip>(chips).number, 4);
      await shortcut(LogicalKeyboardKey.keyZ);
      expect(chips, findsNWidgets(2));
      expect(tester.widget<ComposerImageChip>(chips.first).number, 3);
      input.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
      await shortcut(LogicalKeyboardKey.keyV);
      expect(tester.widget<ComposerImageChip>(chips.first).number, 5);
      await tester.pumpWidget(const SizedBox());
      await show();
      expect(chips, findsNWidgets(2));
      await tester.tap(field);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final sent = c.queueCalls.single.$2;
      expect(sent['text'], '前面 后面');
      expect((sent['images'] as List).map((i) => i['name']), [
        'paste-3.png',
        'paste-2.png',
      ]);
      expect(chips, findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('right click edits the composer and keeps the selected text', (
    tester,
  ) async {
    final c = TestController(
      LinkStore(File('unused'), LinkIdentity.generate()),
    );
    await tester.runAsync(WorkbenchThemeService.instance.initialize);
    String clipboard = 'draft';
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.hasStrings':
          return {'value': clipboard.isNotEmpty};
        case 'Clipboard.getData':
          return {'text': clipboard};
        case 'Clipboard.setData':
          clipboard = call.arguments['text'];
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(BaoApp(c, discover: false));
    c.device = c.store.key.id;
    c.online = true;
    c.target = const DeviceInfo(
      name: 'Studio',
      kind: 'windows',
      system: 'Windows',
    );
    c.state = LinkState.fromJson({
      'projects': [
        {'id': 'p', 'name': 'Project'},
      ],
    });
    c.session = 's';
    c.project = 'p';
    c.update = LinkSessionUpdate.fromJson({'session': 's'});
    c.notifyListeners();
    await tester.pumpAndSettle();
    final field = find.byType(TextField).last;
    final input = tester.widget<TextField>(field).controller!;
    String? choice;
    List<dynamic>? nativeItems;
    Future<void> choose(String item, {double x = 8}) async {
      choice = item;
      nativeItems = null;
      await tester.tapAt(
        tester.getTopLeft(field) + Offset(x, 9),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(nativeItems!.map((entry) => entry['label']), [
        '剪切',
        '复制',
        '粘贴',
        null,
        '全选',
      ]);
      expect(nativeItems![3]['separator'], isTrue);
      expect(nativeItems!.map((entry) => entry['key']), [
        'x',
        'c',
        'v',
        null,
        'a',
      ]);
    }

    const window = MethodChannel('baocode/window');
    final png = File('assets/app_icon.png').readAsBytesSync();
    var hasImage = false;
    Uint8List? copiedImage;
    messenger.setMockMethodCallHandler(window, (call) async {
      if (call.method == 'writePasteboardImage') {
        copiedImage = call.arguments['bytes'];
        return true;
      }
      if (call.method == 'showContextMenu') {
        nativeItems = call.arguments['items'] as List;
        final selected = nativeItems!.singleWhere(
          (entry) => entry['label'] == choice,
        );
        expect(selected['enabled'], isTrue);
        return selected['id'];
      }
      if (call.method == 'canPaste') return hasImage || clipboard.isNotEmpty;
      if (call.method == 'readPasteboardImages') {
        return [
          if (hasImage) {'type': 'image/png', 'bytes': png},
        ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(window, null));
    c.update = LinkSessionUpdate.fromJson({
      'session': 's',
      'choices': [
        {
          'kind': 'model',
          'selected': '0',
          'options': [
            for (var i = 0; i < ComposerPicker.searchFrom; i++)
              {'id': '$i', 'label': 'Model $i'},
          ],
        },
      ],
    });
    c.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('model')));
    await tester.pumpAndSettle();
    clipboard = 'Model 4';
    await choose('粘贴');
    expect(tester.widget<TextField>(field).controller!.text, 'Model 4');
    expect(input.text, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    clipboard = 'draft';
    await choose('粘贴');
    expect(nativeItems![0]['enabled'], isFalse);
    expect(nativeItems![1]['enabled'], isFalse);
    expect(nativeItems![4]['enabled'], isFalse);
    expect(input.text, 'draft');
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();
    expect(find.text(Platform.isMacOS ? '⌘A' : 'Ctrl+A'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(input.selection.textInside(input.text), 'draft');
    await choose('全选');
    expect(input.selection.textInside(input.text), 'draft');
    clipboard = '';
    await choose('复制');
    expect(clipboard, 'draft');
    await choose('剪切');
    expect(input.text, isEmpty);
    expect(c.drafts[c.selection]!.text, isEmpty);
    await tester.enterText(field, 'abc');
    input.selection = const TextSelection(baseOffset: 0, extentOffset: 1);
    clipboard = '!';
    await choose('粘贴', x: 160);
    expect(input.text, 'abc!');
    expect(c.drafts[c.selection]!.text, 'abc!');
    hasImage = true;
    Future<void> paste() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    clipboard = '';
    await paste();
    final images = c.drafts[c.selection]!.attachments;
    expect(images, hasLength(1));
    expect(images.single['type'], 'image/png');
    expect(base64Decode(images.single['data']), png);
    expect(input.text, 'abc! \uFFFC ');
    expect(input.selection.extentOffset, input.text.length);
    final chips = find.descendant(
      of: field,
      matching: find.byType(ComposerImageChip),
    );
    expect(chips, findsOneWidget);
    expect(tester.getRect(field).contains(tester.getCenter(chips)), isTrue);
    await choose('粘贴', x: 230);
    expect(images, hasLength(2));
    expect(chips, findsNWidgets(2));
    await tester.tapAt(
      tester.getCenter(chips.first),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制图片', findRichText: true));
    await tester.pumpAndSettle();
    expect(copiedImage, png);
    await tester.tapAt(tester.getCenter(chips.first));
    await tester.pumpAndSettle();
    final gallery = find.byType(InteractiveViewer);
    expect(gallery, findsOneWidget);
    final picture = find.descendant(of: gallery, matching: find.byType(Image));
    final fallback = tester.widget<Image>(picture).errorBuilder!(
      tester.element(picture),
      const FormatException('bad image'),
      null,
    );
    expect((fallback as Icon).icon, Codicons.fileMedia);
    await tester.tap(find.byKey(const ValueKey('image-next')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(images, hasLength(2));
    input.selection = TextSelection.collapsed(
      offset: input.text.lastIndexOf('\uFFFC') + 1,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(images, hasLength(1));
    expect(chips, findsOneWidget);
    await choose('粘贴', x: 230);
    expect(images, hasLength(2));
    expect(c.queueCalls, isEmpty);
    hasImage = false;
    clipboard = 'xyz';
    input.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
    await paste();
    expect(input.text, startsWith('xyz!'));
    expect(images, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.queueCalls.single.$2['text'], 'xyz!');
    expect(c.queueCalls.single.$2['images'], hasLength(2));
    expect(images, isEmpty);
    hasImage = true;
    c.items = [
      {
        't': 'user',
        'text': 'original',
        'images': [
          {
            'type': 'image/png',
            'name': 'before.png',
            'data': base64Encode(png),
          },
        ],
      },
    ];
    c.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(UserMessageBubble));
    await tester.pumpAndSettle();
    final editor = find.byKey(const ValueKey('edit-sent-text'));
    final editing = tester.widget<TextField>(editor).controller!;
    nativeItems = null;
    choice = '全选';
    await tester.tap(
      editor,
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(nativeItems!.first['label'], '剪切');
    expect(editing.selection.textInside(editing.text), editing.text);
    final inlineChips = find.descendant(
      of: editor,
      matching: find.byType(ComposerImageChip),
    );
    expect(inlineChips, findsOneWidget);
    editing.selection = TextSelection.collapsed(offset: editing.text.length);
    await paste();
    expect(images, isEmpty);
    expect(inlineChips, findsNWidgets(2));
    expect(
      tester
          .widgetList<ComposerImageChip>(inlineChips)
          .map((chip) => chip.number),
      [1, 2],
    );
    expect(editing.text, '\uFFFC original \uFFFC ');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.edited!['text'], 'original');
    expect((c.edited!['images'] as List).map((image) => image['name']), [
      'before.png',
      '图片.png',
    ]);
    final pending = Completer<void>();
    var reading = false;
    messenger.setMockMethodCallHandler(window, (call) async {
      if (call.method != 'readPasteboardImages') return null;
      reading = true;
      await pending.future;
      return [
        {'type': 'image/png', 'bytes': png},
      ];
    });
    await tester.tap(field);
    await paste();
    expect(reading, isTrue);
    await c.open('other', 'p');
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pumpAndSettle();
    expect(images, isEmpty);
    expect(c.drafts[c.selection]!.attachments, isEmpty);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('queued messages use the desktop panel and remote actions', (
    tester,
  ) async {
    final c = TestController(
      LinkStore(File('unused'), LinkIdentity.generate()),
    );
    await tester.runAsync(WorkbenchThemeService.instance.initialize);
    await tester.pumpWidget(BaoApp(c, discover: false));
    c.device = c.store.key.id;
    c.online = true;
    c.target = const DeviceInfo(
      name: 'Studio',
      kind: 'windows',
      system: 'Windows',
    );
    c.state = LinkState.fromJson({
      'projects': [
        {'id': 'p', 'name': 'Project'},
      ],
      'sessions': [
        {'id': 's', 'project': 'p', 'title': 'Queue', 'updated': 123},
      ],
    });
    c.session = 's';
    c.project = 'p';
    c.items = [
      {'t': 'user', 'text': 'Working'},
    ];
    final queuedPng = base64Encode(
      File('assets/app_icon.png').readAsBytesSync(),
    );
    final first = {
      'id': 'a',
      'item': {
        't': 'user',
        'text': 'one\ntwo\n[Image #2]',
        'images': [
          {'name': 'image.png', 'n': 2, 'type': 'image/png', 'data': queuedPng},
        ],
      },
    };
    const second = {
      'id': 'b',
      'item': {'t': 'user', 'text': 'next'},
    };
    void queue(List<Json> entries) {
      c.update = LinkSessionUpdate.fromJson({
        'session': 's',
        'items': c.items,
        'live': true,
        'queued': entries,
      });
      c.notifyListeners();
    }

    queue([first, second]);
    await tester.pumpAndSettle();
    final panel = find.byType(QueuePanel);
    Finder action(IconData icon) =>
        find.descendant(of: panel, matching: find.byIcon(icon));
    expect(find.text('2 条排队中 · 当前任务结束后依次发送'), findsOneWidget);
    expect(action(Codicons.gripper), findsNWidgets(2));
    expect(action(Codicons.edit), findsNWidgets(2));
    final drag = await tester.startGesture(
      tester.getCenter(action(Codicons.gripper).first),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await drag.moveBy(const Offset(0, 5));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pumpAndSettle();
    expect(c.queueCalls.single.$1, LinkMethods.moveQueued);
    expect(c.queueCalls.single.$2, {'session': 's', 'id': 'a', 'index': 1});
    c.queueCalls.clear();
    await tester.tap(find.text('one two [Image #2] · 1 张图片'));
    await tester.pumpAndSettle();
    expect(find.text('one\ntwo\n[Image #2]'), findsOneWidget);
    expect(c.queueCalls, isEmpty);
    await tester.tap(action(Codicons.arrowUp).last);
    await tester.tap(action(Codicons.trash).last);
    expect(c.queueCalls[0].$1, LinkMethods.sendQueuedNow);
    expect(c.queueCalls[1].$1, LinkMethods.cancelQueued);
    expect(c.queueCalls[1].$2, {'session': 's', 'id': 'b'});
    final composer = find.byType(TextField).last;
    await tester.enterText(composer, 'draft ');
    c.cancelled = false;
    await tester.tap(action(Codicons.edit).first);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(composer).controller!.text, 'draft ');
    c.cancelled = true;
    await tester.tap(action(Codicons.edit).first);
    await tester.pumpAndSettle();
    expect(c.queueCalls.last.$2, {'session': 's', 'id': 'a'});
    expect(
      tester.widget<TextField>(composer).controller!.text,
      'draft one\ntwo\n\uFFFC',
    );
    final restored = find.descendant(
      of: composer,
      matching: find.byType(ComposerImageChip),
    );
    expect(tester.widget<ComposerImageChip>(restored).number, 2);
    queue([second]);
    await tester.pumpAndSettle();
    expect(find.text('1 条排队中 · 当前任务结束后依次发送'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(500, 490));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(action(Codicons.trash).hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final sent = c.queueCalls
        .firstWhere((call) => call.$1 == LinkMethods.send)
        .$2;
    expect(sent['text'], 'draft one\ntwo');
    expect(sent['images'], [
      {'type': 'image/png', 'data': queuedPng, 'name': 'image.png'},
    ]);
    expect(c.queueCalls.last.$1, LinkMethods.moveQueued);
    expect(c.queueCalls.last.$2, {'session': 's', 'id': 'new', 'index': 0});
    queue([]);
    await tester.pump();
    expect(panel, findsNothing);
    expect(
      find.descendant(
        of: find.byType(Chat),
        matching: find.byType(PixelLoader),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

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
        'at': DateTime(2025, 12, 12, 13, 17, 35).millisecondsSinceEpoch,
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
    Finder footerText(String text) =>
        find.descendant(of: find.byType(TurnFooter), matching: find.text(text));
    final shortTime = footerText('13:17');
    final fullTime = footerText('2025-12-12 13:17:35');
    void checkAlignment() {
      final left = tester.getTopLeft(find.byType(AssistantText).last).dx;
      final duration = footerText('35秒');
      expect(footerText('36.78 tok/s'), findsOneWidget);
      expect(footerText('19.40k tokens'), findsOneWidget);
      expect(footerText(r'$0.81'), findsOneWidget);
      expect(shortTime, findsOneWidget);
      expect(
        tester.widget<TurnFooter>(find.byType(TurnFooter).last).onFork,
        isNull,
      );
      expect(
        tester.getTopRight(shortTime).dx,
        lessThan(tester.getTopLeft(duration).dx),
      );
      final copy = find.descendant(
        of: find.byType(TurnFooter),
        matching: find.byType(CopyButton),
      );
      expect(tester.getTopLeft(copy).dx, closeTo(left, 0.1));
      expect(
        tester.getTopRight(copy).dx,
        lessThan(tester.getTopLeft(shortTime).dx),
      );
      final pill = find
          .descendant(
            of: find.byType(ReplySuggestionBar),
            matching: find.byType(OpticalControlSurface),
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
      final toast = find.byType(IdeNotificationToasts);
      final toastContext = tester.element(toast);
      expect(Overlay.maybeOf(toastContext), isNotNull);
      expect(Navigator.maybeOf(toastContext), isNotNull);
      expect(IdeNotificationsScope.maybeOf(toastContext), same(notices));
      expect(
        tester.getBottomRight(toast).dx,
        closeTo(tester.view.physicalSize.width - 8, 1),
      );
      expect(
        tester.getBottomRight(toast).dy,
        closeTo(tester.view.physicalSize.height - 12, 1),
      );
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
    final clockMouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await clockMouse.addPointer();
    await clockMouse.down(tester.getCenter(shortTime));
    await clockMouse.up();
    await tester.pumpAndSettle();
    expect(fullTime, findsOneWidget);
    expect(shortTime, findsNothing);
    expect(footerText('35秒'), findsOneWidget);
    await shot('footer-full');
    await clockMouse.down(tester.getCenter(fullTime));
    await clockMouse.up();
    await clockMouse.removePointer();
    await tester.pumpAndSettle();
    expect(fullTime, findsNothing);
    checkAlignment();
    await checkToast('light');
    await shot('alignment031');
    if (capture != null) {
      tester.view.physicalSize = const Size(1413, 933);
      await tester.pumpAndSettle();
      await shot('workspace-header');
      tester.view.physicalSize = const Size(1220, 760);
      await tester.pumpAndSettle();
    }
    final originalItems = c.items;
    const lastPrompt = '提交推送并部署后端';
    c.items = [
      ...originalItems,
      {
        't': 'text',
        'text': List.filled(30, '验证构建和测试结果。').join('\n'),
        'final': true,
      },
      {'t': 'user', 'text': lastPrompt},
    ];
    c.notifyListeners();
    await tester.pumpAndSettle();
    final lastBubble = find
        .byWidgetPredicate(
          (w) => w is UserMessageBubble && w.text == lastPrompt,
        )
        .last;
    final bottom = tester.getRect(lastBubble).bottom;
    final viewport = tester.getRect(find.byType(ChatHistoryView));
    expect(bottom, closeTo(viewport.bottom - 24, 1));
    await shot('sent-before');
    await tester.tap(find.text(lastPrompt, findRichText: true).last);
    await tester.pump();
    final floating = find.byType(InlineMessageEditor);
    final transition = find.byType(UserMessageEditMorph);
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final frame = tester.widget<UserMessageEditMorph>(transition);
      final box = tester.getRect(transition);
      final height = ui.lerpDouble(
        frame.from.rect.height,
        box.height,
        frame.progress,
      )!;
      expect(box.top + height, closeTo(bottom, 1));
      await shot('sent-open-$i');
    }
    await tester.pumpAndSettle();
    expect(tester.getRect(floating).bottom, closeTo(bottom, 1));
    await tester.tapAt(viewport.bottomLeft + const Offset(50, -10));
    await tester.pump();
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await shot('sent-close-$i');
    }
    await tester.pumpAndSettle();
    expect(floating, findsNothing);
    expect(c.edited, isNull);
    expect(tester.getRect(lastBubble).bottom, closeTo(bottom, 1));
    await tester.tap(find.text(lastPrompt, findRichText: true).last);
    await tester.pumpAndSettle();
    final inlineText = find.byKey(const ValueKey('edit-sent-text'));
    final modePicker = find.descendant(
      of: floating,
      matching: find.byKey(const ValueKey('mode')),
    );
    await tester.tap(modePicker);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(floating, findsOneWidget);
    expect(find.text('Plan'), findsNothing);
    await tester.tap(modePicker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan').last);
    await tester.pumpAndSettle();
    expect(floating, findsOneWidget);
    await tester.enterText(inlineText, List.filled(25, lastPrompt).join('\n'));
    await tester.pumpAndSettle();
    expect(tester.getRect(floating).top, greaterThanOrEqualTo(viewport.top));
    expect(tester.getRect(floating).bottom, lessThanOrEqualTo(viewport.bottom));
    expect(
      tester
          .widget<TextField>(inlineText)
          .scrollController!
          .position
          .maxScrollExtent,
      greaterThan(0),
    );
    await shot('sent-long');
    tester.view.physicalSize = const Size(1220, 360);
    await tester.pumpAndSettle();
    final shortView = tester.getRect(find.byType(ChatHistoryView));
    expect(tester.getRect(floating).top, greaterThanOrEqualTo(shortView.top));
    expect(
      tester.getRect(floating).bottom,
      lessThanOrEqualTo(shortView.bottom),
    );
    await shot('sent-short-window');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(floating, findsNothing);
    expect(c.edited, isNull);
    tester.view.physicalSize = const Size(1220, 760);
    c.items = originalItems;
    c.notifyListeners();
    await tester.pumpAndSettle();
    final agents = find.text('智能体');
    final bell = find.byKey(const ValueKey('sidebar-attention-button'));
    final projectHeader = find.byKey(const ValueKey('project-BaoCode'));
    final firstSession = find.byKey(const ValueKey('session-s0'));
    expect(tester.getCenter(agents).dx, lessThan(tester.getCenter(bell).dx));
    expect(
      tester.getCenter(bell).dx,
      lessThan(tester.getCenter(find.text('按项目')).dx),
    );
    expect(tester.getSize(projectHeader).height, 32);
    expect(tester.getSize(firstSession).height, 22);
    expect(find.text('15分钟'), findsOneWidget);
    expect(
      find.descendant(of: projectHeader, matching: find.text('3')),
      findsNothing,
    );
    await tester.tap(projectHeader);
    await tester.pumpAndSettle();
    expect(firstSession, findsNothing);
    expect(
      find.descendant(of: projectHeader, matching: find.text('3')),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('全部折叠'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('session-s3')), findsNothing);
    await tester.tap(find.bySemanticsLabel('全部展开'));
    await tester.pumpAndSettle();
    expect(firstSession, findsOneWidget);
    final sessionMouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await sessionMouse.addPointer(location: tester.getCenter(firstSession));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('模型：ChatGPT · GPT-6.3 Astra'), findsOneWidget);
    await shot('session-hover');
    await sessionMouse.removePointer();
    await tester.pumpAndSettle();
    await tester.tap(bell);
    await tester.pumpAndSettle();
    final attention = find.byKey(const ValueKey('sidebar-attention-popover'));
    Finder inAttention(String text) =>
        find.descendant(of: attention, matching: find.text(text));
    expect(inAttention('全部标为已读'), findsOneWidget);
    expect(inAttention('新回复'), findsOneWidget);
    await shot('sidebar-attention');
    await tester.tap(inAttention('全部标为已读'));
    await tester.pumpAndSettle();
    expect(c.isUnread(c.state!.sessions[1]), isFalse);
    expect(inAttention('全部标为已读'), findsNothing);
    expect(inAttention('新回复'), findsNothing);
    final allSessions = c.state!;
    final scale = CodeFont.uiScale.value;
    CodeFont.uiScale.value = 110;
    c.state = LinkState.fromJson({
      'projects': [allSessions.projects.first.toJson()],
      'sessions': [
        {
          ...allSessions.sessions.first.toJson(),
          'unread': false,
          'updated': DateTime.now()
              .subtract(const Duration(minutes: 9))
              .millisecondsSinceEpoch,
        },
      ],
    });
    c.notifyListeners();
    await tester.pumpAndSettle();
    final title = inAttention('优化文件搜索体验');
    final project = inAttention('BaoCode');
    final time = inAttention('9分钟');
    expect(tester.getSize(attention).width, 312);
    expect(tester.widget<Text>(title).style!.fontSize, 12.5);
    expect(tester.widget<Text>(title).style!.fontWeight, FontWeight.w400);
    expect(tester.widget<Text>(project).style!.fontSize, 11);
    expect(tester.getCenter(time).dy, closeTo(tester.getCenter(title).dy, 1));
    expect(
      tester.getTopLeft(project).dy,
      greaterThan(tester.getCenter(title).dy),
    );
    expect(
      find.descendant(
        of: attention,
        matching: find.byIcon(Icons.folder_outlined),
      ),
      findsOneWidget,
    );
    await shot('sidebar-attention-single');
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(attention, findsNothing);
    CodeFont.uiScale.value = scale;
    c.state = allSessions;
    c.notifyListeners();
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1220, 350);
    await tester.pumpAndSettle();
    await tester.tap(find.text('按项目'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('已置顶').last);
    await tester.pumpAndSettle();
    expect(find.text('已置顶').last.hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text('日期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日期'));
    tester.view.physicalSize = const Size(1220, 760);
    await tester.pumpAndSettle();
    expect(find.text('按日期'), findsOneWidget);
    expect(firstSession, findsOneWidget);
    await tester.tap(find.text('按日期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('状态'));
    await tester.pumpAndSettle();
    expect(find.text('已完成'), findsWidgets);
    await tester.tap(find.text('按状态'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('项目'));
    await tester.pumpAndSettle();
    expect(projectHeader, findsOneWidget);
    final newChat = find.text('新对话').first;
    final newChatRow = find
        .ancestor(of: newChat, matching: find.byType(Row))
        .first;
    final chatIcon = find.descendant(
      of: newChatRow,
      matching: find.byType(SvgPicture),
    );
    final button = find
        .ancestor(of: newChatRow, matching: find.byType(AnimatedContainer))
        .first;
    ThicknessBorderDecoration newChatSurface() =>
        (tester.widget<AnimatedContainer>(button).child! as Container)
                .decoration!
            as ThicknessBorderDecoration;
    final idle = newChatSurface();
    expect(tester.getSize(chatIcon), const Size.square(16));
    expect(tester.getSize(button).height, 30);
    expect(
      tester.widget<AnimatedContainer>(button).duration,
      const Duration(milliseconds: 120),
    );
    final position = tester.getTopLeft(chatIcon);
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: tester.getCenter(newChat));
    await tester.pumpAndSettle();
    final hovered = newChatSurface();
    expect(hovered.color, isNot(idle.color));
    await shot('new-chat-hover');
    await pointer.down(tester.getCenter(newChat));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(chatIcon).dy, closeTo(position.dy + 0.5, 0.01));
    expect(newChatSurface(), hovered);
    await pointer.cancel();
    await pointer.removePointer();
    await tester.pumpAndSettle();
    expect(newChatSurface(), idle);
    final center = find.byType(IdeCommandCenter);
    expect(center, findsOneWidget);
    expect(tester.getSize(center).width, 432);
    expect(
      find.descendant(of: center, matching: find.text('P')),
      findsOneWidget,
    );
    expect(find.text('搜索'), findsOneWidget);
    await tester.tap(find.text('搜索'));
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
    final searchModifier = Platform.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(searchModifier);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(searchModifier);
    await tester.pumpAndSettle();
    expect(tester.widget<SearchPalette>(palette).filter, SearchFilter.agents);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(searchModifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(searchModifier);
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
    await tester.pump(const Duration(milliseconds: 200));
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
    await tester.tap(
      find.descendant(
        of: find.byType(OpenInEditorButton),
        matching: find.byIcon(Codicons.chevronDown),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('复制路径'), findsOneWidget);
    expect(find.text('设备管理'), findsOneWidget);
    expect(find.text('远程屏幕'), findsNWidgets(2));
    expect(find.text('项目文件'), findsOneWidget);
    expect(find.text('更改与任务'), findsNothing);
    await shot('devices032');
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fast Ide'));
    await tester.pumpAndSettle();
    expect(find.byType(BackToChatButton), findsOneWidget);
    expect(find.byType(RemotePanel), findsOneWidget);
    expect(find.byType(ChatHistoryView), findsNothing);
    await shot('fast-ide');
    await tester.tap(find.text('查看').first);
    await tester.pumpAndSettle();
    expect(find.text('自动换行'), findsOneWidget);
    expect(find.text('缩略图'), findsOneWidget);
    expect(find.text('隐藏侧边栏'), findsNothing);
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    toast('文件预览已更新');
    await tester.pumpAndSettle();
    final status = find.byType(IdeStatusBar);
    await tester.tap(
      find.descendant(of: status, matching: find.byIcon(Codicons.bellDot)),
    );
    await tester.pumpAndSettle();
    expect(notices.centerVisible, isTrue);
    expect(notices.unread, 0);
    expect(
      find.descendant(
        of: find.byType(IdeNotificationsCenter),
        matching: find.text('文件预览已更新'),
      ),
      findsOneWidget,
    );
    await shot('ide-notifications');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(notices.centerVisible, isFalse);
    await tester.tap(find.byType(BackToChatButton));
    await tester.pumpAndSettle();
    expect(find.byType(ChatHistoryView), findsOneWidget);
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
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();
    await shot('header-edit');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('全选'), findsNothing);
    final composerField = find.byType(TextField).last;
    await tester.enterText(composerField, 'unsent draft');
    final sentBefore = c.queueCalls.length;
    await tester.tap(find.byKey(const ValueKey('mode')));
    await tester.pumpAndSettle();
    await shot('mode030');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.chosen, containsPair('option', 'ask'));
    expect(c.queueCalls, hasLength(sentBefore));
    expect(
      tester.widget<TextField>(composerField).controller!.text,
      'unsent draft',
    );
    await tester.enterText(composerField, '');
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
    final bubble = find.byType(UserMessageBubble).first;
    final morph = find.byType(UserMessageEditMorph);
    final history = find.byType(ChatHistoryView);
    await tester.tap(bubble);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(
      tester.widget<UserMessageEditMorph>(morph).progress,
      inExclusiveRange(0, 1),
    );
    await shot('edit-opening');
    await tester.pumpAndSettle();
    expect(tester.widget<UserMessageEditMorph>(morph).progress, 1);
    final bounds = tester.getRect(history);
    expect(tester.getRect(morph).top, greaterThanOrEqualTo(bounds.top));
    expect(tester.getRect(morph).bottom, lessThanOrEqualTo(bounds.bottom));
    await tester.tapAt(bounds.bottomLeft + const Offset(12, -12));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(tester.widget<UserMessageEditMorph>(morph).closing, isTrue);
    expect(
      tester.widget<UserMessageEditMorph>(morph).progress,
      inExclusiveRange(0, 1),
    );
    await shot('edit-closing');
    await tester.pumpAndSettle();
    expect(find.byType(InlineMessageEditor), findsNothing);
    expect(c.edited, isNull);
    await tester.tap(bubble);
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
    expect(find.text('复制会话 ID'), findsOneWidget);
    await shot('menu-dark');
    await tester.tapAt(const Offset(600, 450));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新对话').first);
    await tester.pumpAndSettle();
    expect(c.draftsStarted, 1);
    expect(c.session, 'new-1');
    expect(find.byType(EditableText), findsOneWidget);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText))
          .focusNode
          .hasPrimaryFocus,
      isTrue,
    );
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
    final projectTitle = find.text('新对话 · 选择项目');
    expect(tester.widget<Text>(projectTitle).style!.fontSize, 13);
    expect(
      tester.widget<Text>(projectTitle).style!.fontWeight,
      FontWeight.w600,
    );
    expect(
      find.ancestor(of: projectTitle, matching: find.byType(IdeModalSurface)),
      findsOneWidget,
    );
    await shot('project-picker');
    await tester.tap(find.text('dashboard').last);
    await tester.pumpAndSettle();
    expect(c.project, 'dashboard');
    expect(c.session, 'new-2');
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText))
          .focusNode
          .hasPrimaryFocus,
      isTrue,
    );
    final started = DateTime.now()
        .subtract(const Duration(seconds: 8))
        .millisecondsSinceEpoch;
    const names = ['定位原版项目和会话行', '核对原版智能体工具栏行为'];
    final loader = PixelLoaderRole.subagent.style;
    final initialLoader = loader.value;
    addTearDown(() => loader.value = initialLoader);
    loader.value = PixelLoaderStyle.circle;
    void updateTasks({bool done = false}) {
      c.items = [
        {'t': 'user', 'text': '检查侧边栏布局'},
        {'t': 'text', 'text': '我会核对原版项目和会话行的缩进、图标和时间。'},
        for (final (i, name) in names.indexed)
          {
            't': 'agent',
            'id': 'agent$i',
            'description': name,
            'startedAt': started,
            'status': done ? 'succeeded' : 'running',
            'model': 'GPT-6.3 Astra',
            'background': true,
            'prompt':
                'Find the original sidebar widgets and compare their layout.',
            'children': [
              {
                't': 'text',
                'text': 'I will check how the sidebar is laid out.',
              },
              {
                't': 'terminal',
                'command': 'ls lib/sidebar',
                'status': 'succeeded',
              },
              if (done) {'t': 'text', 'text': 'The layout has been verified.'},
            ],
            if (done) 'result': 'Layout checked.',
          },
        if (!done) ...[
          {
            't': 'tool',
            'kind': 'read',
            'target': 'lib/main.dart',
            'status': 'succeeded',
          },
          {'t': 'terminal', 'command': 'ls lib/sidebar', 'status': 'succeeded'},
          {
            't': 'live',
            'label': 'Planning next move',
            'whimsical': true,
            'startedAt': started,
            'tokens': 592,
            'speed': 56.44,
          },
        ],
      ];
      c.update = LinkSessionUpdate.fromJson({
        'session': c.session,
        'items': c.items,
        'count': c.items.length,
        'live': !done,
        'tasks': [
          for (final (i, name) in names.indexed)
            {
              'kind': 'agent',
              'description': name,
              'startedAt': started,
              'id': 'task$i',
              'toolUseId': 'agent$i',
              'stoppable': i == 0,
              'status': done ? 'succeeded' : 'running',
            },
        ],
      });
      c.notifyListeners();
    }

    final composer = find.byType(TextField).last;
    await tester.enterText(composer, 'draft kept');
    updateTasks();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final strip = find.byType(ActivityStrip);
    expect(strip, findsOneWidget);
    expect(find.byType(AgentStep), findsNWidgets(2));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 360));
    await shot('background-tasks');
    final cardStop = find.descendant(
      of: find.byType(AgentStep),
      matching: find.byIcon(Icons.stop_rounded),
    );
    expect(cardStop, findsOneWidget);
    await tester.tap(cardStop);
    await tester.pump();
    expect(c.stopped, {'session': 'new-2', 'agent': 'agent0'});
    expect(find.byType(SubagentHeader), findsNothing);
    final stop = find.descendant(
      of: strip,
      matching: find.byIcon(Icons.stop_rounded),
    );
    expect(stop, findsOneWidget);
    await tester.tap(stop);
    await tester.pump();
    expect(c.stopped, {'session': 'new-2', 'task': 'task0'});
    expect(find.byType(SubagentHeader), findsNothing);
    await tester.tap(
      find.descendant(of: strip, matching: find.text(names.first)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(SubagentHeader), findsOneWidget);
    expect(
      find.textContaining('Find the original sidebar', findRichText: true),
      findsWidgets,
    );
    expect(composer.hitTestable(), findsNothing);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 650));
    await shot('background-detail');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.byType(SubagentHeader), findsNothing);
    expect(tester.widget<TextField>(composer).controller!.text, 'draft kept');
    await tester.tap(find.byType(AgentStep).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(SubagentHeader), findsOneWidget);
    updateTasks(done: true);
    await tester.pumpAndSettle();
    expect(strip, findsNothing);
    expect(
      find.textContaining('Layout checked.', findRichText: true),
      findsWidgets,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(SubagentHeader),
        matching: find.text('对话'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SubagentHeader), findsNothing);
    expect(c.session, 'new-2');
    final now = DateTime.now();
    const longTitle = '用CF R2和CDN实现免费更新和下载';
    c.state = LinkState.fromJson({
      'projects': [
        for (final project in ['baoclient', 'clash', 'QQSpeedClient'])
          {'id': project, 'name': project},
      ],
      'sessions': [
        {
          'id': 's0',
          'project': 'baoclient',
          'title': longTitle,
          'status': 'running',
          'updated': now.millisecondsSinceEpoch,
        },
        {
          'id': 's1',
          'project': 'clash',
          'title': '将v2rayN节点转为Clash订阅',
          'updated': now
              .subtract(const Duration(hours: 18))
              .millisecondsSinceEpoch,
        },
      ],
    });
    final style = PixelLoaderRole.agent.style;
    final previousStyle = style.value;
    addTearDown(() => style.value = previousStyle);
    style.value = PixelLoaderStyle.circle;
    await c.open('s0', 'baoclient');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('18小时'), findsOneWidget);
    expect(find.byKey(const ValueKey('project-QQSpeedClient')), findsOneWidget);
    expect(
      find.descendant(of: firstSession, matching: find.byType(PixelLoader)),
      findsOneWidget,
    );
    await shot('agents-running');
    await tester.tap(bell);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    final popover = find.byKey(const ValueKey('sidebar-attention-popover'));
    await tester.tap(
      find.descendant(of: popover, matching: find.text('将v2rayN节点转为Clash订阅')),
    );
    await tester.pump();
    expect(c.session, 's1');

    c.state = LinkState.fromJson({
      'projects': [
        {'id': 'demo', 'name': 'Demo', 'path': r'C:\work\Demo'},
      ],
      'sessions': [
        {
          'id': 'demo-chat',
          'title': '查看构建产物',
          'project': 'demo',
          'updated': now.millisecondsSinceEpoch,
        },
      ],
    });
    await c.open('demo-chat', 'demo');
    c.items = [
      {'t': 'user', 'text': '查看构建产物和输出日志'},
      {
        't': 'text',
        'text': '已完成构建。\n\n[新版 Demo.exe](C:/work/Demo/build/Release/Demo.exe) · [输出日志](build/Release/output.log)\n\n已按 `.gitignore` 排除构建目录。',
        'final': true,
      },
    ];
    c.notifyListeners();
    await tester.pumpAndSettle();
    final links = find.descendant(
      of: find.byType(AssistantText),
      matching: find.byType(FileIcon),
    );
    expect(links, findsNWidgets(3));
    // Click the text immediately to the right of each inline file icon.
    Offset linkText(Finder icon) =>
        tester.getCenter(icon) + const Offset(20, 0);
    await tester.tapAt(linkText(links.at(1)), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(c.readPath, 'build/Release/output.log');
    expect(
      find.byKey(const ValueKey('build/Release/Demo.exe')),
      findsOneWidget,
    );
    await shot('ignored-files');
    await tester.tapAt(
      linkText(links.first),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('在侧边栏中打开'), findsOneWidget);
    expect(find.text('另存为...'), findsOneWidget);
    await tester.tapAt(const Offset(550, 455));
    await tester.pumpAndSettle();
    await tester.tapAt(linkText(links.last), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(c.readPath, '.gitignore');
    await tester.pumpWidget(const SizedBox());
    await tester.binding.setSurfaceSize(null);
    c.dispose();
  });
}
