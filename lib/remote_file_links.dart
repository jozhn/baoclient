import 'dart:convert';
import 'dart:typed_data';

import 'package:bao_link/bao_link.dart';
import 'package:baocode/chat/chat_models.dart' show ImageAttachment;
import 'package:baocode/chat/side_panel/file_link.dart';
import 'package:baocode/chat/side_panel/file_link_menu.dart';
import 'package:baocode/chat/side_panel/file_open.dart';
import 'package:baocode/chat/widgets/content_image.dart';
import 'package:baocode/chat/widgets/image_thumbnails.dart'
    show showImageGallery;
import 'package:baocode/chat/widgets/markdown_view.dart';
import 'package:baocode/ide/host_paths.dart';
import 'package:baocode/theme/app_theme.dart';
import 'package:baocode/workspace/window_controls.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'client.dart';

typedef RemoteFileTarget = ({String path, FileLineRange? range, bool diff});

/// Resolve on the remote host's terms. Link uses slash-separated relative paths.
String? remoteFilePath(String root, String text, {bool code = false}) =>
    _fileLink(root, text, code: code)?.path;

FileLink? _fileLink(
  String root,
  String text, {
  bool code = false,
  bool image = false,
}) {
  final FileLink? link;
  try {
    if (code) {
      // Dotfiles have no extension according to the ordinary code parser.
      link = RegExp(r'^\.[\w.-]+(?:#L?\d+|:\d+)?$').hasMatch(text)
          ? FileLink.parseText('./$text')
          : FileLink.parseText(text, blanks: true);
    } else {
      link = FileLink.parseHref(text);
    }
  } on FormatException {
    return null;
  }
  if (link == null || link.machine != null || image && link.range != null) {
    return null;
  }
  final path = remoteHostPath(root, link.path, image: image);
  if (path == null || code && !RegExp(r'\.[\w-]+$').hasMatch(path)) return null;
  return FileLink(path, link.range);
}

const _imageTypes = {
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
};

// Tool paths are already decoded. Never interpret their '#' or '%' as URL syntax.
String? remoteHostPath(String root, String raw, {bool image = false}) {
  final path = raw.replaceAll(r'\', '/');
  if (path.isEmpty ||
      path.startsWith('//') ||
      path.endsWith('/') ||
      path.contains('\x00')) {
    return null;
  }
  if (image &&
      !_imageTypes.containsKey(p.posix.extension(path).toLowerCase())) {
    return null;
  }
  final paths = hostPathsFor(root.isEmpty ? path : root);
  final windows = paths.style == p.Style.windows;
  final drive = windows && RegExp(r'^[A-Za-z]:/').hasMatch(path);
  if (path.substring(drive ? 2 : 0).contains(':')) return null;
  if (windows &&
      path
          .split('/')
          .any(
            (part) =>
                part != '.' &&
                part != '..' &&
                (part.endsWith(' ') || part.endsWith('.')),
          )) {
    return null;
  }
  // Bot folders are private to the host. Link resolves their relative names.
  if (root.isEmpty) {
    if (!image || path.startsWith('~') || path.split('/').contains('..')) {
      return null;
    }
    return p.posix.normalize(path);
  }
  if (!paths.isAbsolute(root) || root.startsWith(RegExp(r'^[\\/]{2}'))) {
    return null;
  }
  final full = FileLink.resolvePath(path, root, paths: paths);
  if (full == null) return null;
  if (paths.isWithin(root, full)) {
    return paths.relative(full, from: root).replaceAll(r'\', '/');
  }
  // Link also serves screenshots in the host's temp folder. Only an explicit
  // absolute image path qualifies, never a relative escape or a share.
  if (!image ||
      !(windows ? drive : path.startsWith('/')) ||
      path.split('/').contains('..')) {
    return null;
  }
  return full.replaceAll(r'\', '/');
}

/// Read a resolved image from the selected host without saving a local copy.
Future<ImageAttachment?> readRemoteImage(
  Controller c,
  String path, {
  required String? project,
  String? bot,
  required bool Function() current,
}) async {
  final mediaType = _imageTypes[p.posix.extension(path).toLowerCase()];
  if (mediaType == null || !current()) return null;
  final params = {'project': ?project, 'bot': ?bot, 'path': path};
  final result = await c.call(LinkMethods.image, params);
  if (!current()) return null;
  final Uint8List bytes;
  if (result case {'data': final String data}) {
    if (data.length > ((LinkLimits.image + 2) ~/ 3) * 4) return null;
    bytes = base64Decode(data);
    if (bytes.length > LinkLimits.image) return null;
  } else if (result case {'tooLarge': true, 'size': final int size}
      when size > LinkLimits.image && size <= ChatFileImageCache.maxBytes) {
    final parts = await c.peer.fetch(LinkMethods.download, {
      ...params,
      'pieces': true,
    });
    if (parts is! LinkPieces) return null;
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in parts.bytes) {
      if (!current() ||
          parts.size != size ||
          buffer.length + chunk.length > size) {
        return null;
      }
      buffer.add(chunk);
    }
    if (buffer.length != size) return null;
    bytes = buffer.takeBytes();
  } else {
    return null;
  }
  if (!current() || imagePixelSize(bytes) == null) return null;
  return ImageAttachment(
    bytes: bytes,
    mediaType: mediaType,
    name: p.posix.basename(path),
  );
}

class RemoteFileLinks extends StatefulWidget {
  const RemoteFileLinks(
    this.c, {
    super.key,
    required this.onOpen,
    required this.onSave,
    required this.child,
  });
  final Controller c;
  final ValueChanged<RemoteFileTarget>? onOpen;
  final ValueChanged<String> onSave;
  final Widget child;
  @override
  State<RemoteFileLinks> createState() => _RemoteFileLinksState();
}

typedef _Target = ({
  String device,
  String session,
  String? project,
  String? bot,
  String root,
});

class _RemoteFileLinksState extends State<RemoteFileLinks> {
  final _existence = FileExistence(null);
  // Each Markdown message owns one stable gallery as it streams. Two replies
  // can name the same screenshot after the host overwrites it.
  final _galleries = MarkdownGalleries();
  final _images = <(List<String>, String), Future<ImageAttachment?>>{};
  // A mounted tile still owns its image after cache eviction. Avoid retaining
  // any extra bytes (or disposed galleries) just for a later export.
  var _shown = Expando<Map<String, WeakReference<ImageAttachment>>>();
  _Target? _target;
  FileLinkMenu? Function(String, {required bool code})? _recognize;

  _Target? get destination {
    final c = widget.c;
    final device = c.device,
        session = c.session,
        project = c.project,
        bot = c.bot;
    if (!c.online || device == null || session == null || c.group != null) {
      return null;
    }
    if (bot != null) {
      return (
        device: device,
        session: session,
        project: null,
        bot: bot,
        root: '',
      );
    }
    if (project == null) return null;
    final root = c.state?.projects
        .where((p) => p.id == project)
        .firstOrNull
        ?.path;
    if (root == null || root.isEmpty) return null;
    return (
      device: device,
      session: session,
      project: project,
      bot: null,
      root: root,
    );
  }

  bool _current(_Target target) => mounted && destination == target;

  @override
  void dispose() {
    _existence.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = destination;
    if (_recognize == null || target != _target) {
      _images.clear();
      _shown = Expando();
      _target = target;
      _recognize = (text, {required code}) {
        if (target == null || target.bot != null || widget.onOpen == null) {
          return null;
        }
        final link = _fileLink(target.root, text, code: code);
        if (link == null) return null;
        return _menu(target, link.path, range: link.range);
      };
    }
    final child = MarkdownFileLinks(
      recognize: _recognize!,
      image: _image,
      galleries: _galleries,
      snapshot: (src, gallery) async {
        if (target == null || !_current(target)) return null;
        final path = _fileLink(target.root, src, image: true)?.path;
        if (path == null) return null;
        if (_shown[gallery]?[path]?.target case final image?) return image;
        return _read(target, gallery, path);
      },
      child: widget.child,
    );
    if (target == null || target.bot != null || widget.onOpen == null) {
      return child;
    }
    final root = target.root;
    final paths = hostPathsFor(root);
    return FileOpenScope(
      root: root,
      paths: paths,
      local: false,
      inPanel: true,
      existence: _existence,
      remotePath: (path) {
        final relative = remoteHostPath(root, path);
        return relative == null
            ? null
            : paths.normalize(paths.join(root, relative));
      },
      onOpen: (request) {
        if (request.local || !_current(target)) return;
        final path = remoteHostPath(root, request.path);
        if (path != null) {
          widget.onOpen?.call((
            path: path,
            range: request.range,
            diff: request.diff || request.agentChange,
          ));
        }
      },
      onSaveAs: (full) {
        final path = remoteHostPath(root, full);
        if (path != null && _current(target)) widget.onSave(path);
      },
      child: child,
    );
  }

  FileLinkMenu _menu(
    _Target target,
    String path, {
    FileLineRange? range,
    ImageAttachment? image,
    VoidCallback? preview,
  }) {
    final root = target.root;
    final paths = hostPathsFor(root.isEmpty ? path : root);
    return FileLinkMenu(
      root: root,
      path: paths.normalize(paths.join(root, path)),
      paths: paths,
      local: false,
      inPanel: true,
      onOpen:
          widget.onOpen == null || target.bot != null || paths.isAbsolute(path)
          ? null
          : () {
              if (_current(target)) {
                widget.onOpen?.call((path: path, range: range, diff: false));
              }
            },
      onSaveAs: () {
        if (_current(target)) widget.onSave(path);
      },
      onPreview: preview,
      onCopyImage: image == null
          ? null
          : () {
              if (_current(target)) WindowControls.writePasteboardImage(image);
            },
    );
  }

  // Share reads between visible Markdown segments and their full-size gallery.
  Future<ImageAttachment?> _read(
    _Target target,
    List<String> sources,
    String path,
  ) {
    if (!_current(target)) return Future.value(null);
    final key = (sources, path);
    if (!_images.containsKey(key) && _images.length >= 8) {
      _images.remove(_images.keys.first);
    }
    return _images.putIfAbsent(
      key,
      () => readRemoteImage(
        widget.c,
        path,
        project: target.project,
        bot: target.bot,
        current: () => _current(target),
      ),
    );
  }

  Widget? _image(String src, String alt, List<String> sources) {
    final target = _target;
    if (target == null) return null;
    String? resolve(String text) =>
        _fileLink(target.root, text, image: true)?.path;
    final path = resolve(src);
    if (path == null) return null;
    return FutureBuilder(
      key: ValueKey((target, path)),
      future: _read(target, sources, path),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return contentImagePlaceholder;
        }
        final image = snapshot.data;
        if (image == null || !_current(target)) {
          return FileLinkMenuRegion(
            menu: _menu(target, path),
            child: Text(
              '[${alt.isEmpty ? p.posix.basename(path) : alt}]',
              style: TextStyle(color: AppColors.textMuted),
            ),
          );
        }
        (_shown[sources] ??= {})[path] = WeakReference(image);
        void preview() {
          if (!_current(target) || !context.mounted) return;
          final gallery = sources.map(resolve).nonNulls.toList();
          if (!gallery.contains(path)) gallery.add(path);
          final loaded = <int, ImageAttachment?>{};
          showImageGallery(
            context,
            count: gallery.length,
            index: gallery.indexOf(path),
            load: (i) async =>
                loaded[i] = await _read(target, sources, gallery[i]),
            menu: (i) => _menu(target, gallery[i], image: loaded[i]),
          );
        }

        return ContentImage(
          image: image,
          onOpen: preview,
          menu: _menu(target, path, image: image, preview: preview),
        );
      },
    );
  }
}
