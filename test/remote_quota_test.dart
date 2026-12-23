import 'dart:async';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart' show RemoteQuota;
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Host extends Controller {
  _Host() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    online = true;
    session = 'first';
  }

  final calls = <Json>[];
  var reply = Completer<Json>();

  @override
  Future<Json> call(String method, [Json params = const {}]) {
    expect(method, LinkMethods.quota);
    calls.add(params);
    return reply.future;
  }

  void show(List<Json> accounts, {int? back, String? model}) {
    update = LinkSessionUpdate.fromJson({
      'session': session,
      if (model != null)
        'choices': [
          {'kind': 'model', 'selected': model},
        ],
      'quota': {'provider': 'Test', 'accounts': accounts, 'back': ?back},
    });
    notifyListeners();
  }
}

Future<void> _render(
  WidgetTester tester,
  _Host host, {
  double width = 500,
  VoidCallback? onTick,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: SizedBox(
            width: width,
            height: 22,
            child: Row(
              children: [
                Flexible(
                  child: ListenableBuilder(
                    listenable: host,
                    builder: (_, _) => RemoteQuota(
                      host,
                      now: tester.binding.clock.now,
                      onTick: onTick,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byType(TextButton));
  await tester.pumpAndSettle();
  expect(find.byTooltip('刷新额度数据'), findsOneWidget);
}

void main() {
  testWidgets('masked current account and availability follow the host', (
    tester,
  ) async {
    final now = tester.binding.clock.now();
    final later = now.add(const Duration(hours: 3)).millisecondsSinceEpoch;
    final host = _Host()
      ..show([
        {'name': 'alice@example.org', 'until': later},
        {
          'name': 'alex@example.org',
          'current': true,
          'plan': 'Pro',
          'at': now.millisecondsSinceEpoch,
          'windows': [
            {'minutes': 300, 'left': 62, 'resets': later},
            {'minutes': 10080, 'name': 'Pool', 'left': 9},
          ],
        },
        {'name': 'private-id', 'off': true, 'error': 'private-id@example.org'},
      ]);
    await _render(tester, host);
    expect(find.textContaining('1/2 可用 · al*** #2'), findsOneWidget);
    expect(find.textContaining('5 小时剩 62%'), findsOneWidget);
    expect(find.textContaining('每周 Pool 剩 9%'), findsOneWidget);
    await _open(tester);
    final bars = tester.widgetList<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bars.map((bar) => bar.value), [.62, .09]);
    for (final bar in bars) {
      final bg = bar.backgroundColor!.computeLuminance() + .05;
      final fg =
          Color.alphaBlend(
            bar.color!,
            bar.backgroundColor!,
          ).computeLuminance() +
          .05;
      expect(fg / bg >= 3 || bg / fg >= 3, isTrue);
    }
    expect(find.textContaining('al*** #2 · 当前对话 · Pro'), findsOneWidget);
    expect(find.textContaining('恢复'), findsOneWidget);
    expect(find.textContaining('重置'), findsOneWidget);
    expect(find.text('已禁用'), findsOneWidget);
    expect(find.text('额度刷新失败'), findsOneWidget);
    expect(
      find.textContaining(RegExp('alice|alex|private-id|example.org')),
      findsNothing,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('刷新额度数据'), findsNothing);
    host.show([
      {'name': 'one'},
      {'name': 'two'},
    ]);
    await tester.pumpAndSettle();
    expect(find.text('2/2 可用'), findsOneWidget);
    await _open(tester);
    expect(find.textContaining('当前对话'), findsNothing);
    expect(find.text('额度尚未获取'), findsNWidgets(2));
  });

  testWidgets(
    'narrow trigger refreshes a plan without context and tracks pushes',
    (tester) async {
      final host = _Host()
        ..show([
          {'windows': []},
        ]);
      await _render(tester, host, width: 20);
      await _open(tester);
      expect(find.text('额度尚未获取'), findsOneWidget);
      await tester.tap(find.byTooltip('刷新额度数据'));
      await tester.pump();
      expect(host.calls, [
        {'session': 'first'},
      ]);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
      host.reply.complete({});
      await tester.pumpAndSettle();
      host.show([
        {
          'windows': [
            {'minutes': 300, 'left': 85},
            {'left': -1},
          ],
        },
      ]);
      await tester.pumpAndSettle();
      expect(find.textContaining('85%'), findsOneWidget);
      expect(find.textContaining('-1%'), findsNothing);
      expect(find.textContaining('当前对话'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byTooltip('刷新额度数据'), findsNothing);
    },
  );

  testWidgets('refresh failure keeps the snapshot and hides RPC details', (
    tester,
  ) async {
    final host = _Host()
      ..show([
        {
          'windows': [
            {'left': 42},
          ],
        },
      ]);
    await _render(tester, host);
    await _open(tester);
    await tester.tap(find.byTooltip('刷新额度数据'));
    host.reply.completeError(StateError('secret@example.org'));
    await tester.pumpAndSettle();
    expect(find.text('额度刷新失败'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(find.textContaining('42%'), findsNWidgets(2));
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets('reset invalidates only expired windows and asks once', (
    tester,
  ) async {
    final host = _Host();
    final reset = tester.binding.clock.now().millisecondsSinceEpoch + 5000;
    final rows = <Json>[
      {
        'current': true,
        'until': reset,
        'windows': [
          {'minutes': 300, 'left': 0, 'resets': reset},
          {'minutes': 10080, 'left': 76, 'resets': reset + 3600000},
        ],
      },
      {'until': reset},
    ];
    host.show(rows, back: reset);
    var ticks = 0;
    await _render(tester, host, onTick: () => ticks++);
    await _open(tester);
    expect(find.byIcon(Codicons.warning), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
    expect(host.calls, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(host.calls, hasLength(1));
    expect(ticks, 1);
    expect(find.textContaining('0%'), findsNothing);
    expect(find.textContaining('可用'), findsNothing);
    expect(find.textContaining('额度尚未获取'), findsWidgets);
    expect(find.byIcon(Codicons.warning), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining('76%'), findsNWidgets(2));
    host.reply.complete({});
    host.show(rows, back: reset);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 3));
    expect(host.calls, hasLength(1));
    expect(find.textContaining('0%'), findsNothing);
    host.show([
      {
        'current': true,
        'at': reset + 100,
        'windows': [
          {'minutes': 300, 'left': 91, 'resets': reset},
        ],
      },
    ]);
    await tester.pumpAndSettle();
    expect(find.textContaining('91%'), findsNWidgets(2));
    expect(host.calls, hasLength(1));
  });

  testWidgets('anonymous plan stays manual; anonymous plugin can retry', (
    tester,
  ) async {
    final reset = tester.binding.clock.now().millisecondsSinceEpoch - 5000;
    final rows = <Json>[
      {
        'windows': [
          {'minutes': 300, 'left': 100, 'resets': reset},
        ],
      },
    ];
    final host = _Host()..show(rows);
    await _render(tester, host);
    await _open(tester);
    expect(find.textContaining('100%'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(host.calls, isEmpty);
    const plugin = '@plugin:sample/default';
    host.show(rows, model: plugin);
    await tester.pumpAndSettle();
    expect(host.calls, hasLength(1));
    host.reply.completeError(StateError('private-id'));
    host.show(rows, model: plugin);
    await tester.pumpAndSettle();
    await _open(tester);
    expect(find.text('额度刷新失败'), findsOneWidget);
    expect(find.textContaining('private-id'), findsNothing);
    expect(host.calls, hasLength(1));
    host.reply = Completer<Json>();
    await tester.tap(find.byTooltip('刷新额度数据'));
    host.reply.complete({});
    await tester.pumpAndSettle();
    expect(host.calls, hasLength(2));
    expect(find.text('额度刷新失败'), findsNothing);
    expect(find.textContaining('100%'), findsNothing);
  });

  testWidgets(
    'until and back alone expire; disconnect cancels the next reset',
    (tester) async {
      final host = _Host();
      final reset = tester.binding.clock.now().millisecondsSinceEpoch + 5000;
      host.show([
        {
          'name': 'account',
          'windows': [
            {'left': 0},
          ],
        },
      ], back: reset);
      await _render(tester, host);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(host.calls, hasLength(1));
      expect(find.textContaining('0%'), findsNothing);
      expect(find.byIcon(Codicons.warning), findsNothing);
      host.reply.complete({});
      host.reply = Completer<Json>();
      host.show([
        {'until': reset + 5000},
        {'name': 'other'},
      ]);
      await tester.pumpAndSettle();
      expect(find.text('1/2 可用'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.textContaining('可用'), findsNothing);
      expect(host.calls, hasLength(2));
      host.show([
        {'until': reset + 10000},
      ]);
      await tester.pumpAndSettle();
      host.online = false;
      host.show([
        {'until': reset + 10000},
      ]);
      await tester.pumpAndSettle();
      host.reply.complete({});
      await tester.pump(const Duration(seconds: 10));
      expect(find.byType(TextButton), findsNothing);
      expect(host.calls, hasLength(2));
    },
  );

  testWidgets('resume during a manual refresh coalesces the reset', (
    tester,
  ) async {
    final reset = tester.binding.clock.now().millisecondsSinceEpoch + 5000;
    final host = _Host()
      ..show([
        {
          'current': true,
          'windows': [
            {'minutes': 300, 'left': 0, 'resets': reset},
          ],
        },
      ]);
    await _render(tester, host);
    await _open(tester);
    await tester.tap(find.byTooltip('刷新额度数据'));
    await tester.pumpAndSettle();
    expect(host.calls, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 6));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('0%'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    host.reply.complete({});
    await tester.pump(const Duration(minutes: 2));
    expect(host.calls, hasLength(1));
  });

  testWidgets('all unavailable, stale session and late refresh failure', (
    tester,
  ) async {
    final host = _Host();
    await _render(tester, host);
    expect(find.byType(TextButton), findsNothing);
    host.show([
      {'off': true},
    ]);
    await tester.pumpAndSettle();
    expect(find.text('没有可用的账号'), findsOneWidget);
    final later = tester.binding.clock
        .now()
        .add(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    host.show([
      {'until': later},
      {'off': true},
    ], back: later);
    await tester.pumpAndSettle();
    expect(find.textContaining('账号额度全部用尽'), findsOneWidget);
    await _open(tester);
    await tester.tap(find.byTooltip('刷新额度数据'));
    host.session = 'second';
    host.show([
      {'current': true},
    ]);
    await tester.pumpAndSettle();
    host.reply.completeError(StateError('private-id'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('刷新额度数据'), findsNothing);
    await _open(tester);
    expect(find.text('额度刷新失败'), findsNothing);
    expect(find.textContaining('private-id'), findsNothing);
  });
}
