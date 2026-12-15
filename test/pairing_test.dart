import 'dart:io';
import 'dart:typed_data';

import 'package:bao_link/bao_link_io.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart' as qr;

void main() {
  final key = LinkIdentity.generate();
  final expired = PairingOffer(
    name: '工作电脑',
    key: key.publicKey,
    token: randomBytes(16),
    expires: DateTime(2020),
    relays: defaultLinkRelays,
  );
  void checkScreenshot(String uri) {
    final code = qr.Encoder.encode(uri, qr.ErrorCorrectionLevel.m).matrix!;
    final png = img.Image(
      width: (code.width + 8) * 5,
      height: (code.height + 8) * 5,
    );
    img.fill(png, color: img.ColorRgb8(255, 255, 255));
    for (int y = 0; y < code.height; y++) {
      for (int x = 0; x < code.width; x++) {
        if (code.get(x, y) == 1) {
          img.fillRect(
            png,
            x1: 20 + x * 5,
            y1: 20 + y * 5,
            x2: 24 + x * 5,
            y2: 24 + y * 5,
            color: img.ColorRgb8(0, 0, 0),
          );
        }
      }
    }
    expect(scan(img.encodePng(png)), uri);
  }

  test('decode pairing URL from QR screenshot', () {
    checkScreenshot(expired.uri);
  });
  test('read a cropped QR when automatic grid detection fails', () {
    checkScreenshot(
      PairingOffer(
        name: '工作电脑',
        key: LinkIdentity.fromPrivateKey(Uint8List(32)).publicKey,
        token: Uint8List(16)..[0] = 12,
        expires: DateTime(2020),
        relays: defaultLinkRelays,
      ).uri,
    );
  });
  test('reject expired codes before network access', () async {
    final c = Controller(
      LinkStore(File('unused'), key),
      bind: (_, _) => fail('unexpected network access'),
    );
    await expectLater(c.pair(expired.uri), throwsA(contains('过期')));
    expect(c.device, isNull);
    c.dispose();
  });
  test('persist device hints separately from private identity', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LinkStore(File('${dir.path}/devices.json'), key);
    store.hosts[key.id] = const DeviceInfo(
      name: 'Test',
      kind: 'mac',
      system: 'Mac',
      direct: true,
      addrs: ['127.0.0.1:88'],
    );
    store.last = key.id;
    store.save();
    store.save();
    expect(
      store.file.readAsStringSync(),
      isNot(contains(encodeKey(key.privateKey))),
    );
    expect(store.file.readAsStringSync(), contains(key.id));
  });
}
