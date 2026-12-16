import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/chat/chat_feed.dart' show SubagentFeed;
import 'package:baocode/kernel/kernel_types.dart'
    show KernelTask, KernelTaskKind;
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
  Json? earlierAgent;

  @override
  Future<void> history() async {
    requests++;
    items = [
      if (earlierAgent case final agent?)
        agent
      else if (requests == promptPage)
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
  testWidgets('a background task finds nested history in an earlier page', (
    tester,
  ) async {
    final c = _Host()
      ..items = []
      ..earlierAgent = {
        't': 'agent',
        'id': 'outer',
        'description': 'First task',
        'children': [
          {
            't': 'agent',
            'id': 'inner',
            'description': 'Nested task',
            'prompt': 'Inspect code',
          },
        ],
      }
      ..update = LinkSessionUpdate.fromJson({
        'session': 'test',
        'live': false,
        'tasks': [
          {
            'id': 't1',
            'kind': 'agent',
            'toolUseId': 'inner',
            'status': 'running',
          },
          {
            'id': 't2',
            'kind': 'agent',
            'toolUseId': 'outer',
            'status': 'running',
            'stoppable': false,
          },
        ],
      });
    final feed = RemoteFeed(c)..sync();
    c.addListener(feed.sync);
    final match = await feed.findEarlierAgent(
      KernelTask(
        id: 't1',
        kind: KernelTaskKind.agent,
        description: 'Nested task',
        status: CommandStatus.running,
        startedAt: DateTime.now(),
        toolUseId: 'inner',
      ),
    );
    expect(c.requests, 1);
    expect(match!.path, ['outer', 'inner']);
    final nested = SubagentFeed(feed, match.path);
    expect((nested.itemAt(0) as UserMessageItem).text, 'Inspect code');
    expect(nested.isStreaming, isTrue);
    expect(feed.stopOf('inner'), isNotNull);
    expect(feed.stopOf('outer'), isNull);
    c.items = [];
    c.notifyListeners();
    expect(nested.agent, isNull);
    nested.dispose();
    c.removeListener(feed.sync);
    feed.dispose();
    c.dispose();
  });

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
