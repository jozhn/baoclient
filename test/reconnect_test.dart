import 'dart:async';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('restoring a conversation', () {
    late Controller client;
    late MemoryLinkNode host;
    late List<Json> sessions, bots;
    late List<String> opened;
    Future<void> Function(String)? beforeOpen;
    Json chat(String id, {String? alias, String project = 'p'}) => {
      'id': id,
      'alias': ?alias,
      'project': project,
      'title': 'Same title',
    };

    setUp(() async {
      final network = MemoryLinkNetwork();
      host = network.node(LinkIdentity.generate().id);
      addTearDown(host.close);
      const device = DeviceInfo(
        name: 'Desktop',
        kind: 'windows',
        system: 'Windows',
      );
      final dir = Directory.systemTemp.createTempSync('bao-reconnect-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = LinkStore(
        File('${dir.path}/devices.json'),
        LinkIdentity.generate(),
      );
      store.hosts[host.id] = device;
      client = Controller(store, bind: (key, _) async => network.node(key.id));
      addTearDown(client.dispose);
      sessions = [chat('new-old-5', alias: 'permanent')];
      bots = [];
      opened = [];
      beforeOpen = null;
      host.incoming.listen((connection) async {
        await LinkPeer.accept(
          connection,
          onRequest: (method, params) async {
            switch (method) {
              case LinkMethods.hello:
                return {'device': device.toJson()};
              case LinkMethods.state:
                return {
                  'device': device.toJson(),
                  'sessions': sessions,
                  'bots': bots,
                };
              case LinkMethods.open:
                final id = params['session'] as String;
                opened.add(id);
                await beforeOpen?.call(id);
                if (!sessions.any((s) => s['id'] == id) &&
                    !bots.any((b) => b['session'] == id)) {
                  throw LinkRemoteException(
                    LinkErrors.notFound,
                    'No agent $id',
                  );
                }
                return {'session': id, 'start': 0, 'count': 0, 'items': []};
              default:
                return {};
            }
          },
        );
      });
      await client.connect(host.id);
      await client.open('new-old-5', 'p');
      opened.clear();
    });

    test(
      'keeps the live Link ID and follows the permanent ID across restarts',
      () async {
        final draft = ChatDraft()..text = 'unsent';
        client.drafts[client.selection] = draft;
        await client.connect(host.id, retry: true);
        expect(opened, ['new-old-5']);
        sessions = [chat('other'), chat('permanent')];
        await client.connect(host.id, retry: true);
        expect(opened.last, 'permanent');
        expect(client.session, 'permanent');
        expect(client.drafts[client.selection], same(draft));
        sessions = [chat('new-next-4', alias: 'permanent')];
        await client.connect(host.id, retry: true);
        expect(opened.last, 'new-next-4');
        expect(client.drafts[client.selection], same(draft));
        expect(client.error, isNull);
      },
    );

    test(
      'uses the new Link ID when both runs advertise the same alias',
      () async {
        sessions = [chat('new-next-1', alias: 'permanent')];
        await client.connect(host.id, retry: true);
        expect(opened, ['new-next-1']);
        expect(client.summary?.alias, 'permanent');
        expect(client.error, isNull);
      },
    );

    test(
      'follows the same assistant across session changes and resets',
      () async {
        bots = [
          {'id': 'assistant', 'session': 'old-chat'},
        ];
        await client.open('old-chat', null, botId: 'assistant');
        bots = [
          {'id': 'assistant', 'session': 'new-chat'},
        ];
        await client.connect(host.id, retry: true);
        expect(client.session, 'new-chat');
        bots = [
          {'id': 'assistant'},
        ];
        await client.connect(host.id, retry: true);
        expect(opened, ['old-chat', 'new-chat']);
        expect(client.bot, 'assistant');
        expect(client.session, isNull);
        expect(client.error, isNull);
      },
    );

    test(
      'does not guess by title or cross projects, and clears a stale banner',
      () async {
        sessions = [
          chat('other'),
          chat('new-other-3', alias: 'permanent', project: 'q'),
        ];
        await client.connect(host.id, retry: true);
        expect(client.online, isTrue);
        expect(client.session, isNull);
        expect(client.error, contains('找不到此对话'));
        expect(client.error, isNot(contains('new-old-5')));
        await client.open('other', 'p');
        expect(client.error, isNull);
        client.error = 'storage error';
        await client.open('other', 'p');
        expect(client.error, 'storage error');
      },
    );

    test('a late restore failure cannot close a newer selection', () async {
      final started = Completer<void>();
      final finish = Completer<void>();
      sessions = [chat('other')];
      beforeOpen = (id) async {
        if (id == 'new-old-5') {
          started.complete();
          await finish.future;
        }
      };
      final reconnect = client.connect(host.id, retry: true);
      await started.future;
      final selected = client.open('other', 'p');
      finish.complete();
      await Future.wait([reconnect, selected]);
      expect(client.session, 'other');
      expect(client.error, isNull);
    });
  });

  testWidgets(
    'repeated clicks do not compete and a stuck bind can be retried',
    (tester) async {
      final key = LinkIdentity.generate();
      final id = LinkIdentity.generate().id;
      final store = LinkStore(File('unused'), key);
      store.hosts[id] = const DeviceInfo(
        name: 'Test',
        kind: 'windows',
        system: 'Windows',
      );
      final pending = Completer<LinkNode>();
      var attempts = 0;
      final c = Controller(
        store,
        bind: (_, _) async {
          attempts++;
          if (attempts == 1) return pending.future;
          throw const LinkClosedException('offline');
        },
      );
      unawaited(c.connect(id, retry: true));
      await c.connect(id, retry: true);
      expect(attempts, 1);
      await tester.pump(const Duration(seconds: 16));
      expect(c.busy, isFalse);
      expect(c.retryIn, 2);
      c.resume();
      await tester.pump();
      expect(attempts, 2);
      expect(c.retryIn, 4);
      pending.complete(MemoryLinkNetwork().node(key.id));
      await tester.pump();
      expect(c.online, isFalse);
      c.disconnect();
      await tester.pump(const Duration(seconds: 35));
      expect(attempts, 2);
      c.dispose();
    },
  );
}
