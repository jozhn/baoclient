part of 'main.dart';

IconData? menuIcon(String action) => switch (action) {
  'new' => Codicons.add,
  'rename' || 'bot' || 'group' => Codicons.edit,
  'pin' => Codicons.pin,
  'copy' => Codicons.copy,
  'save' => Codicons.desktopDownload,
  'archive' => Codicons.archive,
  'delete' || 'clear' => Codicons.trash,
  'hide' => Codicons.close,
  'me' => Codicons.account,
  'memory' => Codicons.book,
  'light' => Codicons.lightbulb,
  'dark' => Codicons.colorMode,
  'keep' => Codicons.check,
  'undo' => Codicons.discard,
  _ => null,
};

List<SidebarMenuItem> menuItems(
  Map<String, String> items,
  Future<void> Function(String) onSelect, {
  String? checked,
}) => [
  for (final e in items.entries) ...[
    if (e.key != items.keys.first &&
        (['hide', 'clear'].contains(e.key) ||
            e.key == 'delete' && !items.containsKey('clear')))
      const SidebarMenuItem.divider(),
    SidebarMenuItem(
      e.value,
      icon: menuIcon(e.key),
      checked: e.key == checked,
      destructive: ['delete', 'clear'].contains(e.key),
      onSelected: () => guard(() => onSelect(e.key)),
    ),
  ],
];

Widget menu(
  Map<String, String> items,
  Future<void> Function(String) onSelect, {
  String? checked,
  Widget Function(SidebarMenuState)? row,
  Widget? trigger,
  Key? key,
}) => SidebarMenu(
  key: key,
  items: () => menuItems(items, onSelect, checked: checked),
  builder: (_, popup) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onSecondaryTapUp: (d) => popup.open(d.globalPosition),
    onTap: row == null ? popup.open : null,
    child:
        row?.call(popup) ??
        trigger ??
        const SizedBox.square(
          dimension: 22,
          child: Icon(Codicons.ellipsis, size: 15),
        ),
  ),
);

Widget more(SidebarMenuState popup) => IdeActionButton(
  icon: Codicons.ellipsis,
  tooltip: ui('更多'),
  onPressed: popup.open,
  checked: popup.isOpen,
);

Future<bool> confirm(
  BuildContext ctx,
  String title,
  String detail,
  String yes,
) async =>
    await showIdeDialog(ctx, message: title, detail: detail, buttons: [yes]) ==
    0;
Future<String?> ask(
  BuildContext ctx,
  String title,
  String initial, {
  int lines = 1,
}) async {
  if (lines == 1) {
    final result = await showIdeInputDialog(
      ctx,
      message: title,
      buttons: [ui('确定')],
      inputs: [IdeDialogInput(value: initial)],
      type: IdeDialogType.question,
    );
    return result?.button == 0 ? result!.values.first : null;
  }
  var text = initial;
  return showIdeModal<String>(
    ctx,
    builder: (x) => IdeModal(
      maxWidth: 610,
      title: title,
      actions: [
        IdeButton(
          secondary: true,
          onPressed: () => Navigator.pop(x),
          label: ui('取消'),
        ),
        IdeButton(
          secondary: false,
          onPressed: () => Navigator.pop(x, text),
          label: ui('确定'),
        ),
      ],
      child: SizedBox(
        width: 500,
        child: Field(
          initialValue: text,
          autofocus: true,
          onChanged: (s) => text = s,
          maxLines: lines,
        ),
      ),
    ),
  );
}

Future<void> panel(BuildContext ctx, String title, Widget child) =>
    showIdeModal(
      ctx,
      builder: (x) => IdeModal(
        width: 800,
        maxWidth: 800,
        height: 680,
        title: title,
        child: child,
      ),
    );
typedef ShowPanel = Future<void> Function(BuildContext, String, Widget);
Future<void> files(
  BuildContext context,
  Controller c, {
  ValueChanged<String>? mention,
  ShowPanel show = panel,
}) async {
  final project = c.project;
  final args = {'project': project};
  String filter = '';
  String? dir;
  List<String> folders = [], paths = [];
  Map changes = {};
  bool truncated = false;
  Future<void> load(String? path) async {
    final data = await c.call(
      path == null ? LinkMethods.files : LinkMethods.folder,
      {...args, 'path': ?path},
    );
    dir = path;
    folders = List<String>.from(data['folders'] ?? []);
    paths = List<String>.from(data['files'] ?? data['paths'] ?? []);
    if (path == null) changes = data['changes'] ?? {};
    truncated = data['truncated'] == true;
  }

  await guard(() async {
    await load(null);
    if (!context.mounted) return;
    await show(
      context,
      ui('项目文件'),
      StatefulBuilder(
        builder: (x, set) {
          void go(String? path) => guard(() async {
            await load(path);
            if (x.mounted) set(() {});
          });
          String full(String name) =>
              dir == null || dir == '' ? name : '$dir/$name';
          final list = [
            ...folders,
            ...paths,
          ].where((s) => s.toLowerCase().contains(filter)).toList();
          return Column(
            children: [
              gap,
              Field(
                autofocus: true,
                onChanged: (v) => set(() => filter = v.toLowerCase()),
                placeholder: ui('搜索文件…'),
              ),
              Row(
                children: [
                  if (dir != null && dir!.isNotEmpty)
                    tool(
                      Codicons.arrowUp,
                      ui('上级'),
                      () => go((dir!.split('/')..removeLast()).join('/')),
                    ),
                  Expanded(
                    child: label(
                      dir == null
                          ? clientEnglish
                                ? '${list.length} matches${truncated ? " · truncated" : ""}'
                                : '${list.length} 个匹配项${truncated ? ' · 已截断' : ''}'
                          : '/$dir',
                    ),
                  ),
                  IdeButton(
                    secondary: true,
                    onPressed: () => go(dir == null ? '' : null),
                    label: dir == null ? ui('浏览所有目录') : ui('返回项目索引'),
                  ),
                ],
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final name = list[i], path = full(name);
                    final folder = folders.contains(name);
                    return menu(
                      {
                        'open': folder ? ui('打开目录') : ui('查看文件'),
                        'copy': ui('复制路径'),
                        if (!folder) 'save': ui('另存为'),
                        if (mention != null && !folder) 'mention': ui('引用文件'),
                      },
                      (action) async {
                        switch (action) {
                          case 'copy':
                            await Clipboard.setData(ClipboardData(text: path));
                          case 'save':
                            await download(c, path);
                          case 'mention':
                            mention!(path);
                            Navigator.pop(x);
                          case 'open':
                            if (folder) {
                              go(path);
                            } else {
                              await preview(x, c, path);
                            }
                        }
                      },
                      key: ValueKey(path),
                      row: (_) => ControlRow(
                        leading: Icon(
                          folder ? Codicons.folder : Codicons.file,
                          size: 17,
                          color: changes[path] != null ? Colors.orange : null,
                        ),
                        title: label(name),
                        onTap: () => folder
                            ? go(path)
                            : guard(() => preview(x, c, path)),
                        trailing: folder
                            ? null
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (mention != null)
                                    tool(Codicons.mention, ui('引用'), () {
                                      mention(path);
                                      Navigator.pop(x);
                                    }),
                                  tool(
                                    Codicons.desktopDownload,
                                    ui('另存为'),
                                    () => guard(() => download(c, path)),
                                  ),
                                ],
                              ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  });
}

Future<void> download(Controller c, String path) async {
  final peer = c.peer;
  final project = c.project;
  final name = paths.windows.basename(path);
  final target = await getSaveLocation(suggestedName: name);
  if (target == null || c.project != project || c.peer != peer) return;
  final response = await peer.fetch(LinkMethods.download, {
    'project': project,
    'path': path,
    'pieces': true,
  });
  final temp = File('${target.path}.${encodeKey(randomBytes(8))}.part');
  try {
    if (response is LinkPieces) {
      await response.bytes.cast<List<int>>().pipe(temp.openWrite());
      if (await temp.length() != response.size) throw ui('文件不完整');
    } else if (response case {'data': final String bytes}) {
      await temp.writeAsBytes(base64Decode(bytes));
    } else {
      throw ui('文件太大，请升级对方 BaoCode');
    }
    await temp.rename(target.path);
    toast(clientEnglish ? 'Saved to ${target.path}' : '已保存到 ${target.path}');
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

Future<Json> _readPreview(Controller c, String path) async {
  final extension = paths.posix.extension(path).toLowerCase();
  // The host's image endpoint doesn't decode Windows icons. A non-streamed
  // download is bounded by LinkLimits.download and leaves the original intact.
  final method = switch (extension) {
    '.ico' => LinkMethods.download,
    '.png' || '.gif' || '.webp' || '.jpg' || '.jpeg' => LinkMethods.image,
    _ => LinkMethods.read,
  };
  final data = await c.call(method, {'project': c.project, 'path': path});
  if (data['data'] case final String encoded) {
    final bytes = base64Decode(encoded);
    if (extension == '.ico') {
      final icon = img.IcoDecoder(maxPixels: 1024 * 1024)
          .decode(bytes, frame: 0);
      if (icon != null) data['picture'] = img.encodePng(icon);
    } else {
      data['picture'] = bytes;
    }
  }
  return data;
}

Future<void> preview(BuildContext context, Controller c, String path) async {
  final data = await _readPreview(c, path);
  if (!context.mounted) return;
  Widget body;
  if (data['picture'] case final Uint8List bytes) {
    body = InteractiveViewer(child: Image.memory(bytes));
  } else if (data['text'] case final String text) {
    final original = data['original'];
    bool compare = original is String;
    final spans = compare
        ? [
            for (final d in dmp.diff(original, text))
              TextSpan(
                text: d.text,
                style: TextStyle(
                  backgroundColor: d.operation == dmp.DIFF_INSERT
                      ? Colors.green.withAlpha(70)
                      : d.operation == dmp.DIFF_DELETE
                      ? Colors.red.withAlpha(70)
                      : null,
                  decoration: d.operation == dmp.DIFF_DELETE
                      ? TextDecoration.lineThrough
                      : null,
                ),
              ),
          ]
        : <TextSpan>[];
    body = StatefulBuilder(
      builder: (_, set) => Column(
        children: [
          if (original != null)
            toggleRow(
              title: Text(ui('显示更改')),
              value: compare,
              onChanged: (v) => set(() => compare = v),
            ),
          Expanded(
            child: ListView(
              children: [
                SelectableText.rich(
                  TextSpan(children: compare ? spans : [TextSpan(text: text)]),
                  style: mono,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  } else {
    body = Center(child: Text(ui('文件过大或为二进制文件，请下载后查看。')));
  }
  await panel(context, path, body);
}

Future<void> tasks(
  BuildContext ctx,
  Controller c, {
  ShowPanel show = panel,
}) async {
  final key = c.selection;
  await show(
    ctx,
    ui('更改与任务'),
    ListenableBuilder(
      listenable: c,
      builder: (x, _) {
        final u = c.update;
        if (u == null || key != c.selection) {
          return Center(child: Text(ui('会话已断开')));
        }
        Future<void> apply(bool undo, [String? path]) async {
          if (undo &&
              !await confirm(
                x,
                ui('撤销更改'),
                path ?? ui('撤销此对话中的全部文件更改？'),
                ui('撤销'),
              )) {
            return;
          }
          await c.act(undo ? LinkMethods.undo : LinkMethods.keep, {
            if (path != null) 'paths': [path],
          });
        }

        return ListView(
          children: [
            ControlRow(
              title: Text(
                clientEnglish
                    ? 'Changes · ${u.changes.length}'
                    : '更改 · ${u.changes.length}',
              ),
              trailing: u.changes.isEmpty
                  ? null
                  : Wrap(
                      children: [
                        IdeButton(
                          secondary: true,
                          onPressed: () => guard(() => apply(false)),
                          label: ui('全部保留'),
                        ),
                        IdeButton(
                          secondary: true,
                          onPressed: () => guard(() => apply(true)),
                          label: ui('全部撤销'),
                        ),
                      ],
                    ),
            ),
            for (final f in u.changes)
              ControlRow(
                title: label(f['path'] as String),
                subtitle: Text('+${f['added']}  −${f['removed']}'),
                onTap: () => guard(() => preview(x, c, f['path'] as String)),
                trailing: menu({
                  'keep': ui('保留'),
                  'undo': ui('撤销'),
                }, (v) => apply(v == 'undo', f['path'] as String)),
              ),
            const Divider(),
            ControlRow(
              title: Text(
                clientEnglish
                    ? 'Background tasks · ${u.tasks.length}'
                    : '后台任务 · ${u.tasks.length}',
              ),
            ),
            for (final t in u.tasks)
              ControlRow(
                title: Text(t.description),
                subtitle: Text('${t.status}  ${t.command ?? t.summary ?? ''}'),
                onTap: t.output ? () => guard(() => output(x, c, t)) : null,
                trailing: t.stoppable
                    ? tool(
                        Codicons.debugStop,
                        ui('停止'),
                        () => guard(
                          () => c.act(LinkMethods.stopTask, {'task': t.id}),
                        ),
                      )
                    : null,
              ),
            if (u.context != null)
              ControlRow(
                title: Text(ui('上下文')),
                subtitle: Text(
                  '${u.context!['used']} / ${u.context!['window']} tokens',
                ),
              ),
            if (u.goal != null)
              ControlRow(
                title: Text(ui('目标')),
                subtitle: Text('${u.goal!['condition']}'),
              ),
          ],
        );
      },
    ),
  );
}

Future<void> output(BuildContext context, Controller c, LinkTask task) async {
  final p = c.peer;
  final args = {'session': c.session, 'task': task.id};
  final text = ValueNotifier('');
  int offset = 0;
  final sub = p.events.where((e) => e.name == LinkEvents.output).listen((e) {
    final o = LinkOutput.fromJson(map(e.data));
    if (o == null || o.task != task.id || o.session != args['session']) return;
    final next = o.reset ? o.text : text.value + o.text;
    if (o.reset || o.offset > offset) {
      text.value = next.length > LinkLimits.output
          ? next.substring(next.length - LinkLimits.output)
          : next;
      offset = o.offset;
    }
  });
  try {
    final data = map(await p.call(LinkMethods.watchOutput, args));
    if (offset == 0) {
      text.value = data['text'] ?? '';
      offset = data['offset'] ?? 0;
    }
    if (context.mounted) {
      await panel(
        context,
        task.description,
        ValueListenableBuilder(
          valueListenable: text,
          builder: (_, value, _) => SingleChildScrollView(
            reverse: true,
            child: SelectableText(value, style: mono),
          ),
        ),
      );
    }
  } finally {
    await sub.cancel();
    text.dispose();
    p.call(LinkMethods.unwatchOutput, args).ignore();
  }
}
