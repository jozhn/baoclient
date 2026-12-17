part of 'main.dart';

// Keep one history item per Link item so editing and paging keep their indexes.
class _BotReply extends AssistantTextItem {
  _BotReply(AssistantTextItem item, this.parts, this.suggestions)
    : pictures = const [],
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
      suggestions = const [],
      super(text.isEmpty ? ui('图片') : text);

  final List<(String, String)> parts;
  final List<ChatImage> pictures;
  @override
  final List<String> suggestions;

  factory _BotReply.parse(AssistantTextItem item) {
    final parts = <(String, String)>[];
    for (final (tag, text) in ChatCodec.botParts(item.text)) {
      final shown = tag == ChatCodec.botCardTag
          ? text
          : ChatCodec.withoutVoiceCues(text);
      if (shown.isNotEmpty) parts.add((tag, shown));
    }
    final replies = ChatCodec.botSuggestions(item.text);
    return _BotReply(item, parts, replies.isEmpty ? item.suggestions : replies);
  }
}

List<ChatItem> _privateBotItems(List<ChatItem> items) {
  // A bot's private and group turns share one session on the host.
  final places = ChatCodec.botPlaces(items);
  return [
    for (final (i, item) in items.indexed)
      if (places[i] != null ||
          item is UserMessageItem && ChatCodec.botEvent(item) != null)
        const AssistantTextItem('')
      else if (ChatCodec.botSentToUser(item) case final text?)
        _BotReply.sent(item as ToolCallItem, text)
      else
        item,
  ];
}

extension _BotChat on _ChatState {
  Widget? botMessage(ChatItem item) {
    if (item is! _BotReply) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        for (final (tag, text) in item.parts)
          switch (tag) {
            ChatCodec.botNarrateTag => Text(
              text,
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
            ChatCodec.botCardTag => _botCard(text),
            _ => _botBubble(text),
          },
        if (item.pictures.isNotEmpty) ToolImages(images: item.pictures),
      ],
    );
  }

  Widget _botBubble(String text) {
    final bot = c.state?.bots.where((b) => b.id == c.bot).firstOrNull;
    final avatar = bot?.hasAvatarImage == false ? bot?.avatar : null;
    final initial = bot?.name.characters.firstOrNull?.toUpperCase() ?? '';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            avatar?.isNotEmpty == true ? avatar! : initial,
            maxLines: 1,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.bubbleFill,
              border: Border.all(color: AppColors.bubbleBorder()),
              borderRadius: BorderRadius.circular(13),
            ),
            child: text.contains('://')
                ? AssistantText(text)
                : Text(
                    text,
                    style: TextStyle(
                      color: AppColors.text,
                      fontSize: 13.5,
                      height: 1.55,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _botCard(String id) {
    final chat = c.state!.sessions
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

  Widget botSuggestions(List<String> values) => Align(
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        spacing: 8,
        children: [
          for (final reply in values)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.text,
                backgroundColor: AppColors.surface,
                side: BorderSide(color: AppColors.bubbleBorder()),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                if (sending || input.text.isNotEmpty) return;
                change(reply);
                send();
              },
              child: Text(reply),
            ),
        ],
      ),
    ),
  );
}
