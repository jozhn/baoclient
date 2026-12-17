import 'dart:io';

import 'package:bao_link/bao_link_io.dart';
import 'package:baoclient/client.dart';
import 'package:flutter_test/flutter_test.dart';

Future<String> relay(String exe) async {
  final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = listener.port;
  await listener.close();
  final proc = await Process.start(exe, ['--dev', '--dev-port', '$port']);
  proc.stdout.drain<void>();
  proc.stderr.drain<void>();
  addTearDown(() => proc.kill());
  for (int i = 0; i < 100; i++) {
    try {
      (await Socket.connect('127.0.0.1', port)).destroy();
      return 'http://127.0.0.1:$port';
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
  throw 'relay did not start';
}

void main() {
  final binary = Platform.environment['BAOCODE_RELAY'];
  for (final indirect in [false, true]) {
    test(
      indirect
          ? 'iroh through local BaoCode relay only'
          : 'iroh direct loopback',
      () async {
        final relays = indirect ? [await relay(binary!)] : <String>[];
        final key = LinkIdentity.generate();
        final dir = await Directory.systemTemp.createTemp();
        addTearDown(() => dir.delete(recursive: true));
        final store = LinkStore(
          File('${dir.path}/state'),
          LinkIdentity.generate(),
        );
        final host = await IrohLinkNode.bind(
          identity: key,
          relays: relays,
          accept: true,
          direct: !indirect,
          portmap: false,
        );
        addTearDown(host.close);
        final addresses = indirect
            ? <String>[]
            : ['127.0.0.1:${(await host.info()).port}'];
        final offer = PairingOffer(
          name: 'test',
          key: key.publicKey,
          token: randomBytes(16),
          expires: DateTime.now().add(const Duration(minutes: 5)),
          addrs: addresses,
          direct: !indirect,
          relays: relays,
        );
        final device = DeviceInfo(
          name: 'test',
          system: 'desktop',
          kind: 'windows',
          direct: !indirect,
          addrs: addresses,
          relays: relays,
        );
        bool confirmed = false;
        late LinkPeer desktop;
        host.incoming.listen((conn) async {
          desktop = await LinkPeer.accept(
            conn,
            onRequest: (method, params) {
              switch (method) {
                case LinkMethods.hello:
                  if (!confirmed) {
                    expect(params['token'], encodeKey(offer.token));
                  }
                  return {'device': device.toJson(), 'pairing': !confirmed};
                case LinkMethods.confirm:
                  confirmed = true;
                  return {};
                case LinkMethods.state:
                  expect(confirmed, isTrue);
                  return {'device': device.toJson()};
                case LinkMethods.open:
                  return {
                    'session': 's',
                    'start': 0,
                    'count': 1,
                    'items': [
                      {'t': 'text', 'text': 'h'},
                    ],
                  };
                case LinkMethods.send:
                  expect(params['text'], 'ping');
                  return {'session': 's'};
                default:
                  return null;
              }
            },
          );
        });
        final c = Controller(store);
        addTearDown(c.dispose);
        await c.pair(offer.uri);
        expect(
          c.code,
          safetyCode(key.publicKey, store.key.publicKey).join('   '),
          reason: c.error,
        );
        expect(confirmed, isFalse);
        await c.confirm();
        expect(c.online, isTrue, reason: c.error);
        expect(
          (await c.peer.connection.path()).kind,
          indirect ? LinkPathKind.relay : LinkPathKind.lan,
        );
        expect(
          store.file.readAsStringSync(),
          isNot(contains(encodeKey(offer.token))),
        );
        await c.open('s', 'p');
        await c.send('ping');
        await desktop.emit(LinkEvents.session, {
          'session': 's',
          'start': 1,
          'count': 1,
          'items': [],
          'partial': true,
          'append': {
            'index': 0,
            'path': ['text'],
            'text': 'i',
          },
        });
        for (
          var i = 0;
          i < 100 && map(c.items.firstOrNull)['text'] != 'hi';
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(map(c.items.single)['text'], 'hi');
        final previous = desktop;
        await previous.close();
        for (var i = 0; i < 200; i++) {
          if (desktop != previous && c.online && c.update?.session == 's') {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(desktop, isNot(same(previous)));
        expect(c.online, isTrue, reason: c.error);
        expect(c.update?.session, 's');
        await desktop.emit(LinkEvents.unpaired);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(c.online, isFalse);
        expect(c.retryIn, isNull);
        expect(c.session, isNull);
      },
      skip: indirect && binary == null
          ? 'Set BAOCODE_RELAY for a real relay test'
          : false,
      timeout: const Timeout(Duration(seconds: 65)),
    );
  }
}
