import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:bao_link/bao_link_io.dart';

void main() {
  testWidgets('pairing and project chat fit desktop and compact windows', (
    tester,
  ) async {
    final key = LinkIdentity.generate();
    final store = LinkStore(File('unused'), key);
    final c = Controller(store);
    await tester.pumpWidget(BaoApp(c, discover: false));
    expect(find.text('配对新电脑'), findsWidgets);
    await tester.enterText(find.byType(EditableText).last, 'invalid');
    await tester.tap(find.text('连接电脑'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法识别'), findsOneWidget);
    c.device = key.id;
    c.target = const DeviceInfo(name: 'test', system: 'mac', kind: 'mac');
    c.online = true;
    c.state = LinkState.fromJson({
      'projects': [
        {'id': 'p', 'name': 'Project', 'path': '/project'},
      ],
      'sessions': [
        {'project': 'p', 'title': 'Example', 'id': 's', 'updated': 123},
      ],
    });
    c.session = 's';
    c.project = 'p';
    c.items = [
      {'t': 'user', 'text': 'hi'},
      {'t': 'text', 'text': 'hello'},
    ];
    c.update = LinkSessionUpdate.fromJson({
      'session': 's',
      'count': 2,
      'items': c.items,
      'choices': [
        {
          'kind': 'model',
          'options': [
            {'label': 'Claude', 'id': '1'},
          ],
        },
      ],
    });
    c.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Project'), findsWidgets);
    expect(find.text('hi', findRichText: true), findsWidgets);
    await tester.binding.setSurfaceSize(const Size(500, 490));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await tester.binding.setSurfaceSize(null);
    c.dispose();
  });
}
