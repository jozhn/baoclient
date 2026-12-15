part of 'main.dart';

class Chat extends StatefulWidget {
  const Chat(
    this.c, {
    super.key,
    this.historyKey,
    required this.usage,
    required this.onCloseContext,
    required this.onProject,
    required this.onFiles,
  });
  final VoidCallback onFiles;
  final GlobalKey? historyKey;
  final ContextUsage? usage;
  final VoidCallback onCloseContext;
  final ValueChanged<String> onProject;
  final Controller c;
  @override
  State<Chat> createState() => _ChatState();
}

class _ChatState extends State<Chat> {
  Controller get c => widget.c;
  late final String id = c.selection;
  late final input = TextEditingController(text: c.drafts[id]);
  late final feed = RemoteFeed(c);
  final focus = FocusNode();
  EditDraft? editing;
  void switchEdit(EditDraft? next) {
    final previous = editing;
    setState(() => editing = next);
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        previous.dispose();
      });
    }
    if (next == null) focus.requestFocus();
  }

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
        images.isNotEmpty ||
        sending) {
      return const SizedBox.shrink();
    }
    List<String> values = const [];
    for (final item in feed.decoded.reversed) {
      if (item is UserMessageItem) break;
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
    c.addListener(feed.sync);
  }

  final images = <Json>[];
  final mentions = <String>[];
  bool sending = false;
  int? ref;
  String? retryId, polishing;
  final groupImages = <String, Future<Json>>{};
  @override
  void dispose() {
    c.removeListener(feed.sync);
    feed.dispose();
    focus.dispose();
    editing?.dispose();
    input.dispose();
    super.dispose();
  }

  void change(String text) {
    if (!mounted) return;
    input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    c.drafts[id] = text;
    retryId = null;
  }

  void mention(String path) {
    mentions.add(path);
    change('${input.text}@$path ');
  }

  void send([bool now = false]) => guard(() async {
    final text = input.text.trim();
    if (sending || id != c.selection || text.isEmpty && images.isEmpty) return;
    setState(() => sending = true);
    retryId ??= encodeKey(randomBytes(16));
    try {
      await c.send(
        text,
        now: now,
        images: images,
        mentions: mentions.where((p) => text.contains('@$p')).toList(),
        ref: ref,
        requestId: retryId,
      );
      c.drafts.remove(id);
      if (mounted) {
        change('');
        picked = const [];
        images.clear();
        mentions.clear();
        ref = null;
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  });
  Future<void> attach() async {
    final file = await openFile();
    if (file == null || !mounted) return;
    final ext = file.name.toLowerCase().split('.').last;
    if (['jpg', 'jpeg', 'png', 'gif', 'webp'].contains(ext) &&
        await file.length() <= LinkLimits.image) {
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(() {
          images.add({
            'name': file.name,
            'data': base64Encode(bytes),
            'type': 'image/${ext == 'jpg' ? 'jpeg' : ext}',
          });
          retryId = null;
        });
      }
      return;
    }
    if (c.group != null) throw ui('群聊仅支持 8 MB 内的图片');
    if (!mounted ||
        !await confirm(context, '上传到 ${c.target?.name}', file.name, ui('上传')) ||
        !mounted) {
      return;
    }
    final p = c.peer;
    final params = {'project': ?c.project, 'bot': ?c.bot, 'name': file.name};
    final size = await file.length();
    Json result;
    try {
      result = map(
        await p.callWithPieces(
          LinkMethods.uploadPieces,
          params,
          size,
          file.openRead(),
        ),
      );
    } on LinkRemoteException catch (e) {
      if (e.code != 'unknown' || size > LinkLimits.upload) rethrow;
      result = map(
        await p.call(LinkMethods.upload, {
          ...params,
          'data': base64Encode(await file.readAsBytes()),
        }),
      );
    }
    if (mounted && result['path'] != null) mention(result['path']);
  }

  Future<void> polish() async {
    if (polishing != null) {
      final old = polishing;
      setState(() => polishing = null);
      await c.call(LinkMethods.cancelPolishPrompt, {'id': old});
      return;
    }
    final text = input.text;
    if (text.trim().isEmpty) return;
    final request = encodeKey(randomBytes(12));
    setState(() => polishing = request);
    try {
      final result = await c.act(LinkMethods.polishPrompt, {
        'id': request,
        'text': text,
        'project': ?c.project,
      });
      if (mounted && polishing == request && text == input.text) {
        change(result['text']);
      }
    } finally {
      if (mounted && polishing == request) setState(() => polishing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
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
    final queue = u?.queued ?? [];
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: ChatWidth.current.value),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            children: [
              if (empty)
                const Spacer()
              else
                Expanded(
                  child: c.group == null && n > 0
                      ? ChatHistoryView(
                          key: widget.historyKey,
                          collapseSummaries: true,
                          preferDuration: true,
                          feed: feed,
                          maxContentWidth: ChatWidth.current.value,
                          minimap: ChatMinimap.enabled.value,
                          onEditMessage: (i) => switchEdit(EditDraft(c, i)),
                          messageEditor: (i) {
                            final draft = editing;
                            if (draft == null ||
                                draft.index != i ||
                                !draft.current) {
                              return null;
                            }
                            return InlineMessageEditor(
                              draft,
                              () => switchEdit(null),
                              key: ObjectKey(draft),
                            );
                          },
                          onQuote: (text) => change(
                            '${input.text}> ${text.replaceAll('\n', '\n> ')}\n',
                          ),
                          after: (i) {
                            final item = map(c.items[i]);
                            if (item['t'] == 'plan' &&
                                item['status'] == 'awaiting') {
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

                            final m = c.messages[keys[index]]!;
                            final sender =
                                c.state!.bots
                                    .where((b) => b.id == m.from)
                                    .firstOrNull
                                    ?.name ??
                                (m.from == 'user' ? ui('我') : m.from);
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: label(
                                        '$sender · ${m.at.toLocal().toString().substring(0, 16)}',
                                      ),
                                    ),
                                    tool(
                                      Codicons.reply,
                                      ui('引用'),
                                      () => setState(() => ref = m.seq),
                                    ),
                                  ],
                                ),
                                if (m.ref != null)
                                  label(
                                    '↪ ${c.messages[m.ref]?.text ?? m.ref}',
                                  ),
                                for (final image in m.images)
                                  FutureBuilder(
                                    future: groupImages.putIfAbsent(
                                      image,
                                      () => c.call(LinkMethods.groupImage, {
                                        'group': c.group,
                                        'image': image,
                                      }),
                                    ),
                                    builder: (_, s) => s.data?['data'] == null
                                        ? const SizedBox()
                                        : photo(s.data!['data']),
                                  ),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: SelectionArea(
                                    child: AssistantText(m.text),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              suggestions(),
              if (widget.usage case final usage?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: (MediaQuery.sizeOf(context).height * .33)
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
              if (u?.live == true) const PixelLoader.subagent(),
              if (question != null)
                ControlRow(
                  tileColor: Colors.amber.withAlpha(30),
                  leading: const Icon(Codicons.question),
                  title: label('${question['title'] ?? ui('等待确认')}'),
                  trailing: IdeButton(
                    secondary: false,
                    onPressed: () =>
                        guard(() => answer(context, c, map(question))),
                    label: ui('处理'),
                  ),
                ),
              if (queue.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 110),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final (i, q) in queue.indexed)
                        ControlRow(
                          title: label(
                            clientEnglish
                                ? 'Queued · ${map(q['item'])['text']}'
                                : '排队 · ${map(q['item'])['text']}',
                          ),
                          trailing: menu(
                            {
                              'now': ui('立即发送'),
                              if (i > 0) 'first': ui('移到队首'),
                              'cancel': ui('取消排队'),
                            },
                            (v) => c.act(
                              switch (v) {
                                'now' => LinkMethods.sendQueuedNow,
                                'first' => LinkMethods.moveQueued,
                                _ => LinkMethods.cancelQueued,
                              },
                              {'id': q['id'], 'index': 0},
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (ref != null)
                ControlRow(
                  title: label('↪ ${c.messages[ref]?.text}'),
                  trailing: tool(
                    Codicons.close,
                    ui('取消引用'),
                    () => setState(() => ref = null),
                  ),
                ),
              if (images.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final image in images)
                        IdeButton(
                          label: image['name'],
                          icon: Codicons.close,
                          secondary: true,
                          onPressed: () => setState(() {
                            images.remove(image);
                            retryId = null;
                          }),
                        ),
                    ],
                  ),
                ),
              if (u != null && u.changes.isNotEmpty)
                Container(
                  margin: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppColors.bubbleFill,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.bubbleBorder()),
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
                                  style: const TextStyle(
                                    color: Color(0xff739552),
                                  ),
                                ),
                                gap,
                                Text(
                                  '−${u.changes.fold<int>(0, (n, f) => n + (f['removed'] as int? ?? 0))}',
                                  style: const TextStyle(
                                    color: Color(0xffcf6555),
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
                                  onPressed: () =>
                                      guard(() => c.act(LinkMethods.keep)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ListenableBuilder(
                  listenable: focus,
                  builder: (_, child) => AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    decoration: BoxDecoration(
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
                          child: TextField(
                            readOnly: sending,
                            autofocus: true,
                            focusNode: focus,
                            controller: input,
                            onChanged: (v) {
                              c.drafts[id] = v;
                              retryId = null;
                            },
                            minLines: 2,
                            scrollPadding: EdgeInsets.zero,
                            maxLines: 7,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.5,
                              color: AppColors.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: ui('规划、搜索、构建任何内容，@ 引用文件'),
                              hintStyle: TextStyle(color: AppColors.textFaint),
                              isCollapsed: true,
                              contentPadding: const EdgeInsets.only(bottom: 8),
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 4, 8, 6),
                        child: Row(
                          children: [
                            Expanded(child: RemoteChoices(c, focus)),
                            tool(
                              Codicons.attach,
                              ui('添加附件'),
                              sending ? null : () => guard(attach),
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
                                enabled: !sending,
                                onTap: () => guard(polish),
                              ),
                            if (u?.live == true) ...[
                              tool(
                                Codicons.send,
                                ui('排队发送'),
                                sending ? null : send,
                              ),
                              tool(
                                Codicons.debugContinue,
                                ui('打断并立即发送'),
                                () => send(true),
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
                                        (value.text.trim().isNotEmpty ||
                                            images.isNotEmpty),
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
    );
  }

  Widget photo(String bytes) => ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: 250),
    child: Image.memory(
      base64Decode(bytes),
      errorBuilder: (_, _, _) => const Icon(Codicons.fileMedia),
    ),
  );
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

  RemoteFeed(this.c);
  final Controller c;
  List<Object?> wire = const [];
  List<ChatItem> decoded = const [];
  bool live = false;
  void sync() {
    if (identical(wire, c.items) && live == (c.update?.live ?? false)) return;
    final next = c.items;
    decoded = [
      for (final (i, raw) in next.indexed)
        if (i < wire.length && identical(wire[i], raw))
          decoded[i]
        else
          ChatCodec.decode(raw) ?? NoticeItem(NoticeKind.info, ui('未识别的消息')),
    ];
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
  VoidCallback? stopAt(int index) => switch (decoded[index]) {
    AgentItem(:final id?) when live => () => guard(
      () => c.act(LinkMethods.stopTask, {'agent': id}),
    ),
    _ => null,
  };
}

Widget diffLines(List lines) => SelectableText.rich(
  TextSpan(
    children: [
      for (final line in lines)
        TextSpan(
          text: '${line[1] ?? ''} ${['+', '−', ' '][line[0]]} ${line[2]}\n',
          style: TextStyle(
            color: line[0] == 0
                ? Colors.green
                : line[0] == 1
                ? Colors.red
                : null,
          ),
        ),
    ],
  ),
  style: mono,
);

Future<void> answer(BuildContext ctx, Controller c, Json q) async {
  final selection = c.selection;
  final approval = q['t'] == 'approval';
  final questions = q['questions'] as List? ?? [];
  final picks = [for (final _ in questions) <String>{}];
  final extra = [for (final _ in questions) ''];
  final preview = map(q['preview']);
  String message = '';
  final result = await showIdeModal<Json>(
    ctx,
    builder: (x) => StatefulBuilder(
      builder: (_, set) => IdeModal(
        maxWidth: 610,
        title: q['title'] ?? ui('等待处理'),
        actions: [
          IdeButton(
            secondary: true,
            onPressed: () => Navigator.pop(x),
            label: ui('稍后'),
          ),
          if (approval)
            for (final e in {
              'deny': ui('拒绝'),
              if (q['always'] != null) 'allowAlways': q['always'],
              'allowOnce': ui('允许一次'),
            }.entries)
              IdeButton(
                secondary: true,
                onPressed: () => Navigator.pop(x, <String, dynamic>{
                  't': 'approval',
                  'decision': e.key,
                  if (e.key == 'deny') 'message': message,
                }),
                label: e.value,
              )
          else ...[
            IdeButton(
              secondary: true,
              onPressed: () => Navigator.pop(x, <String, dynamic>{
                't': 'question',
                'skipped': true,
              }),
              label: ui('跳过'),
            ),
            IdeButton(
              secondary: false,
              onPressed: () => Navigator.pop(x, <String, dynamic>{
                't': 'question',
                'picks': [
                  for (final (i, p) in picks.indexed)
                    [...p, if (extra[i].isNotEmpty) extra[i]],
                ],
              }),
              label: ui('提交'),
            ),
          ],
        ],
        child: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (approval) ...[
                  SelectableText("${q['tool']}  ${q['reason'] ?? ''}"),
                  gap,
                  if (preview['lines'] != null) ...[
                    SelectableText(preview['path']),
                    diffLines(preview['lines']),
                  ] else
                    SelectableText(
                      preview['command'] ?? preview['text'] ?? '',
                      style: mono,
                    ),
                  gap,
                  Field(
                    placeholder: ui('拒绝时的反馈（可选）'),
                    onChanged: (s) => message = s,
                  ),
                ] else
                  for (final (i, v) in questions.indexed) ...[
                    Text(v['prompt'], style: titleStyle),
                    for (final o in v['options'])
                      checkRow(
                        title: Text(o['label']),
                        subtitle: o['description'] == null
                            ? null
                            : Text(o['description']),
                        value: picks[i].contains(o['label']),
                        onChanged: (b) => set(() {
                          if (v['multiple'] != true) {
                            picks[i].clear();
                            extra[i] = '';
                          }
                          if (b == true) {
                            picks[i].add(o['label']);
                          } else {
                            picks[i].remove(o['label']);
                          }
                        }),
                      ),
                    if (v['other'] != null)
                      Field(
                        key: ValueKey('$i-${picks[i].isEmpty}'),
                        placeholder: ui('其他答案'),
                        onChanged: (s) => set(() {
                          if (v['multiple'] != true) picks[i].clear();
                          extra[i] = s;
                        }),
                      ),
                    gap,
                  ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
  if (result != null &&
      c.selection == selection &&
      q['id'] == c.update?.interaction?['id']) {
    await c.act(LinkMethods.answer, {'request': q['id'], 'answer': result});
  }
}

/// Link sends remaining percentages, the desktop meters show consumption.
/// Don't attribute a different account's limits to the selected account.
UsageStats? planUsage(Map<String, Object?>? quota) {
  final accounts =
      (quota?['accounts'] as List?)?.whereType<Json>().toList() ?? [];
  final account =
      accounts.where((a) => a['current'] == true).firstOrNull ??
      (accounts.length == 1 ? accounts.first : null);
  if (account == null || account['off'] == true) return null;
  final limits = <RateLimitWindow>[];
  for (final w in (account['windows'] as List? ?? []).whereType<Json>()) {
    final left = w['left'];
    if (left is! num || !left.isFinite || left < 0 || left > 100) continue;
    final name = (w['name'] as String?)?.trim() ?? '';
    final minutes = w['minutes'];
    final label = switch (minutes) {
      300 => '5-hour limit',
      10080 => name.isEmpty ? 'Weekly limit' : 'Weekly $name limit',
      final int n when n > 0 => clientEnglish ? '$n minute limit' : '$n 分钟额度',
      _ => name,
    };
    if (label.isEmpty) continue;
    final resets = w['resets'];
    limits.add(
      RateLimitWindow(
        label,
        (100 - left) / 100,
        resetsAt: resets is int
            ? DateTime.fromMillisecondsSinceEpoch(resets)
            : null,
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
