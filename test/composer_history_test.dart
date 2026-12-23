import 'dart:convert';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/composer/composer_embeds.dart';
import 'package:baocode/chat/composer/composer_files.dart';
import 'package:baocode/chat/panels/queue_panel.dart';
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
    queue(null);
  }

  ChatDraft get currentDraft => drafts[selection]!;
  Json? sent;
  String? clipboard;
  String? image;

  void queue(String? text) {
    update = LinkSessionUpdate.fromJson({
      'session': 's',
      if (text != null)
        'queued': [
          {
            'id': 'a',
            'item': {'t': 'user', 'text': text},
          },
          {
            'id': 'b',
            'item': {'t': 'user', 'text': 'next'},
          },
        ],
    });
  }

  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    if (method == LinkMethods.cancelQueued) return {'cancelled': true};
    if (method == LinkMethods.send) {
      sent = params;
      return {'session': session};
    }
    throw StateError(method);
  }
}

final _field = find.byType(TextField).last;

Future<_Remote> _show(WidgetTester tester, {String? queued}) async {
  final c = _Remote()..queue(queued);
  addTearDown(c.dispose);
  final messenger = tester.binding.defaultBinaryMessenger;
  const window = MethodChannel('baocode/window');
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  messenger.setMockMethodCallHandler(window, (call) async {
    if (call.method == 'readPasteboardImages' && c.image != null) {
      return [
        {'type': 'image/png', 'name': c.image, 'bytes': png},
      ];
    }
    if (call.method == 'readPasteboardText') return c.clipboard;
    return null;
  });
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async =>
        call.method == 'Clipboard.getData' ? {'text': c.clipboard} : null,
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(window, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
  await _render(tester, c);
  return c;
}

Future<void> _render(WidgetTester tester, _Remote c) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Chat(
          c,
          key: ValueKey(c.selection),
          usage: null,
          onCloseContext: () {},
          onProject: (_) {},
          onFiles: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.showKeyboard(_field);
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _shortcut(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  const paste = LogicalKeyboardKey.keyV;
  const undo = LogicalKeyboardKey.keyZ;
  const chip = '\uFFFC ';
  const selectChip = TextSelection(baseOffset: 0, extentOffset: 2);

  testWidgets(
    'Ctrl+Z and redo restore same-width clipboard replacements and branch',
    (tester) async {
      final c = await _show(tester);
      final input = tester.widget<TextField>(_field).controller!;
      c.image = 'A.png';
      await _shortcut(tester, paste);
      await tester.pump(const Duration(milliseconds: 600));
      expect(input.text, chip);
      input.selection = selectChip;
      c.image = 'B.png';
      await _shortcut(tester, paste);
      await tester.pump(const Duration(milliseconds: 600));
      expect(input.text, chip);
      expect(c.currentDraft.attachments.single['name'], 'B.png');
      await _shortcut(tester, undo);
      expect(c.currentDraft.text, chip);
      expect(c.currentDraft.attachments.single['name'], 'A.png');
      expect(
        tester.widget<ComposerImageChip>(find.byType(ComposerImageChip)).number,
        1,
      );
      await _shortcut(tester, undo, shift: true);
      expect(c.currentDraft.attachments.single['name'], 'B.png');
      await _shortcut(tester, undo);
      input.selection = selectChip;
      c.image = null;
      c.clipboard = 'draft\n' * 25;
      await _shortcut(tester, paste);
      await _shortcut(tester, undo, shift: true);
      expect(
        c.currentDraft.attachments.single['append'],
        PastedText(number: 1, text: c.clipboard!),
      );
      await _shortcut(tester, undo);
      expect(c.currentDraft.attachments.single['name'], 'A.png');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect((c.sent!['images'] as List).single['name'], 'A.png');
      await _shortcut(tester, undo);
      expect(input.text, isEmpty);
      expect(c.currentDraft.attachments, isEmpty);
    },
    variant: windows,
  );

  testWidgets('IME commits one undo step and histories never cross drafts', (
    tester,
  ) async {
    final c = await _show(tester);
    c.clipboard = 'source' * 200;
    await _shortcut(tester, paste);
    for (final word in ['x', 'xi', '西']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '$chip$word',
          selection: TextSelection.collapsed(offset: 2 + word.length),
          composing: word == '西'
              ? TextRange.empty
              : TextRange(start: 2, end: 2 + word.length),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
    }
    await _shortcut(tester, undo);
    expect(c.currentDraft.text, chip);
    await _shortcut(tester, undo, shift: true);
    expect(c.currentDraft.text, '$chip西');
    c.session = 'other';
    await _render(tester, c);
    await _shortcut(tester, undo);
    expect(c.currentDraft.text, isEmpty);
    expect(c.currentDraft.attachments, isEmpty);
    c.session = 's';
    await _render(tester, c);
    expect(c.currentDraft.text, '$chip西');
    expect(
      c.currentDraft.attachments.single['append'],
      PastedText(number: 1, text: c.clipboard!),
    );
  }, variant: windows);

  testWidgets('old duplicate labels retain both versions in body order', (
    tester,
  ) async {
    const first = PastedText(number: 1, text: 'first');
    const last = PastedText(number: 1, text: 'last');
    const a = CodeReference(path: 'a.dart', start: 1, end: 1, code: 'one');
    const b = CodeReference(path: 'a.dart', start: 1, end: 1, code: 'two ```');
    const refs = [first, a, last, b];
    final c = await _show(
      tester,
      queued: '${refs.map((r) => r.reference).join(' ')}${codeAppendix(refs)}',
    );
    tester.widget<QueuePanel>(find.byType(QueuePanel)).onEdit('a');
    await tester.pumpAndSettle();
    expect(c.currentDraft.attachments.map((e) => e['append']), [
      first,
      a,
      last.numbered(2),
      b,
    ]);
  }, variant: windows);

  testWidgets(
    'queue merge renumbers only chips and survives resend and another edit',
    (tester) async {
      const old = PastedText(number: 1, text: 'queued [Pasted text #1]');
      const code = CodeReference(
        path: 'lib/a.dart',
        start: 2,
        end: 2,
        code: '@not/a.dart [Pasted text #1] [Image #8] ```',
      );
      final text =
          '${code.reference} ${old.reference} @src/b.dart${codeAppendix([old, code])}';
      final c = await _show(tester, queued: text);
      final draft = PastedText(number: 1, text: 'draft' * 220);
      c.clipboard = draft.text;
      await _shortcut(tester, paste);
      Future<void> edit() async {
        tester.widget<QueuePanel>(find.byType(QueuePanel)).onEdit('a');
        await tester.pumpAndSettle();
      }

      await edit();
      final merged = [draft, code, old.numbered(2)];
      void check() {
        expect(c.currentDraft.text, '${chip * 3}\uFFFC');
        expect(
          c.currentDraft.attachments.map((e) => e['append']).nonNulls,
          merged,
        );
        expect(c.currentDraft.attachments.last['path'], 'src/b.dart');
        expect(c.currentDraft.beforeIds, ['b']);
      }

      check();
      await _shortcut(tester, undo);
      expect(c.currentDraft.text, chip);
      expect(c.currentDraft.beforeIds, isEmpty);
      await _shortcut(tester, undo, shift: true);
      check();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final sent = c.sent!['text'] as String;
      expect(
        sent,
        '${merged.map((r) => r.reference).join(' ')} @src/b.dart${codeAppendix(merged)}',
      );
      c.queue(sent);
      await _render(tester, c);
      await edit();
      check();
    },
    variant: windows,
  );
}
