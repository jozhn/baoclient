import 'strings.dart';
import 'updates.dart';

import 'dart:async';

import 'dart:convert';
import 'dart:io';

import 'package:bao_link/bao_link_io.dart';
import 'package:baocode/notifications/attention_settings.dart';
import 'package:baocode/theme/workbench_theme.dart' show ColorThemeStorage;
import 'package:baocode/theme/code_font.dart' show CodeFont;
import 'package:baocode/settings/user_settings.dart' show UserSettings;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef Json = Map<String, dynamic>;
typedef Bind = Future<LinkNode> Function(LinkIdentity key, List<String> relays);
Json map(Object? data) => data is Json ? data : {};

String describe(Object error) => switch (error) {
  LinkRemoteException(:final code, :final message) => switch (code) {
    'unpaired' => ui('对方已解除配对，请重新配对'),
    'badToken' => ui('二维码已失效，请重新显示二维码并复制链接'),
    'busy' => ui('对方正在处理其他请求，请稍后重试'),
    'notPairing' => ui('请先在对方电脑上显示配对二维码'),
    'noDisplay' => ui('对方电脑没有可用显示器，请连接或唤醒显示器后重试。'),
    'rejected' => ui('对方拒绝了配对'),
    LinkErrors.notFound when message.startsWith('No agent ') => ui(
      '对方电脑上找不到此对话，请从侧栏重新选择。',
    ),
    'unknown' => ui('请升级对方电脑上的 BaoCode'),
    _ => message,
  },
  PairingVersionException() => ui('配对协议版本不兼容，请更新 BaoCode'),
  FormatException() => ui('无法识别，请检查配对链接或二维码'),
  TimeoutException() => ui('连接超时，请检查网络及对方电脑状态'),
  LinkClosedException() => ui('连接已断开'),
  _ => error.toString(),
};

class LinkStore implements ColorThemeStorage {
  LinkStore(this.file, this.key);
  late final appearance = UserSettings('${file.parent.path}/appearance.json');
  @override
  String? get colorThemeSetting => theme;
  @override
  String? get colorThemeData => null;
  @override
  bool get autoDetectColorScheme => theme == null;
  @override
  String? preferredLightColorTheme;
  @override
  String? preferredDarkColorTheme;

  @override
  Future<void> storeColorTheme({
    required String setting,
    String? data,
    bool autoDetectColorScheme = false,
    String? preferredLightColorTheme,
    String? preferredDarkColorTheme,
    bool cacheOnly = false,
  }) async {
    if (cacheOnly) return;
    theme = autoDetectColorScheme ? null : setting;
    this.preferredLightColorTheme =
        preferredLightColorTheme ?? this.preferredLightColorTheme;
    this.preferredDarkColorTheme =
        preferredDarkColorTheme ?? this.preferredDarkColorTheme;
    save();
  }

  final File file;
  final LinkIdentity key;
  final hosts = <String, DeviceInfo>{};
  // Link reports the desktop's unread status. Each controller also keeps
  // the revision it actually displayed, per host and session.
  final seen = <String, Map<String, int>>{};
  String? last, theme;
  final preferences = ValueNotifier<int>(0);
  String language = 'zh';
  double fontScale = 1;
  double codeSize = CodeFont.defaultSize;
  bool autoConnect = true;
  UpdateMode updateMode = UpdateMode.defaultMode;
  DateTime? lastChecked;
  bool discoverNearby = true;
  bool confirmScreen = false;
  bool notificationsEnabled = true;
  NotifyWhen notifyWhen = NotifyWhen.unfocused;
  String notificationSound = NotificationSoundValue.microwave;
  bool notifyInput = true;
  bool notifyDone = true;
  bool notifyBots = true;
  bool privateNotifications = false;
  static const vault = MethodChannel('baoclient/windows');

  void savePreferences() {
    save();
    preferences.value++;
  }

  void _restorePreferences(Json prefs) {
    if (prefs['language'] case final String locale
        when const {'system', 'zh', 'en'}.contains(locale)) {
      language = locale;
    }
    if (prefs['fontScale'] case final num scale when scale.isFinite) {
      fontScale = scale.clamp(0.85, 1.3).toDouble();
    }
    if (prefs['codeSize'] case final num points when points.isFinite) {
      codeSize = points.clamp(10, 20).roundToDouble();
    }
    autoConnect = prefs['autoConnect'] != false;
    updateMode = UpdateMode.parse(prefs[UpdateMode.settingKey]);
    lastChecked = DateTime.tryParse('${prefs['lastChecked']}')?.toLocal();
    discoverNearby = prefs['discoverNearby'] != false;
    confirmScreen = prefs['confirmScreen'] == true;
    final notifications = AttentionSettings.parse(prefs);
    notificationsEnabled = notifications.enabled;
    notifyWhen = notifications.when;
    notificationSound = notifications.sound;
    notifyInput = prefs['notifyInput'] != false;
    notifyDone = prefs['notifyDone'] != false;
    notifyBots = prefs['notifyBots'] != false;
    privateNotifications = prefs['privateNotifications'] == true;
  }

  static Future<LinkStore> load(Directory dir) async {
    dir.createSync(recursive: true);
    final file = File('${dir.path}/devices.json');
    final LinkIdentity key;
    if (Platform.isWindows) {
      key = LinkIdentity.fromPrivateKey(
        (await vault.invokeMethod<Uint8List>(
          'identity',
          LinkIdentity.generate().privateKey,
        ))!,
      );
    } else {
      final secret = File('${dir.path}/identity');
      if (!secret.existsSync()) {
        secret.createSync(exclusive: true);
        final result = await Process.run('/bin/chmod', ['600', secret.path]);
        if (result.exitCode != 0) {
          secret.deleteSync();
          throw 'Cannot secure identity';
        }
        secret.writeAsBytesSync(
          LinkIdentity.generate().privateKey,
          flush: true,
        );
      }
      key = LinkIdentity.fromPrivateKey(secret.readAsBytesSync());
    }
    return LinkStore.read(file, key);
  }

  factory LinkStore.read(File file, LinkIdentity key) {
    final store = LinkStore(file, key);
    if (file.existsSync()) {
      final json = map(jsonDecode(file.readAsStringSync()));
      store._restorePreferences(map(json['preferences']));
      if (json['theme'] case final String id) store.theme = id;
      if (json['lightTheme'] case final String id) {
        store.preferredLightColorTheme = id;
      }
      if (json['darkTheme'] case final String id) {
        store.preferredDarkColorTheme = id;
      }
      for (final e in map(json['hosts']).entries) {
        if (keyOfDeviceId(e.key) != null) {
          store.hosts[e.key] = DeviceInfo.fromJson(map(e.value));
          final entries = map(map(json['seen'])[e.key]);
          store.seen[e.key] = {
            for (final entry in entries.entries)
              if (entry.value is int) entry.key: entry.value as int,
          };
        }
      }
      if (store.hosts.containsKey(json['last'])) store.last = json['last'];
    }
    return store;
  }

  void save() {
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(
      jsonEncode({
        'last': last,
        'theme': ?theme,
        'lightTheme': ?preferredLightColorTheme,
        'darkTheme': ?preferredDarkColorTheme,
        'preferences': {
          'language': language,
          'fontScale': fontScale,
          'codeSize': codeSize,
          'autoConnect': autoConnect,
          UpdateMode.settingKey: updateMode.value,
          'lastChecked': ?lastChecked?.toUtc().toIso8601String(),
          'discoverNearby': discoverNearby,
          'confirmScreen': confirmScreen,
          AttentionSettings.enabledKey: notificationsEnabled,
          AttentionSettings.whenKey: notifyWhen.name,
          AttentionSettings.soundKey: notificationSound,
          'notifyInput': notifyInput,
          'notifyDone': notifyDone,
          'notifyBots': notifyBots,
          'privateNotifications': privateNotifications,
        },
        'seen': seen,
        'hosts': hosts.map((k, v) => MapEntry(k, v.toJson())),
      }),
      flush: true,
    );
    tmp.renameSync(file.path);
  }
}

class ChatDraft extends ChangeNotifier {
  String text = '';
  final attachments = <Json>[];
  // After editing a queued message, resend before the first surviving successor.
  List<String> beforeIds = const [];
  int? ref;
  String? retryId;
  bool sending = false;

  // The editor may have been replaced while this request was in flight.
  // Only its unchanged draft belongs to the receipt.
  void finishSend(String? delivered) {
    if (delivered != null && retryId == delivered) {
      attachments.clear();
      text = '';
      ref = null;
      retryId = null;
      beforeIds = const [];
    }
    sending = false;
    notifyListeners();
  }

  void restoreQueue(List<String> successors) {
    retryId = null;
    beforeIds = successors;
    notifyListeners();
  }
}

class _ModelSwitch {
  _ModelSwitch(this.target);
  final String target;
  final ready = Completer<void>();
  final done = Completer<void>();
}

class Controller extends ChangeNotifier {
  Controller(this.store, {Bind? bind})
    : bind =
          bind ??
          ((key, relays) =>
              IrohLinkNode.bind(identity: key, relays: relays, portmap: false));
  final LinkStore store;
  late final updates = ClientUpdates(
    Directory('${store.file.parent.path}/updates'),
    mode: store.updateMode,
    useMirror: true,
    installer: kReleaseMode ? desktopInstaller : null,
    portableLinux:
        Platform.isLinux &&
        Platform.resolvedExecutable != '/opt/baoclient/BaoClient',
    lastChecked: store.lastChecked,
    onChecked: (time) {
      store.lastChecked = time;
      store.save();
    },
  );
  final Bind bind;
  LinkNode? _node;
  List<String> _boundRelays = const [];
  StreamSubscription<LinkNodeInfo>? _nodeChanges;
  int _failedDials = 0;
  bool _changedDuringDial = false;
  LinkPeer? _peer;
  Timer? _retry, _stable, _resumeCooldown, _recoveryCooldown;
  int? get retryIn => _retry == null ? null : _retrySeconds;
  int _retrySeconds = 0;
  String phase = '';
  int _epoch = 0, _delay = 2;
  String? device, code;
  String? _error, _restoreError;
  String? get error => _error ?? _restoreError;
  set error(String? value) {
    _error = value;
    _restoreError = null;
  }

  bool approval = false, busy = false, online = false;
  DeviceInfo? target;
  LinkState? state;
  LinkPath route = LinkPath.none;
  final nearby = <String, LinkAdvert>{};
  String? session, project, group, bot, creating;
  LinkSessionUpdate? _update;
  LinkSessionUpdate? get update => _update;

  // Link v2 only reports settings for the active model. Remember each model's
  // actual choices (including an empty list) for this open session only.
  final _modelSettings = <String, List<LinkChoice>>{};
  List<LinkChoice>? modelSettingsFor(String model) => _modelSettings[model];
  set update(LinkSessionUpdate? value) {
    if (value == null || value.session != _update?.session) {
      _resetModels();
    }
    final previous = selectedModel;
    _update = value;
    final model = selectedModel;
    if (_pendingFast case final pending?) {
      final fast = value?.choices.where((ch) => ch.kind == 'fast').firstOrNull;
      if (model != previous ||
          fast == null ||
          fast.selected != pending.selected) {
        _pendingFast = null;
      }
    }
    if (value != null && model != null) {
      final pending = _modelSwitch;
      if (pending != null &&
          model == pending.target &&
          !pending.ready.isCompleted) {
        pending.ready.complete();
      }
      _modelSettings[model] = [
        for (final choice in value.choices)
          if (const {'context', 'effort', 'fast'}.contains(choice.kind) &&
              choice.options.isNotEmpty)
            choice,
      ];
    }
  }

  LinkChoice? get _modelChoice =>
      update?.choices.where((ch) => ch.kind == 'model').firstOrNull;
  String? get selectedModel => _modelChoice?.selected;
  _ModelSwitch? _modelSwitch, _queuedModel;
  String? get switchingModel => (_queuedModel ?? _modelSwitch)?.target;
  LinkChoice? _pendingFast;

  void _resetModels() {
    _modelSettings.clear();
    _pendingFast = null;
    _queuedModel = null;
    _modelSwitch?.done.complete();
    _modelSwitch = null;
  }

  List<Object?> items = [];
  // Keep only text recently viewed on this connection. No chat history on disk.
  final recentText = <String, String>{};
  Iterable<String> get messageText sync* {
    for (final raw in items.reversed) {
      if (raw case {'t': 'text' || 'user', 'text': final String text}) {
        yield text;
      }
    }
  }

  void _rememberMessages() {
    final id = session;
    if (id == null || bot != null || !online) return;
    recentText.remove(id);
    final buffer = StringBuffer();
    for (final text in messageText) {
      if (buffer.length + text.length > 128 * 1024) break;
      buffer.writeln(text);
    }
    if (buffer.isNotEmpty) recentText[id] = buffer.toString();
    if (recentText.length > 32) recentText.remove(recentText.keys.first);
  }

  final messages = <int, LinkGroupMessage>{};
  bool earlier = false;
  int prepended = 0;
  int _selection = 0;
  final drafts = <String, ChatDraft>{};
  LinkPeer get peer {
    if (!online || _peer == null) throw const LinkClosedException();
    return _peer!;
  }

  String get selection => '$device/$session/$bot/$group';
  SessionSummary? get summary =>
      state?.sessions.where((s) => s.id == session).firstOrNull;
  bool isUnread(SessionSummary s) {
    final viewed = store.seen[device]?[s.id];
    return s.unread &&
        (viewed == null || s.updatedAt.millisecondsSinceEpoch > viewed);
  }

  void markViewed() {
    final host = device;
    final current = summary;
    if (!online ||
        host == null ||
        current == null ||
        update?.session != current.id ||
        !isUnread(current)) {
      return;
    }
    _markSeen(host, [current]);
  }

  void markAllViewed() {
    final host = device;
    if (!online || host == null || state == null) return;
    _markSeen(host, state!.sessions.where(isUnread));
  }

  void _markSeen(String host, Iterable<SessionSummary> sessions) {
    final seen = store.seen[host] ??= {};
    for (final item in sessions) {
      seen.remove(item.id);
      seen[item.id] = item.updatedAt.millisecondsSinceEpoch;
      if (seen.length > 1000) seen.remove(seen.keys.first);
    }
    try {
      store.save();
    } on FileSystemException {
      error = ui('无法保存本地已读状态');
    }
    notifyListeners();
  }

  String get status => online
      ? switch (route.kind) {
          LinkPathKind.lan => ui('局域网直连'),
          LinkPathKind.relay => ui('经中继'),
          LinkPathKind.direct => ui('直连'),
          _ => ui('已连接'),
        }
      : code != null
      ? ui('核对安全码')
      : busy
      ? ui('正在连接…')
      : _retry != null
      ? ui('等待重连')
      : ui('未连接');

  void resetSelection() {
    session = project = bot = group = null;
    _resetHistory();
  }

  void _resetHistory() {
    _selection++;
    _restoreError = null;
    creating = null;
    update = null;
    items = [];
    messages.clear();
    earlier = false;
    prepended = 0;
  }

  void _closeNode() {
    _nodeChanges?.cancel();
    _nodeChanges = null;
    _node?.close();
    _node = null;
    _failedDials = 0;
  }

  void disconnect() {
    _resetConnection(clear: true);
    notifyListeners();
  }

  void _resetConnection({required bool clear, bool keepNode = false}) {
    _resetModels();
    recentText.clear();
    _epoch++;
    _retry?.cancel();
    _retry = null;
    _stable?.cancel();
    _peer?.close();
    _peer = null;
    if (!keepNode) _closeNode();
    route = LinkPath.none;
    busy = online = approval = false;
    _changedDuringDial = false;
    code = null;
    phase = '';
    error = null;
    if (!keepNode) {
      _resumeCooldown?.cancel();
      _recoveryCooldown?.cancel();
    }
    if (clear) {
      state = null;
      target = null;
      device = null;
      resetSelection();
      _delay = 2;
    }
  }

  Future<void> pair(String uri) async {
    final o = PairingOffer.parse(uri.trim());
    if (o.expiredAt(DateTime.now())) throw ui('配对链接已过期，请重新复制');
    await connect(o.id, offer: o);
  }

  Future<void> connect(
    String id, {
    PairingOffer? offer,
    LinkAdvert? advert,
    bool retry = false,
  }) async {
    final saved = store.hosts[id];
    final info = offer != null
        ? DeviceInfo(
            name: offer.name,
            kind: '',
            system: '',
            relays: offer.relays,
            addrs: offer.addrs,
            direct: offer.direct,
          )
        : advert != null
        ? DeviceInfo(
            name: advert.name,
            kind: '',
            system: '',
            addrs: advert.addrs,
            direct: true,
          )
        : saved;
    if (info == null) return;
    if (busy && device == id && offer == null && advert == null) return;
    final savedHost = offer == null && advert == null;
    final recovering = savedHost && retry && device == id;
    _resetConnection(clear: !recovering, keepNode: recovering);
    final epoch = _epoch;
    device = id;
    target = info;
    phase = ui('正在启动加密连接');
    busy = true;
    notifyListeners();
    try {
      final relays = info.direct
          ? <String>[]
          : filterActiveRelays(
              info.relays.isEmpty ? defaultLinkRelays : info.relays,
            );
      // Keep iroh's network watcher and relay backoff through short outages.
      // Rebind periodically in case the endpoint itself has stopped working.
      if (_failedDials >= 4 || !listEquals(_boundRelays, relays)) _closeNode();
      var node = _node;
      if (node == null) {
        final binding = bind(store.key, relays);
        node = await binding.timeout(
          const Duration(seconds: 15),
          onTimeout: () {
            binding.then((lateNode) => lateNode.close()).ignore();
            throw TimeoutException('bind');
          },
        );
        if (epoch != _epoch) {
          await node.close();
          return;
        }
        _node = node;
        _boundRelays = relays;
        _watchNetwork(node);
      }
      phase = relays.isEmpty ? ui('正在尝试直连') : ui('正在尝试直连和中继');
      notifyListeners();
      final conn = await node.connect(
        LinkAddress(
          id,
          relays: relays,
          addrs: {...?nearby[id]?.addrs, ...info.addrs}.toList(),
        ),
      );
      if (epoch != _epoch) {
        conn.close();
        return;
      }
      if (conn.remote != id) {
        conn.close();
        _failed(ui('电脑身份验证失败'), retry: false);
        return;
      }
      phase = ui('正在验证电脑身份');
      notifyListeners();
      final p = await LinkPeer.connect(conn, mirror: LinkSessionMirror())
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              conn.close();
              throw TimeoutException('open');
            },
          );
      if (epoch != _epoch) {
        await p.close();
        return;
      }
      _peer = p;
      conn.paths.listen((path) {
        if (epoch == _epoch) {
          route = path;
          notifyListeners();
        }
      }, onError: (_) {});
      p.done.then((_) {
        if (epoch == _epoch) {
          _failed(const LinkClosedException(), retry: online || savedHost);
        }
      });
      p.events.listen((event) {
        if (epoch != _epoch) return;
        if (event.name == LinkEvents.unpaired) {
          _failed(const LinkRemoteException('unpaired', ''), retry: false);
          return;
        }
        if (!online) return;
        try {
          _event(event);
        } catch (e) {
          error = describe(e);
          notifyListeners();
        }
      });
      final hello = map(
        await p.call(LinkMethods.hello, {
          'name': '${Platform.localHostname} · BaoClient',
          'system': Platform.operatingSystem,
          'ack': true,
          if (offer != null) 'token': encodeKey(offer.token),
          if (advert != null) 'request': true,
        }),
      );
      if (epoch != _epoch) return;
      target = DeviceInfo.fromJson(map(hello['device']));
      if (hello['pairing'] == true) {
        if (savedHost) {
          _failed(ui('需要重新配对'), retry: false);
          return;
        }
        code = safetyCode(keyOfDeviceId(id)!, store.key.publicKey).join('   ');
        approval = hello['approval'] == true;
        busy = false;
        notifyListeners();
      } else {
        await _ready(epoch);
      }
    } catch (e) {
      if (epoch == _epoch) _failed(e, retry: savedHost);
    }
  }

  Future<void> confirm() async {
    if (code == null || busy) return;
    final epoch = _epoch;
    busy = true;
    notifyListeners();
    try {
      await _peer!.call(LinkMethods.confirm, {}, const Duration(minutes: 3));
      if (epoch == _epoch) await _ready(epoch);
    } catch (e) {
      if (epoch == _epoch) _failed(e, retry: false);
    }
  }

  Future<void> _ready(int epoch) async {
    final id = device!;
    code = null;
    phase = ui('正在同步项目和对话');
    notifyListeners();
    final info = target!;
    final old = store.hosts[id];
    store.hosts[id] = info.addrs.isEmpty && old != null
        ? info.copyWith(addrs: old.addrs)
        : info;
    store.last = id;
    store.save();
    final snapshot = await _peer!.call(LinkMethods.state);
    if (epoch != _epoch) return;
    final next = LinkState.fromJson(map(snapshot));
    final previousKey = selection;
    session = _restoredSession(next);
    if (selection != previousKey && !drafts.containsKey(selection)) {
      final draft = drafts.remove(previousKey);
      if (draft != null) drafts[selection] = draft;
    }
    state = next;
    _resetHistory();
    busy = false;
    online = true;
    _failedDials = 0;
    // A flapping connection must not start over at two seconds every time.
    _stable = Timer(const Duration(seconds: 30), () {
      _delay = 2;
      _recoveryCooldown?.cancel();
    });
    final token = _selection;
    notifyListeners();
    if (epoch != _epoch || token != _selection) return;
    try {
      if (session != null) {
        await act(LinkMethods.open, {'window': 50});
      } else if (group != null) {
        await history();
      }
    } catch (e) {
      if (epoch == _epoch && token == _selection) {
        if (e is LinkClosedException || e is TimeoutException) {
          _failed(e, retry: true);
          return;
        }
        resetSelection();
        _restoreError = describe(e);
        notifyListeners();
      }
    }
  }

  String? _restoredSession(LinkState next) {
    final current = session;
    if (bot != null) {
      final assistant = next.bots.where((b) => b.id == bot).firstOrNull;
      return assistant == null ? current : assistant.session;
    }
    if (current == null) return null;
    // Link IDs can change across host runs. Match by the session's permanent
    // identity, but always subscribe with the ID advertised by this run.
    final sessions = next.sessions.where((s) => s.project == project);
    if (sessions.any((s) => s.id == current)) return current;
    final stable = summary?.alias ?? current;
    final match = sessions
        .where((s) => (s.alias ?? s.id) == stable)
        .singleOrNull;
    // The sidebar snapshot can omit older conversations. Still try their ID.
    return match?.id ?? current;
  }

  void _failed(Object e, {required bool retry}) {
    final revoked = e is LinkRemoteException && e.code == 'unpaired';
    final step = online || code != null ? '' : phase;
    final recover = !revoked && retry && store.hosts.containsKey(device);
    final changed = !online && _changedDuringDial;
    if (!online && _node != null) _failedDials++;
    _resetConnection(clear: false, keepNode: recover);
    error = step.isEmpty || revoked ? describe(e) : '$step时失败，${describe(e)}';
    if (revoked) {
      resetSelection();
      state = null;
    }
    if (recover) {
      _retrySeconds = _delay;
      if (changed) _expediteRetry();
      var previousTick = 0;
      _retry = Timer.periodic(const Duration(seconds: 1), (timer) {
        // A sleeping desktop may skip several ticks.
        _retrySeconds -= timer.tick - previousTick;
        previousTick = timer.tick;
        if (_retrySeconds <= 0) {
          retryNow();
        } else {
          notifyListeners();
        }
      });
      _delay = (_delay * 2).clamp(2, 30);
    }
    notifyListeners();
  }

  void retryNow() {
    if (_retry != null) unawaited(connect(device!, retry: true));
  }

  void resume() {
    if (_node == null || _resumeCooldown?.isActive == true) return;
    _resumeCooldown = Timer(const Duration(seconds: 15), () {});
    _node!.networkChanged();
  }

  void discovered(LinkAdvert advert) {
    final previous = nearby[advert.id]?.addrs.toSet() ?? const <String>{};
    nearby[advert.id] = advert;
    if (advert.id == device && advert.addrs.any((a) => !previous.contains(a))) {
      _networkRecovered();
    }
  }

  void _watchNetwork(LinkNode node) {
    // The first event describes the node we just bound, not a recovery.
    LinkNodeInfo? previous;
    _nodeChanges = node.changes.listen((info) {
      if (node != _node) return;
      final before = previous;
      previous = info;
      if (before == null) return;
      if ((!before.online && info.online) ||
          info.addrs.any((a) => !before.addrs.contains(a))) {
        _networkRecovered();
      }
    }, onError: (_) {});
  }

  // Recovery signals share one retry, even if several interfaces come up
  // together. A changing address never interrupts a working connection.
  void _networkRecovered() {
    if (busy && _node != null) _changedDuringDial = true;
    if (_retry != null && _expediteRetry()) notifyListeners();
  }

  bool _expediteRetry() {
    if (_retrySeconds <= 1 || _recoveryCooldown?.isActive == true) {
      return false;
    }
    _recoveryCooldown = Timer(const Duration(seconds: 15), () {});
    _retrySeconds = 1;
    return true;
  }

  Future<void> forget(String id) async {
    if (device == id) {
      if (online) {
        try {
          await peer.call(LinkMethods.unpair);
        } on LinkClosedException {
          /* host may close immediately */
        }
      }
      if (device == id) disconnect();
    }
    store.hosts.remove(id);
    store.seen.remove(id);
    if (store.last == id) store.last = null;
    drafts.removeWhere((k, _) => k.startsWith('$id/'));
    store.save();
    notifyListeners();
  }

  Future<Json> call(String method, [Json params = const {}]) async {
    final p = peer;
    final answer = await p.call(method, params);
    if (p != _peer) throw const LinkClosedException();
    return map(answer);
  }

  Future<Json> act(String method, [Json params = const {}]) =>
      call(method, {'session': session, ...params});

  // A choose acknowledgement is not a model update. Only send a setting
  // once the session event confirms both the target and its real option ID.
  Future<void> chooseModel(
    String model, {
    ({String kind, LinkOption option})? setting,
  }) async {
    if (!online ||
        session == null ||
        update?.session != session ||
        _modelChoice?.options.any((o) => o.id == model) != true) {
      return;
    }
    final previous = _modelSwitch;
    if (switchingModel != null && setting != null) {
      throw ui('正在切换模型，请稍后再设置。');
    }
    // Fast is a toggle, not an idempotent selection. A cached menu click
    // requests the opposite of the state shown before the model switched.
    final fastWasOn =
        setting?.kind == 'fast' &&
        modelSettingsFor(model)
                ?.where((ch) => ch.kind == 'fast')
                .firstOrNull
                ?.selected ==
            setting?.option.id;
    if (previous != null || selectedModel != model) {
      final origin = selection;
      final pending = _ModelSwitch(model);
      // The host coalesces session events. Keep just the latest intent, but
      // don't issue A until B is confirmed: a pre-B snapshot also says A.
      if (previous != null) {
        _queuedModel = pending;
        notifyListeners();
        await previous.done.future;
        if (_modelSwitch != pending) return;
      } else {
        _modelSwitch = pending;
        notifyListeners();
      }
      bool current() =>
          _modelSwitch == pending &&
          online &&
          origin == selection &&
          update?.session == session;
      try {
        if (!current() ||
            _modelChoice?.options.any((o) => o.id == model) != true) {
          return;
        }
        if (selectedModel != model) {
          await Future.any<void>([
            pending.done.future,
            act(LinkMethods.choose, {
              'kind': 'model',
              'option': model,
            }).then((_) => pending.ready.future),
          ]).timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              if (current()) {
                _queuedModel = null;
                throw ui('未收到模型切换确认，未应用设置。');
              }
            },
          );
        }
        if (!current() || _queuedModel != null || selectedModel != model) {
          return;
        }
      } finally {
        if (_modelSwitch == pending) {
          _modelSwitch = _queuedModel;
          _queuedModel = null;
          pending.done.complete();
          notifyListeners();
        }
      }
    } else if (setting == null) {
      await act(LinkMethods.choose, {'kind': 'model', 'option': model});
      return;
    }
    if (setting == null) return;
    final (:kind, :option) = setting;
    final choice = update!.choices.where((ch) => ch.kind == kind).firstOrNull;
    final options = choice?.options ?? const <LinkOption>[];
    final actual = options.where((o) => o.id == option.id).firstOrNull;
    if (actual == null || actual.caution && !option.caution) {
      throw ui('所选模型不支持该选项，请重新打开模型菜单查看可用设置。');
    }
    final selected = choice?.selected == actual.id;
    final toggle = kind == 'fast' && options.length == 1;
    if (toggle ? _pendingFast != null || selected != fastWasOn : selected) {
      return;
    }
    // RPC success doesn't mean the UI has caught up with the toggle yet.
    if (toggle) _pendingFast = choice;
    try {
      await act(LinkMethods.choose, {'kind': kind, 'option': actual.id});
    } catch (_) {
      if (identical(_pendingFast, choice)) _pendingFast = null;
      rethrow;
    }
  }

  void _event(LinkEvent event) {
    final data = map(event.data);
    switch (event.name) {
      case LinkEvents.state:
        state = LinkState.fromJson(data);
      case LinkEvents.group:
        if (data['group'] != group) return;
        _addMessages(data);
      case LinkEvents.session:
        if (data['session'] != session) return;
        final u = LinkSessionUpdate.fromJson(data);
        items = [...items.take(u.start), ...u.items];
        update = u;
        earlier = u.earlier ?? false;
      case LinkEvents.earlier:
        if (data['session'] != session) return;
        prepended += (data['items'] as List).length;
        items = [...data['items'] as List, ...items];
        earlier = data['earlier'] == true;
      case LinkEvents.resync:
        if (data['session'] == session && session != null) {
          act(LinkMethods.open, {'window': 50, 'have': []}).ignore();
        }
      default:
        return;
    }
    notifyListeners();
  }

  void _addMessages(Json data) {
    for (final value in data['messages'] as List) {
      final m = LinkGroupMessage.fromJson(map(value));
      messages[m.seq] = m;
    }
  }

  void leave() {
    _rememberMessages();
    if (online) {
      if (session != null) act(LinkMethods.close).ignore();
      if (group != null) {
        call(LinkMethods.closeGroup, {'group': group}).ignore();
      }
    }
    resetSelection();
    notifyListeners();
  }

  Future<void> open(String? id, String? projectId, {String? botId}) async {
    leave();
    session = id;
    project = projectId;
    bot = botId;
    notifyListeners();
    if (id != null) {
      final token = _selection;
      try {
        await act(LinkMethods.open, {'window': 50});
      } catch (_) {
        if (token == _selection) {
          resetSelection();
          notifyListeners();
        }
        rethrow;
      }
    }
  }

  Future<void> draft(String projectId) async {
    if (creating != null) return;
    // Keep the current conversation available until the host accepts the draft.
    final token = ++_selection;
    creating = projectId;
    notifyListeners();
    try {
      final result = await call(LinkMethods.draft, {'project': projectId});
      if (token != _selection) return;
      final next = result['session'];
      if (next is! String || next.isEmpty) throw ui('对方未返回新会话，请重试');
      await open(next, projectId);
    } finally {
      if (token == _selection) {
        creating = null;
        notifyListeners();
      }
    }
  }

  Future<void> openGroup(String id) async {
    leave();
    group = id;
    notifyListeners();
    await history();
  }

  Future<void> history() async {
    if (group == null) {
      await act(LinkMethods.earlier);
      return;
    }
    final token = _selection;
    final result = await call(
      messages.isEmpty ? LinkMethods.openGroup : LinkMethods.earlierGroup,
      {
        'group': group,
        if (messages.isNotEmpty)
          'before': messages.keys.reduce((a, b) => a < b ? a : b),
      },
    );
    if (token != _selection) return;
    _addMessages(result);
    earlier = result['more'] == true;
    notifyListeners();
  }

  Future<String?> send(
    String text, {
    bool now = false,
    List<Json> images = const [],
    List<String> mentions = const [],
    int? ref,
    String? requestId,
  }) async {
    final token = _selection;
    final result = await call(
      group != null ? LinkMethods.sendGroup : LinkMethods.send,
      {
        'id': requestId ?? encodeKey(randomBytes(16)),
        'text': text,
        'ref': ?ref,
        'group': ?group,
        'session': ?session,
        'bot': ?bot,
        if (bot != null) 'suggest': true,
        if (now) 'now': true,
        if (images.isNotEmpty) 'images': images,
        if (mentions.isNotEmpty) 'mentions': mentions,
      },
    );
    if (token == _selection && group == null && result['session'] != session) {
      await open(result['session'], project, botId: bot);
    }
    return result['turn'] as String?;
  }

  @override
  void dispose() {
    updates.dispose();
    disconnect();
    super.dispose();
  }
}
