part of 'main.dart';

String _panelText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

/// The same sizes and icons as the two applicable sections of SidePanelRail.
class RemoteRail extends StatelessWidget {
  const RemoteRail(
    this.c, {
    super.key,
    required this.onFiles,
    required this.onChanges,
  });
  final Controller c;
  final VoidCallback onFiles, onChanges;

  @override
  Widget build(BuildContext context) {
    final count = c.update?.changes.length ?? 0;
    return Container(
      width: 36,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: Islands.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SidebarIconButton(
            icon: Codicons.files,
            tooltip: _panelText(context, '文件', 'Files'),
            size: 26,
            onTap: onFiles,
          ),
          const SizedBox(height: 4),
          Stack(
            clipBehavior: Clip.none,
            children: [
              SidebarIconButton(
                icon: Codicons.sourceControl,
                tooltip: _panelText(context, '变更', 'Changes'),
                size: 26,
                onTap: onChanges,
              ),
              if (count > 0)
                Positioned(
                  top: -5,
                  right: -7,
                  child: IgnorePointer(child: IdeTitleBadge(count)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// BaoCode widgets request icons relative to the desktop app's bundle.
class _PanelAssets extends CachingAssetBundle {
  static final instance = _PanelAssets();
  static const _iconPaths = [
    'assets/icons/',
    'assets/material_icons/',
    'assets/model_icons/',
    'assets/provider_logos/',
  ];

  @override
  Future<ByteData> load(String key) => rootBundle.load(
    _iconPaths.any(key.startsWith) ? 'packages/baocode/$key' : key,
  );
}

class RemotePanel extends StatefulWidget {
  const RemotePanel(
    this.c, {
    super.key,
    this.initialFile,
    this.initialRange,
    required this.changes,
    required this.onClose,
  });
  final Controller c;
  final bool changes;
  final String? initialFile;
  final FileLineRange? initialRange;
  final VoidCallback onClose;
  @override
  State<RemotePanel> createState() => _RemotePanelState();
}

class _RemotePanelState extends State<RemotePanel> {
  Controller get c => widget.c;
  late bool changes = widget.changes;
  late final selection = c.selection;
  late final project = c.project;
  final search = TextEditingController();
  final expanded = <String>{};
  final collapsedChanges = <String>{};
  bool searching = false, tree = true, allFiles = true, showList = true;
  double listWidth = 220;
  _Entry? root;
  Map<String, dynamic> flags = {};
  bool truncated = false, hasIndex = false, folderSupported = true;
  String? loadError;
  int generation = 0, revision = 0;
  final loaded = <String>{};
  final pending = <String>{};
  String? filePath, changePath;
  String? get selected => changes ? changePath : filePath;
  String tr(String zh, String en) => _panelText(context, zh, en);
  bool get current => mounted && selection == c.selection;

  @override
  void initState() {
    super.initState();
    if (changes) {
      changePath = widget.initialFile;
    } else {
      filePath = widget.initialFile;
    }
    if (filePath != null) {
      final parts = filePath!.split('/');
      for (var i = 1; i < parts.length; i++) {
        expanded.add(parts.take(i).join('/'));
      }
    }
    if (!changes) refresh();
  }

  @override
  void didUpdateWidget(RemotePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.changes != oldWidget.changes && changes != widget.changes) {
      switchTo(widget.changes);
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void switchTo(bool value) {
    setState(() {
      changes = value;
      showList = true;
      search.clear();
      searching = false;
    });
    if (!changes && root == null) refresh();
  }

  Future<void> refresh() async {
    final request = ++generation;
    setState(() {
      revision++;
      loadError = null;
      pending.clear();
      loaded.clear();
      root = null;
      flags = {};
      hasIndex = false;
      truncated = false;
    });
    try {
      final data = await c.call(LinkMethods.files, {'project': project});
      if (!current || request != generation) return;
      root = _Entry.index((data['paths'] as List).whereType<String>());
      flags = map(data['changes']);
      truncated = data['truncated'] == true;
      hasIndex = true;
    } catch (e) {
      if (!current || request != generation) return;
      if (!allFiles || !folderSupported) {
        setState(() => loadError = describe(e));
        return;
      }
      root = _Entry.index(const []);
    }
    if (allFiles && folderSupported) unawaited(readFolder(root!));
    setState(() {});
  }

  Future<void> readFolder(_Entry dir) async {
    final path = dir.path;
    if (!folderSupported || loaded.contains(path) || !pending.add(path)) return;
    final request = generation;
    try {
      final data = await c.call(LinkMethods.folder, {
        'project': project,
        'path': path,
      });
      if (!current || request != generation) return;
      if (data['folders'] is! List || data['files'] is! List) {
        throw const LinkRemoteException(
          'unknown',
          'Folder listing unavailable',
        );
      }
      loaded.add(path);
      dir.mergeFolder(data, completeIndex: hasIndex && !truncated);
      for (final child in dir.children.values) {
        if (child.folder && expanded.contains(child.path)) {
          unawaited(readFolder(child));
        }
      }
    } catch (e) {
      if (!current || request != generation) return;
      if (e is LinkRemoteException && e.code == 'unknown') {
        folderSupported = false;
      }
      if (path.isEmpty) {
        if (!hasIndex) loadError = describe(e);
      } else if (dir.children.isEmpty) {
        expanded.remove(path);
        toast(describe(e));
      }
    } finally {
      if (current && request == generation) {
        setState(() => pending.remove(path));
      }
    }
  }

  Widget tab(bool change, int count) {
    final text = change ? tr('变更', 'Changes') : tr('文件', 'Files');
    return IslandTab(
      active: changes == change,
      atStart: !change,
      color: AppColors.code,
      onTap: () => switchTo(change),
      builder: (_, fg) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              change ? Codicons.sourceControl : Codicons.files,
              size: 13,
              color: fg,
            ),
            const SizedBox(width: 6),
            Text(text, style: TextStyle(fontSize: 12, color: fg)),
            if (change && count > 0) ...[
              const SizedBox(width: 6),
              IdeTitleBadge(count),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (_, _) {
        if (!current) return const SizedBox();
        final edits = <String, Map<String, Object?>>{
          for (final f in c.update?.changes ?? <Json>[])
            if (f['path'] is String) f['path'] as String: f,
        };
        return DefaultAssetBundle(
          bundle: _PanelAssets.instance,
          child: IslandStyle(
            on: true,
            child: IslandTabbedCard(
              tabsHeight: 30,
              color: AppColors.code,
              tabs: Row(
                children: [
                  Flexible(
                    fit: FlexFit.tight,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          tab(false, 0),
                          const SizedBox(width: 2),
                          tab(true, edits.length),
                        ],
                      ),
                    ),
                  ),
                  if (selected != null)
                    tool(
                      showList
                          ? Codicons.layoutSidebarLeft
                          : Codicons.layoutSidebarLeftOff,
                      tr('切换文件列表', 'Toggle file list'),
                      () => setState(() {
                        if ((context.size?.width ?? 0) >= 440) {
                          showList = !showList;
                          return;
                        }
                        if (changes) {
                          changePath = null;
                        } else {
                          filePath = null;
                        }
                        showList = true;
                      }),
                    ),
                  tool(
                    Codicons.close,
                    tr('关闭侧栏', 'Close panel'),
                    widget.onClose,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
              body: Material(
                type: MaterialType.transparency,
                child: LayoutBuilder(
                  builder: (_, box) {
                    final compact = box.maxWidth < 440;
                    final path = changes && !edits.containsKey(selected)
                        ? null
                        : selected;
                    final split = (showList || path == null) && !compact;
                    final width = listWidth.clamp(
                      160.0,
                      box.maxWidth < 440 ? 220.0 : box.maxWidth - 234,
                    );
                    final list = browser(edits);
                    if (compact && path == null) return list;
                    return Row(
                      children: [
                        if (split) ...[
                          SizedBox(width: width, child: list),
                          MouseRegion(
                            cursor: SystemMouseCursors.resizeColumn,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onDoubleTap: () =>
                                  setState(() => listWidth = 220),
                              onHorizontalDragUpdate: (e) => setState(
                                () => listWidth = (width + e.delta.dx).clamp(
                                  160.0,
                                  box.maxWidth - 234,
                                ),
                              ),
                              child: const SizedBox(
                                width: 5,
                                child: VerticalDivider(width: 1),
                              ),
                            ),
                          ),
                        ],
                        Expanded(
                          child: path == null
                              ? Center(
                                  child: Text(
                                    tr('选择一个文件以预览', 'Select a file to preview'),
                                    style: small.copyWith(
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                )
                              : _Preview(
                                  c,
                                  path,
                                  diff: changes,
                                  range: path == widget.initialFile
                                      ? widget.initialRange
                                      : null,
                                  key: ValueKey((
                                    selection,
                                    path,
                                    changes,
                                    revision,
                                  )),
                                  onClose: () => setState(() {
                                    if (changes) {
                                      changePath = null;
                                    } else {
                                      filePath = null;
                                    }
                                    showList = true;
                                  }),
                                  onRefresh: () => setState(() => revision++),
                                  onAction: changes
                                      ? (undo) => apply(edits, undo, path)
                                      : null,
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> apply(
    Map<String, Map<String, Object?>> edits,
    bool undo, [
    String? path,
  ]) async {
    if (!current || edits.isEmpty) return;
    if (undo &&
        !await confirm(
          context,
          tr('撤销更改', 'Undo changes'),
          path ??
              tr(
                '撤销本次对话的全部文件更改？',
                'Undo all pending changes in this conversation?',
              ),
          tr('撤销', 'Undo'),
        )) {
      return;
    }
    if (!current) return;
    await c.act(undo ? LinkMethods.undo : LinkMethods.keep, {
      'paths': path == null ? edits.keys.toList() : [path],
    });
    if (current) {
      setState(() {
        if (path == null || changePath == path) changePath = null;
        generation++;
        root = null;
        showList = true;
      });
    }
  }

  Widget browser(Map<String, Map<String, Object?>> edits) {
    final projectName =
        c.state?.projects.where((p) => p.id == project).firstOrNull?.name ?? '';
    final filter = search.text.trim().toLowerCase();
    final rows = <(_Entry, int, bool)>[];
    final flat = filter.isNotEmpty || (changes && !tree);
    void add(_Entry dir, int indent) {
      for (final node in dir.children.values) {
        if (flat) {
          if (node.folder) {
            add(node, 0);
          } else if (node.path.toLowerCase().contains(filter)) {
            rows.add((node, 0, false));
          }
          continue;
        }
        final open =
            node.folder &&
            (changes
                ? !collapsedChanges.contains(node.path)
                : expanded.contains(node.path));
        rows.add((node, indent, open));
        if (open) add(node, indent + 1);
      }
    }

    final directory = changes ? _Entry.index(edits.keys) : root;
    if (directory != null) add(directory, 0);
    final loading =
        !changes &&
        loadError == null &&
        (root == null || (rows.isEmpty && pending.contains('')));
    final heading = changes ? tr('本次对话', 'This chat') : projectName;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 5, 3),
          child: Row(
            children: [
              Expanded(
                child: IdeHover(
                  message: heading,
                  child: Text(
                    heading,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              tool(
                Codicons.search,
                tr('搜索文件', 'Search files'),
                () => setState(() {
                  searching = !searching;
                  search.clear();
                }),
              ),
              if (changes)
                tool(
                  tree ? Codicons.listFlat : Codicons.listTree,
                  tree ? tr('列表', 'List') : tr('树形', 'Tree'),
                  () => setState(() => tree = !tree),
                )
              else ...[
                tool(Codicons.refresh, tr('刷新', 'Refresh'), refresh),
                tool(
                  Codicons.collapseAll,
                  tr('全部折叠', 'Collapse all'),
                  () => setState(expanded.clear),
                ),
                if (folderSupported)
                  IdeMenuButton(
                    icon: Codicons.ellipsis,
                    tooltip: tr('更多', 'More'),
                    entries: () => [
                      for (final (all, label) in [
                        (false, tr('仅项目索引', 'Project index only')),
                        (
                          true,
                          tr(
                            '全部目录（含忽略文件）',
                            'All folders, including ignored files',
                          ),
                        ),
                      ])
                        IdeMenuAction(
                          label,
                          checked: all == allFiles,
                          onSelected: () {
                            if (!current || all == allFiles) return;
                            allFiles = all;
                            guard(refresh);
                          },
                        ),
                    ],
                  ),
              ],
            ],
          ),
        ),
        if (searching)
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 1, 7, 6),
            child: IdeInputBox(
              controller: search,
              autofocus: true,
              placeholder: tr('搜索文件名', 'Search file names'),
              onChanged: (_) => setState(() {}),
            ),
          ),
        const Divider(),
        if (!changes && truncated)
          Padding(
            padding: const EdgeInsets.all(6),
            child: Text(
              allFiles && folderSupported
                  ? tr(
                      '索引不完整，展开目录可查看更多文件。',
                      'Partial index. Expand folders to see more files.',
                    )
                  : tr('仅列出部分索引文件。', 'Only part of the project is indexed.'),
              style: small,
            ),
          ),
        Expanded(
          child: loading
              ? const Center(child: PixelLoader.agent())
              : !changes && loadError != null
              ? Center(child: Text(loadError!, style: small))
              : rows.isEmpty
              ? Center(
                  child: Text(
                    changes && edits.isEmpty
                        ? tr('本次对话暂无待处理变更', 'No pending changes')
                        : tr('没有匹配的文件', 'No matching files'),
                    style: small.copyWith(color: AppColors.textMuted),
                  ),
                )
              : ListView.builder(
                  key: ValueKey((changes, allFiles)),
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final (node, level, open) = rows[i];
                    final path = node.path;
                    final change = edits[path];
                    void choose() {
                      if (node.folder) {
                        setState(() {
                          final set = changes ? collapsedChanges : expanded;
                          if (!set.add(path)) set.remove(path);
                        });
                        if (!open && !changes && allFiles) readFolder(node);
                      } else {
                        setState(() {
                          if (changes) {
                            changePath = path;
                          } else {
                            filePath = path;
                          }
                        });
                      }
                    }

                    List<IdeMenuEntry> entries() => fileMenu(
                      context,
                      c,
                      path,
                      {
                        'open': node.folder
                            ? (open ? tr('折叠', 'Collapse') : tr('展开', 'Expand'))
                            : tr('预览', 'Preview'),
                        if (!node.folder) 'save': tr('另存为', 'Save as'),
                        if (change != null) ...{
                          'keep': tr('保留', 'Keep'),
                          'undo': tr('撤销', 'Undo'),
                        },
                      },
                      (v) async {
                        if (!current) return;
                        switch (v) {
                          case 'open':
                            choose();
                          case 'save':
                            await download(c, path);
                          case 'keep' || 'undo':
                            await apply(edits, v == 'undo', path);
                        }
                      },
                    );
                    final row = IdeListRow(
                      key: ValueKey(path),
                      onContextMenu: (position) => showIdeMenu(
                        context,
                        position: position,
                        entries: entries(),
                      ),
                      onTap: choose,
                      tooltip: path,
                      selected: path == selected,
                      keepSelectionActive: true,
                      builder: (_, hover) {
                        final color = (change != null || flags[path] != null)
                            ? themeColors[flags[path] == 'added'
                                  ? 'gitDecoration.addedResourceForeground'
                                  : 'gitDecoration.modifiedResourceForeground']
                            : AppColors.text;
                        return Row(
                          children: [
                            Expanded(
                              child: Opacity(
                                opacity: node.unindexed ? 0.55 : 1,
                                child: Row(
                                  children: [
                                    SizedBox(width: (level * 9.0).clamp(0, 55)),
                                    if (node.folder)
                                      pending.contains(path)
                                          ? const PixelLoader.subagent()
                                          : Icon(
                                              open
                                                  ? Codicons.chevronDown
                                                  : Codicons.chevronRight,
                                              size: 14,
                                              color: AppColors.textMuted,
                                            )
                                    else
                                      const SizedBox(width: 14),
                                    if (node.folder)
                                      FolderIcon(path, expanded: open)
                                    else
                                      FileIcon(path),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        flat ? path : node.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: small.copyWith(color: color),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (hover)
                              IdeMenuButton(
                                icon: Codicons.ellipsis,
                                tooltip: ui('更多'),
                                entries: entries,
                              )
                            else if (change != null) ...[
                              Text(
                                '+${change['added'] ?? 0}',
                                style: small.copyWith(
                                  color:
                                      themeColors['chat.linesAddedForeground'],
                                ),
                              ),
                              Text(
                                ' −${change['removed'] ?? 0}',
                                style: small.copyWith(
                                  color:
                                      themeColors['chat.linesRemovedForeground'],
                                ),
                              ),
                            ],
                            const SizedBox(width: 6),
                          ],
                        );
                      },
                    );
                    if (node.folder) return row;
                    return Draggable<_ProjectFileDrag>(
                      data: (
                        selection: selection,
                        project: project,
                        path: path,
                      ),
                      dragAnchorStrategy: pointerDragAnchorStrategy,
                      feedback: Material(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(4),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          child: Text(node.name, style: small),
                        ),
                      ),
                      child: row,
                    );
                  },
                ),
        ),
        if (changes && edits.isNotEmpty) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(6),
            child: Wrap(
              spacing: 5,
              runSpacing: 4,
              children: [
                IdeButton(
                  label: tr('全部撤销', 'Undo all'),
                  secondary: true,
                  onPressed: () => guard(() => apply(edits, true)),
                ),
                IdeButton(
                  label: tr('全部保留', 'Keep all'),
                  onPressed: () => guard(() => apply(edits, false)),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Entry {
  _Entry(this.path, this.name, {this.folder = false, this.unindexed = false});
  final String path, name;
  final bool folder, unindexed;
  final children = <String, _Entry>{};

  // The folder RPC lists a single level on disk, including ignored files.
  // Keep the indexed subtrees so search doesn't have to walk the remote disk.
  void mergeFolder(Json data, {required bool completeIndex}) {
    final prefix = path.isEmpty ? '' : '$path/';
    for (final kind in ['folders', 'files']) {
      final isFolder = kind == 'folders';
      for (final child in (data[kind] as List).whereType<String>()) {
        if (child.isEmpty ||
            child == '.' ||
            child == '..' ||
            child.contains('/') ||
            child.contains(r'\')) {
          continue;
        }
        if (children[child]?.folder == isFolder) continue;
        children[child] = _Entry(
          '$prefix$child',
          child,
          folder: isFolder,
          unindexed: completeIndex,
        );
      }
    }
    sortChildren();
  }

  void sortChildren() {
    final nodes = children.values.toList()
      ..sort(
        (a, b) => a.folder != b.folder
            ? (a.folder ? -1 : 1)
            : a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
    children.clear();
    for (final node in nodes) {
      children[node.name] = node;
    }
  }

  static _Entry index(Iterable<String> paths) {
    final root = _Entry('', '', folder: true);
    for (final path in paths) {
      final parts = path.split('/');
      var dir = root;
      for (int i = 0; i < parts.length; i++) {
        final name = parts[i];
        final full = dir.path.isEmpty ? name : '${dir.path}/$name';
        dir = dir.children.putIfAbsent(
          name,
          () => _Entry(full, name, folder: i < parts.length - 1),
        );
      }
    }
    void sort(_Entry dir) {
      dir.sortChildren();
      for (final item in dir.children.values) {
        if (item.folder) sort(item);
      }
    }

    sort(root);
    return root;
  }
}

class _Preview extends StatefulWidget {
  const _Preview(
    this.c,
    this.path, {
    super.key,
    required this.diff,
    this.range,
    required this.onClose,
    required this.onRefresh,
    this.onAction,
  });
  final Controller c;
  final String path;
  final bool diff;
  final FileLineRange? range;
  final VoidCallback onClose, onRefresh;
  final Future<void> Function(bool undo)? onAction;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  String tr(String zh, String en) => _panelText(context, zh, en);
  late final controller = EditorSurfaceController();
  final _editor = GlobalKey<IdeCodeEditorState>();
  late final selection = widget.c.selection;
  late final project = widget.c.project;
  late final result = load();
  bool diff = false, rendered = false;
  int? previewLine;

  bool get current =>
      mounted &&
      widget.c.online &&
      widget.c.selection == selection &&
      widget.c.project == project;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<Json> load() async {
    if (!current) return {};
    final data = await _readPreview(widget.c, widget.path);
    if (!current) return {};
    if (data['text'] case final String text) {
      diff = widget.diff && data['original'] is String;
      rendered = !diff && isMarkdownPath(widget.path);
      controller.document.replaceText(text);
      controller
        ..syncFromDocument(reveal: false)
        ..detectIndentation()
        ..onCopy = (text, start, end) {
          if (current) {
            _recordRemoteCode(widget.c, widget.path, start, end, text);
          }
        };
      revealSource();
    }
    return data;
  }

  void revealSource() {
    final range = widget.range;
    if (range == null || rendered || diff) return;
    final snapshot = controller.document.snapshot;
    final first = (range.start - 1).clamp(0, snapshot.lineStarts.length - 1);
    final last = (range.end - 1).clamp(first, snapshot.lineStarts.length - 1);
    final start = (snapshot.lineStarts[first] + (range.column ?? 1) - 1).clamp(
      snapshot.lineStarts[first],
      snapshot.contentEnds[first],
    );
    controller.select(start, start, reveal: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _editor.currentState?.revealRange(
        start,
        snapshot.contentEnds[last],
        center: true,
        animate: true,
        pulse: true,
      );
    });
  }

  Widget markdown() {
    final c = widget.c;
    final root = _projectRoot(c) ?? '';
    final host = hostPathsFor(root);
    final range = widget.range;
    return IdeMarkdownPreview(
      path: host.normalize(host.join(root, widget.path)),
      pathContext: host,
      model: controller.document,
      readOnly: true,
      initialRange: range == null ? null : (range.start, range.end),
      initialLine: range == null ? previewLine : null,
      onLeave: (line) => previewLine = line,
      readBytes: (path) async {
        // Unlike chat screenshots, document images must be in this project.
        final relative = remoteHostPath(root, path);
        if (relative != null) {
          final image = await readRemoteImage(
            c,
            relative,
            project: project,
            current: () => current,
          );
          if (image != null) return image.bytes;
        }
        throw const FormatException('Image unavailable');
      },
      onOpenFile: (path, fragment) {
        final relative = remoteHostPath(root, path);
        if (!current || relative == null) return;
        final lines = fragment == null
            ? null
            : FileLink.parseHref('x#$fragment')?.range;
        unawaited(preview(context, c, relative, range: lines, diff: false));
      },
      onOpenExternal: (uri) {
        if (current &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty) {
          unawaited(openExternal(uri.toString()));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.path;
    return FutureBuilder(
      future: result,
      builder: (_, snapshot) {
        final data = snapshot.data;
        final original = data?['original'];
        final text = data?['text'];
        final picture = data?['picture'];
        final ready = snapshot.connectionState == ConnectionState.done;
        final hasMarkdown = text is String && isMarkdownPath(path);
        final body = switch ((ready, text, original, picture)) {
          (false, _, _, _) => const Center(child: PixelLoader.agent()),
          (_, _, _, final Uint8List bytes) => InteractiveViewer(
            child: Center(
              child: Image.memory(
                bytes,
                errorBuilder: (_, _, _) => const Icon(Codicons.fileMedia),
              ),
            ),
          ),
          (_, String(), _, _) when rendered => markdown(),
          (_, final String now, final String before, _) when diff =>
            IdeCodeDiff(
              path: path,
              original: before,
              modified: now,
              line: widget.range?.start,
            ),
          (_, String(), _, _) => IdeCodeEditor(
            key: _editor,
            path: path,
            controller: controller,
            readOnly: true,
            readOnlyHint: tr('远程文件只读', 'Remote file is read-only'),
          ),
          _ => Center(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                snapshot.hasError
                    ? describe(snapshot.error!)
                    : tr(
                        '无法预览此文件，请另存后查看。',
                        'Cannot preview. Save a local copy to view.',
                      ),
                style: small,
              ),
            ),
          ),
        };
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 3),
              child: Row(
                children: [
                  Flexible(
                    child: IdeHover(
                      message: _filePaths(widget.c, path).absolute ?? path,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onSecondaryTapUp: (event) => showIdeMenu(
                          context,
                          position: event.globalPosition,
                          entries: fileMenu(
                            context,
                            widget.c,
                            path,
                            {
                              'close': tr('关闭', 'Close'),
                              'save': tr('另存为', 'Save as'),
                            },
                            (action) async {
                              if (!mounted) return;
                              if (action == 'close') {
                                widget.onClose();
                              } else if (action == 'save') {
                                await download(widget.c, path);
                              }
                            },
                          ),
                        ),
                        child: Container(
                          padding: const EdgeInsets.only(left: 8, right: 2),
                          decoration: BoxDecoration(
                            color: IdeListColors.inactiveSelection,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FileIcon(path),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  path.split('/').last,
                                  overflow: TextOverflow.ellipsis,
                                  style: small,
                                ),
                              ),
                              tool(
                                Codicons.close,
                                tr('关闭预览', 'Close preview'),
                                widget.onClose,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (original != null)
                    tool(
                      Codicons.diff,
                      tr('切换差异视图', 'Toggle diff'),
                      () => setState(() {
                        diff = !diff;
                        rendered = false;
                        revealSource();
                      }),
                    ),
                  tool(Codicons.refresh, tr('刷新', 'Refresh'), widget.onRefresh),
                  tool(
                    Codicons.desktopDownload,
                    tr('另存为', 'Save as'),
                    () => guard(() => download(widget.c, path)),
                  ),
                ],
              ),
            ),
            Container(
              height: hasMarkdown ? 30 : null,
              padding: hasMarkdown
                  ? const EdgeInsets.only(left: 12, right: 6)
                  : const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: IdeHover(
                      message: path,
                      child: Text(
                        path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small.copyWith(color: AppColors.textMuted),
                      ),
                    ),
                  ),
                  if (hasMarkdown)
                    FilePreviewTextButton(
                      label: !rendered
                          ? tr('预览', 'Preview')
                          : diff
                          ? tr('变更', 'Changes')
                          : tr('源码', 'Source'),
                      onPressed: () => setState(() {
                        rendered = !rendered;
                        revealSource();
                      }),
                    )
                  else if (text != null)
                    Text(
                      IdeLanguageNames.forPath(path),
                      style: small.copyWith(color: AppColors.textMuted),
                    ),
                ],
              ),
            ),
            Divider(height: hasMarkdown ? 1 : null),
            if (widget.onAction != null && text != null && original == null)
              Text(
                tr(
                  '对方未提供原始内容，仅显示当前文件',
                  'Original unavailable. Showing current file.',
                ),
                style: small,
              ),
            Expanded(child: body),
            if (widget.onAction case final onAction?)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IdeButton(
                      label: tr('撤销', 'Undo'),
                      secondary: true,
                      onPressed: () => guard(() => onAction(true)),
                    ),
                    const SizedBox(width: 6),
                    IdeButton(
                      label: tr('保留', 'Keep'),
                      onPressed: () => guard(() => onAction(false)),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
