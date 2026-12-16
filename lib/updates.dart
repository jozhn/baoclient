import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:baocode/update/update_settings.dart';
import 'package:baocode/update/update_signature.dart' show UpdateSignature;
import 'package:baocode/update/version.dart' show AppVersion;
import 'package:baocode/workspace/window_controls.dart' show WindowControls;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'linux_update.dart';

export 'package:baocode/update/update_settings.dart' show UpdateMode;

const repository = 'https://github.com/jozhn/baoclient';
const updateHost = 'dl.bytegame.net';
const mirrorPublicKey = '8o0pVo6qmrp9Kxmj0QWF8vzqI6VCDOY3wgNTslB7uUI=';
const appVersion = String.fromEnvironment('FLUTTER_BUILD_NAME');
const buildNumber = String.fromEnvironment('FLUTTER_BUILD_NUMBER');

enum UpdateStatus {
  idle,
  checking,
  empty,
  current,
  available,
  unsupported,
  downloading,
  ready,
  installing,
  installFailed,
  readOnlyInstall,
  failed,
  rateLimited,
  unverified,
  corrupt,
  storage,
}

class Release {
  Release._(
    this.version,
    this.tag,
    this.notes,
    this.installer,
    this.hasSums,
    this.fromMirror,
  );

  final bool fromMirror;

  final AppVersion version;
  final String tag;
  final String notes;
  final ({String name, int size, String? digest})? installer;
  final bool hasSums;

  String get url => '$repository/releases/tag/$tag';
  Uri asset(String name) =>
      Uri.parse('$repository/releases/download/$tag/$name');
  Uri mirrorAsset(String name, String hash) =>
      Uri.https(updateHost, '/releases/$tag/$name', {'sha256': hash});

  // Use the exact names produced by tool/package_*. Never derive a local
  // path or download origin from an arbitrary asset URL.
  static List<String> packages(
    AppVersion version,
    Abi abi, {
    bool portableLinux = false,
  }) {
    final prefix = 'BaoClient-$version-';
    final linuxFormat = portableLinux ? 'tar.gz' : 'deb';
    return switch (abi) {
      Abi.windowsX64 => ['${prefix}windows-x64-setup.exe'],
      Abi.windowsArm64 => ['${prefix}windows-arm64-setup.exe'],
      Abi.linuxX64 => ['${prefix}linux-amd64.$linuxFormat'],
      Abi.linuxArm64 => ['${prefix}linux-arm64.$linuxFormat'],
      Abi.macosArm64 || Abi.macosX64 => [
        for (final format in ['zip', 'dmg']) ...[
          '${prefix}macos-universal.$format',
          '${prefix}macos-${abi == Abi.macosArm64 ? 'arm64' : 'x64'}.$format',
        ],
      ],
      _ => [],
    };
  }

  static Release? latest(
    List<dynamic> items,
    Abi abi, {
    bool fromMirror = false,
    bool portableLinux = false,
  }) {
    Release? newest;
    for (final item in items.whereType<Map>()) {
      if (item['draft'] != false || item['prerelease'] != false) continue;
      final tag = item['tag_name'];
      if (tag is! String ||
          !RegExp(r'^v?\d{1,9}\.\d{1,9}\.\d{1,9}$').hasMatch(tag)) {
        continue;
      }
      final version = AppVersion.parse(tag);
      if (newest != null && newest.version >= version) continue;
      final assets = {
        for (final asset in (item['assets'] as List).whereType<Map>())
          if (asset['state'] == 'uploaded') asset['name']: asset,
      };
      final name = packages(
        version,
        abi,
        portableLinux: portableLinux,
      ).where(assets.containsKey).firstOrNull;
      final size = assets[name]?['size'];
      final digest = assets[name]?['digest'];
      newest = Release._(
        version,
        tag,
        (item['body'] as String? ?? '').trim(),
        name != null && size is int && size > 0 && size <= 1024 * 1024 * 1024
            ? (name: name, size: size, digest: digest as String?)
            : null,
        assets.containsKey('SHA256SUMS.txt'),
        fromMirror,
      );
    }
    return newest;
  }
}

Future<void> Function(File)? get desktopInstaller {
  if (Platform.isWindows) return installWindowsUpdate;
  if (Platform.isLinux) return installLinuxUpdate;
  if (Platform.isMacOS) return installMacUpdate;
  return null;
}

Future<void> installMacUpdate(File package) =>
    WindowControls.channelFor(0)
        .invokeMethod<void>('installUpdate', package.absolute.path);

Future<void> installWindowsUpdate(File package) async {
  final target = File(Platform.resolvedExecutable).parent;
  final portable = !await File(p.join(target.path, 'unins000.exe')).exists();
  await Process.start(
    package.absolute.path,
    [
      '/SILENT',
      '/SUPPRESSMSGBOXES',
      '/NORESTART',
      '/NOCLOSEAPPLICATIONS',
      '/NORESTARTAPPLICATIONS',
      '/DIR=${target.path}',
      '/LOG=${p.join(package.parent.path, 'install.log')}',
      '/WAITPID=$pid',
      '/RELAUNCH=1',
      if (portable) '/PORTABLE=1',
    ],
    workingDirectory: package.parent.path,
    mode: ProcessStartMode.detached,
  );
  await WindowControls.windowCommand('quit');
}

class ClientUpdates extends ChangeNotifier {
  ClientUpdates(
    this.directory, {
    required this.mode,
    this.lastChecked,
    this.onChecked,
    this.installer,
    this.portableLinux = false,
    this.version = appVersion,
    this.clientFactory = http.Client.new,
    this.useMirror = false,
    this.publicKey = mirrorPublicKey,
    Abi? abi,
  }) : abi = abi ?? Abi.current();

  final Directory directory;
  final Abi abi;
  final bool portableLinux;
  final String version;
  final bool useMirror;
  final String publicKey;
  final http.Client Function() clientFactory;
  final void Function(DateTime)? onChecked;
  final Future<void> Function(File)? installer;
  String? _expectedHash;
  DateTime? lastChecked;
  UpdateMode mode;
  UpdateStatus status = UpdateStatus.idle;
  Release? release;
  int percent = 0;
  Timer? _timer;
  http.Client? _active;
  static const timeout = Duration(seconds: 30);

  bool get busy => _active != null || status == UpdateStatus.installing;

  bool get canInstall =>
      installer != null &&
      (status == UpdateStatus.ready || status == UpdateStatus.installFailed) &&
      release?.installer?.name.endsWith('.dmg') == false;

  Future<void> installAndRestart() async {
    if (!canInstall) return;
    final package = release!.installer!;
    final file = File(p.join(directory.path, package.name));
    _set(UpdateStatus.installing);
    // A downloaded installer may have sat in the cache for days.
    try {
      if (!await _verified(file, package.size, _expectedHash!)) {
        _set(UpdateStatus.corrupt);
        return;
      }
    } on FileSystemException {
      _set(UpdateStatus.corrupt);
      return;
    }
    try {
      await installer!(file);
    } on PlatformException catch (error) {
      _set(switch (error.code) {
        'cancelled' => UpdateStatus.ready,
        'read_only' => UpdateStatus.readOnlyInstall,
        _ => UpdateStatus.installFailed,
      });
    } catch (_) {
      _set(UpdateStatus.installFailed);
    }
  }

  void start() {
    if (mode != UpdateMode.automatic || _timer != null) return;
    _timer = Timer.periodic(const Duration(minutes: 30), (_) => check());
    unawaited(check());
  }

  void setMode(UpdateMode value) {
    if (mode == value) return;
    mode = value;
    _cancel();
    if (status != UpdateStatus.ready && status != UpdateStatus.installing) {
      status =
          value == UpdateMode.manual &&
              (status == UpdateStatus.available ||
                  status == UpdateStatus.downloading)
          ? UpdateStatus.available
          : UpdateStatus.idle;
    }
    notifyListeners();
    start();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _active?.close();
    _active = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  Future<Release?> _latest(http.Client client) async {
    if (useMirror) {
      try {
        final data = await _read(
          client,
          Uri.https(updateHost, '/latest.json'),
        ).timeout(const Duration(seconds: 8));
        final release = _signedRelease(data);
        if (release != null &&
            (release.version <= AppVersion.parse(version) ||
                _validDigest(release.installer?.digest))) {
          return release;
        }
      } catch (_) {
        // A missing, invalid or unreachable mirror must not block GitHub.
        _ensureActive(client);
      }
    }
    return _githubLatest(client);
  }

  Release? _signedRelease(String data) {
    final envelope = jsonDecode(data) as Map;
    final payload = envelope['payload'] as String;
    if (!UpdateSignature.verify(
      payload: utf8.encode(payload),
      signature: envelope['signature'] as String,
      publicKey: publicKey,
    )) {
      return null;
    }
    final items = jsonDecode(payload) as List;
    if (items.length != 1) return null;
    return Release.latest(
      items,
      abi,
      fromMirror: true,
      portableLinux: portableLinux,
    );
  }

  Future<Release?> _githubLatest(http.Client client) async {
    final data = await _read(
      client,
      Uri.https('api.github.com', '/repos/jozhn/baoclient/releases', {
        'per_page': '30',
      }),
    );
    return Release.latest(
      jsonDecode(data) as List,
      abi,
      portableLinux: portableLinux,
    );
  }

  Future<void> check() => _run((client) async {
    _set(UpdateStatus.checking);
    final latest = await _latest(client);
    _ensureActive(client);
    lastChecked = DateTime.now();
    onChecked?.call(lastChecked!);
    return _resolve(client, latest, download: mode == UpdateMode.automatic);
  });

  Future<UpdateStatus> _resolve(
    http.Client client,
    Release? latest, {
    required bool download,
  }) async {
    _ensureActive(client);
    release = latest;
    if (latest == null) return UpdateStatus.empty;
    if (latest.version <= AppVersion.parse(version)) {
      return UpdateStatus.current;
    }
    if (latest.installer == null) return UpdateStatus.unsupported;
    if (!download) return UpdateStatus.available;
    return _download(client, latest);
  }

  Future<void> download() async {
    if (status == UpdateStatus.available) {
      await _run((client) => _download(client, release!));
    }
  }

  void _set(UpdateStatus value) {
    status = value;
    notifyListeners();
  }

  void _ensureActive(http.Client client) {
    if (_active != client) throw const HttpException('Cancelled');
  }

  Future<void> _run(Future<UpdateStatus> Function(http.Client) task) async {
    if (busy || mode == UpdateMode.none) return;
    final client = _active = clientFactory();
    UpdateStatus result;
    try {
      result = await task(client);
    } on UpdateStatus catch (s) {
      result = s;
    } on FileSystemException {
      result = UpdateStatus.storage;
    } catch (_) {
      result = UpdateStatus.failed;
    } finally {
      client.close();
    }
    if (_active == client) {
      _active = null;
      _set(result);
    }
  }

  Future<Stream<List<int>>> _get(http.Client client, Uri uri) async {
    for (var hops = 0; hops < 5; hops++) {
      _ensureActive(client);
      final request = http.Request('GET', uri)..followRedirects = false;
      request.headers['User-Agent'] = 'BaoClient/$version';
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode == 200) return response.stream.timeout(timeout);
      if (response.statusCode == 429 ||
          response.headers['x-ratelimit-remaining'] == '0') {
        throw UpdateStatus.rateLimited;
      }
      final location = response.headers['location'];
      if (uri.host == updateHost || !response.isRedirect || location == null) {
        break;
      }
      uri = uri.resolve(location);
      if (uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          uri.port != 443 ||
          !(uri.host == 'github.com' ||
              uri.host.endsWith('.githubusercontent.com'))) {
        break;
      }
      await response.stream.timeout(timeout).drain<void>();
    }
    throw UpdateStatus.failed;
  }

  Future<String> _read(http.Client client, Uri uri) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in await _get(client, uri)) {
      if (bytes.length + chunk.length > 8 * 1024 * 1024) {
        throw UpdateStatus.failed;
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  static bool _validDigest(String? digest) =>
      digest != null && RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest);

  Future<String> _hash(http.Client client, Release release) async {
    final package = release.installer!;
    if (package.digest case final digest?) {
      if (_validDigest(digest)) {
        return digest.substring(7).toLowerCase();
      }
    } else if (release.hasSums) {
      final sums = await _read(client, release.asset('SHA256SUMS.txt'));
      for (final line in const LineSplitter().convert(sums)) {
        final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(\S+)$')
            .firstMatch(line);
        if (match != null && match[2] == package.name) {
          return match[1]!.toLowerCase();
        }
      }
    }
    throw UpdateStatus.unverified;
  }

  static Future<bool> _verified(File file, int size, String expected) async =>
      await file.length() == size &&
      (await sha256.bind(file.openRead()).first).toString() == expected;

  Future<UpdateStatus> _download(http.Client client, Release release) async {
    final package = release.installer!;
    percent = 0;
    _set(UpdateStatus.downloading);
    final expected = await _hash(client, release);
    _ensureActive(client);
    _expectedHash = expected;
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, package.name));
    Future<bool> verified(File f) => _verified(f, package.size, expected);

    if (await file.exists() && await verified(file)) return UpdateStatus.ready;
    if (release.fromMirror) {
      try {
        return await _receive(
          client,
          release.mirrorAsset(package.name, expected),
          package.size,
          file,
          verified,
        );
      } on FileSystemException {
        rethrow;
      } catch (_) {
        _ensureActive(client);
        percent = 0;
        notifyListeners();
        // Re-resolve the release and checksum from the fallback source.
        return _resolve(client, await _githubLatest(client), download: true);
      }
    }
    return _receive(
      client,
      release.asset(package.name),
      package.size,
      file,
      verified,
    );
  }

  Future<UpdateStatus> _receive(
    http.Client client,
    Uri source,
    int size,
    File file,
    Future<bool> Function(File) verified,
  ) async {
    _ensureActive(client);
    final temp = await directory.createTemp('partial-');
    try {
      final partial = File('${temp.path}/package.part');
      final stream = await _get(client, source);
      var received = 0;
      await stream
          .map((chunk) {
            _ensureActive(client);
            received += chunk.length;
            if (received > size) throw UpdateStatus.corrupt;
            final next = received * 100 ~/ size;
            if (percent != next) {
              percent = next;
              notifyListeners();
            }
            return chunk;
          })
          .pipe(partial.openWrite());
      if (!await verified(partial)) throw UpdateStatus.corrupt;
      _ensureActive(client);
      await partial.rename(file.path);
      return UpdateStatus.ready;
    } finally {
      await temp.delete(recursive: true);
    }
  }
}
