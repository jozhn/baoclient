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

  group('automatic recovery', () {
    const device = DeviceInfo(name: 'Test', kind: 'windows', system: 'Windows');
    late LinkIdentity hostKey;
    late MemoryLinkNetwork net;
    late MemoryLinkNode node;
    late Controller client;
    late String id;
    late int binds;

    setUp(() {
      binds = 0;
      hostKey = LinkIdentity.generate();
      id = hostKey.id;
      net = MemoryLinkNetwork();
      final dir = Directory.systemTemp.createTempSync('bao-recovery-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = LinkStore(
        File('${dir.path}/devices.json'),
        LinkIdentity.generate(),
      );
      store.hosts[id] = device;
      client = Controller(
        store,
        bind: (key, relays) async {
          binds++;
          return node = net.node(key.id, relays: relays);
        },
      );
      addTearDown(client.dispose);
    });

    LinkAdvert advert(List<String> addresses) => LinkAdvert(
      name: device.name,
      key: hostKey.publicKey,
      port: 47100,
      addresses: addresses,
    );

    testWidgets(
      'focus and duplicate LAN announcements respect the full backoff',
      (tester) async {
        const ips = ['192.168.1.2', '192.168.1.3'];
        client.discovered(advert(ips));
        await client.connect(id, retry: true);
        final first = node;
        for (final delay in [2, 4, 8, 16, 30, 30]) {
          for (var remaining = delay; remaining > 0; remaining--) {
            for (var i = 0; i < 5; i++) {
              client.resume();
              client.discovered(advert(ips.reversed.toList()));
            }
            expect(client.retryIn, remaining);
            await tester.pump(const Duration(seconds: 1));
          }
        }
        expect(client.retryIn, 30);
        expect(binds, 2);
        expect(first.networkChanges, 2);
        expect(node.networkChanges, 4);
        client.disconnect();
        client.resume();
        client.discovered(advert(['192.168.1.4']));
        await tester.pump(const Duration(minutes: 1));
        expect(binds, 2);
        expect(client.retryIn, isNull);
      },
    );

    testWidgets(
      'relay recovery and changing addresses share a single early retry',
      (tester) async {
        await client.connect(id, retry: true);
        net.relaysDown.addAll(node.relays);
        await node.changed();
        await tester.pump(const Duration(seconds: 6));
        expect(client.retryIn, 8);
        net.relaysDown.clear();
        await node.changed();
        await tester.pump();
        expect(client.retryIn, 1);
        await tester.pump(const Duration(seconds: 1));
        expect(client.retryIn, 16);
        client.discovered(advert(['192.168.1.5']));
        node.addrs = ['192.168.1.6:47100'];
        await node.changed();
        await tester.pump();
        expect(client.retryIn, 16);
        await tester.pump(const Duration(seconds: 16));
        expect(binds, 2);
        expect(client.retryIn, 30);
        client.discovered(advert(['192.168.1.7']));
        expect(client.retryIn, 1);
        client.retryNow();
        client.retryNow();
        await tester.pump();
        expect(client.retryIn, 30);
        await tester.pump(const Duration(seconds: 1));
        expect(client.retryIn, 29);
        client.disconnect();
      },
    );

    testWidgets(
      'a new LAN address during handshake is used after failure without parallel dials',
      (tester) async {
        final host = net.node(id);
        addTearDown(host.close);
        final accepted = Completer<void>();
        final finish = Completer<void>();
        host.incoming.listen((connection) async {
          await LinkPeer.accept(
            connection,
            onRequest: (method, params) async {
              if (!accepted.isCompleted) {
                accepted.complete();
                await finish.future;
                throw const LinkRemoteException('failed', 'temporary');
              }
              return {'device': device.toJson()};
            },
          );
        });
        final attempt = client.connect(id, retry: true);
        await accepted.future;
        client.discovered(advert(['192.168.1.7']));
        client.resume();
        await tester.pump(const Duration(seconds: 3));
        expect(host.connections, hasLength(1));
        finish.complete();
        await attempt;
        expect(client.retryIn, 1);
        await tester.pump(const Duration(seconds: 1));
        expect(client.online, isTrue);
        expect(host.connections, hasLength(2));
        expect(binds, 1);
        client.disconnect();
      },
    );

    testWidgets('restores a draft on a new path and backs off on rapid drops', (
      tester,
    ) async {
      final host = net.node(id);
      addTearDown(host.close);
      final opened = <String>[];
      host.incoming.listen((connection) async {
        await LinkPeer.accept(
          connection,
          onRequest: (method, params) {
            if (method == LinkMethods.open) {
              opened.add(params['session'] as String);
              return {'session': 's', 'start': 0, 'count': 0, 'items': []};
            }
            return {'device': device.toJson()};
          },
        );
      });
      await client.connect(id, retry: true);
      await client.open('s', 'p');
      final draft = ChatDraft()..text = 'keep me';
      client.drafts[client.selection] = draft;
      await node.changed();
      net.unreachable.add(id);
      host.connections.last.close();
      await tester.pump();
      expect(client.retryIn, 2);
      await tester.pump(const Duration(seconds: 2));
      expect(client.retryIn, 4);
      net.unreachable.clear();
      node.addrs = ['192.168.1.8:47100'];
      await node.changed();
      await tester.pump();
      expect(client.retryIn, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(client.online, isTrue);
      expect(opened, ['s', 's']);
      expect(client.drafts[client.selection], same(draft));
      expect(binds, 1);
      host.connections.last.close();
      await tester.pump();
      expect(client.retryIn, 8);
      await tester.pump(const Duration(seconds: 38));
      expect(client.online, isTrue);
      host.connections.last.close();
      await tester.pump();
      expect(client.retryIn, 2);
      client.disconnect();
    });

    testWidgets(
      'changing relay configuration and switching hosts drop the old endpoint',
      (tester) async {
        await client.connect(id, retry: true);
        final old = node;
        await old.changed();
        client.store.hosts[id] = const DeviceInfo(
          name: 'Test',
          kind: 'windows',
          system: 'Windows',
          direct: true,
        );
        client.retryNow();
        await tester.pump();
        expect(binds, 2);
        expect(node.relays, isEmpty);
        final other = LinkIdentity.generate().id;
        client.store.hosts[other] = device;
        await client.connect(other, retry: true);
        client.discovered(advert(['192.168.1.5']));
        expect(client.device, other);
        expect(client.retryIn, 2);
        expect(binds, 3);
        await client.forget(other);
        await tester.pump(const Duration(minutes: 1));
        expect(binds, 3);
        expect(client.retryIn, isNull);
      },
    );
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
      await tester.pump(const Duration(seconds: 15));
      expect(c.busy, isFalse);
      expect(c.retryIn, 2);
      c.resume();
      await tester.pump(const Duration(seconds: 1));
      expect(c.retryIn, 1);
      expect(attempts, 1);
      c.retryNow();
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
