import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/chat/panels/activity_strip.dart';
import 'package:baocode/chat/session_links.dart';
import 'package:flutter_test/flutter_test.dart';

class _Host extends Controller {
  _Host() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    session = 'source';
    online = true;
  }

  final opened = <(String?, String?)>[];

  @override
  Future<void> open(String? id, String? projectId, {String? botId}) async {
    opened.add((id, projectId));
  }

  void publish(List<Json> sessions) {
    state = LinkState.fromJson({
      'device': <String, Object?>{},
      'sessions': sessions,
    });
    notifyListeners();
  }
}

void main() {
  late _Host c;
  late RemoteFeed feed;
  late LinkedChats links;
  const target = {
    'id': 'run-id',
    'alias': 'stable',
    'project': 'other-project',
    'title': 'Worker',
    'model': 'Large',
    'status': 'running',
  };

  setUp(() {
    c = _Host()..publish([target]);
    feed = RemoteFeed(c)..sync();
    links = LinkedChats(feed);
  });
  tearDown(() {
    links.dispose();
    feed.dispose();
    c.dispose();
  });

  test('links use current ids and reject removed or stale targets', () {
    expect(links.titleOf('stable'), 'Worker');
    expect(links.modelOf('run-id'), 'Large');
    expect(links.statusOf('stable'), HandedStatus.running);
    links.open('stable');
    expect(c.opened, [('run-id', 'other-project')]);
    var changes = 0;
    links.statuses.addListener(() => changes++);
    c.publish([target]);
    expect(changes, 0);
    c.publish([]);
    expect(changes, 1);
    expect(links.titleOf('stable'), isNull);
    links.open('run-id');
    c.publish([
      {...target, 'id': 'new-id'},
    ]);
    links.open('run-id');
    c.online = false;
    links.open('stable');
    c.online = true;
    c.session = 'elsewhere';
    links.open('stable');
    expect(c.opened, hasLength(1));
  });

  test('handoffs follow wire ids, replies, and live status updates', () {
    final handed = links.handedFrom(feed);
    c.items = [
      {
        't': 'tool',
        'tool': 'session_new',
        'output': 'Started: stale',
        'sessions': ['run-id'],
        'handed': 'Review',
      },
      {
        't': 'tool',
        'tool': 'session_send',
        'sessions': ['stable'],
      },
      {
        't': 'tool',
        'tool': 'session_wait',
        'sessions': ['stale'],
      },
      {'t': 'user', 'text': 'Report', 'agentSession': 'reply'},
    ];
    feed.sync();
    expect((feed.itemAt(0) as ToolCallItem).input['text'], 'Review');
    expect(handed.value.single.id, 'run-id');
    expect(ActivityStrip.showsHanded(handed.value), isTrue);
    c.publish([
      {...target, 'status': 'idle'},
      {'id': 'reply', 'status': 'needsInput'},
      {'id': 'stale', 'status': 'running'},
    ]);
    expect(handed.value.map((chat) => chat.id), ['run-id', 'reply']);
    expect(handed.value.last.status, HandedStatus.waiting);
    expect(ActivityStrip.showsHanded(handed.value), isTrue);
    c.publish([
      {...target, 'status': 'idle'},
    ]);
    expect(handed.value.single.status, HandedStatus.done);
    expect(ActivityStrip.showsHanded(handed.value), isFalse);
  });

  test('a tool can acquire its target without changing the feed length', () {
    final handed = links.handedFrom(feed);
    c.items = [
      {'t': 'tool', 'tool': 'session_send'},
    ];
    feed.sync();
    expect(handed.value, isEmpty);
    c.items = [
      {
        't': 'tool',
        'tool': 'session_send',
        'sessions': ['stable'],
      },
    ];
    feed.sync();
    expect(handed.value.single.id, 'run-id');
    c.publish([
      {...target, 'id': 'new-id', 'title': 'Updated'},
    ]);
    expect(handed.value.single.id, 'new-id');
    expect(handed.value.single.title, 'Updated');
  });
}
