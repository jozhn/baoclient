part of 'main.dart';

/// Resolves agent-facing ids against the current desktop's session list.
class LinkedChats extends ChangeNotifier implements SessionLinkHost {
  LinkedChats(RemoteFeed feed) : _c = feed.c, _selection = feed.c.selection {
    _refresh();
    _c.addListener(_refresh);
  }

  final Controller _c;
  final String _selection;
  final _handed = Map<ChatFeed, _LinkedHandoffs>.identity();
  List<SessionSummary>? _sessions;
  Map<String, HandedConversation> _byId = const {};
  bool _disposed = false;

  void _refresh() {
    final sessions = _c.selection == _selection ? _c.state?.sessions : null;
    if (identical(sessions, _sessions)) return;
    _sessions = sessions;
    final next = <String, HandedConversation>{};
    for (final s in sessions ?? const <SessionSummary>[]) {
      if (s.id.isEmpty) continue;
      final chat = HandedConversation(
        id: s.id,
        title: s.title,
        model: s.model,
        status: switch (s.status) {
          LinkSessionStatus.running => HandedStatus.running,
          LinkSessionStatus.needsInput => HandedStatus.waiting,
          LinkSessionStatus.idle => HandedStatus.done,
        },
      );
      next[s.id] = chat;
      if (s.alias case final alias? when alias.isNotEmpty) {
        next.putIfAbsent(alias, () => chat);
      }
    }
    if (mapEquals(next, _byId)) return;
    _byId = next;
    notifyListeners();
  }

  @override
  Listenable get statuses => this;
  @override
  String? titleOf(String id) => _byId[id]?.title;
  @override
  String? modelOf(String id) => _byId[id]?.model;
  @override
  HandedStatus? statusOf(String id) => _byId[id]?.status;

  @override
  void open(String id) {
    if (_disposed || !_c.online || _c.selection != _selection) return;
    final target = _byId[id];
    if (target == null || target.id == _c.session) return;
    final session = _c.state?.sessions
        .where((s) => s.id == target.id && (s.id == id || s.alias == id))
        .firstOrNull;
    if (session != null) guard(() => _c.open(session.id, session.project));
  }

  // The desktop passes a ChatSession. Here the same history is a RemoteFeed.
  @override
  ValueListenable<List<HandedConversation>> handedFrom(ChatFeed feed) =>
      _handed[feed] ??= _LinkedHandoffs(this, feed);

  @override
  void dispose() {
    _disposed = true;
    _c.removeListener(_refresh);
    for (final handed in _handed.values) {
      handed.dispose();
    }
    _handed.clear();
    super.dispose();
  }
}

class _LinkedHandoffs extends ValueNotifier<List<HandedConversation>> {
  _LinkedHandoffs(this.links, this.feed) : super(const []) {
    feed.addListener(_read);
    links.addListener(_resolve);
    _read();
  }

  final LinkedChats links;
  final ChatFeed feed;
  final _ids = <String>{};

  void _read() {
    _ids.clear();
    for (var i = 0; i < feed.itemCount; i++) {
      switch (feed.itemAt(i)) {
        case final ToolCallItem item
            when item.tool == 'session_new' || item.tool == 'session_send':
          _ids.addAll(sessionIdsOf(item));
        case UserMessageItem(fromSession: final id?):
          _ids.add(id);
        default:
      }
    }
    _resolve();
  }

  void _resolve() {
    final chats = <HandedConversation>{
      for (final id in _ids)
        if (links._byId[id] case final chat? when chat.id != links._c.session)
          chat,
    }.toList();
    if (!listEquals(chats, value)) value = chats;
  }

  @override
  void dispose() {
    feed.removeListener(_read);
    links.removeListener(_resolve);
    super.dispose();
  }
}
