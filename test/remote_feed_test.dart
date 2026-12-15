import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/chat_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _Host extends Controller {
  _Host() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    session = 'test';
    online = true;
    earlier = true;
    items = [
      {'t': 'text', 'text': 'Summary', 'final': true},
    ];
  }

  int requests = 0;
  int? promptPage;

  @override
  Future<void> history() async {
    requests++;
    items = [
      if (requests == promptPage)
        {
          't': 'user',
          'text': 'Prompt',
          'worked': 59000,
          'usage': {'out': 100},
        }
      else
        {'t': 'thinking', 'text': 'Working'},
      ...items,
    ];
    prepended++;
    notifyListeners();
  }
}

void main() {
  for (final page in [null, 2]) {
    testWidgets('prefetch ends at prompt page $page or at the safety limit', (
      tester,
    ) async {
      final c = _Host()..promptPage = page;
      final feed = RemoteFeed(c)..sync();
      c.addListener(feed.sync);
      for (int i = 0; i < 15; i++) {
        tester.binding.scheduleFrame();
        await tester.pump();
      }
      expect(c.requests, page ?? 10);
      if (page != null) {
        expect((feed.itemAt(0) as UserMessageItem).usage!.totalTokens, 100);
      }
      c.removeListener(feed.sync);
      feed.dispose();
      c.dispose();
    });
  }
  testWidgets('switching conversations cancels pending prefetch', (
    tester,
  ) async {
    final c = _Host();
    final feed = RemoteFeed(c)..sync();
    c.session = 'other';
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(c.requests, 0);
    feed.dispose();
    c.dispose();
  });
}
