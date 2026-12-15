import 'dart:async';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
