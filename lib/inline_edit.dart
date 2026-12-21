part of 'main.dart';

/// A separate buffer for a sent message. Paging shifts the visible indexes,
/// but never the item this buffer targets.
class EditDraft {
  EditDraft(this.c, int i)
    : selection = c.selection,
      origin = i - c.prepended,
      source = map(c.items[i]),
      input = TextEditingController(
        text: c.bot == null
            ? map(c.items[i])['text'] as String? ?? ''
            : _withoutBotNotes(map(c.items[i])['text'] as String? ?? ''),
      );
  final Controller c;
  final String selection;
  final int origin;
  final Json source;
  late final originalImages = source['images'] as List? ?? const [];
  final addedImages = <Json>[];
  final TextEditingController input;
  late final focus = _composerFocus(input);
  int get index => origin + c.prepended;
  bool get current {
    if (c.selection != selection || index < 0 || index >= c.items.length) {
      return false;
    }
    final item = map(c.items[index]);
    return item['t'] == 'user' &&
        item['text'] == source['text'] &&
        item['at'] == source['at'];
  }

  void dispose() {
    focus.dispose();
    input.dispose();
  }
}

class InlineMessageEditor extends StatefulWidget {
  const InlineMessageEditor({
    super.key,
    required this.controller,
    required this.index,
    required this.close,
    required this.tapRegion,
    required this.scroll,
  });
  final Controller controller;
  final int index;
  final VoidCallback close;
  final Object tapRegion;
  final ScrollController scroll;
  @override
  State<InlineMessageEditor> createState() => _InlineMessageEditorState();
}

class _InlineMessageEditorState extends State<InlineMessageEditor> {
  late final draft = EditDraft(widget.controller, widget.index);
  late final paste = _ComposerPaste(
    () => mounted && !busy && draft.current,
    (images) => setState(() {
      draft.addedImages.addAll(images);
      review = null;
    }),
  );
  Controller get c => draft.c;
  bool busy = false;
  List<dynamic>? review;
  String? polishing;
  bool get zh => Localizations.localeOf(context).languageCode == 'zh';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      draft.focus.requestFocus();
      draft.input.selection = TextSelection.collapsed(
        offset: draft.input.text.length,
      );
    });
  }

  @override
  void dispose() {
    if (polishing != null) {
      c.call(LinkMethods.cancelPolishPrompt, {'id': polishing}).ignore();
    }
    draft.dispose();
    super.dispose();
  }

  void cancel() {
    if (!busy) widget.close();
  }

  void polish() => guard(() async {
    if (polishing != null) {
      final id = polishing;
      setState(() => polishing = null);
      await c.call(LinkMethods.cancelPolishPrompt, {'id': id});
      return;
    }
    final text = draft.input.text;
    final request = encodeKey(randomBytes(12));
    setState(() => polishing = request);
    try {
      final result = await c.act(LinkMethods.polishPrompt, {
        'text': text,
        'id': request,
        'project': ?c.project,
      });
      if (mounted &&
          polishing == request &&
          draft.input.text == text &&
          result['text'] is String) {
        draft.input.text = result['text'];
        draft.focus.requestFocus();
      }
    } finally {
      if (mounted && polishing == request) setState(() => polishing = null);
    }
  });
  void submit({bool? revert}) => guard(() async {
    if (busy || polishing != null || c.update?.live == true) return;
    final text = draft.input.text;
    final images = [...draft.originalImages, ...draft.addedImages];
    if (text.trim().isEmpty && images.isEmpty) return;
    final stale = zh
        ? '此消息已变化，请重新打开编辑。'
        : 'The message changed. Reopen it to edit.';
    if (!draft.current) throw stale;
    setState(() => busy = true);
    try {
      if (revert == null) {
        final result = await c.act(LinkMethods.rewindPlan, {
          'index': draft.index,
        });
        if (!mounted) return;
        if (!draft.current) throw stale;
        final files = result['files'] as List? ?? [];
        if (files.isNotEmpty) {
          setState(() => review = files);
          return;
        }
      }
      if (!mounted || !draft.current || c.update?.live == true) return;
      await c.act(LinkMethods.edit, {
        'index': draft.index,
        'text': text,
        'images': images,
        'revertFiles': revert ?? false,
      });
      if (mounted) widget.close();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  });
  @override
  Widget build(BuildContext context) {
    final blocked = busy || c.update?.live == true || polishing != null;
    return Focus(
      onKeyEvent: (_, event) {
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          if (event is KeyDownEvent) cancel();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.enter &&
            draft.focus.hasFocus &&
            draft.input.value.composing.isCollapsed &&
            !HardwareKeyboard.instance.isShiftPressed) {
          if (event is KeyDownEvent && review == null) submit();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(7, 10, 7, 6),
        decoration: BoxDecoration(
          color: AppColors.bubbleFill,
          borderRadius: BorderRadius.circular(UserMessageEditMorph.radius),
          border: Border.all(color: AppColors.bubbleBorder(focused: true)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (draft.originalImages.isNotEmpty || draft.addedImages.isNotEmpty)
              _imageAttachments(
                context,
                draft.addedImages,
                busy
                    ? null
                    : (image) => setState(() {
                        draft.addedImages.remove(image);
                        review = null;
                      }),
                originals: draft.originalImages,
              ),
            Flexible(
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: UserMessageViewer.maxHeight(context),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: paste.field(
                  TextField(
                    key: const ValueKey('edit-sent-text'),
                    contextMenuBuilder: paste.menu,
                    controller: draft.input,
                    scrollController: widget.scroll,
                    focusNode: draft.focus,
                    readOnly: busy,
                    onChanged: (_) {
                      if (review != null) setState(() => review = null);
                    },
                    minLines: 2,
                    maxLines: null,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.5,
                      leadingDistribution: TextLeadingDistribution.even,
                      color: AppColors.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.only(bottom: 8),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: RemoteChoices(
                    c,
                    draft.focus,
                    tapRegionGroupId: widget.tapRegion,
                  ),
                ),
                tool(
                  Codicons.close,
                  zh ? '取消编辑 (Esc)' : 'Cancel editing (Esc)',
                  busy ? null : cancel,
                ),
                ChatComposer.polishButton(
                  busy: polishing != null,
                  enabled: !busy && review == null,
                  onTap: polish,
                ),
                if (busy)
                  const PixelLoader.agent()
                else if (review == null)
                  IdeHover(
                    message: zh
                        ? '重新发送并丢弃后续消息'
                        : 'Resend and discard later messages',
                    child: ValueListenableBuilder(
                      valueListenable: draft.input,
                      builder: (_, v, _) => ChatComposer.submitButton(
                        streaming: false,
                        enabled:
                            !blocked &&
                            (v.text.trim().isNotEmpty ||
                                draft.addedImages.isNotEmpty ||
                                draft.originalImages.isNotEmpty),
                        onSend: submit,
                        onStop: () {},
                      ),
                    ),
                  ),
              ],
            ),
            if (review case final files?) ...[
              const Divider(),
              Text(
                zh ? '重发将丢弃后续对话。如何处理文件？' : 'Resending discards later messages. What should happen to these files?',
                style: small,
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 96),
                child: SingleChildScrollView(
                  primary: false,
                  child: Text(
                    files
                        .map((f) => "${f['name']} · ${f['outcome']}")
                        .join('\n'),
                    style: mono,
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  IdeButton(
                    label: zh ? '回退文件并重发' : 'Revert files and resend',
                    secondary: true,
                    onPressed: blocked ? null : () => submit(revert: true),
                  ),
                  IdeButton(
                    label: zh ? '保留文件并重发' : 'Keep files and resend',
                    onPressed: blocked ? null : () => submit(revert: false),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
