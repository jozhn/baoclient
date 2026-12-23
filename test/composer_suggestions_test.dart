import 'dart:async';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/composer/composer_embeds.dart';
import 'package:baocode/chat/composer/composer_files.dart';
import 'package:baocode/chat/composer/suggestion_menu.dart';
import 'package:baocode/ide/ide_code_editor.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Remote extends Controller {
  _Remote() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    device = 'host';
    online = true;
    session = 's';
    project = 'p';
    state = LinkState.fromJson({
      'projects': [
        {'id': 'p', 'name': 'demo', 'path': '/demo'},
      ],
    });
    items = [
      {'t': 'user', 'text': 'original'},
    ];
    update = LinkSessionUpdate.fromJson({'session': 's'});
  }

  final calls = <(String, Json)>[];
  Completer<Json>? files;
  Json? sent;

  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    calls.add((method, params));
    if (method == LinkMethods.files) {
      if (files != null) return files!.future;
      return {
        'paths': ['lib/a file.dart', 'other.dart'],
      };
    }
    if (method == LinkMethods.extensions) {
      return {
        'items': [
          {'kind': 'skill', 'scope': 'user', 'name': 'shared'},
          {
            'kind': 'skill',
            'scope': 'project',
            'project': '/demo',
            'name': 'here',
          },
          {'kind': 'skill', 'project': 'other', 'name': 'hidden'},
          {'kind': 'skill', 'name': 'off', 'enabled': false},
          {'kind': 'skill', 'name': 'bad\ncommand'},
          {'kind': 'agent', 'name': 'not-a-skill'},
        ],
      };
    }
    if (method == LinkMethods.read) return {'text': 'header\nfinal n = 1;'};
    if (method == LinkMethods.rewindPlan) return {'files': []};
    if (method == LinkMethods.send || method == LinkMethods.edit) {
      sent = params;
      return {'session': session};
    }
    throw StateError(method);
  }
}

Future<_Remote> _render(WidgetTester tester, {String? edit}) async {
  final c = _Remote();
  addTearDown(c.dispose);
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  if (edit != null) {
    c.items = [
      {'t': 'user', 'text': edit},
    ];
  }
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: edit == null
            ? Chat(
                c,
                usage: null,
                onCloseContext: () {},
                onProject: (_) {},
                onFiles: () {},
              )
            : InlineMessageEditor(
                controller: c,
                index: 0,
                close: () {},
                tapRegion: Object(),
                scroll: scroll,
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _wait(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('project file lookup is local after the first explicit request', (
    tester,
  ) async {
    final c = await _render(tester);
    final field = find.byType(TextField).last;
    final input = tester.widget<TextField>(field).controller!;
    input.text = '@restore';
    input.selection = const TextSelection.collapsed(offset: 8);
    await _wait(tester);
    await tester.enterText(field, 'a@example.com');
    await _wait(tester);
    expect(c.calls, isEmpty);
    await tester.enterText(field, 'see @');
    await tester.enterText(field, 'see @lib');
    await _wait(tester);
    expect(find.byType(SuggestionMenu), findsOneWidget);
    await tester.enterText(field, 'see @lib/a');
    await _wait(tester);
    expect(c.calls, hasLength(1));
    expect(c.calls.single.$1, LinkMethods.files);
    expect(c.calls.single.$2, {'project': 'p'});
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.sent, isNull);
    expect(c.drafts[c.selection]!.text, 'see \uFFFC ');
    expect(find.byType(ComposerTokenChip), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.sent!['text'], 'see @"lib/a file.dart"');
    expect(c.sent!['mentions'], ['lib/a file.dart']);
    expect(c.sent!['images'], isNull);
  });

  testWidgets(
    'inline skill suggestions insert editable text only and accept Escape',
    (tester) async {
      final c = await _render(tester, edit: 'original');
      final field = find.byKey(const ValueKey('edit-sent-text'));
      await tester.enterText(field, '/');
      await _wait(tester);
      final menu = tester.widget<SuggestionMenu>(find.byType(SuggestionMenu));
      expect(menu.matches.map((m) => m.suggestion.value), ['shared', 'here']);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(SuggestionMenu), findsNothing);
      await tester.enterText(field, '/he');
      await _wait(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, '/here ');
      expect(c.calls.single.$1, LinkMethods.extensions);
      expect(c.sent, isNull);
      await tester.enterText(field, '/not-published args');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(c.sent!['text'], '/not-published args');
    },
  );

  testWidgets('filtering files waits for a fresh confirmation', (tester) async {
    final c = await _render(tester);
    final field = find.byType(TextField).last;
    final input = tester.widget<TextField>(field).controller!;
    await tester.enterText(field, 'see @');
    await _wait(tester);
    expect(find.byType(SuggestionMenu), findsOneWidget);
    await tester.enterText(field, 'see @o');
    await tester.enterText(field, 'see @oth');
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.byType(SuggestionMenu), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _wait(tester);
    expect(c.sent, isNull);
    expect(input.text, 'see @oth');
    expect(find.byType(SuggestionMenu), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.sent, isNull);
    expect(input.text, 'see \uFFFC ');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.sent!['mentions'], ['other.dart']);
  });

  testWidgets('filtering a skill cannot resubmit an inline edit', (
    tester,
  ) async {
    final c = await _render(tester, edit: 'original');
    final field = find.byKey(const ValueKey('edit-sent-text'));
    await tester.enterText(field, '/');
    await _wait(tester);
    await tester.enterText(field, '/he');
    await tester.pump(const Duration(milliseconds: 10));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _wait(tester);
    expect(c.calls.single.$1, LinkMethods.extensions);
    expect(tester.widget<TextField>(field).controller!.text, '/he');
    expect(find.byType(SuggestionMenu), findsOneWidget);
    await tester.enterText(field, '/her');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _wait(tester);
    expect(find.byType(SuggestionMenu), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.sent!['text'], '/her');
  });

  testWidgets('no match releases Enter without replaying it', (tester) async {
    final c = await _render(tester);
    final field = find.byType(TextField).last;
    await tester.enterText(field, '/');
    await _wait(tester);
    await tester.enterText(field, '/unpublished');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _wait(tester);
    expect(c.sent, isNull);
    expect(find.byType(SuggestionMenu), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.sent!['text'], '/unpublished');
  });

  testWidgets('clearing only the IME range starts a lookup', (tester) async {
    final c = await _render(tester);
    await tester.showKeyboard(find.byType(TextField).last);
    const composing = TextEditingValue(
      text: '@lib',
      selection: TextSelection.collapsed(offset: 4),
      composing: TextRange(start: 1, end: 4),
    );
    tester.testTextInput.updateEditingValue(composing);
    await _wait(tester);
    expect(c.calls, isEmpty);
    tester.testTextInput.updateEditingValue(
      composing.copyWith(composing: TextRange.empty),
    );
    await _wait(tester);
    expect(c.calls.single.$1, LinkMethods.files);
    expect(find.byType(SuggestionMenu), findsOneWidget);
    expect(c.sent, isNull);
  });

  testWidgets('IME and stale results never open a menu', (tester) async {
    final c = await _render(tester);
    final field = find.byType(TextField).last;
    await tester.showKeyboard(field);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '@lib',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 1, end: 4),
      ),
    );
    await _wait(tester);
    expect(c.calls, isEmpty);
    final pending = c.files = Completer<Json>();
    await tester.enterText(field, '@l');
    await _wait(tester);
    expect(c.calls.single.$1, LinkMethods.files);
    await tester.enterText(field, 'manual');
    pending.complete({
      'paths': ['lib/file.dart'],
    });
    await _wait(tester);
    expect(find.byType(SuggestionMenu), findsNothing);
  });

  Future<void> pasteText(WidgetTester tester, String text) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('baocode/window');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'readPasteboardText' ? text : null,
    );
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': text} : null,
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.enterText(find.byType(TextField).last, 'see');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _wait(tester);
  }

  testWidgets(
    'only a matching copy from the remote editor becomes a code chip',
    (tester) async {
      final c = await _render(tester);
      final route = preview(tester.element(find.byType(Chat)), c, 'lib/a.dart');
      await tester.pumpAndSettle();
      final editor = tester.widget<IdeCodeEditor>(find.byType(IdeCodeEditor));
      const code = CodeReference(
        path: 'lib/a.dart',
        start: 2,
        end: 2,
        code: 'final n = 1;',
      );
      editor.controller.onCopy!(code.code, code.start, code.end);
      Navigator.pop(tester.element(find.byType(IdeCodeEditor)));
      await tester.pumpAndSettle();
      await route;
      await pasteText(tester, code.code);
      expect(find.byType(ComposerCodeChip), findsOneWidget);
      expect(c.calls.single.$1, LinkMethods.read);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(c.sent!['text'], 'see ${code.reference}${codeAppendix([code])}');
      expect(c.sent!['mentions'], isNull);
      expect(c.sent!['images'], isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('long clipboard text stays out of uploads and file mentions', (
    tester,
  ) async {
    final c = await _render(tester);
    final text = '@lib/not-a-mention.dart\n```\n${'line\n' * 22}';
    await pasteText(tester, text);
    expect(find.byType(ComposerPastedTextChip), findsOneWidget);
    expect(c.calls, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final ref = PastedText(number: 1, text: text);
    expect(c.sent!['text'], 'see ${ref.reference}${codeAppendix([ref])}');
    expect(c.sent!['mentions'], isNull);
    expect(c.sent!['images'], isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final edit in [false, true]) {
    testWidgets(
      'multi-root ${edit ? 'edit' : 'send'} preserves literal paths in appendices',
      (tester) async {
        const code = CodeReference(
          path: 'lib/example.dart',
          start: 1,
          end: 1,
          code: 'print("@lib/a.dart and @lib/./a.dart");',
        );
        const paste = PastedText(
          number: 1,
          text: '@"lib/a file.dart" @lib/a.dart',
        );
        final appendix = codeAppendix([code, paste]);
        final refs = '${code.reference} ${paste.reference}';
        final body = '@lib/a.dart @"lib/a file.dart" @lib/b.dart $refs';
        final c = await _render(tester, edit: edit ? body + appendix : null);
        if (!edit) {
          final draft = c.drafts[c.selection]!;
          draft.attachments.addAll([
            {'path': 'lib/a.dart'},
            {'path': 'lib/a file.dart'},
            {'path': 'lib/b.dart'},
            {'append': code},
            {'append': paste},
          ]);
          draft.text = ('\uFFFC ' * 5).trimRight();
          draft.restoreQueue(const []);
          await tester.pumpAndSettle();
          await tester.showKeyboard(find.byType(TextField).last);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final params = c.sent!;
        var expanded = params['text'] as String;
        // Reproduce Link's full-message substitution, not just the chip text.
        for (final path in (params['mentions'] as List).cast<String>()) {
          expect(path, startsWith('lib/'));
          final full = '/root/${path.substring(4).replaceAll('./', '')}';
          expanded = expanded.replaceAll(
            fileReferenceText(path),
            fileReferenceText(full),
          );
        }
        expect(
          expanded,
          '@/root/a.dart @"/root/a file.dart" @/root/b.dart $refs$appendix',
        );
      },
    );
  }

  testWidgets('inline edits restore only in-memory code and paste references', (
    tester,
  ) async {
    const code = CodeReference(
      path: 'lib/a.dart',
      start: 3,
      end: 3,
      code: '@lib/b.dart',
    );
    const paste = PastedText(number: 1, text: 'body');
    final text =
        '${code.reference} ${paste.reference}${codeAppendix([code, paste])}';
    final c = await _render(tester, edit: text);
    expect(find.byType(ComposerCodeChip), findsOneWidget);
    expect(find.byType(ComposerPastedTextChip), findsOneWidget);
    expect(c.calls, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.sent!['text'], text);
    expect(c.sent!['mentions'], isNull);
    expect(c.sent!['images'], isEmpty);
  });
}
