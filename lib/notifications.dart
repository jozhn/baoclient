import 'dart:async';
import 'dart:convert';

import 'package:bao_link/bao_link.dart';
import 'package:baocode/notifications/attention_host.dart';
import 'package:baocode/notifications/attention_settings.dart';
import 'package:baocode/notifications/notification_sound.dart';

import 'client.dart';
import 'strings.dart';

/// Compare consecutive snapshots from the same connected computer. Opening a
/// connection or resuming one must not announce the existing unread backlog.
class ClientNotifications {
  ClientNotifications(this.client, this.host, this.select) {
    host.onOpen = _open;
  }

  final Controller client;
  final AttentionHost host;
  final void Function(Future<void> Function()) select;
  LinkState? _previous;
  String? _device;
  DateTime? _lastSound;

  void dispose() => host.onOpen = null;

  void update({required bool viewingChat}) {
    final current = client.online ? client.state : null;
    final previous = client.device == _device ? _previous : null;
    _previous = current;
    _device = client.device;
    final prefs = client.store;
    if (previous == null ||
        current == null ||
        current == previous ||
        !prefs.notificationsEnabled) {
      return;
    }
    final quiet = viewingChat && prefs.notifyWhen == NotifyWhen.unfocused;
    final old = {for (final s in previous.sessions) s.id: s.status};
    for (final session in current.sessions) {
      final before = old[session.id] ?? old[session.alias];
      if (before == null || before == session.status) continue;
      if (quiet &&
          client.bot == null &&
          (session.id == client.session ||
              (session.alias != null && session.alias == client.session))) {
        continue;
      }
      if (prefs.notifyInput && session.status == LinkSessionStatus.needsInput) {
        _notify('session', session.id, session.title, ui('等待处理'));
        unawaited(host.requestAttention());
      } else if (prefs.notifyDone &&
          before == LinkSessionStatus.running &&
          session.status == LinkSessionStatus.idle) {
        _notify('session', session.id, session.title, ui('运行结束'));
      }
    }
    if (!prefs.notifyBots) return;
    final counts = {
      for (final b in previous.bots) ('bot', b.id): b.unread,
      for (final g in previous.groups) ('group', g.id): g.unread,
    };
    for (final (kind, id, n, name) in [
      for (final b in current.bots) ('bot', b.id, b.unread, b.name),
      for (final g in current.groups) ('group', g.id, g.unread, g.name),
    ]) {
      if (quiet && id == (kind == 'bot' ? client.bot : client.group)) continue;
      if (n > (counts[(kind, id)] ?? n)) {
        _notify(kind, id, name, ui('收到新消息'));
      }
    }
  }

  void _notify(String kind, String id, String title, String body) {
    final prefs = client.store;
    unawaited(
      host.notify(
        id: jsonEncode([client.device, kind, id]),
        title: prefs.privateNotifications || title.isEmpty
            ? 'BaoClient'
            : title,
        body: body,
      ),
    );
    final now = DateTime.now();
    if (prefs.notificationSound == NotificationSoundValue.none ||
        (_lastSound != null &&
            now.difference(_lastSound!) < const Duration(seconds: 1))) {
      return;
    }
    _lastSound = now;
    unawaited(NotificationSound.play(host, prefs.notificationSound));
  }

  void _open(String? token) {
    final state = client.state;
    if (token == null || !client.online || state == null) return;
    final Object? target;
    try {
      target = jsonDecode(token);
    } on FormatException {
      return;
    }
    if (target case [final String device, final String kind, final String id]) {
      if (device != client.device) return;
      switch (kind) {
        case 'session':
          final session = state.sessions
              .where((s) => s.id == id || s.alias == id)
              .firstOrNull;
          if (session != null) {
            select(() => client.open(session.id, session.project));
          }
        case 'bot':
          final bot = state.bots.where((b) => b.id == id).firstOrNull;
          if (bot != null) {
            select(() => client.open(bot.session, null, botId: id));
          }
        case 'group':
          if (state.groups.any((g) => g.id == id)) {
            select(() => client.openGroup(id));
          }
      }
    }
  }
}
