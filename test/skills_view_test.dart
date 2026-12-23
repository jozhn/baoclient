import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/customize/agent_plugins_pane.dart';
import 'package:baocode/ide/ide_switch.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/workbench_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Extensions extends Controller {
  _Extensions(super.store);

  final calls = <String>[];
  bool failOnce = false;

  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    calls.add(method);
    if (failOnce) {
      failOnce = false;
      throw StateError('fixture offline');
    }
    return {
      'items': [
        {'kind': 'skill', 'name': 'alpha', 'description': 'Shared helper'},
        {'kind': 'skill', 'name': 'beta'},
        {'kind': 'plugin', 'scope': 'plugin', 'name': 'shared-plugin'},
        {'kind': 'agent', 'name': 'shared-agent'},
        {
          'kind': 'mcp',
          'name': 'fixture-server',
          'description': 'Shared connection',
          'enabled': false,
        },
        {'kind': 'unknown', 'name': 'shared-unsupported'},
        for (final project in ['p', '/project', 'other'])
          {
            'kind': 'skill',
            'name': 'shared-$project',
            'project': project,
            'scope': project == 'p' ? 'project' : 'local',
          },
      ],
    };
  }
}

_Extensions _controller({bool failOnce = false, String? project}) {
  final dir = Directory.systemTemp.createTempSync('baoclient-skills-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final c =
      _Extensions(
          LinkStore(File('${dir.path}/devices.json'), LinkIdentity.generate()),
        )
        ..failOnce = failOnce
        ..project = project
        ..state = LinkState.fromJson({
          'device': <String, Object?>{},
          'projects': [
            {'id': 'p', 'name': 'Fixture', 'path': '/project'},
            {'id': 'other', 'name': 'Elsewhere', 'path': '/other'},
          ],
        });
  addTearDown(c.dispose);
  return c;
}

Future<_Extensions> _show(
  WidgetTester tester, {
  bool failOnce = false,
  String? project,
}) async {
  final c = _controller(failOnce: failOnce, project: project);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SkillsPage(c, onClose: () {})),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

void main() {
  testWidgets(
    'workbench Escape backs out of detail, search and skills one at a time',
    (tester) async {
      final c = _controller()..store.language = 'en';
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(WorkbenchThemeService.instance.initialize);
      await tester.pumpWidget(BaoApp(c, discover: false));
      c.device = c.store.key.id;
      c.online = true;
      c.notifyListeners();
      await tester.pumpAndSettle();
      final welcome = find.textContaining('Connected to ');
      expect(welcome, findsOneWidget);
      final workbenchFocus = Focus.of(tester.element(find.byType(Scaffold)));
      workbenchFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(workbenchFocus.hasPrimaryFocus, isTrue);
      await tester.tap(find.text('Skills').first);
      await tester.pumpAndSettle();
      final page = find.byType(SkillsPage);
      final input = find.descendant(
        of: page,
        matching: find.byType(EditableText),
      );
      Future<void> escape() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('alpha'));
      await tester.pumpAndSettle();
      expect(find.byType(PluginDetailFrame), findsOneWidget);
      await escape();
      expect(find.byType(PluginDetailFrame), findsNothing);
      expect(find.text('beta'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.pump();
      expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
      await tester.enterText(input, 'alpha');
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('beta'), findsNothing);
      await escape();
      expect(tester.widget<EditableText>(input).controller.text, isEmpty);
      expect(tester.widget<EditableText>(input).focusNode.hasFocus, isFalse);
      expect(find.text('beta'), findsOneWidget);
      await escape();
      expect(page, findsNothing);
      expect(welcome, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('cards reflow and narrow details replace the grid', (
    tester,
  ) async {
    final c = await _show(tester);
    final cards = find.byType(PluginGridCard);
    expect(cards, findsNWidgets(2));
    expect(tester.getTopLeft(cards.first).dy, tester.getTopLeft(cards.last).dy);
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(cards.first).dx, tester.getTopLeft(cards.last).dx);
    expect(
      tester.getTopLeft(cards.first).dy,
      lessThan(tester.getTopLeft(cards.last).dy),
    );
    await tester.tap(find.text('alpha'));
    await tester.pumpAndSettle();
    expect(cards, findsNothing);
    expect(find.byType(PluginDetailFrame), findsOneWidget);
    expect(find.textContaining('Read only'), findsOneWidget);
    expect(find.text('Shared helper'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(cards, findsNWidgets(2));
    expect(tester.takeException(), isNull);
    expect(c.calls, [LinkMethods.extensions]);
  });

  testWidgets('one search spans Link kinds and narrows without remote writes', (
    tester,
  ) async {
    final c = await _show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.pump();
    final input = find.byType(EditableText);
    expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
    await tester.enterText(input, 'SHARED');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    for (final name in [
      'alpha',
      'fixture-server',
      'shared-plugin',
      'shared-agent',
    ]) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('beta'), findsNothing);
    expect(find.text('shared-unsupported'), findsNothing);
    expect(find.text('shared-p'), findsNothing);
    expect(find.byType(IdeSwitch), findsNothing);
    await tester.tap(find.text('MCPs'));
    await tester.pumpAndSettle();
    expect(find.byType(PluginGridCard), findsOneWidget);
    await tester.tap(find.text('fixture-server'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Disabled'), findsOneWidget);
    expect(find.byType(IdeSwitch), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(input).controller.text, 'SHARED');
    expect(find.byType(PluginGridCard), findsOneWidget);
    await tester.enterText(input, 'absent');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('beta'), findsOneWidget);
    expect(c.calls, [LinkMethods.extensions]);
  });

  testWidgets('retry and filter by project ID or path, including in search', (
    tester,
  ) async {
    final c = await _show(tester, project: 'p', failOnce: true);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('shared-p'), findsOneWidget);
    expect(find.text('shared-/project'), findsOneWidget);
    expect(find.text('shared-other'), findsNothing);
    await tester.enterText(find.byType(EditableText), 'shared');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('shared-other'), findsNothing);
    await tester.tap(find.text('User + Fixture'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('User only'));
    await tester.pumpAndSettle();
    expect(find.text('shared-p'), findsNothing);
    expect(find.text('shared-/project'), findsNothing);
    expect(find.text('alpha'), findsOneWidget);
    expect(c.calls, [LinkMethods.extensions, LinkMethods.extensions]);
  });
}
