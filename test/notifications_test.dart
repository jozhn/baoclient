import 'dart:io';
import 'dart:typed_data';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/notifications.dart';
import 'package:baocode/notifications/attention_host.dart';
import 'package:baocode/notifications/attention_settings.dart';
import 'package:baocode/notifications/notification_sound.dart';
import 'package:flutter_test/flutter_test.dart';

class _Host implements AttentionHost {
  @override
  void Function(String?)? onOpen;
  final alerts = <({String id, String title, String body})>[];
  final sounds = <Object>[];
  int flashes = 0;

  @override
  Future<void> notify({
    required String id,
    required String title,
    required String body,
  }) async {
    alerts.add((id: id, title: title, body: body));
  }

  @override
  Future<void> playSound({String? path, Uint8List? bytes}) async =>
      sounds.add(path ?? bytes!);

  @override
  Future<void> requestAttention() async => flashes++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends Controller {
  _Client() : super(LinkStore(File('unused'), LinkIdentity.generate()));
  @override
  Future<Json> call(String method, [Json params = const {}]) async => {
    'messages': [],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Client c;
  late _Host host;
  late ClientNotifications service;
  late Future<void>? opened;
  setUp(() {
    c = _Client()
      ..online = true
      ..device = 'desktop'
      ..session = 'active';
    c.store.notificationSound = 'test.wav';
    host = _Host();
    opened = null;
    service = ClientNotifications(c, host, (action) => opened = action());
  });
  tearDown(() {
    service.dispose();
    c.dispose();
  });

  void update({
    String active = 'running',
    String other = 'running',
    int unread = 0,
    bool visible = true,
  }) {
    c.state = LinkState.fromJson({
      'sessions': [
        {'id': 'active', 'title': 'Here', 'project': 'p', 'status': active},
        {'id': 'other', 'title': 'Other', 'project': 'p', 'status': other},
      ],
      'bots': [
        {'id': 'b', 'name': 'Helper', 'session': 'b1', 'unread': unread},
      ],
      'groups': [
        {'id': 'g', 'name': 'Team', 'unread': unread},
      ],
    });
    service.update(viewingChat: visible);
  }

  test('no backlog on connect, no duplicates or foreground interruptions', () {
    update(unread: 3);
    update(active: 'idle', unread: 3);
    expect(host.alerts, isEmpty);
    update(active: 'idle', other: 'needsInput', unread: 3);
    update(active: 'idle', other: 'needsInput', unread: 3);
    expect(host.alerts.single.title, 'Other');
    expect(host.flashes, 1);
    expect(host.sounds, ['test.wav']);
    c.online = false;
    update();
    c.online = true;
    update(other: 'idle', unread: 8);
    expect(host.alerts, hasLength(1));
  });

  test('background and always modes, privacy, grouped sound and mute', () {
    update();
    c.store.privateNotifications = true;
    update(active: 'idle', other: 'needsInput', unread: 1, visible: false);
    expect(host.alerts, hasLength(4));
    expect(host.alerts.map((a) => a.title), everyElement('BaoClient'));
    expect(host.sounds, hasLength(1));
    c.store.notifyWhen = NotifyWhen.always;
    update(active: 'needsInput', other: 'needsInput', unread: 1);
    expect(host.alerts, hasLength(5));
    expect(host.flashes, 2);
    c.store.notificationsEnabled = false;
    update(unread: 3);
    update(active: 'needsInput', other: 'idle', unread: 4);
    expect(host.alerts, hasLength(5));
    c.store.notificationsEnabled = true;
    update(active: 'needsInput', other: 'idle', unread: 4);
    expect(host.alerts, hasLength(5));
  });

  test('event settings and silent mode apply independently', () {
    c.store
      ..notifyInput = false
      ..notifyBots = false
      ..notificationSound = NotificationSoundValue.none;
    update();
    update(active: 'idle', other: 'needsInput', unread: 1, visible: false);
    expect(host.alerts.single.title, 'Here');
    expect(host.sounds, isEmpty);
    expect(host.flashes, 0);
    c.store.notifyDone = false;
    update();
    update(other: 'idle');
    expect(host.alerts, hasLength(1));
  });

  test(
    'activation checks device and routes current session, bot and group',
    () async {
      update();
      update(other: 'idle', unread: 1);
      final ids = {for (final a in host.alerts) a.title: a.id};
      host.onOpen!(null);
      host.onOpen!('invalid');
      expect(opened, isNull);
      c.device = 'different';
      host.onOpen!(ids['Other']);
      expect(opened, isNull);
      c.device = 'desktop';
      host.onOpen!(ids['Other']);
      await opened;
      expect(c.session, 'other');
      expect(c.project, 'p');
      host.onOpen!(ids['Helper']);
      await opened;
      expect(c.bot, 'b');
      host.onOpen!(ids['Team']);
      await opened;
      expect(c.group, 'g');
      c.state = LinkState.fromJson({});
      host.onOpen!(ids['Other']);
      expect(c.group, 'g');
      service.dispose();
      expect(host.onOpen, isNull);
    },
  );

  test('bundled notification sounds resolve to playable WAV assets', () async {
    for (final sound in [
      NotificationSoundValue.microwave,
      NotificationSoundValue.manOhYeah,
      NotificationSoundValue.gulpGulpGulpGulp,
    ]) {
      await NotificationSound.play(host, sound);
      final bytes = host.sounds.last as Uint8List;
      expect(String.fromCharCodes(bytes.take(4)), 'RIFF');
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
    }
  });
}
