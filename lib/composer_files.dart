part of 'main.dart';

// Only the system file picker, file clipboard and native drop channel provide
// local paths. A project-tree drag already refers to a file on the host.
typedef _ProjectFileDrag = ({String selection, String? project, String path});

extension _LocalAttachments on _ComposerPaste {
  Future<void> pick() async {
    final files = await openFiles();
    if (!canEdit()) return;
    await addFiles([for (final file in files) ComposerFile(file.path)]);
  }

  Future<void> addFiles(List<ComposerFile> files, {int? offset}) async {
    if (files.isEmpty || uploading || !canEdit()) return;
    final c = input.c;
    final selection = c.selection, project = c.project;
    final before = input.value;
    final at = offset == null
        ? before.selection
        : TextSelection.collapsed(offset: offset);
    bool current() =>
        canEdit() && c.selection == selection && c.project == project;
    final uploads = <int, int>{};
    final entries = <Json>[];
    var imageBytes = 0;
    for (final (i, file) in files.indexed) {
      if (file.directory) throw ui('暂不支持上传文件夹，请选择其中的文件。');
      if (!paths.isAbsolute(file.path) ||
          await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw ui('请选择可读取的本地文件。');
      }
      if (!current()) return;
      final source = XFile(file.path);
      final size = await source.length();
      final ext = paths.extension(file.name).toLowerCase();
      if (const {'.png', '.jpg', '.jpeg', '.gif', '.webp'}.contains(ext) &&
          size <= LinkLimits.image) {
        imageBytes += size;
        if (imageBytes > 32 * 1024 * 1024) {
          throw ui('单张图片不能超过 8 MB，每次粘贴总计不能超过 32 MB。');
        }
        final bytes = await source.readAsBytes();
        if (bytes.length != size || imagePixelSize(bytes) == null) {
          throw ui('文件不完整');
        }
        entries.add({
          'name': file.name,
          'type': 'image/${ext == '.jpg' ? 'jpeg' : ext.substring(1)}',
          'data': base64Encode(bytes),
        });
      } else {
        if (c.group != null) throw ui('群聊仅支持 8 MB 内的图片');
        uploads[i] = size;
        entries.add({});
      }
    }
    if (!current() || uploading) return;
    if (uploads.isNotEmpty) {
      final context = focus.context;
      if (context == null || !context.mounted || !c.online) return;
      final peer = c.peer;
      final params = {'project': ?project, 'bot': ?c.bot};
      final name = c.target?.name ?? c.device;
      final confirmed = await confirm(
        context,
        clientEnglish ? 'Upload to $name' : '上传到 $name',
        uploads.keys.map((i) => files[i].name).join('\n'),
        ui('上传'),
      );
      bool connected() => current() && c.online && c.peer == peer;
      if (!confirmed || !connected() || uploading) return;
      uploading = true;
      refresh();
      try {
        for (final MapEntry(key: i, value: size) in uploads.entries) {
          if (!connected()) return;
          final file = XFile(files[i].path);
          final args = {...params, 'name': files[i].name};
          Json result;
          try {
            result = map(
              await peer.callWithPieces(
                LinkMethods.uploadPieces,
                args,
                size,
                file.openRead(),
              ),
            );
          } on LinkRemoteException catch (error) {
            if (error.code != 'unknown' || size > LinkLimits.upload) rethrow;
            if (!connected()) return;
            final bytes = await file.readAsBytes();
            if (!connected()) return;
            if (bytes.length != size) throw ui('文件不完整');
            result = map(
              await peer.call(LinkMethods.upload, {
                ...args,
                'data': base64Encode(bytes),
              }),
            );
          }
          if (!connected()) return;
          final path = result['path'];
          if (path is! String || path.isEmpty) throw ui('文件上传失败，请重试。');
          entries[i] = {'path': path};
        }
      } finally {
        uploading = false;
        if (canEdit()) refresh();
      }
    }
    if (current()) insert(entries, at: input.text == before.text ? at : null);
  }
}

class _ComposerDrop extends StatefulWidget {
  const _ComposerDrop({required this.paste, required this.child});
  final _ComposerPaste paste;
  final Widget child;

  @override
  State<_ComposerDrop> createState() => _ComposerDropState();
}

class _ComposerDropState extends State<_ComposerDrop>
    implements FileDropDelegate {
  _ComposerPaste get paste => widget.paste;
  bool hovering = false;

  int offsetAt(Offset position) {
    final editor = paste.focus.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    if (editor != null &&
        editor.size.contains(editor.globalToLocal(position))) {
      return editor.getPositionForPoint(position).offset;
    }
    return paste.input.text.length;
  }

  @override
  void fileDragOver(Offset position, List<ComposerFile> files) {
    if (!hovering && paste.canEdit() && !paste.uploading) {
      setState(() => hovering = true);
    }
  }

  @override
  void fileDragLeave() {
    if (hovering) setState(() => hovering = false);
  }

  @override
  void fileDrop(Offset position, List<ComposerFile> files) {
    fileDragLeave();
    // FileDrops can fall back to the last hovered region on a fast exit.
    final box = context.findRenderObject() as RenderBox;
    if (!box.size.contains(box.globalToLocal(position))) return;
    final offset = offsetAt(position);
    guard(() => paste.addFiles(files, offset: offset));
  }

  bool accepts(_ProjectFileDrag file) {
    final c = paste.input.c;
    return paste.canEdit() &&
        !paste.uploading &&
        c.group == null &&
        c.selection == file.selection &&
        c.project == file.project;
  }

  @override
  Widget build(BuildContext context) => FileDropRegion(
    delegate: this,
    child: DragTarget<_ProjectFileDrag>(
      onWillAcceptWithDetails: (details) => accepts(details.data),
      onAcceptWithDetails: (details) {
        if (!accepts(details.data)) return;
        paste.insert([
          {'path': details.data.path},
        ], at: TextSelection.collapsed(offset: offsetAt(details.offset)));
      },
      builder: (_, candidates, _) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: hovering || candidates.isNotEmpty
              ? Border.all(color: AppColors.accent)
              : null,
        ),
        child: widget.child,
      ),
    ),
  );
}
