import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as img;

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/side_panel/file_link.dart' show FileLineRange;
import 'package:baocode/ide/ide_code_diff.dart';
import 'package:baocode/ide/ide_code_editor.dart';
import 'package:baocode/ide/ide_menu.dart';
import 'package:baocode/ide/markdown/markdown_preview.dart';
import 'package:baocode/theme/ui_zoom.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/codicons.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _DownloadPeer implements LinkPeer {
  Json? saved;
  int size = 6;
  @override
  Future<Object?> fetch(
    String method, [
    Map<String, Object?> params = const {},
    Duration timeout = const Duration(seconds: 30),
    Duration idle = const Duration(seconds: 30),
  ]) async {
    expect(method, LinkMethods.download);
    saved = params;
    return LinkPieces(
      size,
      Stream.fromIterable([
        Uint8List.fromList([0, 1]),
        Uint8List.fromList([2, 3, 4, 255]),
      ]),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Files extends Controller {
  @override
  final _DownloadPeer peer = _DownloadPeer();
  _Files() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    device = 'desktop';
    online = true;
    project = 'p';
    session = 's';
    state = LinkState.fromJson({
      'projects': [
        {'name': 'demo', 'id': 'p', 'path': '/demo'},
      ],
    });
    update = LinkSessionUpdate.fromJson({
      'session': 's',
      'changes': [
        {'path': 'lib/app.dart', 'added': 2, 'removed': 1},
      ],
    });
  }
  final requests = <(String, Json)>[];
  String markdown =
      '# Title\n\nA **bold** line.\n\n| A | B |\n|---|---|\n| 1 | 2 |';
  bool truncated = false;
  bool oldHost = false;
  bool indexFails = false;
  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    requests.add((method, params));
    return switch (method) {
      LinkMethods.files when indexFails => throw const LinkRemoteException(
        'failed',
        'Index unavailable',
      ),
      LinkMethods.files => {
        'paths': ['lib/app.dart', 'README.md', '.gitignore'],
        'changes': {'lib/app.dart': 'modified'},
        if (truncated) 'truncated': true,
      },
      LinkMethods.folder when oldHost => throw const LinkRemoteException(
        'unknown',
        'Unsupported',
      ),
      LinkMethods.folder => switch (params['path']) {
        '' => {
          'folders': ['lib', 'build'],
          'files': ['.gitignore', 'README.md'],
        },
        'lib' => {
          'folders': [],
          'files': ['app.dart', 'local.log'],
        },
        'build' => {
          'folders': ['Release'],
          'files': ['output.log'],
        },
        'build/Release' => {
          'folders': [],
          'files': ['Demo.exe', 'app.ico'],
        },
        _ => {'folders': [], 'files': []},
      },
      LinkMethods.download when params['path'] == 'build/Release/app.ico' => {
        'data': base64Encode(img.encodeIco(img.Image(width: 16, height: 16))),
      },
      LinkMethods.read when params['path'] == 'build/Release/Demo.exe' => {
        'binary': true,
      },
      LinkMethods.image => {
        'data': base64Encode(img.encodePng(img.Image(width: 12, height: 10))),
      },
      LinkMethods.read when isMarkdownPath(params['path'] as String) => {
        'text': markdown,
        if (params['path'] == 'README.md') 'original': '# Old',
      },
      LinkMethods.read => {'original': 'class Old {}', 'text': 'class Demo {}'},
      _ => {},
    };
  }
}

void main() {
  Future<void> showTree(
    WidgetTester tester,
    _Files c, {
    String? initialFile,
    FileLineRange? range,
    bool changes = false,
  }) async {
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: RemotePanel(
            c,
            initialFile: initialFile,
            initialRange: range,
            changes: changes,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('opening a file from chat reveals its source column', (
    tester,
  ) async {
    await showTree(
      tester,
      _Files(),
      initialFile: 'lib/app.dart',
      range: const FileLineRange(1, 1, 7),
    );
    final editor = tester.widget<IdeCodeEditor>(find.byType(IdeCodeEditor));
    expect(editor.controller.value.selection.baseOffset, 6);
    expect(find.text('预览'), findsNothing);
    expect(find.text('源码'), findsNothing);
  });

  testWidgets(
    'Markdown preview and source share the read-only document and line target',
    (tester) async {
      final c = _Files();
      await showTree(
        tester,
        c,
        initialFile: 'docs/report.MARKDOWN',
        range: const FileLineRange(3, 4, 3),
      );
      final rendered = tester.widget<IdeMarkdownPreview>(
        find.byType(IdeMarkdownPreview),
      );
      expect(rendered.readOnly, isTrue);
      expect(rendered.model.text, c.markdown);
      expect(rendered.initialRange, (3, 4));
      expect(find.byType(IdeCodeEditor), findsNothing);
      await tester.tap(find.text('源码'));
      await tester.pumpAndSettle();
      final editor = tester.widget<IdeCodeEditor>(find.byType(IdeCodeEditor));
      expect(editor.readOnly, isTrue);
      expect(editor.controller.document, same(rendered.model));
      expect(
        editor.controller.value.selection.baseOffset,
        c.markdown.indexOf('**bold'),
      );
      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      expect(find.byType(IdeMarkdownPreview), findsOneWidget);
      expect(c.requests.where((r) => r.$1 == LinkMethods.read), hasLength(1));
      c.markdown = '# Updated';
      await tester.tap(find.byIcon(Codicons.refresh).last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IdeMarkdownPreview>(find.byType(IdeMarkdownPreview))
            .model
            .text,
        c.markdown,
      );
    },
  );

  testWidgets(
    'Markdown changes can preview the updated file and return to the diff',
    (tester) async {
      final c = _Files();
      await showTree(tester, c);
      final result = preview(
        tester.element(find.byType(RemotePanel)),
        c,
        'README.md',
        diff: true,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<IdeCodeDiff>(find.byType(IdeCodeDiff)).original,
        '# Old',
      );
      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IdeMarkdownPreview>(find.byType(IdeMarkdownPreview))
            .model
            .text,
        c.markdown,
      );
      await tester.tap(find.text('变更').last);
      await tester.pumpAndSettle();
      expect(find.byType(IdeCodeDiff), findsOneWidget);
      await tester.tap(find.byIcon(Codicons.diff));
      await tester.pumpAndSettle();
      expect(find.byType(IdeCodeEditor), findsOneWidget);
      expect(c.requests.where((r) => r.$1 == LinkMethods.read), hasLength(1));
      Navigator.pop(tester.element(find.byType(IdeCodeEditor)));
      await tester.pumpAndSettle();
      await result;
    },
  );

  for (final root in ['/demo', r'D:\demo']) {
    testWidgets('Markdown links and images stay in the remote project $root', (
      tester,
    ) async {
      final c = _Files()
        ..state = LinkState.fromJson({
          'projects': [
            {'name': 'demo', 'id': 'p', 'path': root},
          ],
        })
        ..markdown = '''
![relative](media/plot%201.png)

![outside](../../secret.png)

![web](https://example.org/image.png)

![local](file:///demo/private.png)

[code](../lib/app.dart#L1C7)
''';
      await showTree(tester, c, initialFile: 'docs/report.md');
      final md = tester.widget<IdeMarkdownPreview>(
        find.byType(IdeMarkdownPreview),
      );
      expect(
        c.requests.where((r) => r.$1 == LinkMethods.image).map((r) => r.$2),
        [
          {'project': 'p', 'path': 'docs/media/plot 1.png'},
        ],
      );
      expect(
        find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage),
        findsOneWidget,
      );
      final host = md.pathContext!;
      expect(md.path, host.join(root, 'docs', 'report.md'));
      md.onOpenFile!(host.join(host.dirname(root), 'other.txt'), null);
      expect(c.requests.where((r) => r.$1 == LinkMethods.read), hasLength(1));
      final link = resolveMarkdownLink(
        '../lib/app.dart#L1C7',
        md.path,
        host,
      ) as MarkdownFileLink;
      md.onOpenFile!(link.path, link.fragment);
      await tester.pumpAndSettle();
      final editor = tester.widget<IdeCodeEditor>(find.byType(IdeCodeEditor));
      expect(editor.path, 'lib/app.dart');
      expect(editor.controller.value.selection.baseOffset, 6);
      expect(c.requests.last.$2, {'project': 'p', 'path': 'lib/app.dart'});
      Navigator.pop(tester.element(find.byType(IdeCodeEditor)));
      await tester.pumpAndSettle();
      c.session = 'other';
      await expectLater(
        md.readBytes(host.join(root, 'stale.png')),
        throwsFormatException,
      );
      expect(c.requests.where((r) => r.$1 == LinkMethods.image), hasLength(1));
    });
  }

  testWidgets('an edit tool opens the changed file at the requested line', (
    tester,
  ) async {
    await showTree(
      tester,
      _Files(),
      initialFile: 'lib/app.dart',
      range: const FileLineRange(1),
      changes: true,
    );
    expect(tester.widget<IdeCodeDiff>(find.byType(IdeCodeDiff)).line, 1);
  });

  Finder dimmed(String path) => find.descendant(
    of: find.byKey(ValueKey(path)),
    matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.55),
  );

  testWidgets('dropdown touches the trigger edge under UI zoom', (
    tester,
  ) async {
    for (final scale in [0.9, 1.1, 1.5]) {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) => UiZoom(scale: scale, child: child),
          home: Scaffold(
            body: Center(
              child: IdeMenuButton(
                icon: Icons.more_horiz,
                tooltip: 'More',
                entries: () => const [IdeMenuAction('Open')],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final trigger = find.byType(IdeMenuButton);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      final panel = find
          .ancestor(
            of: find.text('Open', findRichText: true),
            matching: find.byType(ClipRRect),
          )
          .first;
      final top = tester.getTopLeft(panel);
      final bottom = tester.getBottomLeft(trigger);
      expect(top.dy, closeTo(bottom.dy + scale, 0.1)); // One-pixel menu border.
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('disk entries augment the index lazily and remain searchable', (
    tester,
  ) async {
    final c = _Files();
    await showTree(tester, c);
    expect(c.requests.map((r) => r.$1), [
      LinkMethods.files,
      LinkMethods.folder,
    ]);
    expect(dimmed('build'), findsOneWidget);
    expect(dimmed('lib'), findsNothing);
    expect(find.text('README.md'), findsOneWidget);
    expect(find.text('output.log'), findsNothing);
    await tester.tap(find.text('build'));
    await tester.pumpAndSettle();
    expect(c.requests.last.$2, {'project': 'p', 'path': 'build'});
    expect(dimmed('build/output.log'), findsOneWidget);
    await tester.tap(find.text('output.log'));
    await tester.pumpAndSettle();
    expect(c.requests.last.$2['path'], 'build/output.log');
    expect(find.byType(IdeCodeEditor), findsOneWidget);
    await tester.tap(find.text('lib'));
    await tester.pumpAndSettle();
    expect(dimmed('lib/local.log'), findsOneWidget);
    expect(dimmed('lib/app.dart'), findsNothing);
    await tester.tap(find.byIcon(Codicons.search).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'local.log');
    await tester.pumpAndSettle();
    expect(find.text('lib/local.log'), findsOneWidget);
    expect(dimmed('lib/local.log'), findsOneWidget);
    expect(find.text('README.md'), findsNothing);
  });

  testWidgets('deep links expand disk-only parents and preview ICO images', (
    tester,
  ) async {
    final c = _Files();
    await showTree(tester, c, initialFile: 'build/Release/app.ico');
    expect(
      c.requests
          .where((r) => r.$1 == LinkMethods.folder)
          .map((r) => r.$2['path']),
      ['', 'build', 'build/Release'],
    );
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(dimmed('build/Release/Demo.exe'), findsOneWidget);
    await tester.tap(find.text('Demo.exe'));
    await tester.pumpAndSettle();
    expect(find.text('无法预览此文件，请另存后查看。'), findsOneWidget);
    expect(c.peer.saved, isNull);
  });

  testWidgets('tab hover and context menu use the remote project path', (
    tester,
  ) async {
    final c = _Files();
    await showTree(tester, c, initialFile: 'lib/app.dart');
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final tab = find.text('app.dart').last;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(tab));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('/demo/lib/app.dart'), findsOneWidget);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    for (final (label, value) in [
      ('复制路径', '/demo/lib/app.dart'),
      ('复制相对路径', 'lib/app.dart'),
      ('关闭', null),
    ]) {
      await tester.tap(tab, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('另存为', findRichText: true), findsOneWidget);
      await tester.tap(find.text(label, findRichText: true));
      await tester.pumpAndSettle();
      if (value != null) {
        expect(copied, value);
      }
    }
    expect(find.byType(IdeCodeEditor), findsNothing);
    expect(find.text('app.dart'), findsOneWidget);
  });

  testWidgets('standalone preview shares diff, editor, refresh and close', (
    tester,
  ) async {
    final c = _Files();
    await showTree(tester, c);
    final result = preview(
      tester.element(find.byType(RemotePanel)),
      c,
      'lib/app.dart',
    );
    await tester.pumpAndSettle();
    expect(find.byType(IdeCodeDiff), findsOneWidget);
    expect(find.text('保留'), findsNothing);
    expect(find.byIcon(Codicons.desktopDownload), findsOneWidget);
    await tester.tap(find.byIcon(Codicons.diff));
    await tester.pumpAndSettle();
    expect(
      tester.widget<IdeCodeEditor>(find.byType(IdeCodeEditor)).readOnly,
      isTrue,
    );
    await tester.tap(find.byIcon(Codicons.refresh).last);
    await tester.pumpAndSettle();
    expect(c.requests.where((r) => r.$1 == LinkMethods.read), hasLength(2));
    await tester.tap(find.text('app.dart'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭', findRichText: true));
    await tester.pumpAndSettle();
    await result;
    expect(find.byType(RemotePanel), findsOneWidget);
    expect(find.byType(IdeCodeDiff), findsNothing);
  });

  const channel = MethodChannel('plugins.flutter.io/file_selector');
  testWidgets('right-clicking an ignored binary opens Save As with its name', (
    tester,
  ) async {
    final c = _Files();
    String? suggested;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getSavePath');
      suggested = call.arguments['suggestedName'];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await showTree(tester, c, initialFile: 'build/Release/Demo.exe');
    await tester.tap(
      find.byKey(const ValueKey('build/Release/Demo.exe')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    final save = find.text('另存为', findRichText: true);
    final copy = find.text('复制相对路径', findRichText: true);
    expect(tester.getTopLeft(save).dy, lessThan(tester.getTopLeft(copy).dy));
    final context = tester.element(save);
    final style = DefaultTextStyle.of(context).style;
    expect(style.fontSize, 13);
    expect(style.fontWeight, FontWeight.w400);
    expect(
      style.fontFamily,
      Theme.of(context).textTheme.bodyMedium!.fontFamily,
    );
    expect(
      style.fontFamilyFallback,
      Theme.of(context).textTheme.bodyMedium!.fontFamilyFallback,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(suggested, 'Demo.exe');
    expect(c.peer.saved, isNull);
  });

  test('Save As verifies streamed bytes before replacing a file', () async {
    final c = _Files();
    addTearDown(c.dispose);
    final dir = await Directory.systemTemp.createTemp('baoclient-save-');
    addTearDown(() => dir.delete(recursive: true));
    final target = File('${dir.path}/saved.bin');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => target.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const path = 'build/Release/Demo.exe';
    await download(c, path);
    expect(c.peer.saved, {'project': 'p', 'path': path, 'pieces': true});
    expect(await target.readAsBytes(), [0, 1, 2, 3, 4, 255]);
    await target.writeAsString('keep this');
    c.peer.size = 7;
    await expectLater(download(c, path), throwsA(isA<String>()));
    expect(await target.readAsString(), 'keep this');
    expect(dir.listSync(), hasLength(1));
  });

  testWidgets('old hosts still show their project index', (tester) async {
    await showTree(tester, _Files()..oldHost = true);
    await tester.tap(find.text('lib'));
    await tester.pumpAndSettle();
    expect(find.text('app.dart'), findsOneWidget);
    expect(find.text('build'), findsNothing);
  });

  for (final mode in ['truncated', 'failed']) {
    testWidgets('a $mode index cannot mark disk entries as ignored', (
      tester,
    ) async {
      final c = _Files()
        ..truncated = mode == 'truncated'
        ..indexFails = mode == 'failed';
      await showTree(tester, c);
      expect(find.text('build'), findsOneWidget);
      expect(dimmed('build'), findsNothing);
    });
  }

  testWidgets(
    'compact panel opens files independently of the editor and can return to the tree',
    (tester) async {
      final c = _Files();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: SizedBox(
                width: 312,
                child: RemotePanel(c, changes: false, onClose: () {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('README.md'));
      await tester.pumpAndSettle();
      expect(find.byType(IdeMarkdownPreview), findsOneWidget);
      await tester.tap(find.text('Source'));
      await tester.pumpAndSettle();
      expect(find.byType(IdeCodeEditor), findsOneWidget);
      await tester.tap(find.byIcon(Codicons.layoutSidebarLeft));
      await tester.pumpAndSettle();
      expect(find.text('lib'), findsOneWidget);
      await tester.tap(find.text('Changes'));
      await tester.pumpAndSettle();
      expect(find.text('app.dart'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
  testWidgets(
    'files tree, read-only editor, change diff and keep target the same remote path',
    (tester) async {
      final c = _Files();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(body: RemotePanel(c, changes: false, onClose: () {})),
        ),
      );
      await tester.pumpAndSettle();
      expect(c.requests.first.$1, LinkMethods.files);
      expect(c.requests.first.$2, {'project': 'p'});
      expect(find.byIcon(Codicons.terminal), findsNothing);
      await tester.tap(find.text('lib'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('app.dart'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<IdeCodeEditor>(find.byType(IdeCodeEditor)).readOnly,
        isTrue,
      );
      expect(c.requests.last.$2['path'], 'lib/app.dart');
      await tester.tap(find.text('变更'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('app.dart').first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<IdeCodeDiff>(find.byType(IdeCodeDiff)).original,
        'class Old {}',
      );
      await tester.tap(find.text('保留'));
      await tester.pumpAndSettle();
      expect(c.requests.last.$1, LinkMethods.keep);
      expect(c.requests.last.$2, {
        'session': 's',
        'paths': ['lib/app.dart'],
      });
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
