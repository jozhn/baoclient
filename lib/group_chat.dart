part of 'main.dart';

// Only bot turns use the tagged reply format. A user can paste the very
// same tags as text, and a notice is always a plain line from the host.
List<({String tag, String text, int? ref})> _groupParts(LinkGroupMessage m) {
  if (m.mine || m.notice) {
    return [(tag: ChatCodec.botSayTag, text: m.text, ref: m.ref)];
  }
  final source = _withoutBotNotes(m.text);
  final parts = ChatCodec.botPartsOf(source);
  if (parts.isEmpty && source.isNotEmpty && !source.contains('<bot_')) {
    return [(tag: ChatCodec.botSayTag, text: _botProse(source), ref: m.ref)];
  }
  return [
    for (final (:tag, :text, :ref) in parts)
      (
        tag: tag,
        text: tag == ChatCodec.botCardTag ? text : _botProse(text),
        ref: ref,
      ),
  ];
}

extension _GroupChat on _ChatState {
  LinkBot? _member(String id) =>
      c.state!.bots.where((b) => b.id == id).firstOrNull;

  Widget typingIndicator() {
    final typing = c.group != null
        ? c.state!.groups.where((g) => g.id == c.group).firstOrNull?.typing
        : [if (_member(c.bot!)?.status == BotStatus.typing) c.bot!];
    if (typing == null || typing.isEmpty) return const SizedBox.shrink();
    final names = typing
        .map((id) => _member(id)?.name ?? id)
        .join(clientEnglish ? ', ' : '、');
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        clientEnglish
            ? '$names ${typing.length == 1 ? 'is' : 'are'} typing…'
            : '$names 正在输入…',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: small.copyWith(color: AppColors.textMuted),
      ),
    );
  }

  String groupQuote(int seq) {
    final m = c.messages[seq];
    if (m == null) return '#$seq';
    final parts = _groupParts(m);
    final words = [
      for (final p in parts)
        if (p.tag == ChatCodec.botSayTag) p.text,
    ].join(' ').trim();
    if (m.images.isNotEmpty) {
      if (words.isEmpty) return ui('图片');
      if (m.mine && ChatCodec.sticker(words) != null) {
        return clientEnglish ? 'Sticker' : '表情包';
      }
    }
    if (words.isNotEmpty) return words.replaceAll('\n', ' ');
    for (final p in parts) {
      if (p.tag == ChatCodec.botNarrateTag && p.text.isNotEmpty) return p.text;
      if (p.tag == ChatCodec.botCardTag) {
        return c.state!.sessions
                .where((s) => s.id == p.text || s.alias == p.text)
                .firstOrNull
                ?.title ??
            '#$seq';
      }
    }
    return '#$seq';
  }

  Widget groupMessage(LinkGroupMessage m, VoidCallback reply) {
    final bot = m.mine || m.notice ? null : _member(m.from);
    final sender = m.mine ? ui('我') : bot?.name ?? m.from;
    final muted = small.copyWith(color: AppColors.textMuted);
    final sticker =
        m.mine && m.images.isNotEmpty && ChatCodec.sticker(m.text) != null;
    final parts = _groupParts(m);
    if (parts.isEmpty && m.images.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: ValueKey(m.seq),
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: m.mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        spacing: 6,
        children: [
          if (!m.notice)
            Row(
              spacing: 8,
              children: [
                if (!m.mine) _botAvatar(c, bot, fallback: sender),
                Expanded(
                  child: Text(
                    '$sender · ${m.at.toLocal().toString().substring(0, 16)}',
                    textAlign: m.mine ? TextAlign.end : TextAlign.start,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                ),
                tool(Codicons.reply, ui('引用'), reply),
              ],
            ),
          _GroupSelection(
            onQuote: (text) {
              change('${input.text}> ${text.replaceAll('\n', '\n> ')}\n');
              focus.requestFocus();
            },
            child: m.notice
                ? Center(child: Text(m.text, style: muted))
                : Column(
                    crossAxisAlignment: m.mine
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      for (final (:tag, :text, :ref) in parts) ...[
                        if (ref != null) label('↪ ${groupQuote(ref)}'),
                        if (text.isNotEmpty && !sticker)
                          switch (tag) {
                            ChatCodec.botCardTag => _botCard(text),
                            ChatCodec.botNarrateTag => MarkdownView(
                              text,
                              style: muted,
                            ),
                            _ => _botBubbleBody(AssistantText(text)),
                          },
                      ],
                    ],
                  ),
          ),
          if (m.images.isNotEmpty)
            _GroupPictures(
              key: ObjectKey(m),
              names: m.images,
              load: (image) => groupImages.putIfAbsent(
                image,
                () => c.call(LinkMethods.groupImage, {
                  'group': c.group,
                  'image': image,
                }),
              ),
            ),
        ],
      ),
    );
  }
}

// Resolve the strip once per message, retaining its order and broken tiles
// when a picture is missing. Only Link attachment names reach this loader.
class _GroupPictures extends StatefulWidget {
  const _GroupPictures({super.key, required this.names, required this.load});
  final List<String> names;
  final Future<Json> Function(String) load;

  @override
  State<_GroupPictures> createState() => _GroupPicturesState();
}

class _GroupPicturesState extends State<_GroupPictures> {
  late final pictures = Future.wait([
    for (final name in widget.names)
      widget.load(name).catchError((Object _) => <String, dynamic>{}),
  ]);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: pictures,
    builder: (context, snapshot) => snapshot.data == null
        ? const SizedBox(height: 60)
        : _imageAttachments(context, snapshot.data!),
  );
}

class _GroupSelection extends StatefulWidget {
  const _GroupSelection({required this.child, required this.onQuote});
  final Widget child;
  final ValueChanged<String> onQuote;

  @override
  State<_GroupSelection> createState() => _GroupSelectionState();
}

class _GroupSelectionState extends State<_GroupSelection> {
  String selected = '';

  Widget _groupTextMenu(BuildContext context, SelectableRegionState region) {
    final position = region.contextMenuAnchors.primaryAnchor;
    final items = region.contextMenuButtonItems;
    final text = selected;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted || !region.mounted) return;
      region.hideToolbar();
      final modifier = Platform.isMacOS ? '⌘' : 'Ctrl+';
      showIdeMenu(
        region.context,
        position: position,
        entries: ideMenuGroups([
          [
            for (final item in items)
              IdeMenuAction(
                AdaptiveTextSelectionToolbar.getButtonLabel(
                  region.context,
                  item,
                ),
                keybinding: switch (item.type) {
                  ContextMenuButtonType.copy => '${modifier}C',
                  ContextMenuButtonType.selectAll => '${modifier}A',
                  _ => null,
                },
                onSelected: () {
                  if (region.mounted) item.onPressed?.call();
                },
              ),
            if (text.trim().isNotEmpty)
              IdeMenuAction(
                AppLocalizations.of(region.context)!.chatQuote,
                onSelected: () {
                  if (mounted) widget.onQuote(text);
                },
              ),
          ],
          ...chatMenuActionsAt(region.context, position),
        ]),
      );
    });
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    onSelectionChanged: (value) => selected = value?.plainText ?? '',
    contextMenuBuilder: _groupTextMenu,
    child: ChatWrapScope(child: widget.child),
  );
}
