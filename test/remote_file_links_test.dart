import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart' show Chat;
import 'package:baoclient/remote_file_links.dart';
import 'package:baocode/chat/chat_models.dart' show ToolKind;
import 'package:baocode/chat/widgets/tool_call_row.dart';
import 'package:baocode/chat/side_panel/file_link.dart';
import 'package:baocode/chat/side_panel/file_link_menu.dart';
import 'package:baocode/chat/side_panel/file_open.dart';
import 'package:baocode/chat/widgets/content_image.dart' show ContentImage;
import 'package:baocode/chat/widgets/markdown_view.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/material_file_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ImagePeer implements LinkPeer {
  final downloads = <Json>[];
  @override
  Future<Object?> fetch(
    String method, [
    Json params = const {},
    Duration timeout = const Duration(seconds: 30),
    Duration idle = const Duration(seconds: 30),
  ]) async {
    expect(method, LinkMethods.download);
    downloads.add(params);
    final png = File('assets/app_icon.png').readAsBytesSync();
    const size = LinkLimits.image + 1;
    return LinkPieces(
      size,
      Stream.fromIterable([png, Uint8List(size - png.length)]),
    );
  }

  @override
  dynamic noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

class _Images extends Controller {
  @override
  final _ImagePeer peer = _ImagePeer();
  _Images() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    online = true;
    device = 'desktop';
    session = 'chat';
    project = 'p';
    state = LinkState.fromJson({
      'projects': [
        {'id': 'p', 'path': r'C:\work'},
      ],
    });
  }

  final requests = <Json>[];
  final response = Completer<Json>();

  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    expect(method, LinkMethods.image);
    requests.add(params);
    return response.future;
  }
}

Widget _message(_Images c, String text) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: SingleChildScrollView(
      child: RemoteFileLinks(
        c,
        onOpen: (_) {},
        onSave: (_) {},
        child: MarkdownView(text),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'read, edit and search tools open only the named remote project file',
    (tester) async {
      final c = _Images();
      addTearDown(c.dispose);
      final opened = <RemoteFileTarget>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: RemoteFileLinks(
              c,
              onOpen: opened.add,
              onSave: (_) {},
              child: const Column(
                children: [
                  ToolCallRow(
                    kind: ToolKind.read,
                    target: 'main.dart',
                    path: r'C:\work\lib\main.dart',
                    detail: 'L4-8',
                  ),
                  ToolCallRow(
                    kind: ToolKind.edit,
                    target: 'app.dart',
                    path: 'lib/app.dart',
                  ),
                  ToolCallRow(
                    kind: ToolKind.grep,
                    target: 'needle',
                    expanded: true,
                    results: ['lib/page.dart:17', '../other.txt:2'],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final text in [
        'main.dart',
        'app.dart',
        'lib/page.dart:17',
        '../other.txt:2',
      ]) {
        await tester.tapAt(
          tester.getCenter(find.textContaining(text, findRichText: true).first),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
      }
      expect(opened, [
        (path: 'lib/main.dart', range: const FileLineRange(4, 8), diff: false),
        (path: 'lib/app.dart', range: null, diff: true),
        (path: 'lib/page.dart', range: const FileLineRange(17), diff: false),
      ]);
    },
  );

  testWidgets('a Markdown screenshot loads over Link and opens the gallery', (
    tester,
  ) async {
    final c = _Images();
    addTearDown(c.dispose);
    const text =
        '### 微信模拟器实机效果\n\n![风向标紧凑高密度界面](C:/work/screens/phone%201.png)';
    await tester.pumpWidget(_message(c, text));
    expect(c.requests, [
      {'project': 'p', 'path': 'screens/phone 1.png'},
    ]);
    final png = File('assets/app_icon.png').readAsBytesSync();
    c.response.complete({'data': base64Encode(png), 'type': 'image/png'});
    await tester.pump();
    await tester.pumpWidget(_message(c, '$text\n\nMore'));
    await tester.pump();
    final tile = find.byType(ContentImage);
    expect(tester.widget<ContentImage>(tile).image.bytes, png);
    expect(c.requests, hasLength(1));
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
  });

  testWidgets(
    'separate replies can reuse a screenshot filename without sharing stale bytes',
    (tester) async {
      final c = _Images();
      addTearDown(c.dispose);
      final png = File('assets/app_icon.png').readAsBytesSync();
      c.response.complete({'data': base64Encode(png), 'type': 'image/png'});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RemoteFileLinks(
              c,
              onOpen: (_) {},
              onSave: (_) {},
              child: const SingleChildScrollView(
                child: Column(
                  children: [
                    MarkdownView('![before](result.png)'),
                    MarkdownView('![after](result.png)'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(c.requests, hasLength(2));
      expect(find.byType(ContentImage), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'chat history renders a temporary screenshot with a remote file menu',
    (tester) async {
      final c = _Images()
        ..items = [
          {
            't': 'text',
            'text': '### 微信模拟器实机效果\n\n![效果图](C:/Temp/result.png)',
            'final': true,
          },
        ];
      addTearDown(c.dispose);
      final png = File('assets/app_icon.png').readAsBytesSync();
      c.response.complete({'data': base64Encode(png), 'type': 'image/png'});
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Chat(
              c,
              usage: null,
              onCloseContext: () {},
              onProject: (_) {},
              onFiles: () {},
              onOpenFile: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final image = find.byType(ContentImage);
      expect(tester.widget<ContentImage>(image).image.bytes, png);
      final menu = tester.widget<ContentImage>(image).menu as FileLinkMenu;
      expect(menu.local, isFalse);
      expect(menu.onPreview, isNotNull);
      expect(menu.onCopyImage, isNotNull);
      expect(menu.onSaveAs, isNotNull);
      expect(c.requests, [
        {'project': 'p', 'path': 'C:/Temp/result.png'},
      ]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'bot screenshots use bot identity and share one gallery, excluding web images',
    (tester) async {
      final c = _Images()
        ..project = null
        ..bot = 'helper';
      addTearDown(c.dispose);
      c.response.complete({
        'data': base64Encode(File('assets/app_icon.png').readAsBytesSync()),
      });
      await tester.pumpWidget(
        _message(
          c,
          '![one](first.png)\n\n![skip](https://example.com/no.png)\n\n![two](/tmp/second.png)',
        ),
      );
      await tester.pump();
      final images = find.byType(ContentImage);
      expect(images, findsNWidgets(2));
      await tester.tap(images.first);
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(c.requests, [
        {'bot': 'helper', 'path': 'first.png'},
        {'bot': 'helper', 'path': '/tmp/second.png'},
      ]);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'larger images use a bounded piece stream only within the preview limit',
    (tester) async {
      final c = _Images();
      addTearDown(c.dispose);
      c.response.complete({'tooLarge': true, 'size': LinkLimits.image + 1});
      await tester.pumpWidget(_message(c, '![shot](large.png)'));
      await tester.pump();
      await tester.pump();
      expect(c.peer.downloads, [
        {'project': 'p', 'path': 'large.png', 'pieces': true},
      ]);
      expect(
        tester
            .widget<ContentImage>(find.byType(ContentImage))
            .image
            .bytes
            .length,
        LinkLimits.image + 1,
      );
      await tester.pumpWidget(const SizedBox());
      final large = _Images();
      addTearDown(large.dispose);
      large.response.complete({'tooLarge': true, 'size': 21 << 20});
      await tester.pumpWidget(_message(large, '![oversize](large.png)'));
      await tester.pumpAndSettle();
      expect(large.peer.downloads, isEmpty);
      expect(find.text('[oversize]'), findsOneWidget);
    },
  );

  testWidgets('only supported remote image sources trigger requests', (
    tester,
  ) async {
    final c = _Images();
    addTearDown(c.dispose);
    c.response.complete({'tooLarge': true});
    await tester.pumpWidget(
      _message(
        c,
        [
          '![temp](file:///C:/Temp/result.webp)',
          '![web](https://example.com/tracking.png)',
          '![outside](../private.png)',
          '![share](//server/share/foo.jpg)',
          '![local](local:/some.png)',
          '![text](file.txt)',
          '![stream](file:stream.png)',
        ].join('\n\n'),
      ),
    );
    await tester.pumpAndSettle();
    expect(c.requests, [
      {'project': 'p', 'path': 'C:/Temp/result.webp'},
    ]);
    expect(find.text('[temp]'), findsOneWidget);
    expect(find.byType(ContentImage), findsNothing);
  });

  testWidgets('a late image response cannot cross sessions', (tester) async {
    final c = _Images();
    addTearDown(c.dispose);
    await tester.pumpWidget(_message(c, '![shot](preview.png)'));
    expect(c.requests, hasLength(1));
    c.session = 'other';
    c.response.complete({
      'type': 'image/png',
      'data': base64Encode(File('assets/app_icon.png').readAsBytesSync()),
    });
    await tester.pumpAndSettle();
    expect(find.byType(ContentImage), findsNothing);
  });

  test(
    'Windows links use host separators and project-relative protocol paths',
    () {
      const root = r'C:\Work\My App';
      for (final text in [
        r'c:\work\My App\bin\My app.exe:12:3',
        '/C:/Work/My%20App/bin/My%20app.exe#L2-L5',
        'file:///C:/Work/My%20App/bin/My%20app.exe',
        r'.\bin\My app.exe',
        'bin/foo/../My app.exe',
      ]) {
        expect(remoteFilePath(root, text), 'bin/My app.exe', reason: text);
      }
      for (final text in [
        r'D:\Work\My App\x.ico',
        r'C:abc.ico',
        r'C:\Work\My Application\x.ico',
        r'..\other.ico',
        'file.txt:stream',
        '.. /x.ico',
      ]) {
        expect(remoteFilePath(root, text), isNull, reason: text);
      }
    },
  );

  test('POSIX links, dotfiles, line numbers and invalid targets', () {
    const root = '/home/project';
    expect(
      remoteFilePath(root, 'file:///home/project/a%20b.ico#L12'),
      'a b.ico',
    );
    expect(remoteFilePath(root, '.gitignore', code: true), '.gitignore');
    expect(
      remoteFilePath(root, 'build/app.exe:2', code: true),
      'build/app.exe',
    );
    for (final text in [
      '.',
      '..',
      '../x',
      r'..\x',
      '%2E%2E%2Fx',
      '/home/Project/x',
      '/home/project2/x',
      r'C:\dir\app.exe',
      'ssh://server/home/project/x',
      'local:/home/project/x',
      'file://another/home/project/x',
      '//host/a',
      r'\\host\share\x',
      'https://example.com',
      'hello%00.exe',
      '~/x',
      '#L1',
    ]) {
      expect(remoteFilePath(root, text), isNull, reason: text);
    }
  });

  if (Platform.isWindows) {
    testWidgets('web links open through Windows, never as project files', (
      tester,
    ) async {
      const channel = MethodChannel('baocode/window');
      final requests = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        requests.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final c = Controller(LinkStore(File('unused'), LinkIdentity.generate()))
        ..online = true
        ..device = 'device'
        ..session = 'chat'
        ..project = 'p'
        ..state = LinkState.fromJson({
          'projects': [
            {'id': 'p', 'path': r'C:\work'},
          ],
        });
      addTearDown(c.dispose);
      const urls = [
        'https://example.com/deploy?id=15&tab=logs#build',
        'http://localhost:8080/logs',
      ];
      for (final url in urls) {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: RemoteFileLinks(
                c,
                onOpen: (_) => fail('Web URL reached file preview'),
                onSave: (_) => fail('Web URL reached Save As'),
                child: MarkdownView('[查看部署记录]($url)'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tapAt(
          tester.getTopLeft(find.byType(MarkdownView)) + const Offset(9, 10),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(requests.single.method, 'open');
        expect(requests.single.arguments, {'target': url});
        requests.clear();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('chat resolves packaged icons before the panel opens', (
    tester,
  ) async {
    final c = Controller(LinkStore(File('unused'), LinkIdentity.generate()))
      ..online = true
      ..device = 'device'
      ..session = 'chat'
      ..project = 'p'
      ..items = [
        {'t': 'text', 'text': '[app](app.exe)', 'final': true},
      ]
      ..state = LinkState.fromJson({
        'device': <String, Object?>{},
        'projects': [
          {'id': 'p', 'path': '/work'},
        ],
      });
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Chat(
            c,
            usage: null,
            onCloseContext: () {},
            onProject: (_) {},
            onFiles: () {},
            onOpenFile: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    final bundle = DefaultAssetBundle.of(
      tester.element(find.byType(FileIcon).first),
    );
    await tester.runAsync(() async {
      final manifest = await bundle.load('assets/material_icons/manifest.json');
      expect(manifest.lengthInBytes, greaterThan(0));
      final data = await bundle.load(MaterialFileIcons.asset('git'));
      expect(data.lengthInBytes, greaterThan(0));
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'remote Markdown clicks and menus stay with the original session',
    (tester) async {
      final c = Controller(LinkStore(File('unused'), LinkIdentity.generate()))
        ..online = true
        ..device = 'device'
        ..session = 'chat'
        ..project = 'p'
        ..state = LinkState.fromJson({
          'device': <String, Object?>{},
          'projects': [
            {'id': 'p', 'path': r'C:\work'},
          ],
        });
      addTearDown(c.dispose);
      final opened = <RemoteFileTarget>[], saved = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: RemoteFileLinks(
              c,
              onOpen: opened.add,
              onSave: saved.add,
              child: const MarkdownView(
                r'[exe](C:/work/out/app%20v1.exe#L10) [icon](res/app.ico) `.gitignore` [local](local:/x) [outside](../x) [other](ssh://host/x)',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final icons = find.byType(FileIcon);
      expect(icons, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(tester.getCenter(icons.at(i)));
      }
      expect(opened.map((file) => file.path), [
        'out/app v1.exe',
        'res/app.ico',
        '.gitignore',
      ]);
      expect(opened.first.range?.start, 10);
      expect(opened.first.diff, isFalse);
      final context = tester.element(find.byType(MarkdownView));
      final files = FileOpenScope.find(context)!;
      expect(files.local, isFalse);
      expect(files.resolve('../outside.txt'), isNull);
      expect(files.resolve(r'\\server\share\file'), isNull);
      expect(
        files.resolve(r'C:\work\lib\foo%20bar.dart'),
        r'C:\work\lib\foo%20bar.dart',
      );
      files.onOpen(
        const FileOpenRequest(
          r'C:\work\lib\foo%20bar.dart',
          range: FileLineRange(4, 6),
          diff: true,
        ),
      );
      expect(opened.removeLast(), (
        path: 'lib/foo%20bar.dart',
        range: const FileLineRange(4, 6),
        diff: true,
      ));
      files.onOpen(const FileOpenRequest('C:/work/other.txt', local: true));
      files.onOpen(const FileOpenRequest('C:/other/private.txt'));
      final position = tester.getCenter(icons.first) + const Offset(20, 0);
      final menu = fileLinkMenuAt(context, position) as FileLinkMenu;
      expect(
        menu,
        same(fileLinkMenuAt(context, tester.getCenter(icons.first))),
      );
      expect(menu.local, isFalse);
      expect(menu.opener, isNull);
      final pending = menu.show(context, position);
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppLocalizations.of(context)!.cmdSaveAs));
      await tester.pumpAndSettle();
      await pending;
      expect(saved, ['out/app v1.exe']);
      c.session = 'other';
      menu.onOpen!();
      menu.onSaveAs!();
      c.session = 'chat';
      c.device = 'other';
      menu.onOpen!();
      menu.onSaveAs!();
      c.device = 'device';
      c.online = false;
      menu.onOpen!();
      menu.onSaveAs!();
      expect(opened, hasLength(3));
      expect(saved, hasLength(1));
    },
  );
}
