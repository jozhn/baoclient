import 'dart:async';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart' show Chat, RemoteChoices;
import 'package:baocode/chat/composer/composer_picker.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/settings/user_settings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _a = '@first/alpha';
const _b = '@second/beta';
const _high = (kind: 'effort', option: LinkOption(id: 'high', label: 'High'));

const _codex = '@plugin:codex/default';
const _amp = '@plugin:amp/vendor/one';
const _mixed = [
  {'id': _a, 'label': 'Alpha', 'group': 'first', 'groupLabel': 'First'},
  {'id': _b, 'label': 'Beta', 'group': 'second'},
  {
    'id': _codex,
    'label': 'Remote default',
    'group': 'plugin:codex',
    'groupLabel': 'Codex',
  },
  {'id': _amp, 'label': 'Amp One', 'group': 'plugin:amp', 'groupLabel': 'Amp'},
];

class _MemorySettings extends UserSettings {
  _MemorySettings() : super('unused');

  @override
  final values = <String, Object?>{};

  @override
  Future<void> update(String key, Object? value) async {
    values[key] = value;
    notifyListeners();
  }
}

class _Store extends LinkStore {
  _Store() : super(File('unused'), LinkIdentity.generate());

  final _appearance = _MemorySettings();
  @override
  UserSettings get appearance => _appearance;
}

class _Models extends Controller {
  _Models() : super(_Store()) {
    device = 'desktop';
    online = true;
    session = 's';
    show(_a);
  }

  final calls = <Json>[];
  Completer<Json>? response;
  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    calls.add(params);
    expect(method, LinkMethods.choose);
    return response?.future ?? Future.value({});
  }

  void show(
    String model, {
    bool supported = true,
    bool fast = false,
    List<Json>? models,
  }) {
    update = LinkSessionUpdate.fromJson({
      'session': session,
      'choices': [
        {
          'kind': 'model',
          'selected': model,
          'options':
              models ??
              [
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
              if (fast) 'selected': 'fast',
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

Future<void> _render(
  WidgetTester tester,
  _Models c, {
  bool chat = false,
}) async {
  final focus = FocusNode();
  addTearDown(focus.dispose);
  await tester.pumpWidget(
    MaterialApp(
      // Desktop uses immediate mouse drag; Android's rail needs a long press.
      theme: ThemeData(platform: TargetPlatform.windows),
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomLeft,
          child: ListenableBuilder(
            listenable: c,
            builder: (_, _) => chat
                ? Chat(
                    c,
                    usage: null,
                    onCloseContext: () {},
                    onProject: (_) {},
                    onFiles: () {},
                  )
                : RemoteChoices(c, focus),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _pill = find.byKey(const ValueKey('model'));
ComposerPicker _picker(WidgetTester tester) =>
    tester.widget<ComposerPicker>(_pill);

void main() {
  testWidgets(
    'multiple upstreams share one source; plugin-only is single pane',
    (tester) async {
      final c = _Models();
      addTearDown(c.dispose);
      await _render(tester, c);
      expect(_picker(tester).railItems, isEmpty);
      expect(_picker(tester).alwaysShowGroups, isTrue);
      c.show(
        'opus',
        models: [
          {'id': 'opus', 'label': 'Opus', 'group': 'claude-code'},
        ],
      );
      await tester.pumpAndSettle();
      expect(_picker(tester).alwaysShowGroups, isFalse);
      c.show(_codex, models: [_mixed[2]]);
      await tester.pumpAndSettle();
      final single = _picker(tester);
      expect(single.railItems, isEmpty);
      expect(single.onRailReordered, isNull);
      expect(single.label, 'Codex · Low');
      expect(single.pillIconBuilder, isNotNull);
      expect(single.options.single.label, '默认');
      expect(single.options.single.id, _codex);
      expect(single.alwaysShowGroups, isFalse);
      expect(c.calls, isEmpty);
    },
  );

  testWidgets(
    'ref and group both identify plugins; duplicate names are scoped to one rail',
    (tester) async {
      final c = _Models();
      addTearDown(c.dispose);
      final options = [
        _mixed.first,
        {'id': _amp, 'label': 'Alpha'},
        {
          'id': 'remote',
          'label': 'Alpha',
          'group': 'plugin:other',
          'groupLabel': 'Other',
        },
      ];
      c.show(_a, models: options);
      await _render(tester, c);
      expect(_picker(tester).label, 'Alpha · Low');
      expect(_picker(tester).railItems.map((r) => r.id), [
        '_builtin',
        'amp',
        'other',
      ]);
      c.show('remote', models: options);
      await tester.pumpAndSettle();
      expect(_picker(tester).activeRailId, 'other');
      expect(_picker(tester).label, 'Alpha · Low');
      expect(_picker(tester).pillIconBuilder, isNotNull);
      c.show(
        _a,
        models: [
          ...options,
          {'id': _b, 'label': 'Alpha', 'group': 'second'},
        ],
      );
      await tester.pumpAndSettle();
      expect(_picker(tester).label, 'First · Alpha · Low');
      expect(c.calls, isEmpty);
    },
  );

  testWidgets(
    'top search spans all sources without changing active or viewed model',
    (tester) async {
      final c = _Models()..show(_amp, models: _mixed);
      addTearDown(c.dispose);
      await _render(tester, c);
      await tester.tap(_pill);
      await tester.pumpAndSettle();
      final search = find.byType(EditableText);
      expect(tester.getRect(search).width, greaterThan(340));
      expect(
        tester.getRect(search).bottom,
        lessThan(tester.getTopLeft(find.text('Claude Code')).dy),
      );
      await tester.tap(find.text('Codex'));
      await tester.pumpAndSettle();
      expect(_picker(tester).activeRailId, 'amp');
      expect(_picker(tester).viewedRailId, 'codex');
      expect(find.text('默认'), findsOneWidget);
      await tester.enterText(search, 'alpha');
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('默认'), findsNothing);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      expect(find.text('默认'), findsOneWidget);
      await tester.enterText(search, 'Beta');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Claude Code'));
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(search).controller.text, isEmpty);
      expect(_picker(tester).options.map((o) => o.id), [_a, _b]);
      expect(c.calls, isEmpty);
      await tester.tapAt(const Offset(700, 40));
      await tester.pumpAndSettle();
      await tester.tap(_pill);
      await tester.pumpAndSettle();
      expect(_picker(tester).viewedRailId, 'amp');
      await tester.enterText(search, 'beta');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta'));
      await tester.pump();
      expect(c.calls.single, {'session': 's', 'kind': 'model', 'option': _b});
      c.show(_b, models: _mixed);
      await tester.pumpAndSettle();
      expect(_picker(tester).activeRailId, '_builtin');
    },
  );

  testWidgets(
    'drag persists local rail order and preserves hidden source slots',
    (tester) async {
      final c = _Models()..show(_a, models: _mixed);
      addTearDown(c.dispose);
      const key = 'chat.modelPickerRailOrder';
      await c.store.appearance.update(key, [
        '_builtin',
        'hidden',
        'codex',
        'amp',
        'amp',
        null,
      ]);
      await _render(tester, c);
      await tester.tap(_pill);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Codex'));
      await tester.pumpAndSettle();
      final start = tester.getCenter(find.text('Amp'));
      final target = tester.getTopLeft(find.text('Claude Code'));
      final drag = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(0, -10));
      await tester.pump();
      await drag.moveTo(Offset(start.dx, target.dy - 10));
      await tester.pump(const Duration(milliseconds: 250));
      await drag.up();
      await tester.pumpAndSettle();
      expect(c.store.appearance[key], ['amp', 'hidden', '_builtin', 'codex']);
      expect(_picker(tester).railItems.map((r) => r.id), [
        'amp',
        '_builtin',
        'codex',
      ]);
      expect(_picker(tester).viewedRailId, 'codex');
      expect(_picker(tester).activeRailId, '_builtin');
      expect(c.calls, isEmpty);
      await tester.tap(find.text('默认'));
      await tester.pump();
      expect(c.calls.single['option'], _codex);
      c.show(_codex, models: _mixed);
      await tester.pumpAndSettle();
      expect(_picker(tester).label, 'Codex · Low');
      await tester.pumpWidget(const SizedBox.shrink());
      await _render(tester, c);
      expect(_picker(tester).railItems.first.id, 'amp');
    },
  );

  testWidgets('Fast uses real cached state and never inverts a stale value', (
    tester,
  ) async {
    final c = _Models();
    addTearDown(c.dispose);
    await _render(tester, c);
    final model = _picker(tester);
    final off = model.settingsOf!(model.selected).last;
    expect(off.toggle, isTrue);
    expect(off.selected, isNull);
    c.show(_a, fast: true);
    off.onSelected(off.options.single);
    await tester.pumpAndSettle();
    expect(c.calls, isEmpty);
    expect(_picker(tester).label, 'Alpha · Low · Fast');
    c.show(_b);
    await tester.pumpAndSettle();
    final cached = _picker(tester).settingsOf!(model.selected).last;
    expect(cached.toggle, isTrue);
    expect(cached.selected?.id, 'fast');
    cached.onSelected(cached.options.single);
    await tester.pump();
    expect(c.calls.single['option'], _a);
    final pending = _picker(tester);
    expect(
      pending.settingsOf!(pending.selected).single.options.single.label,
      '正在切换模型…',
    );
    expect(pending.label, 'Beta');
    c.show(_a);
    await tester.pumpAndSettle();
    // The new host state is already off: another toggle would turn it on.
    expect(c.calls, hasLength(1));
    final fresh = _picker(tester).settingsOf!(model.selected).last;
    fresh.onSelected(fresh.options.single);
    fresh.onSelected(fresh.options.single);
    await tester.pumpAndSettle();
    expect(c.calls.last, {'session': 's', 'kind': 'fast', 'option': 'fast'});
    c.show(_a); // The RPC returned, but this snapshot still says off.
    await tester.pumpAndSettle();
    final unchanged = _picker(tester).settingsOf!(model.selected).last;
    unchanged.onSelected(unchanged.options.single);
    await tester.pumpAndSettle();
    expect(c.calls, hasLength(2));
    c.show(_a, fast: true);
    await tester.pumpAndSettle();
    final on = _picker(tester).settingsOf!(model.selected).last;
    on.onSelected(on.options.single);
    await tester.pumpAndSettle();
    expect(c.calls.map((e) => e['option']), [_a, 'fast', 'fast']);
  });

  test('a late Fast failure cannot unlock a newer toggle', () async {
    final c = _Models();
    addTearDown(c.dispose);
    const fast = (kind: 'fast', option: LinkOption(id: 'fast', label: 'Fast'));
    final ack = c.response = Completer<Json>();
    final failed = expectLater(
      c.chooseModel(_a, setting: fast),
      throwsStateError,
    );
    c.response = null;
    c.show(_a, fast: true);
    await c.chooseModel(_a, setting: fast);
    ack.completeError(StateError('late'));
    await failed;
    await c.chooseModel(_a, setting: fast);
    expect(c.calls, hasLength(2));
    c.show(_b);
    c.show(_a, fast: true);
    await c.chooseModel(_a, setting: fast);
    expect(c.calls, hasLength(3));
  });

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

  testWidgets('empty keyboard inspection does not submit the Chat draft', (
    tester,
  ) async {
    final c = _Models()..state = LinkState.fromJson({});
    addTearDown(c.dispose);
    await _render(tester, c, chat: true);
    final field = find.byType(TextField).last;
    await tester.enterText(field, 'keep this draft');
    await tester.tap(_pill);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('切换并查看设置'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.calls.single['option'], _b);
    c.show(_b, supported: false);
    await tester.pumpAndSettle();
    expect(find.text('正在切换模型…'), findsNothing);
    expect(find.text('Beta'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.calls, hasLength(1));
    expect(c.drafts[c.selection]!.text, 'keep this draft');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });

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

  test('A to B to A cannot be confirmed by a stale snapshot of A', () async {
    final c = _Models();
    addTearDown(c.dispose);
    final first = c.chooseModel(_b, setting: _high);
    final skipped = c.chooseModel('opus');
    final last = c.chooseModel(_a);
    c.show(_a);
    await Future<void>.delayed(Duration.zero);
    expect(c.switchingModel, _a);
    expect(c.calls.single['option'], _b);
    c.show(_b);
    await first;
    await skipped;
    await Future<void>.delayed(Duration.zero);
    expect(c.calls.map((e) => e['option']), [_b, _a]);
    c.show(_b);
    await expectLater(
      c.chooseModel(_b, setting: _high),
      throwsA(contains('正在切换')),
    );
    c.show(_a);
    await last;
    expect(c.switchingModel, isNull);
    expect(c.calls.map((e) => e['option']), [_b, _a]);
    await c.chooseModel(_a);
    expect(c.calls.map((e) => e['option']), [_b, _a, _a]);
  });

  test(
    'failed switch releases the queue; leaving cancels both requests',
    () async {
      final c = _Models();
      addTearDown(c.dispose);
      final ack = c.response = Completer<Json>();
      final failed = expectLater(
        c.chooseModel(_b, setting: _high),
        throwsStateError,
      );
      final next = c.chooseModel('opus');
      c.response = null;
      ack.completeError(StateError('rejected'));
      await failed;
      await Future<void>.delayed(Duration.zero);
      expect(c.calls.last['option'], 'opus');
      expect(c.switchingModel, 'opus');
      c.show('opus');
      await next;
      final late = c.response = Completer<Json>();
      final leaving = c.chooseModel(_b, setting: _high);
      final queued = c.chooseModel(_a);
      c.resetSelection();
      await leaving;
      await queued;
      expect(c.switchingModel, isNull);
      late.completeError(StateError('late'));
      await Future<void>.delayed(Duration.zero);
      expect(c.calls.map((e) => e['option']), [_b, 'opus', _b]);
    },
  );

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
      await Future<void>.delayed(Duration.zero);
      expect(c.calls.last['option'], 'opus');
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
