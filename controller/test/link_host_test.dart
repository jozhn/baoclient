import 'dart:io';

import 'package:bao_link/bao_link_io.dart';
import 'package:baocode/link/link_host.dart';
import 'package:baocode/workspace/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:baoclient/client.dart';

import 'fake_link_platform.dart';

void main() {
  test(
    'baoclient pairs, subscribes, sends and reconnects to the desktop LinkHost',
    () async {
      final platform = FakeLinkPlatform();
      final host = LinkHost(workspace: Workspace.mock(), platform: platform);
      addTearDown(host.dispose);
      await host.load();
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final store = LinkStore(
        File('${dir.path}/devices.json'),
        LinkIdentity.generate(),
      );
      final client = Controller(
        store,
        bind: (key, _) async => platform.phone(key),
      );
      addTearDown(client.dispose);
      final offer = (await host.beginPairing())!;
      await client.pair(offer.uri);
      expect(client.code, host.pending!.code.join('   '));
      expect(store.hosts, isEmpty);
      await client.confirm();
      expect(client.online, isTrue, reason: client.error);
      expect(host.isConnected(store.key.id), isTrue);
      expect(store.hosts.keys, [host.id]);
      final project = client.state!.projects.first;
      await client.draft(project.id);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(client.update, isNotNull);
      await client.send('hello from baoclient');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(
        client.items.whereType<Json>().any(
          (m) => m['text'] == 'hello from baoclient',
        ),
        isTrue,
      );
      await client.connect(host.id, retry: true);
      expect(client.online, isTrue, reason: client.error);
      expect(client.session, isNotNull);
      await client.forget(host.id);
      expect(store.hosts, isEmpty);
      expect(host.phones, isEmpty);
    },
  );
}
