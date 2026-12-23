part of 'main.dart';

/// A separate buffer for a sent message. Paging shifts the visible indexes,
/// but never the item this buffer targets.
class _EditDraft {
  _EditDraft(this.c, int i)
    : selection = c.selection,
      origin = i - c.prepended,
      source = map(c.items[i]) {
    final text = source['text'] as String? ?? '';
    final draft = ChatDraft();
    _ComposerInput.appendMessage(
      draft,
      c.bot == null ? text : _withoutBotNotes(text),
      (source['images'] as List? ?? const []).map(map).toList(),
    );
    input = _ComposerInput(c, draft);
  }
  final Controller c;
  final String selection;
  final int origin;
  final Json source;
  late final _ComposerInput input;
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
  late final draft = _EditDraft(widget.controller, widget.index);
  late final paste = _ComposerPaste(
    draft.input,
    draft.focus,
    () => mounted && !busy && draft.current,
    () => setState(() => review = null),
    () => setState(() {}),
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
    if (draft.input.message.text.trim().isEmpty) return;
    final text = draft.input.polishText;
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
          draft.input.polishText == text &&
          result['text'] is String) {
        draft.input.polished(result['text']);
        draft.focus.requestFocus();
      }
    } finally {
      if (mounted && polishing == request) setState(() => polishing = null);
    }
  });
  void submit({bool? revert}) => guard(() async {
    if (busy ||
        paste.uploading ||
        polishing != null ||
        c.update?.live == true) {
      return;
    }
    final (:text, :mentions) = draft.input.message;
    final images = draft.input.images;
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
        if (mentions.isNotEmpty) 'mentions': mentions,
        'revertFiles': revert ?? false,
      });
      if (mounted) widget.close();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  });
  @override
  Widget build(BuildContext context) => _ComposerDrop(
    paste: paste,
    child: ChatComposerState.composerSurface(
      focused: true,
      running: false,
      box: editor(context),
    ),
  );

  Widget editor(BuildContext context) {
    final blocked =
        busy || paste.uploading || c.update?.live == true || polishing != null;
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
        decoration: ThemeSurfaceStyle.current != null
            ? null
            : BoxDecoration(
                color: AppColors.bubbleFill,
                borderRadius: BorderRadius.circular(
                  UserMessageEditMorph.radius,
                ),
                border: Border.all(
                  color: AppColors.bubbleBorder(focused: true),
                ),
              ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: UserMessageViewer.maxHeight(context),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: paste.field(
                  (changed) => TextField(
                    key: const ValueKey('edit-sent-text'),
                    contextMenuBuilder: paste.menu,
                    controller: draft.input,
                    scrollController: widget.scroll,
                    focusNode: draft.focus,
                    readOnly: busy,
                    onChanged: (_) {
                      if (review != null) setState(() => review = null);
                      changed();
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
                  tapRegion: widget.tapRegion,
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
                  enabled: !busy && !paste.uploading && review == null,
                  onTap: polish,
                ),
                if (busy || paste.uploading)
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
                        enabled: !blocked && v.text.trim().isNotEmpty,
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
