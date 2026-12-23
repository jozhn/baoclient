part of 'main.dart';

// Only the system file picker, file clipboard and native drop channel provide
// local paths. A project-tree drag already refers to a file on the host.
typedef _ProjectFileDrag = ({String selection, String? project, String path});

const _imageLimit = '单张图片不能超过 8 MB，每次粘贴总计不能超过 32 MB。';

Future<ImageAttachment?> _selectedImage(ComposerFile file, int size) async {
  if (!file.maybeImage) return null;
  final ext = paths.extension(file.name).toLowerCase();
  if (const {'.png', '.jpg', '.jpeg', '.gif', '.webp'}.contains(ext)) {
    if (size > LinkLimits.image) return null;
    final bytes = await File(file.path).readAsBytes();
    if (bytes.length != size) throw ui('文件不完整');
    return ImageAttachment(
      name: file.name,
      mediaType: 'image/${ext == '.jpg' ? 'jpeg' : ext.substring(1)}',
      bytes: bytes,
    );
  }
  // Explorer may supply BMP/TIFF only as a file. Limit the converted PNG,
  // not the uncompressed source. Older runners return null (regular file).
  try {
    return await WindowControls.readImageFile(file.path);
  } on PlatformException catch (error) {
    if (error.code == 'image_too_large') throw ui(_imageLimit);
    rethrow;
  }
}

class _UploadCancelled implements Exception {}

extension _LocalAttachments on _ComposerPaste {
  Future<void> pick() async {
    final files = await openFiles();
    if (!canEdit()) return;
    await addFiles([for (final file in files) ComposerFile(file.path)]);
  }

  Future<void> addFiles(List<ComposerFile> files, {int? offset}) async {
    if (files.isEmpty || uploading || !canEdit()) return;
    // Reserve the drop region before the first file stat, not just after
    // confirmation. A second native drop must not report a false success.
    uploading = true;
    refresh();
    try {
      await _addFiles(files, offset);
    } finally {
      uploading = false;
      if (canEdit()) refresh();
    }
  }

  Future<void> _addFiles(List<ComposerFile> files, int? offset) async {
    final c = input.c;
    final selection = c.selection, project = c.project;
    final before = input.value;
    final attachments = input.draft.attachments.toList();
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
          (Platform.isWindows &&
              !RegExp(r'^[A-Za-z]:[\\/][^:]*$').hasMatch(file.path)) ||
          await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw ui('请选择可读取的本地文件。');
      }
      if (!current()) return;
      final size = await File(file.path).length();
      if (!current()) return;
      final image = await _selectedImage(file, size);
      if (!current()) return;
      if (image != null) {
        imageBytes += image.bytes.length;
        if (image.bytes.length > LinkLimits.image ||
            imageBytes > 32 * 1024 * 1024) {
          throw ui(_imageLimit);
        }
        if (imagePixelSize(image.bytes) == null) throw ui('文件不完整');
        entries.add({
          'name': image.name ?? file.name,
          'type': image.mediaType,
          'data': base64Encode(image.bytes),
        });
      } else {
        if (c.group != null) throw ui('群聊仅支持 8 MB 内的图片');
        uploads[i] = size;
        entries.add({});
      }
    }
    if (!current()) return;
    if (uploads.isNotEmpty) {
      final context = focus.context;
      if (context == null || !context.mounted || !c.online) return;
      final peer = c.peer;
      final params = {'project': ?project, 'bot': ?c.bot};
      final name = c.target?.name ?? c.device;
      var cancelled = false;
      bool connected() => !cancelled && current() && c.online && c.peer == peer;
      // A switch away and back during confirmation or between chunks still
      // cancels the batch, even if the original editor remains mounted.
      void checkSession() => cancelled = !connected();
      c.addListener(checkSession);
      try {
        final confirmed = await confirm(
          context,
          clientEnglish ? 'Upload to $name' : '上传到 $name',
          uploads.keys.map((i) => files[i].name).join('\n'),
          ui('上传'),
        );
        if (!confirmed || !connected()) return;
        for (final MapEntry(key: i, value: size) in uploads.entries) {
          if (!connected()) return;
          final file = XFile(files[i].path);
          // An error resets the Link stream. A normal EOF could be mistaken
          // for successful completion of a truncated upload.
          Stream<Uint8List> pieces() async* {
            if (!connected()) throw _UploadCancelled();
            var read = 0;
            await for (final chunk in file.openRead()) {
              if (!connected()) throw _UploadCancelled();
              read += chunk.length;
              if (read > size) throw ui('文件不完整');
              yield chunk;
            }
            if (!connected()) throw _UploadCancelled();
            if (read != size) throw ui('文件不完整');
          }

          final args = {...params, 'name': files[i].name};
          Json result;
          try {
            result = map(
              await peer.callWithPieces(
                LinkMethods.uploadPieces,
                args,
                size,
                pieces(),
              ),
            );
          } on LinkRemoteException catch (error) {
            if (error.code != 'unknown' || size > LinkLimits.upload) rethrow;
            if (!connected()) return;
            final bytes = Uint8List(size);
            var start = 0;
            await for (final chunk in pieces()) {
              bytes.setAll(start, chunk);
              start += chunk.length;
            }
            if (!connected()) return;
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
      } on _UploadCancelled {
        return;
      } finally {
        c.removeListener(checkSession);
      }
    }
    if (!current()) return;
    final unchanged =
        input.text == before.text &&
        (input.selection.isCollapsed || input.selection == before.selection) &&
        listEquals(input.draft.attachments, attachments);
    insert(
      entries,
      at: unchanged
          ? at
          : TextSelection.collapsed(offset: input.selection.extentOffset),
    );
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

  bool acceptsDrop(Offset position) {
    if (!paste.canEdit() || paste.uploading) return false;
    // FileDrops may fall back to the last hovered region on a fast exit.
    final box = context.findRenderObject() as RenderBox;
    return box.size.contains(box.globalToLocal(position));
  }

  @override
  void fileDragOver(Offset position, List<ComposerFile> files) {
    if (!hovering) setState(() => hovering = true);
  }

  @override
  void fileDragLeave() {
    if (hovering) setState(() => hovering = false);
  }

  @override
  void fileDrop(Offset position, List<ComposerFile> files) {
    fileDragLeave();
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
    accepts: acceptsDrop,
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
