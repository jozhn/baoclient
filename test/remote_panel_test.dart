import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/ide/ide_code_diff.dart';
import 'package:baocode/ide/ide_code_editor.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/codicons.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Files extends Controller {
  _Files() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    device = 'desktop';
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
  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    requests.add((method, params));
    return switch (method) {
      LinkMethods.files => {
        'paths': ['lib/app.dart', 'README.md'],
        'changes': {'lib/app.dart': 'modified'},
      },
      LinkMethods.read => {'original': 'class Old {}', 'text': 'class Demo {}'},
      _ => {},
    };
  }
}

void main() {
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
