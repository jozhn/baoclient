import 'package:baocode/chat/side_panel/file_link.dart';
import 'package:baocode/chat/side_panel/file_link_menu.dart';
import 'package:baocode/chat/widgets/markdown_view.dart';
import 'package:baocode/ide/host_paths.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'client.dart';

/// Resolve on the remote host's terms. The link protocol uses slash-separated
/// project-relative names, including on Windows.
String? remoteFilePath(String root, String text, {bool code = false}) {
  final paths = hostPathsFor(root);
  if (!paths.isAbsolute(root) || root.startsWith(RegExp(r'^[\\/]{2}'))) {
    return null;
  }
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
  if (link == null || link.machine != null) return null;
  final path = link.path.replaceAll(r'\', '/');
  if (path.startsWith('//') || path.endsWith('/') || path.contains('\x00')) {
    return null;
  }
  // Reject schemes, drive-relative names and Windows alternate data streams.
  final windows = paths.style == p.Style.windows;
  final drive = windows && RegExp(r'^[A-Za-z]:/').hasMatch(path);
  if (path.substring(drive ? 2 : 0).contains(':')) return null;
  if (code && !RegExp(r'\.[\w-]+$').hasMatch(path)) return null;
  final full = FileLink.resolvePath(path, root, paths: paths);
  if (full == null || !paths.isWithin(root, full)) return null;
  final relative = paths.relative(full, from: root).replaceAll(r'\', '/');
  if (windows &&
      relative
          .split('/')
          .any((part) => part.endsWith(' ') || part.endsWith('.'))) {
    return null;
  }
  return relative;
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
  final ValueChanged<String>? onOpen;
  final ValueChanged<String> onSave;
  final Widget child;

  @override
  State<RemoteFileLinks> createState() => _RemoteFileLinksState();
}

typedef _Target = ({
  String device,
  String session,
  String project,
  String root,
});

class _RemoteFileLinksState extends State<RemoteFileLinks> {
  // Keep the recognizer factory stable while replies stream. Menus may outlive
  // a selection, so check their captured destination again on each action.
  _Target? get destination {
    final c = widget.c;
    final device = c.device, session = c.session, project = c.project;
    if (!c.online ||
        device == null ||
        session == null ||
        project == null ||
        c.group != null ||
        c.bot != null ||
        widget.onOpen == null) {
      return null;
    }
    final root = c.state?.projects
        .where((p) => p.id == project)
        .firstOrNull
        ?.path;
    if (root == null || root.isEmpty) return null;
    return (device: device, session: session, project: project, root: root);
  }

  _Target? _target;
  FileLinkMenu? Function(String, {required bool code})? _recognize;

  @override
  Widget build(BuildContext context) {
    final target = destination;
    if (_recognize == null || target != _target) {
      _target = target;
      _recognize = (text, {required code}) =>
          target == null ? null : menu(target, text, code: code);
    }
    return MarkdownFileLinks(recognize: _recognize!, child: widget.child);
  }

  FileLinkMenu? menu(_Target target, String text, {required bool code}) {
    final root = target.root;
    final relative = remoteFilePath(root, text, code: code);
    if (relative == null) return null;
    final paths = hostPathsFor(root);
    return FileLinkMenu(
      root: root,
      path: paths.normalize(paths.join(root, relative)),
      paths: paths,
      local: false,
      inPanel: true,
      onOpen: () {
        if (mounted && destination == target) widget.onOpen?.call(relative);
      },
      onSaveAs: () {
        if (mounted && destination == target) widget.onSave(relative);
      },
    );
  }
}
