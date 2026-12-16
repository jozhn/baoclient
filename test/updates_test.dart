import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:bao_link/bao_link.dart' show LinkIdentity;
import 'package:baoclient/client.dart' show Controller, LinkStore;
import 'package:baoclient/main.dart' show BaoApp;
import 'package:baoclient/updates.dart';
import 'package:baocode/theme/workbench_theme.dart' show WorkbenchThemeService;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:baocode/update/update_signature.dart' show UpdateSignature;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _UpdateController extends Controller {
  _UpdateController(super.store, this.service);
  final ClientUpdates service;

  @override
  ClientUpdates get updates => service;
}

class _CountingUpdates extends ClientUpdates {
  _CountingUpdates(super.directory) : super(mode: UpdateMode.automatic);

  int checks = 0;

  @override
  Future<void> check() async {
    checks++;
  }
}

void main() {
  const name = 'BaoClient-0.2.0-windows-x64-setup.exe';
  final bytes = utf8.encode('Installer');
  final hash = sha256.convert(bytes).toString();
  Map<String, Object> release({
    String version = 'v0.2.0',
    String file = name,
    bool sums = false,
    bool missing = false,
    bool draft = false,
    bool preview = false,
  }) => {
    'tag_name': version,
    'draft': draft,
    'prerelease': preview,
    'body': '## Improvements\n- Better pairing',
    'assets': [
      {
        'state': 'uploaded',
        'name': file,
        'size': bytes.length,
        if (!sums && !missing) 'digest': 'sha256:$hash',
      },
      if (sums) {'name': 'SHA256SUMS.txt', 'state': 'uploaded'},
    ],
  };
  late Directory dir;
  late List<Uri> requests;
  late List<Object> data;
  late String payload;
  late ClientUpdates updates;
  late List<File> installs;
  setUp(() {
    installs = [];
    dir = Directory.systemTemp.createTempSync('bao-updates-');
    requests = [];
    data = [release()];
    payload = 'Installer';
    updates = ClientUpdates(
      dir,
      mode: UpdateMode.automatic,
      installer: (file) async => installs.add(file),
      version: '0.1.0',
      abi: Abi.windowsX64,
      clientFactory: () => MockClient((request) async {
        requests.add(request.url);
        if (request.url.host == 'api.github.com') {
          return http.Response(jsonEncode(data), 200);
        }
        if (request.url.path.endsWith('SHA256SUMS.txt')) {
          return http.Response('$hash  $name\n', 200);
        }
        return http.Response(payload, 200);
      }),
    );
  });
  tearDown(() {
    updates.dispose();
    dir.deleteSync(recursive: true);
  });

  final seed = UpdateSignature.generateSeed();
  final publicKey = UpdateSignature.publicKeyOf(seed);
  String signed(String text) => jsonEncode({
    'payload': text,
    'signature': UpdateSignature.sign(payload: utf8.encode(text), seed: seed),
  });

  ClientUpdates mirrored(http.Response Function(Uri) handler) {
    final service = ClientUpdates(
      dir,
      mode: UpdateMode.automatic,
      useMirror: true,
      publicKey: publicKey,
      version: '0.1.0',
      abi: Abi.windowsX64,
      clientFactory: () => MockClient((request) async {
        requests.add(request.url);
        return handler(request.url);
      }),
    );
    addTearDown(service.dispose);
    return service;
  }

  test('mirror serves metadata and verified assets without a GitHub request', () async {
    final manifest = signed(
      '  ${jsonEncode(data).replaceFirst('Better pairing', '配对').replaceFirst(hash, hash.toUpperCase())}\n',
    );
    final service = mirrored(
      (uri) => uri.path == '/latest.json'
          ? http.Response.bytes(utf8.encode(manifest), 200)
          : http.Response(payload, 200),
    );
    await service.check();
    expect(service.status, UpdateStatus.ready);
    expect(requests.map((u) => u.toString()), [
      'https://$updateHost/latest.json',
      'https://$updateHost/releases/v0.2.0/$name?sha256=$hash',
    ]);
  });

  test('a missing or invalid mirror manifest falls back to GitHub', () async {
    for (final bad in [
      '[]',
      '<html>',
      jsonEncode(data),
      signed(jsonEncode([release(missing: true)])),
      signed(jsonEncode([release(), release()])),
      signed('[]'),
      signed('not JSON'),
    ]) {
      requests.clear();
      final service = mirrored(
        (uri) =>
            http.Response(uri.host == updateHost ? bad : jsonEncode(data), 200),
      );
      service.setMode(UpdateMode.manual);
      await service.check();
      expect(service.status, UpdateStatus.available);
      expect(requests.map((u) => u.host), [updateHost, 'api.github.com']);
    }
  });

  test('tampered signed payload bypasses mirror downloads', () async {
    final tampered = signed(jsonEncode(data))
        .replaceFirst('Better pairing', 'Changed');
    final service = mirrored(
      (uri) => http.Response(switch (uri.host) {
        updateHost => tampered,
        'api.github.com' => jsonEncode(data),
        _ => payload,
      }, 200),
    );
    await service.check();
    expect(service.status, UpdateStatus.ready);
    expect(service.release!.notes, contains('Better pairing'));
    expect(requests.map((u) => u.host), [
      updateHost,
      'api.github.com',
      'github.com',
    ]);
  });

  test('corrupt CDN data triggers a fresh GitHub checksum lookup', () async {
    final manifest = signed(jsonEncode(data).replaceFirst(hash, '0' * 64));
    final service = mirrored((uri) {
      if (uri.path == '/latest.json') return http.Response(manifest, 200);
      if (uri.host == 'api.github.com') {
        return http.Response(jsonEncode(data), 200);
      }
      return http.Response(uri.host == updateHost ? 'incorrect' : payload, 200);
    });
    service.setMode(UpdateMode.manual);
    await service.check();
    expect(service.status, UpdateStatus.available);
    await service.download();
    expect(service.status, UpdateStatus.ready);
    expect(requests.map((u) => u.host), [
      updateHost,
      updateHost,
      'api.github.com',
      'github.com',
    ]);
    expect(File('${dir.path}/$name').readAsBytesSync(), bytes);
    expect(dir.listSync(), hasLength(1));
  });

  test('selects stable semver and exact platform, including Universal', () {
    for (final entry in {
      Abi.windowsX64: 'windows-x64-setup.exe',
      Abi.windowsArm64: 'windows-arm64-setup.exe',
      Abi.macosX64: 'macos-universal.dmg',
      Abi.macosArm64: 'macos-arm64.dmg',
      Abi.linuxX64: 'linux-amd64.deb',
      Abi.linuxArm64: 'linux-arm64.deb',
    }.entries) {
      final file = 'BaoClient-0.10.0-${entry.value}';
      final item = Release.latest([
        release(version: 'v9.0.0', draft: true),
        release(version: 'v1.0.0', preview: true),
        release(version: 'v2.0.0-rc'),
        release(version: '3.0.0/../'),
        release(version: '0.10.0', file: file),
        release(version: 'v0.9.0'),
      ], entry.key)!;
      expect(item.installer!.name, file);
      expect(item.tag, '0.10.0');
    }
  });

  test('macOS prefers the app ZIP, Linux keeps the current install type', () {
    final item = release();
    final assets = item['assets'] as List;
    for (final suffix in [
      'macos-universal.dmg',
      'macos-x64.zip',
      'macos-universal.zip',
      'linux-amd64.deb',
      'linux-amd64.tar.gz',
      'linux-arm64.deb',
      'linux-arm64.tar.gz',
    ]) {
      assets.addAll(release(file: 'BaoClient-0.2.0-$suffix')['assets'] as List);
    }
    for (final abi in [Abi.macosX64, Abi.macosArm64]) {
      expect(
        Release.latest([item], abi)!.installer!.name,
        'BaoClient-0.2.0-macos-universal.zip',
      );
    }
    for (final abi in [Abi.linuxX64, Abi.linuxArm64]) {
      final arch = abi == Abi.linuxX64 ? 'amd64' : 'arm64';
      expect(
        Release.latest([item], abi)!.installer!.name,
        'BaoClient-0.2.0-linux-$arch.deb',
      );
      expect(
        Release.latest([item], abi, portableLinux: true)!.installer!.name,
        'BaoClient-0.2.0-linux-$arch.tar.gz',
      );
    }
  });

  test('portable Linux uses the tarball on both the signed mirror and GitHub fallback', () async {
    const archive = 'BaoClient-0.2.0-linux-arm64.tar.gz';
    final item = release(file: 'BaoClient-0.2.0-linux-arm64.deb');
    (item['assets'] as List).addAll(release(file: archive)['assets'] as List);
    final metadata = jsonEncode([item]);
    final service = ClientUpdates(
      dir,
      mode: UpdateMode.automatic,
      version: '0.1.0',
      useMirror: true,
      publicKey: publicKey,
      abi: Abi.linuxArm64,
      portableLinux: true,
      installer: (file) async => installs.add(file),
      clientFactory: () => MockClient((request) async {
        final uri = request.url;
        requests.add(uri);
        if (uri.path == '/latest.json') {
          return http.Response(signed(metadata), 200);
        }
        if (uri.host == 'api.github.com') return http.Response(metadata, 200);
        return http.Response(uri.host == updateHost ? 'corrupt' : payload, 200);
      }),
    );
    addTearDown(service.dispose);
    await service.check();
    expect(service.status, UpdateStatus.ready);
    expect(requests.where((uri) => uri.path.endsWith(archive)), hasLength(2));
    await service.installAndRestart();
    expect(installs.single.path, endsWith(archive));
  });

  test(
    'a DMG-only release remains available for manual installation',
    () async {
      data = [release(file: 'BaoClient-0.2.0-macos-universal.dmg')];
      final service = ClientUpdates(
        dir,
        mode: UpdateMode.automatic,
        abi: Abi.macosX64,
        version: '0.1.0',
        installer: (file) async => installs.add(file),
        clientFactory: updates.clientFactory,
      );
      addTearDown(service.dispose);
      await service.check();
      expect(service.status, UpdateStatus.ready);
      expect(service.canInstall, isFalse);
      await service.installAndRestart();
      expect(installs, isEmpty);
    },
  );

  testWidgets('checks immediately and every 30 minutes until disabled', (
    tester,
  ) async {
    final service = _CountingUpdates(dir);
    addTearDown(service.dispose);
    service.start();
    service.start();
    expect(service.checks, 1);
    await tester.pump(const Duration(minutes: 29, seconds: 59));
    expect(service.checks, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(service.checks, 2);
    await tester.pump(const Duration(minutes: 30));
    expect(service.checks, 3);
    service.setMode(UpdateMode.none);
    await tester.pump(const Duration(minutes: 30));
    expect(service.checks, 3);
  });

  for (final fromSettings in [false, true]) {
    testWidgets(
      'one click installs from ${fromSettings ? 'settings' : 'the notification'}',
      (tester) async {
        await tester.runAsync(WorkbenchThemeService.instance.initialize);
        final launched = (await tester.runAsync(
          () async => Completer<File>(),
        ))!;
        final service = ClientUpdates(
          dir,
          mode: UpdateMode.automatic,
          version: '0.1.0',
          abi: Abi.windowsX64,
          clientFactory: updates.clientFactory,
          installer: (file) async => launched.complete(file),
        );
        final controller = _UpdateController(
          LinkStore(File('${dir.path}/devices.json'), LinkIdentity.generate()),
          service,
        );
        await tester.pumpWidget(BaoApp(controller, discover: false));
        await tester.pumpAndSettle();
        await tester.runAsync(service.check);
        await tester.pumpAndSettle();
        expect(find.text('安装并重启'), findsOneWidget);
        if (fromSettings) {
          await tester.tap(find.text('查看'));
          await tester.pumpAndSettle();
          expect(find.text('检查更新'), findsOneWidget);
        }
        expect(launched.isCompleted, isFalse);
        await tester.runAsync(() async {
          await tester.tap(find.text('安装并重启'));
          final file = await launched.future.timeout(
            const Duration(seconds: 3),
          );
          expect(file.readAsBytesSync(), bytes);
        });
        await tester.pumpAndSettle();
        expect(service.status, UpdateStatus.installing);
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  }

  testWidgets(
    'macOS sends the verified ZIP to the native updater and permits cancellation',
    (tester) async {
      const channel = MethodChannel('baocode/window');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (calls.length == 1) throw PlatformException(code: 'cancelled');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const zip = 'BaoClient-0.2.0-macos-universal.zip';
      data = [release(file: zip)];
      final service = ClientUpdates(
        dir,
        mode: UpdateMode.automatic,
        abi: Abi.macosArm64,
        version: '0.1.0',
        installer: installMacUpdate,
        clientFactory: updates.clientFactory,
      );
      addTearDown(service.dispose);
      await tester.runAsync(() async {
        await service.check();
        expect(calls, isEmpty);
        await service.installAndRestart();
        expect(service.status, UpdateStatus.ready);
        expect(service.busy, isFalse);
        await service.installAndRestart();
      });
      expect(calls, hasLength(2));
      expect(calls.last.method, 'installUpdate');
      expect(File(calls.last.arguments as String).readAsBytesSync(), bytes);
      expect(service.status, UpdateStatus.installing);
      expect(requests, hasLength(2));
    },
  );

  test(
    'read-only macOS installs keep the ZIP for manual installation',
    () async {
      const zip = 'BaoClient-0.2.0-macos-universal.zip';
      data = [release(file: zip)];
      final service = ClientUpdates(
        dir,
        mode: UpdateMode.automatic,
        abi: Abi.macosX64,
        version: '0.1.0',
        installer: (_) async => throw PlatformException(code: 'read_only'),
        clientFactory: updates.clientFactory,
      );
      addTearDown(service.dispose);
      await service.check();
      await service.installAndRestart();
      expect(service.status, UpdateStatus.readOnlyInstall);
      expect(service.canInstall, isFalse);
      expect(service.busy, isFalse);
      expect(File('${dir.path}/$zip').readAsBytesSync(), bytes);
    },
  );

  test('only an explicit install starts the verified package, once', () async {
    await updates.installAndRestart();
    expect(installs, isEmpty);
    data = [release(sums: true)];
    await updates.check();
    expect(updates.canInstall, isTrue);
    expect(installs, isEmpty);
    final first = updates.installAndRestart();
    expect(updates.busy, isTrue);
    await updates.installAndRestart();
    await updates.check();
    await first;
    expect(updates.status, UpdateStatus.installing);
    expect(installs.single.readAsBytesSync(), bytes);
    expect(requests, hasLength(3));
  });

  test('a missing or changed file cannot be launched from the cache', () async {
    final file = File('${dir.path}/$name');
    await updates.check();
    file.writeAsStringSync('installer'); // Same length, different hash.
    await updates.installAndRestart();
    expect(updates.status, UpdateStatus.corrupt);
    await updates.check();
    expect(updates.canInstall, isTrue);
    file.deleteSync();
    await updates.installAndRestart();
    expect(updates.status, UpdateStatus.corrupt);
    expect(installs, isEmpty);
  });

  test('a failed launch allows retry without another download', () async {
    final service = ClientUpdates(
      dir,
      mode: UpdateMode.automatic,
      version: '0.1.0',
      abi: Abi.windowsX64,
      installer: (file) async {
        installs.add(file);
        if (installs.length == 1) throw ProcessException(file.path, []);
      },
      clientFactory: updates.clientFactory,
    );
    addTearDown(service.dispose);
    await service.check();
    await service.installAndRestart();
    expect(service.status, UpdateStatus.installFailed);
    expect(service.busy, isFalse);
    await service.installAndRestart();
    expect(service.status, UpdateStatus.installing);
    expect(installs, hasLength(2));
    expect(requests, hasLength(2));
  });

  test('auto downloads once, verifies and reuses package', () async {
    await updates.check();
    expect(updates.status, UpdateStatus.ready);
    expect(updates.release!.notes, contains('Better pairing'));
    expect(File('${dir.path}/$name').readAsBytesSync(), bytes);
    expect(
      requests.last.toString(),
      '$repository/releases/download/v0.2.0/$name',
    );
    await updates.check();
    expect(updates.status, UpdateStatus.ready);
    expect(requests.length, 3);
  });

  test(
    'manual does not download until requested, and off makes no requests',
    () async {
      updates.setMode(UpdateMode.manual);
      updates.start();
      expect(requests, isEmpty);
      data = [release(sums: true)];
      await updates.check();
      expect(requests.length, 1);
      expect(updates.status, UpdateStatus.available);
      await updates.download();
      expect(updates.status, UpdateStatus.ready);
      expect(requests.length, 3);
      updates.setMode(UpdateMode.none);
      await updates.check();
      expect(requests.length, 3);
    },
  );

  test(
    'rejects missing hash and tampered downloads and removes partial files',
    () async {
      data = [release(missing: true)];
      await updates.check();
      expect(updates.status, UpdateStatus.unverified);
      expect(requests.length, 1);
      data = [release()];
      for (final value in ['incorrect', 'short', 'far too long']) {
        payload = value;
        await updates.check();
        expect(updates.status, UpdateStatus.corrupt);
        expect(dir.listSync(), isEmpty);
      }
    },
  );

  test('no release, current version and absent package are distinct', () async {
    data = [];
    await updates.check();
    expect(updates.status, UpdateStatus.empty);
    data = [release(version: 'v0.1.0')];
    await updates.check();
    expect(updates.status, UpdateStatus.current);
    data = [release(file: 'other.exe')];
    await updates.check();
    expect(updates.status, UpdateStatus.unsupported);
    expect(requests.length, 3);
  });

  test('rate limiting does not mark a release check as successful', () async {
    final service = ClientUpdates(
      dir,
      mode: UpdateMode.manual,
      version: '0.1.0',
      clientFactory: () => MockClient(
        (_) async => http.Response(
          'Rate limited',
          403,
          headers: {'x-ratelimit-remaining': '0'},
        ),
      ),
    );
    await service.check();
    expect(service.status, UpdateStatus.rateLimited);
    expect(service.lastChecked, isNull);
    service.dispose();
  });

  test('only follows HTTPS redirects to GitHub release storage', () async {
    for (final origin in [
      'https://untrusted.invalid',
      'http://github.com',
      'https://release-assets.githubusercontent.com',
    ]) {
      final service = ClientUpdates(
        dir,
        mode: UpdateMode.automatic,
        version: '0.1.0',
        abi: Abi.windowsX64,
        clientFactory: () => MockClient((request) async {
          requests.add(request.url);
          if (request.url.host == 'api.github.com') {
            return http.Response(jsonEncode(data), 200);
          }
          if (request.url.scheme == 'https' &&
              request.url.host == 'github.com') {
            return http.Response(
              '',
              302,
              isRedirect: true,
              headers: {'location': '$origin/download'},
            );
          }
          return http.Response(payload, 200);
        }),
      );
      requests.clear();
      await service.check();
      final valid = origin.endsWith('.githubusercontent.com');
      expect(service.status, valid ? UpdateStatus.ready : UpdateStatus.failed);
      expect(requests.length, valid ? 3 : 2);
      service.dispose();
    }
  });

  test(
    'switching off cancels startup check, prevents duplicate checks',
    () async {
      final delayed = Completer<http.Response>();
      var count = 0;
      final service = ClientUpdates(
        dir,
        mode: UpdateMode.automatic,
        version: '0.1.0',
        clientFactory: () => MockClient((req) async {
          count++;
          return delayed.future;
        }),
      );
      service.start();
      await service.check();
      await Future<void>.delayed(Duration.zero);
      service.setMode(UpdateMode.none);
      delayed.complete(http.Response(jsonEncode(data), 200));
      await Future<void>.delayed(Duration.zero);
      expect(count, 1);
      expect(service.status, UpdateStatus.idle);
      expect(service.release, isNull);
      service.dispose();
    },
  );
}
