import 'dart:async';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart' show RemoteChoices;
import 'package:baocode/chat/composer/composer_picker.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _a = '@first/alpha';
const _b = '@second/beta';
const _high = (kind: 'effort', option: LinkOption(id: 'high', label: 'High'));

class _Models extends Controller {
  _Models() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    device = 'desktop';
    online = true;
    session = 's';
    show(_a);
  }

  final calls = <Json>[];
  Completer<Json>? response;
  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    expect(method, LinkMethods.choose);
    calls.add(params);
    return response?.future ?? Future.value({});
  }

  void show(String model, {bool supported = true}) {
    update = LinkSessionUpdate.fromJson({
      'session': session,
      'choices': [
        {
          'kind': 'model',
          'selected': model,
          'options': [
            {'id': _a, 'label': 'Alpha', 'group': 'first'},
            {
              'id': _b,
              'label': 'Beta',
              'group': 'second',
              'description': 'beta · 128K',
            },
            {'id': 'opus', 'label': 'Opus', 'group': 'claude-code'},
          ],
        },
        if (supported) ...[
          {
            'kind': 'context',
            'selected': '200000',
            'options': [
              {'id': '200000', 'label': '200K'},
              if (model == _b) {'id': '1048576', 'label': '1M'},
            ],
          },
          {
            'kind': 'effort',
            'selected': 'low',
            'options': [
              {'id': 'low', 'label': 'Low'},
              if (model == _b) ...[
                {'id': 'high', 'label': 'High'},
                {'id': 'custom-only', 'label': '自定义档位'},
              ],
            ],
          },
          if (model == _a)
            {
              'kind': 'fast',
              'options': [
                {'id': 'fast', 'label': 'Fast'},
              ],
            },
        ],
      ],
    });
    notifyListeners();
  }
}

Future<void> _render(WidgetTester tester, _Models c) async {
  final focus = FocusNode();
  addTearDown(focus.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomLeft,
          child: ListenableBuilder(
            listenable: c,
            builder: (_, _) => RemoteChoices(c, focus),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'hovering another model offers settings without changing the host',
    (tester) async {
      final c = _Models();
      addTearDown(c.dispose);
      await _render(tester, c);
      final picker = find.byKey(const ValueKey('model'));
      await tester.tap(picker);
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(find.text('Beta')));
      await tester.pumpAndSettle();
      expect(find.text('上下文'), findsNothing);
      expect(find.text('推理强度'), findsNothing);
      expect(find.text('128K'), findsNothing);
      expect(find.text('200K'), findsNothing);
      expect(find.text('High'), findsNothing);
      expect(find.text('Fast'), findsNothing);
      expect(c.calls, isEmpty);
      await tester.tap(find.text('切换并查看设置'));
      await tester.pumpAndSettle();
      expect(find.text('正在切换模型…'), findsOneWidget);
      await tester.tap(find.text('正在切换模型…'));
      await tester.pumpAndSettle();
      expect(c.calls, [
        {'session': 's', 'kind': 'model', 'option': _b},
      ]);
      c.show(_a);
      await tester.pump();
      expect(c.calls, hasLength(1));
      c.show(_b);
      await tester.pumpAndSettle();
      expect(find.text('上下文'), findsOneWidget);
      expect(find.text('推理强度'), findsOneWidget);
      expect(find.text('正在切换模型…'), findsNothing);
      expect(find.text('128K'), findsNothing);
      expect(find.text('Max'), findsNothing);
      expect(find.text('自定义档位'), findsOneWidget);
      expect(c.calls, hasLength(1));
      await tester.tap(find.text('1M'));
      await tester.pumpAndSettle();
      expect(c.calls.last, {
        'session': 's',
        'kind': 'context',
        'option': '1048576',
      });
      await mouse.removePointer();
      c.show(_a);
      await tester.pumpAndSettle();
      final model = tester.widget<ComposerPicker>(picker);
      final cached = model.settingsOf!(model.options[1]);
      expect(cached.first.options.map((o) => o.id), ['200000', '1048576']);
      expect(cached.last.selected?.id, 'low');
      final builtin = model.settingsOf!(model.options[2]);
      expect(builtin.single.options.single.label, '切换并查看设置');
      expect(builtin.single.selected, isNull);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer();
      await pointer.moveTo(tester.getCenter(find.text('Beta')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自定义档位'));
      await tester.pumpAndSettle();
      expect(c.calls.last['option'], _b);
      c.show(_b);
      await tester.pumpAndSettle();
      await pointer.removePointer();
      expect(c.calls.last, {
        'session': 's',
        'kind': 'effort',
        'option': 'custom-only',
      });
      expect(c.calls, hasLength(4));
    },
  );

  testWidgets('a model with no settings has no invented menu after switching', (
    tester,
  ) async {
    final c = _Models();
    addTearDown(c.dispose);
    await _render(tester, c);
    final picker = find.byKey(const ValueKey('model'));
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.text('Opus')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('切换并查看设置'));
    await tester.pumpAndSettle();
    c.show('opus', supported: false);
    await tester.pumpAndSettle();
    expect(find.text('上下文'), findsNothing);
    expect(find.text('推理强度'), findsNothing);
    expect(find.text('正在切换模型…'), findsNothing);
    expect(find.text('切换并查看设置'), findsNothing);
    expect(c.calls.single['option'], 'opus');
    c.show(_a);
    await tester.pumpAndSettle();
    final model = tester.widget<ComposerPicker>(picker);
    expect(model.settingsOf!(model.options.last), isEmpty);
    await mouse.removePointer();
    await tester.tapAt(const Offset(700, 40));
    await tester.pumpAndSettle();
  });

  test(
    'an identically labeled option with a different ID is not substituted',
    () async {
      final c = _Models();
      addTearDown(c.dispose);
      final result = c.chooseModel(
        _b,
        setting: (
          kind: 'context',
          option: const LinkOption(id: '1000000', label: '1M'),
        ),
      );
      c.show(_b);
      await expectLater(result, throwsA(contains('不支持')));
      expect(c.calls.single['option'], _b);
    },
  );

  testWidgets('timeout does not apply a setting to the previous model', (
    tester,
  ) async {
    final c = _Models();
    addTearDown(c.dispose);
    final result = expectLater(
      c.chooseModel(_b, setting: _high),
      throwsA(contains('未收到')),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 11));
    await result;
    c.show(_b);
    expect(c.calls, hasLength(1));
    await c.chooseModel(_b, setting: _high);
    expect(c.calls.last, {'session': 's', 'kind': 'effort', 'option': 'high'});
  });

  test('a model update before the RPC returns is accepted', () async {
    final c = _Models();
    addTearDown(c.dispose);
    final ack = c.response = Completer<Json>();
    final result = c.chooseModel(_b, setting: _high);
    c.show(_b);
    c.response = null;
    ack.complete({});
    await result;
    expect(c.calls.map((e) => e['option']), [_b, 'high']);
  });

  test('an unsupported setting is not sent and is not offered again', () async {
    final c = _Models();
    addTearDown(c.dispose);
    final result = c.chooseModel(_b, setting: _high);
    c.show(_b, supported: false);
    await expectLater(result, throwsA(contains('不支持')));
    expect(c.calls, hasLength(1));
    c.show(_a);
    expect(c.modelSettingsFor(_b), isEmpty);
    c.resetSelection();
    expect(c.modelSettingsFor(_b), isNull);
  });

  test(
    'superseded settings cannot reach the wrong model or a different session',
    () async {
      final c = _Models();
      addTearDown(c.dispose);
      final first = c.chooseModel(_b, setting: _high);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        c.chooseModel(_a, setting: _high),
        throwsA(contains('正在切换')),
      );
      final next = c.chooseModel('opus');
      c.show(_b);
      await first;
      c.show('opus');
      await next;
      expect(c.calls.map((e) => e['option']), [_b, 'opus']);
      c.show(_a);
      final stale = c.chooseModel(_b, setting: _high);
      await Future<void>.delayed(Duration.zero);
      c.session = 'another';
      c.show(_b);
      await stale;
      expect(c.calls.map((e) => e['option']), [_b, 'opus', _b]);
    },
  );
}
