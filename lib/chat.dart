part of 'main.dart';

class _ComposerPaste extends Action<PasteTextIntent> {
  _ComposerPaste(
    this.input,
    this.focus,
    this.canEdit,
    this.onInserted,
    this.refresh,
  );

  final _ComposerInput input;
  final FocusNode focus;
  final bool Function() canEdit;
  final VoidCallback onInserted, refresh;
  bool uploading = false;

  void insert(List<Json> entries, {TextSelection? at}) {
    if (!canEdit() || entries.isEmpty) return;
    input.insertAttachments(entries, at: at);
    onInserted();
    focus.requestFocus();
  }

  @override
  void invoke(PasteTextIntent intent) {
    // Flutter exposes the default text paste action only during invoke.
    final text = callingAction;
    paste(() => text?.invoke(intent));
  }

  void paste(VoidCallback pasteText) => guard(() async {
    if (!canEdit() || uploading) return;
    final List<ComposerFile> files;
    try {
      files = await WindowControls.readPasteboardFiles();
    } on PlatformException {
      throw ui('无法读取剪贴板文件，请重新复制后再试。');
    }
    if (!canEdit()) return;
    if (files.isNotEmpty) return addFiles(files);
    final List<ImageAttachment> images;
    try {
      images = await WindowControls.readPasteboardImages();
    } on PlatformException catch (error) {
      if (!canEdit()) return;
      throw ui(
        error.code == 'image_too_large'
            ? '单张图片不能超过 8 MB，每次粘贴总计不能超过 32 MB。'
            : '无法读取剪贴板图片，请重新复制后再试。',
      );
    }
    if (!canEdit()) return;
    if (images.isEmpty) {
      final text = await WindowControls.readPasteboardText();
      if (!canEdit() || uploading) return;
      if (text != null && input.value.composing.isCollapsed) {
        if (input.pasted(text) case final ref?) {
          insert([
            {'append': ref},
          ]);
          return;
        }
      }
      return pasteText();
    }
    if (images.any((image) => image.bytes.length > LinkLimits.image)) {
      throw ui('粘贴的单张图片不能超过 8 MB');
    }
    insert([
      for (final image in images)
        {
          'name':
              image.name ?? '${ui('图片')}.${image.mediaType.split('/').last}',
          'type': image.mediaType,
          'data': base64Encode(image.bytes),
        },
    ]);
  });

  Widget field(
    Widget Function(VoidCallback changed) builder, {
    Object? tapRegion,
  }) => Actions(
    actions: {
      PasteTextIntent: this,
      ...input.historyActions(onInserted, canEdit),
    },
    child: _ComposerSuggestions(this, builder, tapRegion),
  );

  Widget menu(BuildContext context, EditableTextState editor) =>
      ideInputMenu(context, editor, paste: paste);
}

// Draft and Link attachment maps are immutable. Reuse the decoded bytes as
// the chat rebuilds, without holding on to a discarded draft.
final _decodedAttachments = Expando<ImageAttachment>();

ImageAttachment? _decodeAttachment(Json image) {
  if (_decodedAttachments[image] case final cached?) return cached;
  if (image case {'type': final String type, 'data': final String data}) {
    if (!type.startsWith('image/') ||
        data.isEmpty ||
        data.length > ((LinkLimits.image + 2) ~/ 3) * 4) {
      return null;
    }
    try {
      final bytes = base64Decode(data);
      if (bytes.length > LinkLimits.image) return null;
      return _decodedAttachments[image] = ImageAttachment(
        bytes: bytes,
        mediaType: type,
        name: image['name'] is String ? image['name'] : null,
        number: image['n'] is int ? image['n'] : null,
      );
    } on FormatException {
      return null;
    }
  }
  return null;
}

// Keep both the strip and gallery menus in memory. The package default
// also offers to materialize and open files on the local desktop.
class _AttachmentMenu implements ChatItemMenu {
  const _AttachmentMenu(this.image, {this.preview});
  final ImageAttachment image;
  final VoidCallback? preview;

  @override
  Future<void> show(BuildContext context, Offset position) {
    final l10n = AppLocalizations.of(context)!;
    return showIdeMenu(
      context,
      position: position,
      entries: [
        if (preview case final open?)
          IdeMenuAction(l10n.fileLinkPreview, onSelected: open),
        IdeMenuAction(
          l10n.imageCopy,
          onSelected: () => WindowControls.writePasteboardImage(image),
        ),
      ],
    );
  }
}

Widget _attachmentTile(
  BuildContext context,
  ImageAttachment image,
  List<ImageAttachment> gallery,
  Widget child,
) {
  void preview() {
    if (!context.mounted) return;
    showImageGallery(
      context,
      count: gallery.length,
      index: gallery.indexOf(image),
      load: (i) => SynchronousFuture(gallery[i]),
      menu: (i) => _AttachmentMenu(gallery[i]),
    );
  }

  return IdeHover(
    message: image.name ?? ui('图片'),
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: preview,
        onSecondaryTapUp: (event) => _AttachmentMenu(
          image,
          preview: preview,
        ).show(context, event.globalPosition),
        // Override the widgets' single-image preview and desktop menu.
        child: IgnorePointer(child: child),
      ),
    ),
  );
}

Widget _imageAttachments(BuildContext context, List<Json> sources) {
  final images = sources.map(_decodeAttachment).toList();
  final gallery = images.nonNulls.toList();
  return SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    child: Row(
      spacing: 6,
      children: [
        for (final image in images)
          if (image != null)
            _attachmentTile(
              context,
              image,
              gallery,
              ImageThumbnails(images: [image]),
            )
          else
            Icon(Icons.broken_image_outlined, color: AppColors.textFaint),
      ],
    ),
  );
}

class Chat extends StatefulWidget {
  const Chat(
    this.c, {
    super.key,
    this.historyKey,
    required this.usage,
    required this.onCloseContext,
    required this.onProject,
    required this.onFiles,
    this.onOpenFile,
  });
  final ValueChanged<RemoteFileTarget>? onOpenFile;
  final VoidCallback onFiles;
  final GlobalKey? historyKey;
  final ContextUsage? usage;
  final VoidCallback onCloseContext;
  final ValueChanged<String> onProject;
  final Controller c;
  @override
  State<Chat> createState() => _ChatState();
}

class _ChatState extends State<Chat> with TickerProviderStateMixin {
  Controller get c => widget.c;
  late final String id = c.selection;
  late final draft = c.drafts.putIfAbsent(id, ChatDraft.new);
  late final input = _ComposerInput(c, draft);
  late final feed = RemoteFeed(c);
  late final LinkedChats links;
  late final focus = _composerFocus(input);
  late final paste = _ComposerPaste(
    input,
    focus,
    () => mounted && !_locked && c.selection == id,
    () => setState(() => saveText(input.text)),
    () => setState(() {}),
  );

  List<String> picked = const [];
  void pick(List<String> replies) {
    picked = replies;
    change(replies.join('\n'));
    focus.requestFocus();
  }

  Widget suggestions() {
    if (c.group != null ||
        feed.live ||
        c.update?.interaction != null ||
        sending) {
      return const SizedBox.shrink();
    }
    List<String> values = const [];
    for (final item in feed.decoded.reversed) {
      if (item is UserMessageItem || item is _BotEventBoundary) break;
      if (item is AssistantTextItem && item.suggestions.isNotEmpty) {
        values = item.suggestions;
        break;
      }
    }
    if (values.isEmpty) return const SizedBox.shrink();
    final key = '$id\u0000${values.join('\u0000')}';
    return ValueListenableBuilder(
      valueListenable: input,
      builder: (_, value, _) {
        final choices = value.text == picked.join('\n')
            ? picked
            : const <String>[];
        if (choices.isEmpty && value.text.trim().isNotEmpty) {
          return const SizedBox.shrink();
        }
        if (c.bot != null) return botSuggestions(values);
        return LayoutBuilder(
          builder: (context, box) {
            // Align the first pill, including the suggestion bar's own inset,
            // with assistant text in both sizes of the history gutter.
            final left = chatGutter(box.maxWidth) + UserMessageBubble.radius;
            return Padding(
              padding: EdgeInsets.fromLTRB(left - 10, 6, left - 10, 3),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ReplySuggestionBar(
                  flat: true,
                  key: ValueKey(key),
                  playKey: key,
                  suggestions: values,
                  picked: choices,
                  onPick: (s) => pick([s]),
                  onToggle: (s) => pick(
                    choices.contains(s)
                        ? choices.where((e) => e != s).toList()
                        : [...choices, s],
                  ),
                  onSend: (s) {
                    pick([s]);
                    send();
                  },
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  void initState() {
    super.initState();
    feed.sync();
    links = LinkedChats(feed);
    c.addListener(feed.sync);
    draft.addListener(_syncDraft);
    // Autofocus alone loses to the workbench's existing focus when a new
    // conversation replaces the previous one in the same route.
    if (c.project != null &&
        c.bot == null &&
        c.group == null &&
        c.items.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            c.selection == id &&
            c.items.isEmpty &&
            c.update?.interaction == null &&
            ModalRoute.isCurrentOf(context) == true) {
          focus.requestFocus();
        }
      });
    }
  }

  // Keep the original editor read-only during its request. A newly opened
  // editor may revise the draft, but cannot submit it twice.
  bool _locked = false;
  bool get sending => _locked || draft.sending;
  String? polishing;

  void _syncDraft() {
    if (draft.text != input.text) {
      input.value = TextEditingValue(
        text: draft.text,
        selection: TextSelection.collapsed(offset: draft.text.length),
      );
      if (draft.text.isEmpty) {
        input.resetHistory();
        picked = const [];
      }
    }
    setState(() {});
  }

  void _quote(int? seq) {
    if (_locked) return;
    setState(() {
      draft.ref = seq;
      draft.retryId = null;
    });
  }

  final groupImages = <String, Future<Json>>{};
  @override
  void dispose() {
    draft.removeListener(_syncDraft);
    c.removeListener(feed.sync);
    for (final layer in layers) {
      layer.dispose();
    }
    links.dispose();
    feed.dispose();
    focus.dispose();
    input.dispose();
    super.dispose();
  }

  void change(String text) {
    if (!mounted || _locked) return;
    input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    saveText(input.text);
  }

  void saveText(String text) {
    draft.text = text;
    if (text.trim().isEmpty && draft.attachments.isEmpty) {
      draft.beforeIds = const [];
    }
    draft.retryId = null;
  }

  Future<void> editQueued(
    String key,
    List<(String, UserMessageItem)> queue,
  ) async {
    if (sending || paste.uploading || c.selection != id) return;
    final index = queue.indexWhere((entry) => entry.$1 == key);
    if (index < 0) return;
    final message = queue[index].$2;
    setState(() => _locked = true);
    try {
      final result = await c.act(LinkMethods.cancelQueued, {'id': key});
      if (result['cancelled'] != true) return;
    } finally {
      if (mounted) setState(() => _locked = false);
    }

    _ComposerInput.appendMessage(draft, message.text.trimRight(), [
      for (final image in message.images)
        {
          'name': image.name ?? ui('图片'),
          'type': image.mediaType,
          'data': base64Encode(image.bytes),
          'n': ?image.number,
        },
    ]);
    draft.restoreQueue([for (final entry in queue.skip(index + 1)) entry.$1]);
    if (mounted && id == c.selection) focus.requestFocus();
  }

  void mention(String path) => paste.insert([
    {'path': path},
  ]);

  void send([bool now = false]) => guard(() async {
    if (sending || paste.uploading || id != c.selection) return;
    final message = input.message;
    final text = message.text.trim();
    final images = input.images;
    if (text.isEmpty && images.isEmpty) return;
    final before = draft.beforeIds;
    final request = draft.retryId ??= encodeKey(randomBytes(16));
    setState(() => _locked = draft.sending = true);
    String? delivered;
    try {
      final turn = await c.send(
        text,
        now: now,
        images: images,
        mentions: message.mentions,
        ref: draft.ref,
        requestId: request,
      );
      delivered = request;
      if (!now && turn != null && mounted && c.selection == id) {
        final queue = c.update?.queued ?? const [];
        for (final key in before) {
          final index = queue.indexWhere((entry) => entry['id'] == key);
          if (index < 0) continue;
          await c.act(LinkMethods.moveQueued, {'id': turn, 'index': index});
          break;
        }
      }
    } finally {
      _locked = false;
      draft.finishSend(delivered);
    }
  });

  Future<void> polish() async {
    if (polishing != null) {
      final old = polishing;
      setState(() => polishing = null);
      await c.call(LinkMethods.cancelPolishPrompt, {'id': old});
      return;
    }
    if (input.message.text.trim().isEmpty) return;
    final text = input.polishText;
    final request = encodeKey(randomBytes(12));
    setState(() => polishing = request);
    try {
      final result = await c.act(LinkMethods.polishPrompt, {
        'id': request,
        'text': text,
        'project': ?c.project,
      });
      if (mounted &&
          !_locked &&
          polishing == request &&
          text == input.polishText) {
        input.polished(result['text']);
        saveText(input.text);
      }
    } finally {
      if (mounted && polishing == request) setState(() => polishing = null);
    }
  }

  final layers = <_AgentLayer>[];
  List<String> forwardPath = const [];

  void openAgent(AgentItem agent) {
    if (agent.id == null) return;
    openPath([...?layers.lastOrNull?.feed.path, agent.id!]);
  }

  void openPath(List<String> path) {
    final shown = layers.lastOrNull?.feed.path ?? const <String>[];
    if (layers.lastOrNull?.leaving == true ||
        id != c.selection ||
        path.length <= shown.length ||
        !listEquals(shown, path.sublist(0, shown.length))) {
      return;
    }
    for (var depth = layers.length + 1; depth <= path.length; depth++) {
      final child = SubagentFeed(feed, path.sublist(0, depth));
      if (child.agent == null) {
        child.dispose();
        return;
      }
      final layer = _AgentLayer(child, this);
      layers.add(layer);
      layer.controller.forward(from: depth == path.length ? 0 : 1);
    }
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) layers.lastOrNull?.backFocus.requestFocus();
    });
  }

  bool back([int? depth]) {
    final top = layers.lastOrNull;
    if (top == null || top.leaving) return false;
    final keep = depth ?? layers.length - 1;
    if (forwardPath.length < top.feed.path.length ||
        !listEquals(
          forwardPath.sublist(0, top.feed.path.length),
          top.feed.path,
        )) {
      forwardPath = top.feed.path;
    }
    for (final layer in layers.sublist(keep, layers.length - 1)) {
      layer.dispose();
    }
    setState(() {
      layers.removeRange(keep, layers.length - 1);
      top.leaving = true;
    });
    top.controller.reverse().then((_) {
      if (!mounted) return;
      setState(() => layers.remove(top));
      top.dispose();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) (layers.lastOrNull?.backFocus ?? focus).requestFocus();
      });
    });
    return true;
  }

  bool forward() {
    final shown = layers.lastOrNull?.feed.path ?? const <String>[];
    if (forwardPath.length <= shown.length ||
        !listEquals(shown, forwardPath.sublist(0, shown.length))) {
      return false;
    }
    openPath(forwardPath.sublist(0, shown.length + 1));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final missing = layers.indexWhere((layer) => layer.feed.agent == null);
    if (missing >= 0 && !layers.last.leaving) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            missing < layers.length &&
            layers[missing].feed.agent == null) {
          back(missing);
        }
      });
    }
    final chat = MouseNavigation(
      onBack: back,
      onForward: forward,
      child: CallbackShortcuts(
        bindings: {
          if (layers.isNotEmpty)
            const SingleActivator(LogicalKeyboardKey.escape): back,
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            ConversationLayer(
              entrance: kAlwaysCompleteAnimation,
              cover: layers.firstOrNull?.animation,
              interactive: layers.isEmpty,
              child: ExcludeFocus(
                excluding: layers.isNotEmpty,
                child: conversation(context),
              ),
            ),
            for (final (index, layer) in layers.indexed)
              ConversationLayer(
                key: ObjectKey(layer),
                entrance: layer.animation,
                cover: index + 1 < layers.length
                    ? layers[index + 1].animation
                    : null,
                interactive: layer == layers.last && !layer.leaving,
                child: Column(
                  children: [
                    ValueListenableBuilder(
                      valueListenable: layer.minimapRoom,
                      builder: (_, room, _) => SubagentHeader(
                        trail: [
                          for (final page in layers.take(index + 1))
                            page.feed.agent?.description ??
                                AppLocalizations.of(context)!.chatSubagent,
                        ],
                        onBack: back,
                        backFocusNode: layer.backFocus,
                        maxContentWidth: ChatWidth.current.value,
                        minimap: room,
                      ),
                    ),
                    Expanded(
                      child: ChatHistoryView(
                        feed: layer.feed,
                        underTitle: true,
                        maxContentWidth: ChatWidth.current.value,
                        minimap: ChatMinimap.enabled.value,
                        minimapRoom: layer.minimapRoom,
                        onOpenAgent: openAgent,
                        onFindClosed: layer.backFocus.requestFocus,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    return RemoteFileLinks(
      c,
      onOpen: widget.onOpenFile,
      onSave: (path) => guard(() => download(c, path)),
      child: SessionLinks(
        host: links,
        child: DefaultAssetBundle(bundle: _PanelAssets.instance, child: chat),
      ),
    );
  }

  Widget conversation(BuildContext context) {
    final u = c.update;
    final summary = c.summary;
    if (summary != null && u?.session == summary.id && c.isUnread(summary)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && c.selection == id && c.summary == summary) {
          c.markViewed();
        }
      });
    }
    final keys = c.messages.keys.toList()..sort();
    final n = c.group == null ? c.items.length : keys.length;
    final question = u?.interaction;
    final empty =
        n == 0 &&
        c.project != null &&
        c.group == null &&
        c.bot == null &&
        u != null;
    final projects = [
      for (final p in c.state!.projects)
        KernelOption(p.id, p.name, Codicons.folder, p.path),
    ];
    final current = projects.where((o) => o.id == c.project).firstOrNull;
    final queue = [
      for (final entry in u?.queued ?? const [])
        if (entry['id'] case final String key)
          if (ChatCodec.decode(entry['item'])
              case final UserMessageItem message)
            (key, message),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: ChatWidth.current.value),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: LayoutBuilder(
            builder: (context, bounds) => Column(
              children: [
                if (empty)
                  const Spacer()
                else
                  Expanded(
                    child: c.group == null && n > 0
                        ? ChatHistoryView(
                            key: widget.historyKey,
                            collapseSummaries: c.bot == null,
                            botMessage: c.bot == null ? null : botMessage,
                            inferDuration: true,
                            feed: feed,
                            onOpenAgent: openAgent,
                            maxContentWidth: ChatWidth.current.value,
                            minimap: ChatMinimap.enabled.value,
                            messageEditor: (index, close, tapRegion, scroll) =>
                                InlineMessageEditor(
                                  controller: c,
                                  index: index,
                                  close: close,
                                  tapRegion: tapRegion,
                                  scroll: scroll,
                                ),
                            onQuote: (text) => change(
                              '${input.text}> ${text.replaceAll('\n', '\n> ')}\n',
                            ),
                            after: (i) {
                              if (feed.itemAt(i) case PlanItem(
                                status: PlanStatus.awaiting,
                              )) {
                                return IdeButton(
                                  secondary: false,
                                  onPressed: () =>
                                      guard(() => c.act(LinkMethods.startPlan)),
                                  label: ui('开始执行计划'),
                                );
                              }
                              return null;
                            },
                          )
                        : n == 0
                        ? Center(
                            child: Text(
                              c.session != null && u == null
                                  ? ui('正在加载对话…')
                                  : ui('开始新对话'),
                              style: titleStyle,
                            ),
                          )
                        : ListView.builder(
                            reverse: true,
                            padding: const EdgeInsets.symmetric(vertical: 18),
                            itemCount: n + (c.earlier ? 1 : 0),
                            itemBuilder: (_, i) {
                              final index = n - 1 - i;
                              if (index < 0) {
                                return IdeButton(
                                  secondary: true,
                                  onPressed: () => guard(c.history),
                                  label: ui('加载更早的消息'),
                                );
                              }

                              final message = c.messages[keys[index]]!;
                              return groupMessage(
                                message,
                                () => _quote(message.seq),
                              );
                            },
                          ),
                  ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: bounds.maxHeight * .55,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    key: ValueKey(question?['id']),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (question != null)
                          RemoteInteractionPanel(
                            controller: c,
                            request: map(question),
                            onError: (e) =>
                                notices.notify(IdeSeverity.error, describe(e)),
                          ),
                        if (c.group != null ||
                            c.bot != null && question == null)
                          typingIndicator(),
                        suggestions(),
                        ChatProgress(feed: feed, stateKey: draft, update: u),
                        if (widget.usage case final usage?)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight:
                                    (MediaQuery.sizeOf(context).height * .33)
                                        .clamp(100.0, 330.0),
                              ),
                              child: SingleChildScrollView(
                                primary: false,
                                child: ContextUsagePanel(
                                  usage: usage,
                                  compactAt: u?.context?['compactAt'] as int?,
                                  stats: planUsage(u?.quota),
                                  onClose: widget.onCloseContext,
                                  onRefreshUsage: () =>
                                      guard(() => c.act(LinkMethods.quota)),
                                ),
                              ),
                            ),
                          ),
                        if (empty && current != null)
                          Row(
                            children: [
                              ComposerPicker(
                                focusNode: focus,
                                options: projects,
                                selected: current,
                                onSelected: (o) {
                                  if (o.id != c.project) widget.onProject(o.id);
                                },
                              ),
                              const SizedBox(width: 4),
                              IdeButton(
                                label: ui('打开项目文件'),
                                secondary: true,
                                icon: Codicons.folderOpened,
                                onPressed: widget.onFiles,
                              ),
                            ],
                          ),
                        if (queue.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: QueuePanel(
                              stateKey: draft,
                              messages: queue,
                              onMove: (key, index) => guard(
                                () => c.act(LinkMethods.moveQueued, {
                                  'id': key,
                                  'index': index,
                                }),
                              ),
                              onEdit: (key) =>
                                  guard(() => editQueued(key, queue)),
                              onSendNow: (key) => guard(
                                () => c.act(LinkMethods.sendQueuedNow, {
                                  'id': key,
                                }),
                              ),
                              onRemove: (key) => guard(
                                () => c.act(LinkMethods.cancelQueued, {
                                  'id': key,
                                }),
                              ),
                            ),
                          ),
                        if (draft.ref case final ref?)
                          ControlRow(
                            title: label('↪ ${groupQuote(ref)}'),
                            trailing: tool(
                              Codicons.close,
                              ui('取消引用'),
                              _locked ? null : () => _quote(null),
                            ),
                          ),
                        if (u != null)
                          _BackgroundTasks(
                            feed: feed,
                            stateKey: draft,
                            openPath: openPath,
                          ),
                        if (u != null && u.changes.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            height: 34,
                            decoration: BoxDecoration(
                              color: AppColors.bubbleFill,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.bubbleBorder(),
                              ),
                            ),
                            child: Row(
                              children: [
                                tool(
                                  Codicons.chevronRight,
                                  ui('查看更改'),
                                  () => tasks(context, c),
                                ),
                                Expanded(
                                  child: label(
                                    clientEnglish
                                        ? '${u.changes.length} ${u.changes.length == 1 ? "file" : "files"} changed'
                                        : '${u.changes.length} 个文件已更改',
                                  ),
                                ),
                                Flexible(
                                  flex: 4,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            '+${u.changes.fold<int>(0, (n, f) => n + (f['added'] as int? ?? 0))}',
                                            style: TextStyle(
                                              color:
                                                  themeColors['chat.linesAddedForeground'],
                                            ),
                                          ),
                                          gap,
                                          Text(
                                            '−${u.changes.fold<int>(0, (n, f) => n + (f['removed'] as int? ?? 0))}',
                                            style: TextStyle(
                                              color:
                                                  themeColors['chat.linesRemovedForeground'],
                                            ),
                                          ),
                                          gap,
                                          IdeButton(
                                            label: ui('全部撤销'),
                                            secondary: true,
                                            onPressed: () => guard(() async {
                                              if (await confirm(
                                                    context,
                                                    ui('撤销更改'),
                                                    ui('撤销此对话中的全部文件更改？'),
                                                    ui('撤销'),
                                                  ) &&
                                                  mounted) {
                                                await c.act(LinkMethods.undo);
                                              }
                                            }),
                                          ),
                                          const SizedBox(width: 6),
                                          IdeButton(
                                            label: ui('全部保留'),
                                            onPressed: () => guard(
                                              () => c.act(LinkMethods.keep),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  // Keep the text input connection when the first host update
                  // adds the bottom spacer and centers the empty conversation.
                  key: const ValueKey('chat-composer'),
                  padding: const EdgeInsets.only(top: 8),
                  child: ListenableBuilder(
                    listenable: focus,
                    builder: (_, child) => _ComposerDrop(
                      paste: paste,
                      child: ChatComposerState.composerSurface(
                        focused: focus.hasFocus,
                        running: u?.live == true,
                        box: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          decoration: ThemeSurfaceStyle.current != null
                              ? null
                              : BoxDecoration(
                                  color: AppColors.bubbleFill,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: focus.hasFocus
                                        ? Color.lerp(
                                            AppColors.bubbleBorder(),
                                            AppColors.accent,
                                            .18,
                                          )!
                                        : AppColors.bubbleBorder(),
                                  ),
                                ),
                          child: child,
                        ),
                      ),
                    ),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                          child: Focus(
                            onKeyEvent: (_, e) {
                              if (e.logicalKey == LogicalKeyboardKey.enter &&
                                  !HardwareKeyboard.instance.isShiftPressed &&
                                  input.value.composing.isCollapsed) {
                                if (e is KeyDownEvent) send();
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            child: paste.field(
                              (changed) => TextField(
                                contextMenuBuilder: paste.menu,
                                readOnly: _locked,
                                autofocus: true,
                                focusNode: focus,
                                controller: input,
                                onChanged: (text) {
                                  saveText(text);
                                  changed();
                                },
                                minLines: 2,
                                scrollPadding: EdgeInsets.zero,
                                maxLines: ((bounds.maxHeight * .45 - 62) / 21)
                                    .floor()
                                    .clamp(2, 7),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.5,
                                  leadingDistribution:
                                      TextLeadingDistribution.even,
                                  color: AppColors.textPrimary,
                                ),
                                decoration: InputDecoration(
                                  hintText: ui('规划、搜索、构建任何内容，@ 引用文件'),
                                  hintStyle: TextStyle(
                                    color: AppColors.textFaint,
                                  ),
                                  isCollapsed: true,
                                  contentPadding: const EdgeInsets.only(
                                    bottom: 8,
                                  ),
                                  border: InputBorder.none,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 4, 8, 6),
                          child: Row(
                            children: [
                              Expanded(child: RemoteChoices(c, focus)),
                              if (paste.uploading)
                                IdeHover(
                                  message: ui('正在上传文件…'),
                                  child: const PixelLoader.agent(),
                                )
                              else
                                tool(
                                  Codicons.attach,
                                  ui('添加附件'),
                                  sending ? null : () => guard(paste.pick),
                                ),
                              if (c.project != null)
                                tool(
                                  Codicons.mention,
                                  ui('引用项目文件'),
                                  () => files(context, c, mention: mention),
                                ),
                              if (c.group == null)
                                ChatComposer.polishButton(
                                  busy: polishing != null,
                                  enabled: !sending && !paste.uploading,
                                  onTap: () => guard(polish),
                                ),
                              if (u?.live == true) ...[
                                tool(
                                  Codicons.send,
                                  ui('排队发送'),
                                  sending || paste.uploading ? null : send,
                                ),
                                tool(
                                  Codicons.debugContinue,
                                  ui('打断并立即发送'),
                                  sending || paste.uploading
                                      ? null
                                      : () => send(true),
                                ),
                              ],
                              const SizedBox(width: 5),
                              ValueListenableBuilder(
                                valueListenable: input,
                                builder: (_, value, _) =>
                                    ChatComposer.submitButton(
                                      streaming: u?.live == true,
                                      enabled:
                                          !sending &&
                                          !paste.uploading &&
                                          value.text.trim().isNotEmpty,
                                      onSend: send,
                                      onStop: () =>
                                          guard(() => c.act(LinkMethods.stop)),
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (empty) const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Keep unchanged chat items identical so the desktop renderer can reuse
/// its markdown blocks and folded tool summaries during streaming.
class RemoteFeed extends ChangeNotifier implements PagedChatFeed {
  // A host normally attaches turn statistics to the prompt. A 50-item
  // page ending in a long reply can omit it. Fetch only that partial turn,
  // bounded to avoid pulling an entire large history over the relay.
  int _pagesRead = 0;
  bool _queued = false;
  bool _closed = false;
  late final String _selection = c.selection;

  void _completeLastTurn() {
    if (_queued ||
        _closed ||
        _pagesRead >= 10 ||
        !hasEarlierHistory ||
        live ||
        decoded.isEmpty ||
        c.selection != _selection) {
      return;
    }
    for (final item in decoded.reversed) {
      if (item is UserMessageItem && !item.queued) return;
      if (item is AssistantTextItem &&
          item.usage != null &&
          item.worked != null) {
        return;
      }
    }
    if (!decoded.any((item) => item is AssistantTextItem)) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _queued = false;
      if (_closed ||
          !c.online ||
          c.selection != _selection ||
          live ||
          loadingEarlier ||
          !hasEarlierHistory) {
        return;
      }
      _pagesRead++;
      await loadEarlier();
    });
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  @override
  bool get hasEarlierHistory => c.earlier;
  @override
  bool loadingEarlier = false;
  @override
  int get prependedCount => c.prepended;
  @override
  Future<void> loadEarlier() async {
    if (loadingEarlier || !hasEarlierHistory) return;
    loadingEarlier = true;
    try {
      await guard(c.history);
    } finally {
      loadingEarlier = false;
    }
  }

  // A task may have started before the history window sent by the host.
  Future<({AgentItem agent, List<String> path})?> findEarlierAgent(
    KernelTask task,
  ) async {
    for (var page = 0; page < 10 && hasEarlierHistory; page++) {
      if (_closed || !c.online || c.selection != _selection || loadingEarlier) {
        break;
      }
      final previous = prependedCount;
      await loadEarlier();
      if (_closed || c.selection != _selection || prependedCount == previous) {
        break;
      }
      final found = ChatSession.findTaskAgent(this, task);
      if (found != null) return found;
    }
    return null;
  }

  RemoteFeed(this.c);
  final Controller c;
  List<Object?> wire = const [];
  ChatItem _decode(Object? raw) {
    final item =
        ChatCodec.decode(raw) ?? NoticeItem(NoticeKind.info, ui('未识别的消息'));
    if (c.bot == null) return item;
    if (item is AssistantTextItem) return _BotReply.parse(item);
    if (item is UserMessageItem && ChatCodec.botEvent(item) == null) {
      final text = _withoutBotNotes(item.text);
      final sticker = item.images.isNotEmpty && ChatCodec.sticker(text) != null;
      if (!sticker && text == item.text) return item;
      return UserMessageItem(
        text: sticker ? '' : text,
        queued: item.queued,
        images: item.images,
        worked: item.worked,
        usage: item.usage,
        stopped: item.stopped,
        sentAt: item.sentAt,
        finishedAt: item.finishedAt,
        fromAgent: item.fromAgent,
        fromSession: item.fromSession,
      );
    }
    return item;
  }

  List<ChatItem> _source = const [];
  List<ChatItem> decoded = const [];
  bool live = false;
  bool _earlier = false;
  void sync() {
    if (identical(wire, c.items) &&
        live == (c.update?.live ?? false) &&
        _earlier == c.earlier) {
      return;
    }
    _earlier = c.earlier;
    final next = c.items;
    _source = [
      for (final (i, raw) in next.indexed)
        if (i < wire.length && identical(wire[i], raw))
          _source[i]
        else
          _decode(raw),
    ];
    decoded = c.bot == null
        ? _source
        : _privateBotItems(_source, earlier: _earlier);
    wire = next;
    live = c.update?.live ?? false;
    _completeLastTurn();
    notifyListeners();
  }

  @override
  int get itemCount => decoded.length;
  @override
  ChatItem itemAt(int i) => decoded[i];
  @override
  bool get isStreaming => live;
  @override
  bool get isUnprompted => false;
  @override
  bool get canEditMessages => false;
  @override
  ({int index, ComposerDraft draft})? editing;
  @override
  void editMessage(int index, ComposerMessage message, {UserPlace? from}) =>
      throw UnsupportedError('Use the remote rewind dialog');
  @override
  VoidCallback? moveToBackgroundAt(int index) => null;
  @override
  VoidCallback? moveToBackgroundOf(String? id) => null;
  @override
  VoidCallback? stopAt(int index) => switch (decoded[index]) {
    AgentItem(:final id) => stopOf(id),
    _ => null,
  };
  @override
  VoidCallback? stopOf(String? id) {
    if (id == null) return null;
    final task = c.update?.tasks.where((t) => t.toolUseId == id).firstOrNull;
    if (task == null ? !live : !task.stoppable || task.status != 'running') {
      return null;
    }
    return () => guard(() => c.act(LinkMethods.stopTask, {'agent': id}));
  }
}

/// Link sends remaining percentages, the desktop meters show consumption.
/// Don't attribute a different account's limits to the selected account.
UsageStats? planUsage(Map<String, Object?>? quota) {
  final accounts = _quotaRows(quota?['accounts']);
  final account =
      accounts.where((a) => a['current'] == true).firstOrNull ??
      (accounts.length == 1 ? accounts.first : null);
  if (account == null || account['off'] == true) return null;
  final limits = <RateLimitWindow>[];
  final now = DateTime.now();
  for (final w in _quotaWindows(account, now, _quotaTime(quota?['back']))) {
    final left = w['left'];
    if (left is! num || !left.isFinite || left < 0 || left > 100) continue;
    final name = _quotaText(w['name']);
    final period = switch (w['minutes']) {
      300 => '5-hour limit',
      1440 => clientEnglish ? 'Daily limit' : '每日额度',
      10080 => 'Weekly limit',
      final int n when n > 0 => clientEnglish ? '$n minute limit' : '$n 分钟额度',
      _ => '',
    };
    final label = [
      if (name.isNotEmpty) name,
      if (period.isNotEmpty) period,
    ].join(' · ');
    if (label.isEmpty) continue;
    limits.add(
      RateLimitWindow(
        label,
        (100 - left) / 100,
        resetsAt: _quotaTime(w['resets']),
      ),
    );
  }
  if (limits.isEmpty) return null;
  return UsageStats(limits: limits);
}

ContextUsage? usageOf(LinkSessionUpdate? update) {
  final info = update?.context;
  if (info == null) return null;
  const names = {
    'system': 'System prompt',
    'tools': 'System tools',
    'mcp': 'MCP tools',
    'memory': 'Memory files',
    'skills': 'Skills',
    'messages': 'Messages',
  };
  return ContextUsage(
    window: info['window'] as int,
    used: info['used'] as int,
    segments: [
      for (final part in (info['parts'] as List? ?? []))
        ContextSegment(names[part['part']] ?? part['part'], part['tokens']),
    ],
  );
}
