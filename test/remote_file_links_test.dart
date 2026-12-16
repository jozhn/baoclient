import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart' show Chat;
import 'package:baoclient/remote_file_links.dart';
import 'package:baocode/chat/side_panel/file_link_menu.dart';
import 'package:baocode/chat/widgets/markdown_view.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/material_file_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
      final opened = <String>[], saved = <String>[];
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
      expect(opened, ['out/app v1.exe', 'res/app.ico', '.gitignore']);
      final context = tester.element(find.byType(MarkdownView));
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
