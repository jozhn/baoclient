import 'dart:convert';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/chat_word_wrap.dart';
import 'package:baocode/chat/widgets/assistant_text.dart';
import 'package:baocode/chat/widgets/image_thumbnails.dart';
import 'package:baocode/chat/widgets/markdown_view.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/theme/workbench_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _GroupController extends Controller {
  _GroupController(this.historyPage)
    : super(LinkStore(File('unused'), LinkIdentity.generate()));
  final List<Json> historyPage;
  final photos = <Json>[];

  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    if (method == LinkMethods.openGroup) return {'messages': historyPage};
    if (method == LinkMethods.groupImage) {
      photos.add(params);
      if (params['image'] == 'missing.png') throw StateError('picture gone');
      return {
        'type': 'image/png',
        'data': base64Encode(File('assets/app_icon.png').readAsBytesSync()),
      };
    }
    return {};
  }
}

Future<_GroupController> _showGroup(
  WidgetTester tester,
  List<Json> messages,
) async {
  final c = _GroupController(messages)..store.language = 'en';
  addTearDown(c.dispose);
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.runAsync(WorkbenchThemeService.instance.initialize);
  await tester.pumpWidget(BaoApp(c, discover: false));
  c.device = c.store.key.id;
  c.online = true;
  c.state = LinkState.fromJson({
    'projects': [
      {'id': 'p', 'name': 'Project'},
    ],
    'sessions': [
      {'id': 's', 'project': 'p', 'title': 'Linked chat', 'updated': 100},
    ],
    'bots': [
      {'id': 'b', 'name': 'Robin'},
    ],
    'groups': [
      {
        'id': 'g',
        'name': 'Team',
        'members': ['b'],
        'typing': ['b'],
      },
    ],
  });
  await c.openGroup('g');
  await tester.pumpAndSettle();
  return c;
}

void main() {
  for (final (name, markdown) in [
    ('code', '```text\nselectable sample\n```'),
    (
      'table',
      '| Header | Other |\n| --- | --- |\n| selectable sample | data |',
    ),
  ]) {
    testWidgets('group $name merges word wrap with selection actions', (
      tester,
    ) async {
      addTearDown(ChatWordWrap.reset);
      await _showGroup(tester, [
        {'seq': 1, 'from': 'b', 'text': '<bot_say>$markdown</bot_say>'},
      ]);
      ChatWordWrap.set(true);
      await tester.pumpAndSettle();
      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText() == 'selectable sample',
        ),
      );
      final word = paragraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 10),
          )
          .first
          .toRect();
      await tester.dragFrom(
        paragraph.localToGlobal(word.centerLeft + const Offset(1, 0)),
        Offset(word.width - 2, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.tapAt(
        paragraph.localToGlobal(word.center),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      for (final label in ['Copy', 'Select all', 'Quote', 'Word Wrap']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('Word Wrap'));
      await tester.pumpAndSettle();
      expect(ChatWordWrap.on.value, isFalse);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('private bot typing follows desktop state and clears on idle', (
    tester,
  ) async {
    final c = await _showGroup(tester, []);
    void status(String value) {
      c.state = LinkState.fromJson({
        'bots': [
          {'id': 'b', 'name': 'Robin', 'session': 'private', 'status': value},
        ],
      });
      c.notifyListeners();
    }

    await c.open('private', null, botId: 'b');
    status('typing');
    await tester.pumpAndSettle();
    expect(find.textContaining('Robin is typing'), findsOneWidget);
    status('idle');
    await tester.pumpAndSettle();
    expect(find.textContaining('Robin is typing'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'group bot parts, references and notices use their persisted roles',
    (tester) async {
      final c = await _showGroup(tester, [
        {'seq': 2, 'from': linkGroupApp, 'text': 'Robin joined'},
        {'seq': 3, 'from': linkGroupUser, 'text': 'My **question**', 'ref': 1},
        {
          'seq': 4,
          'from': 'b',
          'text':
              '<bot_narrate>*waves*</bot_narrate>'
              '<bot_say ref="3">[laughs] **Answer**</bot_say>'
              '<bot_show_chat>s</bot_show_chat><bot_next>private handoff</bot_next>',
        },
      ]);
      expect(find.text('Robin joined'), findsOneWidget);
      expect(find.text('↪ #1'), findsOneWidget);
      expect(find.text('↪ My **question**'), findsOneWidget);
      expect(
        find.textContaining('private handoff', findRichText: true),
        findsNothing,
      );
      expect(
        tester
            .widgetList<AssistantText>(find.byType(AssistantText))
            .map((w) => w.text),
        unorderedEquals(['My **question**', '**Answer**']),
      );
      expect(
        find.ancestor(
          of: find.byType(MarkdownView),
          matching: find.byType(SelectionArea),
        ),
        findsWidgets,
      );
      expect(find.textContaining('Robin is typing'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey(4)),
          matching: find.text('Linked chat'),
        ),
        findsOneWidget,
      );
      final reply = find.descendant(
        of: find.byKey(const ValueKey(4)),
        matching: find.byIcon(Codicons.reply),
      );
      await tester.tap(reply);
      await tester.pumpAndSettle();
      expect(find.text('↪ **Answer**'), findsOneWidget);
      c.messages[5] = LinkGroupMessage.fromJson({
        'seq': 5,
        'from': 'b',
        'text': 'New message',
      });
      c.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('New message', findRichText: true), findsOneWidget);
      expect(find.text('↪ **Answer**'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'group metadata and unfinished bot tags stay hidden while user input stays literal',
    (tester) async {
      await _showGroup(tester, [
        {'seq': 1, 'from': 'b', 'text': '<bot_say>unfinished'},
        {'seq': 2, 'from': 'b', 'text': '<bot_next>handoff</bot_next>'},
        {'seq': 3, 'from': linkGroupUser, 'text': '<bot_say>example'},
      ]);
      expect(find.byKey(const ValueKey(1)), findsNothing);
      expect(find.byKey(const ValueKey(2)), findsNothing);
      expect(
        tester.widget<AssistantText>(find.byType(AssistantText)).text,
        '<bot_say>example',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'group photos share a gallery, tolerate a missing file and use only Link',
    (tester) async {
      final c = await _showGroup(tester, [
        {
          'seq': 1,
          'from': linkGroupUser,
          'text': '[Sticker: hi]',
          'images': ['a.png'],
        },
        {
          'seq': 2,
          'from': 'b',
          'images': ['b.png', 'missing.png', 'c.png'],
          'text': '<bot_say ref="1">![remote](https://example.invalid/p.png)</bot_say>',
        },
        {'seq': 3, 'from': linkGroupUser, 'ref': 2, 'text': 'Thanks'},
      ]);
      expect(find.text('↪ Sticker'), findsOneWidget);
      expect(find.byType(ImageThumbnails), findsNWidgets(3));
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
      expect(
        tester
            .widgetList<Image>(find.byType(Image))
            .where((image) => image.image is NetworkImage),
        isEmpty,
      );
      final tiles = find.descendant(
        of: find.byKey(const ValueKey(2)),
        matching: find.byType(ImageThumbnails),
      );
      await tester.tap(tiles.first, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      c.notifyListeners();
      await tester.pumpAndSettle();
      expect(
        c.photos,
        unorderedEquals([
          for (final name in ['a.png', 'b.png', 'missing.png', 'c.png'])
            {'group': 'g', 'image': name},
        ]),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
