import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/composer/composer_embeds.dart';
import 'package:baocode/chat/composer/file_drop.dart';
import 'package:baocode/chat/widgets/user_message_bubble.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Uploads implements LinkPeer {
  final uploads = <Json>[];
  Completer<void>? hold, pauseAfterFirstChunk;
  int attempts = 0, chunks = 0;
  bool legacy = false, aborted = false;

  @override
  Future<Object?> callWithPieces(
    String method,
    Json params,
    int size,
    Stream<Uint8List> pieces, {
    Duration timeout = const Duration(seconds: 30),
    Duration idle = const Duration(seconds: 30),
  }) async {
    expectSync(method, LinkMethods.uploadPieces);
    attempts++;
    if (legacy) {
      await hold?.future;
      throw const LinkRemoteException('unknown', 'Old host');
    }
    final bytes = <int>[];
    try {
      await for (final chunk in pieces) {
        bytes.addAll(chunk);
        if (++chunks == 1) await pauseAfterFirstChunk?.future;
      }
    } catch (_) {
      aborted = true;
      rethrow;
    }
    expectSync(bytes, hasLength(size));
    uploads.add({...params, 'bytes': bytes});
    await hold?.future;
    return {'path': '/remote/${params['name']}'};
  }

  @override
  Future<Object?> call(
    String method, [
    Json params = const {},
    Duration timeout = const Duration(seconds: 30),
  ]) async {
    expectSync(method, LinkMethods.upload);
    uploads.add(params);
    return {'path': '/remote/${params['name']}'};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends Controller {
  _Client() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    device = 'desktop';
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
  @override
  final _Uploads peer = _Uploads();
  Json? sent;
  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    if (method == LinkMethods.files) {
      return {
        'paths': ['report.md'],
      };
    }
    if (method == LinkMethods.folder) {
      return {
        'folders': [],
        'files': ['report.md'],
      };
    }
    if (method == LinkMethods.rewindPlan) return {'files': []};
    if (method == LinkMethods.send || method == LinkMethods.edit) {
      sent = params;
      return {'session': session};
    }
    throw StateError(method);
  }
}

Future<_Client> _render(
  WidgetTester tester, {
  bool panel = false,
  bool group = false,
}) async {
  final c = _Client();
  if (group) c.group = 'g';
  addTearDown(c.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Row(
          children: [
            Expanded(
              child: Chat(
                c,
                usage: null,
                onCloseContext: () {},
                onProject: (_) {},
                onFiles: () {},
              ),
            ),
            if (panel)
              SizedBox(
                width: 285,
                child: RemotePanel(c, changes: false, onClose: () {}),
              ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
  expect(
    done(),
    isTrue,
    reason: notices.notifications.map((n) => n.message).join('; '),
  );
}

List<Json> _files() {
  final dir = Directory.systemTemp.createTempSync('bao-drop-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return [
    for (final name in ['报告 1.txt', 'two.csv'])
      {
        'path': (File('${dir.path}/$name')..writeAsStringSync(name)).path,
        'directory': false,
      },
  ];
}

Future<void> _paste(
  WidgetTester tester,
  List<Json> files, {
  Json? Function(String path)? readImage,
  bool waitForConfirmation = true,
}) async {
  const window = MethodChannel('baocode/window');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(window, (call) async {
    if (call.method == 'readPasteboardFiles') return files;
    if (call.method == 'readImageFile') {
      return readImage!(call.arguments as String);
    }
    expect(call.method, isNot('readPasteboardImages'));
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(window, null));
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  if (!waitForConfirmation) return;
  await _until(tester, () => find.text('上传').evaluate().isNotEmpty);
  await tester.pumpAndSettle();
}

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  testWidgets(
    'file paste confirms once and keeps mixed attachments in order at the selection',
    (tester) async {
      final c = await _render(tester);
      final field = find.byType(TextField).last;
      await tester.enterText(field, 'aXXb');
      final input = tester.widget<TextField>(field).controller!;
      input.selection = const TextSelection(baseOffset: 1, extentOffset: 3);
      final files = _files()
        ..insert(1, {'path': File('assets/app_icon.png').absolute.path});
      await _paste(tester, files);
      expect(c.peer.uploads, isEmpty);
      await tester.tap(find.text('上传'));
      await _until(
        tester,
        () => c.drafts[c.selection]!.attachments.length == 3,
      );
      await tester.pumpAndSettle();
      expect(input.text, 'a \uFFFC \uFFFC \uFFFC b');
      expect(input.selection.extentOffset, input.text.length - 1);
      expect(find.byType(ComposerTokenChip), findsNWidgets(2));
      expect(
        tester.widget<ComposerImageChip>(find.byType(ComposerImageChip)).number,
        1,
      );
      expect(c.peer.uploads, [
        for (final name in ['报告 1.txt', 'two.csv'])
          {'project': 'p', 'name': name, 'bytes': utf8.encode(name)},
      ]);
      expect(c.sent, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(c.sent!['text'], 'a @"/remote/报告 1.txt" @/remote/two.csv b');
      expect(c.sent!['mentions'], ['/remote/报告 1.txt', '/remote/two.csv']);
      expect(c.sent!['images'], hasLength(1));
      expect(c.drafts[c.selection]!.attachments, isEmpty);
    },
    variant: windows,
  );

  testWidgets(
    'upload completion inserts at the new caret without replacing selected chips or text',
    (tester) async {
      final c = await _render(tester);
      final field = find.byType(TextField).last;
      await tester.enterText(field, 'a');
      final input = tester.widget<TextField>(field).controller!;
      final draft = c.drafts[c.selection]!;
      await _paste(tester, [
        {'path': File('assets/app_icon.png').absolute.path},
      ], waitForConfirmation: false);
      await _until(tester, () => draft.attachments.isNotEmpty);
      final image = draft.attachments.single;
      final hold = c.peer.hold = Completer<void>();
      final files = _files();
      await _paste(tester, [files.last]);
      expect(c.peer.attempts, 0);
      await tester.tap(find.text('上传'));
      await _until(tester, () => c.peer.uploads.isNotEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      final position = tester.getCenter(field);
      final args = {'x': position.dx, 'y': position.dy, 'files': files};
      for (final method in ['dragUpdate', 'drop']) {
        expect(await FileDrops.handle(MethodCall(method, args)), isFalse);
      }
      final changed = '${input.text}new';
      input.value = TextEditingValue(
        text: changed,
        selection: TextSelection(baseOffset: 0, extentOffset: changed.length),
      );
      hold.complete();
      await _until(tester, () => draft.attachments.length == 2);
      await tester.pumpAndSettle();
      expect(input.text, '$changed \uFFFC ');
      expect(draft.attachments.first, same(image));
      expect(draft.attachments.last['path'], '/remote/two.csv');
      expect(c.peer.attempts, 1);
    },
    variant: windows,
  );

  testWidgets(
    'group paste converts selected BMP and TIFF files in order without uploading',
    (tester) async {
      final c = await _render(tester, group: true);
      await tester.enterText(find.byType(TextField).last, 'draft');
      final dir = File(_files().first['path'] as String).parent;
      final selected = [
        for (final ext in ['BMP', 'tiff'])
          File('${dir.path}/photo.$ext')..writeAsStringSync('fixture'),
      ];
      final reads = <String>[];
      final png = File('assets/app_icon.png').readAsBytesSync();
      await _paste(
        tester,
        [
          for (final file in selected) {'path': file.path},
        ],
        readImage: (path) {
          reads.add(path);
          return {'type': 'image/png', 'bytes': png};
        },
        waitForConfirmation: false,
      );
      final draft = c.drafts[c.selection]!;
      await _until(tester, () => draft.attachments.length == 2);
      await tester.pumpAndSettle();
      expect(reads, selected.map((file) => file.path));
      expect(draft.attachments.map((e) => e['name']), [
        'photo.BMP',
        'photo.tiff',
      ]);
      expect(
        draft.attachments.map((e) => e['type']),
        everyElement('image/png'),
      );
      expect(c.peer.attempts, 0);
      expect(find.text('上传'), findsNothing);
    },
    variant: windows,
  );

  testWidgets(
    'oversized converted images never enter the draft or upload fallback',
    (tester) async {
      final c = await _render(tester);
      await tester.enterText(find.byType(TextField).last, 'draft');
      final dir = File(_files().first['path'] as String).parent;
      final file = File('${dir.path}/image.bmp')..writeAsStringSync('fixture');
      await _paste(
        tester,
        [
          {'path': file.path},
        ],
        readImage: (_) => {
          'type': 'image/png',
          'bytes': Uint8List(LinkLimits.image + 1),
        },
        waitForConfirmation: false,
      );
      await _until(
        tester,
        () => notices.notifications.any((n) => n.message.contains('8 MB')),
      );
      notices.close(
        notices.notifications.firstWhere((n) => n.message.contains('8 MB')),
      );
      expect(find.text('上传'), findsNothing);
      expect(c.drafts[c.selection]!.attachments, isEmpty);
      expect(c.peer.attempts, 0);
    },
    variant: windows,
  );

  testWidgets(
    'native drops use the pointer, respect cancellation and never upload outside the composer',
    (tester) async {
      final c = await _render(tester);
      final files = _files();
      final field = find.byType(TextField).last;
      await tester.enterText(field, 'draft');
      final input = tester.widget<TextField>(field).controller!;
      final position = tester.getTopLeft(field) + const Offset(1, 8);
      final args = {
        'x': position.dx,
        'y': position.dy,
        'files': [files.first],
      };
      expect(
        await FileDrops.handle(
          MethodCall('drop', {'x': 1, 'y': 1, 'files': files}),
        ),
        isFalse,
      );
      expect(await FileDrops.handle(MethodCall('dragUpdate', args)), isTrue);
      await tester.pump();
      await FileDrops.handle(const MethodCall('dragExit'));
      expect(input.text, 'draft');
      expect(await FileDrops.handle(MethodCall('drop', args)), isTrue);
      expect(await FileDrops.handle(MethodCall('drop', args)), isFalse);
      await _until(tester, () => find.text('取消').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(c.peer.uploads, isEmpty);
      expect(input.text, 'draft');
      c.peer.legacy = true;
      await FileDrops.handle(MethodCall('drop', args));
      await _until(tester, () => find.text('上传').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('上传'));
      await _until(tester, () => c.peer.uploads.isNotEmpty);
      await tester.pumpAndSettle();
      expect(input.text, '\uFFFC draft');
      expect(
        base64Decode(c.peer.uploads.single['data']),
        utf8.encode('报告 1.txt'),
      );
      expect(c.sent, isNull);
    },
    variant: windows,
  );

  testWidgets(
    'editing a sent message accepts file paste without touching the draft',
    (tester) async {
      final c = await _render(tester);
      c.items = [
        {'t': 'user', 'text': 'original @"/remote/existing note.txt"'},
      ];
      c.notifyListeners();
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getRect(find.byType(UserMessageBubble)).centerRight -
            const Offset(35, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byType(InlineMessageEditor), findsOneWidget);
      await _paste(tester, [_files().last]);
      await tester.tap(find.text('上传'));
      await _until(
        tester,
        () =>
            find
                .descendant(
                  of: find.byType(InlineMessageEditor),
                  matching: find.byType(ComposerTokenChip),
                )
                .evaluate()
                .length ==
            2,
      );
      await tester.pumpAndSettle();
      expect(c.drafts[c.selection]!.attachments, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        c.sent!['text'],
        'original @"/remote/existing note.txt" @/remote/two.csv',
      );
      expect(c.sent!['mentions'], [
        '/remote/existing note.txt',
        '/remote/two.csv',
      ]);
    },
    variant: windows,
  );

  for (final closeEditor in [false, true]) {
    testWidgets(
      '${closeEditor ? 'closing the editor' : 'switching session'} aborts the active stream before its next chunk',
      (tester) async {
        final c = await _render(tester);
        if (closeEditor) {
          await tester.tapAt(
            tester.getRect(find.byType(UserMessageBubble)).centerRight -
                const Offset(35, 0),
          );
          await tester.pumpAndSettle();
          expect(find.byType(InlineMessageEditor), findsOneWidget);
        } else {
          await tester.enterText(find.byType(TextField).last, 'unchanged');
        }
        final files = _files();
        File(files.first['path'] as String)
            .writeAsBytesSync(Uint8List(512 * 1024));
        final pause = c.peer.pauseAfterFirstChunk = Completer<void>();
        await _paste(tester, files);
        expect(c.peer.attempts, 0);
        await tester.tap(find.text('上传'));
        await _until(tester, () => c.peer.chunks == 1);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        if (closeEditor) {
          tester
              .widget<InlineMessageEditor>(find.byType(InlineMessageEditor))
              .close();
          await tester.pumpAndSettle();
          expect(find.byType(InlineMessageEditor), findsNothing);
        } else {
          c.session = 'new';
        }
        pause.complete();
        await _until(tester, () => c.peer.aborted);
        expect(c.peer.chunks, 1);
        expect(c.peer.attempts, 1);
        expect(c.peer.uploads, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: windows,
    );
  }

  testWidgets(
    'a session change prevents a delayed old-host fallback and rejects stale drops',
    (tester) async {
      final c = await _render(tester);
      final field = find.byType(TextField).last;
      await tester.enterText(field, 'draft');
      final files = _files();
      c.peer.legacy = true;
      final hold = c.peer.hold = Completer<void>();
      await _paste(tester, files);
      await tester.tap(find.text('上传'));
      await _until(tester, () => c.peer.attempts == 1);
      c.session = 'next';
      hold.complete();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      final position = tester.getCenter(field);
      final args = {'x': position.dx, 'y': position.dy, 'files': files};
      for (final method in ['dragUpdate', 'drop']) {
        expect(await FileDrops.handle(MethodCall(method, args)), isFalse);
      }
      expect(c.peer.uploads, isEmpty);
      expect(c.peer.attempts, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: windows,
  );

  testWidgets('a session change cancels the rest of an upload batch', (
    tester,
  ) async {
    final c = await _render(tester);
    final field = find.byType(TextField).last;
    await tester.enterText(field, 'keep');
    final hold = c.peer.hold = Completer<void>();
    await _paste(tester, _files());
    await tester.tap(find.text('上传'));
    await _until(tester, () => c.peer.uploads.isNotEmpty);
    final original = c.drafts[c.selection]!;
    c.session = 'next';
    hold.complete();
    await tester.pump();
    expect(c.peer.uploads, hasLength(1));
    expect(original.attachments, isEmpty);
    expect(original.text, 'keep');
    expect(c.sent, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: windows);

  testWidgets(
    'a project tree drag inserts a remote reference without any upload',
    (tester) async {
      final c = await _render(tester, panel: true);
      final field = find.byType(TextField).last;
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('report.md'))),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(-36, 0));
      await tester.pump();
      await drag.moveTo(tester.getCenter(field));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.byType(ComposerTokenChip), findsOneWidget);
      expect(c.peer.uploads, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(c.sent!['mentions'], ['report.md']);
      expect(c.sent!['text'], '@report.md');
    },
    variant: windows,
  );
}
