part of 'main.dart';

// Strip notes before parsing parts: a reminder may itself quote bot tags.
final _botNotes = RegExp(
  '<(${ChatCodec.botEventTag}|system-reminder)>.*?(?:</\\1>|\$)',
  dotAll: true,
);

String _withoutBotNotes(String text) => text.replaceAll(_botNotes, '').trim();

// A lowercase Markdown label also matches ChatCodec.voiceCue. Keep labels
// and indentation (notably in fenced code), even in a message with cues.
String _botProse(String text) =>
    _withoutBotNotes(text).replaceAll(_voiceCues, '').trim();

final _voiceCues = RegExp('${ChatCodec.voiceCue.pattern}(?!\\()[ \\t]?');

// Keep one history item per Link item so editing and paging keep their indexes.
class _BotEventBoundary extends AssistantTextItem {
  const _BotEventBoundary() : super('');
}

class _BotReply extends AssistantTextItem {
  _BotReply(AssistantTextItem item, this.parts, this.suggestions)
    : pictures = const [],
      url = null,
      super(
        parts.map((part) => part.$2).join('\n\n'),
        at: item.at,
        finalReply: item.finalReply,
        worked: item.worked,
        usage: item.usage,
      );

  _BotReply.sent(ToolCallItem tool, String text)
    : parts = [if (text.isNotEmpty) (ChatCodec.botSayTag, text)],
      pictures = toolImages(tool),
      url = ChatCodec.botImageUrl(tool),
      suggestions = const [],
      super(text.isEmpty ? ui('图片') : text);

  final List<(String, String)> parts;
  final List<ChatImage> pictures;
  final String? url;
  @override
  final List<String> suggestions;

  factory _BotReply.parse(AssistantTextItem item) {
    final source = _withoutBotNotes(item.text);
    final parts = <(String, String)>[];
    for (final (tag, text) in ChatCodec.botParts(source)) {
      final shown = tag == ChatCodec.botCardTag ? text : _botProse(text);
      if (shown.isNotEmpty) parts.add((tag, shown));
    }
    final replies = ChatCodec.botSuggestions(source);
    return _BotReply(item, parts, [
      for (final reply in replies.isEmpty ? item.suggestions : replies)
        if (_withoutBotNotes(reply) case final shown when shown.isNotEmpty)
          shown,
    ]);
  }
}

List<ChatItem> _privateBotItems(List<ChatItem> items, {required bool earlier}) {
  // A page can start in a group turn. Until its prompt arrives, only a
  // bot_send explicitly addressed to the user has a known destination.
  final places = ChatCodec.botPlaces(items);
  final firstPrompt = earlier
      ? items.indexWhere((i) => i is UserMessageItem)
      : 0;
  const hidden = AssistantTextItem('');
  return [
    for (final (i, item) in items.indexed)
      if (ChatCodec.botSentToUser(item) case final text?)
        _BotReply.sent(item as ToolCallItem, _botProse(text))
      else if (firstPrompt < 0 || i < firstPrompt || places[i] != null)
        hidden
      else if (item is UserMessageItem &&
          (ChatCodec.botEvent(item) != null ||
              item.text.isEmpty && item.images.isEmpty))
        const _BotEventBoundary()
      else if (item is ToolCallItem && item.tool == ChatCodec.botSendTool)
        hidden // A send to a group, including any attached pictures.
      else if (item is ToolCallItem &&
          ChatCodec.botSent(item) &&
          (item.images.isNotEmpty || ChatCodec.botImageUrl(item) != null))
        _BotReply.sent(item, '')
      else
        item,
  ];
}

// All visible bubbles for a contact share one request. A different host or
// picture must never briefly display the old image, even during reconnects.
typedef _AvatarKey = (String?, String, String?);
final _avatars = Expando<Map<_AvatarKey, Future<Uint8List>>>();

Future<Uint8List> _avatarBytes(Controller c, _AvatarKey key) async {
  try {
    final response = await c.call(LinkMethods.botAvatar, {'bot': key.$2});
    return base64Decode(response['data'] as String);
  } catch (_) {
    _avatars[c]?.remove(key);
    rethrow;
  }
}

Widget _botAvatar(
  Controller c,
  LinkBot? bot, {
  String fallback = '',
  double size = 30,
}) {
  final picture = bot?.hasAvatarImage == true;
  final name = bot?.name ?? fallback;
  final avatar = bot?.avatar;
  final label = Text(
    !picture && avatar != null && avatar.isNotEmpty
        ? avatar
        : name.characters.firstOrNull?.toUpperCase() ?? '',
    maxLines: 1,
    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
  );
  Widget child = label;
  if (picture && bot != null && c.online) {
    final key = (c.device, bot.id, avatar);
    final cache = _avatars[c] ??= {};
    if (!cache.containsKey(key) && cache.length >= 64) {
      cache.remove(cache.keys.first);
    }
    child = FutureBuilder<Uint8List>(
      key: ValueKey(key),
      future: cache.putIfAbsent(key, () => _avatarBytes(c, key)),
      builder: (_, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return label;
        return Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => label,
        );
      },
    );
  }
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: AppColors.accent,
      borderRadius: BorderRadius.circular(7),
    ),
    child: child,
  );
}

Widget _botBubbleBody(Widget child) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  decoration: BoxDecoration(
    color: AppColors.bubbleFill,
    border: Border.all(color: AppColors.bubbleBorder()),
    borderRadius: BorderRadius.circular(13),
  ),
  child: child,
);

extension _BotChat on _ChatState {
  Widget? botMessage(ChatItem item) {
    if (item is! _BotReply) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        for (final (tag, text) in item.parts)
          switch (tag) {
            ChatCodec.botNarrateTag => MarkdownView(
              text,
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
            ChatCodec.botCardTag => _botCard(text),
            _ => _botBubble(AssistantText(text)),
          },
        if (item.pictures.isNotEmpty)
          _botBubble(ToolImages(images: item.pictures))
        else if (item.url case final url?)
          _botBubble(
            IdeButton(
              icon: Icons.image_outlined,
              secondary: true,
              label: '${ui('图片')} · ${Uri.tryParse(url)?.host ?? url}',
              onPressed: () => openExternal(url),
            ),
          ),
      ],
    );
  }

  Widget _botBubble(Widget child) {
    final bot = c.state?.bots.where((b) => b.id == c.bot).firstOrNull;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _botAvatar(c, bot),
        const SizedBox(width: 8),
        Flexible(child: _botBubbleBody(child)),
      ],
    );
  }

  Widget _botCard(String id) {
    final chat = c.state?.sessions
        .where((s) => s.id == id || s.alias == id)
        .firstOrNull;
    return IdeButton(
      icon: Codicons.commentDiscussion,
      secondary: true,
      label:
          chat?.title ?? (clientEnglish ? 'Conversation unavailable' : '对话不可用'),
      onPressed: chat == null
          ? null
          : () => guard(() => c.open(chat.id, chat.project)),
    );
  }

  Widget botSuggestions(List<String> values) {
    void reply(String text) {
      if (!mounted ||
          c.selection != id ||
          sending ||
          input.text.trim().isNotEmpty ||
          images.isNotEmpty) {
        return;
      }
      change(text);
      send();
    }

    final key = '$id\u0000${values.join('\u0000')}';
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: ReplySuggestionBar(
          key: ValueKey(key),
          playKey: key,
          flat: true,
          hint: clientEnglish ? 'Click to send this reply' : '单击直接发送这条回复',
          suggestions: values.toSet().toList(),
          onPick: reply,
          onToggle: (text) => pick([text]),
          onSend: reply,
        ),
      ),
    );
  }
}
