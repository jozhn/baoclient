part of 'main.dart';

// Only the remote editor's copy callback can establish provenance. Clipboard
// text, including a path or a line number, never authorizes a file read.
({WeakReference<Controller> owner, String selection, String? project})?
_copiedFrom;

void _recordRemoteCode(
  Controller c,
  String path,
  int start,
  int end,
  String text,
) {
  _copiedFrom = (
    owner: WeakReference(c),
    selection: c.selection,
    project: c.project,
  );
  CopiedCode.record(path: path, start: start, end: end, code: text);
}

typedef _ComposerState = ({
  TextEditingValue value,
  List<Json> entries,
  List<String> beforeIds,
});

// Flutter treats a WidgetSpan as one U+FFFC. Keep the same offsets in the
// editable value so selection, IME composition and deletion work across chips.
class _ComposerInput extends TextEditingController {
  _ComposerInput(this.c, this.draft) : super(text: draft.text) {
    _numberImages();
    resetHistory();
  }

  final Controller c;
  final ChatDraft draft;
  static const _chip = '\uFFFC';
  final _history = <_ComposerState>[];
  int _index = 0;
  Timer? _typing;
  // Encoding and laying out the same large paste on every keystroke would
  // defeat folding it. Entries are immutable and follow the undo history.
  final _spans = Expando<({TextStyle style, InlineSpan span})>();
  int _last = 0;

  static bool _isImage(Json entry) =>
      entry['path'] == null && entry['append'] == null;

  AppendedText? pasted(String text) {
    final source = _copiedFrom;
    if (source != null &&
        source.owner.target == c &&
        source.selection == c.selection &&
        source.project == c.project) {
      if (CopiedCode.matching(text) case final code?) return code;
      CopiedCode.clear();
      _copiedFrom = null;
    }
    if (!PastedText.isLong(text)) return null;
    var next = 1;
    for (final entry in draft.attachments) {
      if (entry['append'] case PastedText(:final number, quoted: false)
          when number >= next) {
        next = number + 1;
      }
    }
    return PastedText(number: next, text: text);
  }

  // Link numbers images and appends its own references. Code and long pastes
  // travel in the text itself, never as a local path or an image upload.
  ({String text, List<String> mentions}) get message {
    final appendix = codeAppendix([
      for (final entry in draft.attachments)
        if (entry['append'] case final AppendedText ref) ref,
    ]);
    final mentions = <String>[];
    var index = 0;
    final body = text.replaceAllMapped(RegExp('$_chip ?'), (match) {
      final entry = draft.attachments[index++];
      final space = match[0]!.substring(1);
      if (entry['path'] case final String path) {
        // Link expands root-relative mentions with replaceAll, including in
        // code blocks. Use an equivalent spelling only for conflicting chips;
        // the host normalizes the part after the workspace folder name.
        var wire = path;
        final slash = path.indexOf('/');
        if (slash > 0 && !paths.windows.isAbsolute(path)) {
          while (appendix.contains(fileReferenceText(wire))) {
            wire = wire.replaceRange(slash + 1, slash + 1, './');
          }
        }
        mentions.add(wire);
        return fileReferenceText(wire) + space;
      }
      if (entry['append'] case final AppendedText ref) {
        return ref.reference + space;
      }
      return '';
    });
    return (text: body.trimRight() + appendix, mentions: mentions);
  }

  List<Json> get images => [
    for (final entry in draft.attachments)
      if (_isImage(entry)) {...entry}..remove('n'),
  ];

  int get _lastNumber {
    var last = _last;
    void include(int? n) {
      if (n != null && n > last) last = n;
    }

    for (final image in draft.attachments) {
      include(image['n'] as int?);
    }
    for (final item in c.items) {
      if (item case {'t': 'user', 'text': final String text}) {
        for (final match in imageReferencePattern.allMatches(text)) {
          include(int.tryParse(match[1]!));
        }
        for (final image in map(item)['images'] as List? ?? const []) {
          if (image case {'n': final int n}) include(n);
        }
      }
    }
    return last;
  }

  void _numberImages() {
    final images = draft.attachments;
    if (images.isEmpty) return;
    // Legacy attachments have no number. Give each a stable label before
    // inserting more pictures, including when editing a queued message.
    for (final (i, image) in images.indexed) {
      if (_isImage(image) && image['n'] == null) {
        _last = _lastNumber + 1;
        images[i] = {...image, 'n': _last};
      }
    }
  }

  // EditableText's UndoHistory only compares text and composing ranges. A chip
  // replacement can leave both unchanged, so record one timeline for both kinds
  // of edits. Snapshots share immutable entries, not copies of paste/image data.
  _ComposerState _snapshot(TextEditingValue next) => (
    value: next.selection.isValid
        ? next
        : next.copyWith(
            selection: TextSelection.collapsed(offset: next.text.length),
          ),
    entries: draft.attachments.toList(),
    beforeIds: draft.beforeIds,
  );

  void resetHistory() {
    _typing?.cancel();
    _history
      ..clear()
      ..add(_snapshot(value));
    _index = 0;
  }

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  void _record(TextEditingValue next) {
    if (!next.composing.isCollapsed) return;
    final previous = _history[_index];
    final separate =
        !listEquals(previous.entries, draft.attachments) ||
        !listEquals(previous.beforeIds, draft.beforeIds);
    if (!separate && previous.value.text == next.text) return;
    if (separate) _typing?.cancel();
    if (_typing?.isActive ?? false) {
      _history[_index] = _snapshot(next);
      return;
    }
    _history.removeRange(_index + 1, _history.length);
    _history.add(_snapshot(next));
    if (!separate) {
      _typing = Timer(const Duration(milliseconds: 500), () => _typing = null);
    }
    // Limit both typing steps and the distinct large payloads retained by undo.
    final seen = draft.attachments.toSet();
    var size = 0;
    for (var i = _history.length - 2; i >= 0; i--) {
      final state = _history[i];
      size += state.value.text.length;
      for (final entry in state.entries.where(seen.add)) {
        size +=
            (entry['data'] as String?)?.length ??
            (entry['append'] as AppendedText?)?.content.length ??
            0;
      }
      if (_history.length - i > 100 || size > 32 * 1024 * 1024) {
        _history.removeRange(0, i + 1);
        break;
      }
    }
    _index = _history.length - 1;
  }

  Map<Type, Action<Intent>> historyActions(
    VoidCallback changed,
    bool Function() canEdit,
  ) {
    void move(int index) {
      if (!canEdit() ||
          !value.composing.isCollapsed ||
          index < 0 ||
          index >= _history.length) {
        return;
      }
      _typing?.cancel();
      _index = index;
      final state = _history[index];
      draft.attachments
        ..clear()
        ..addAll(state.entries);
      draft.beforeIds = state.beforeIds;
      _apply(state.value);
      changed();
    }

    return {
      UndoTextIntent: CallbackAction<UndoTextIntent>(
        onInvoke: (_) => move(_index - 1),
      ),
      RedoTextIntent: CallbackAction<RedoTextIntent>(
        onInvoke: (_) => move(_index + 1),
      ),
    };
  }

  void _apply(TextEditingValue next) {
    if (next == value) {
      notifyListeners(); // A different attachment at the same caret.
    } else {
      super.value = next;
    }
  }

  int _count(String s, int end) => _chip.allMatches(s.substring(0, end)).length;

  @override
  set value(TextEditingValue next) {
    final images = draft.attachments;
    if (next.text != text) {
      final count = _chip.allMatches(next.text).length;
      if (count < images.length) {
        // The caret after a replacement follows all surviving chips before it.
        final first = next.selection.isValid
            ? _count(next.text, next.selection.start)
            : count;
        images.removeRange(first, first + images.length - count);
      } else if (count > images.length) {
        // A plain-text paste cannot create an attachment.
        final first = selection.isValid
            ? _count(text, selection.start).clamp(0, images.length)
            : 0;
        var index = 0;
        next = next.copyWith(
          text: next.text.replaceAllMapped(_chip, (_) {
            final i = index++;
            return i >= first && i < first + count - images.length
                ? ' '
                : _chip;
          }),
        );
      }
    }
    _numberImages();
    if (images.isEmpty &&
        next.text.trim().isEmpty &&
        next.composing.isCollapsed) {
      draft.beforeIds = const [];
    }
    if (next == value && listEquals(_history[_index].entries, images)) return;
    _record(next);
    _apply(next);
  }

  void insertAttachments(List<Json> added, {TextSelection? at}) {
    final range = at ?? selection;
    final start = range.isValid ? range.start : text.length;
    final end = range.isValid ? range.end : start;
    final first = _count(text, start);
    final prefix = start > 0 && text[start - 1].trim().isNotEmpty ? ' ' : '';
    final inserted = prefix + '$_chip ' * added.length;
    _last = _lastNumber;
    draft.attachments.replaceRange(first, _count(text, end), [
      for (final entry in added)
        if (_isImage(entry)) {...entry, 'n': ++_last} else entry,
    ]);
    value = TextEditingValue(
      text: text.replaceRange(start, end, inserted),
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
  }

  // splitCodeAppendix returns a map keyed by label. Repeated copies of the
  // same lines (or old drafts with duplicate paste numbers) need each block,
  // including its own original content, in wire order.
  static List<AppendedText> _blocks(String body, String source) {
    final refs = <AppendedText>[];
    var start = body.length;
    while (start < source.length) {
      final header = source.indexOf('\n', start + 2);
      if (header < 0) return [];
      final open = source.indexOf('\n', header + 1);
      if (open < 0) return [];
      final fence = source.substring(header, open);
      final close = source.indexOf(fence, open + 1);
      if (close < 0) return [];
      final end = close + fence.length;
      final block = splitCodeAppendix(body + source.substring(start, end));
      if (block.body != body || block.references.length != 1) return [];
      final ref = block.references.values.single;
      if (ref is! CodeReference && !(ref is PastedText && ref.file == null)) {
        return [];
      }
      if (codeAppendix([ref]) != source.substring(start, end)) return [];
      refs.add(ref);
      start = end;
    }
    return refs;
  }

  // Sent and queued messages use [Image #N]; older messages can also have
  // unnumbered pictures. Put those first, as the desktop composer does.
  static void appendMessage(ChatDraft draft, String text, List<Json> entries) {
    final remaining = entries.toList();
    final ordered = <Json>[];
    final content = StringBuffer();
    // Link adds the image references *after* the appendix. Keep them in the
    // editable body, but never parse @paths or image numbers inside code.
    final suffix = RegExp(r'\n\[Image #\d+\](?: \[Image #\d+\])*$')
        .firstMatch(text);
    final source = text.substring(0, suffix?.start);
    try {
      final (:body, :references) = splitCodeAppendix(source);
      // Never materialize a host's file-backed paste with the local PasteStore.
      if (references.isNotEmpty &&
          references.values.every(
            (r) => r is CodeReference || r is PastedText && r.file == null,
          )) {
        var refs = references.values;
        if (body + codeAppendix(refs) != source) refs = _blocks(body, source);
        if (refs.isNotEmpty) {
          text = body + (suffix?[0] ?? '');
          for (final ref in refs) {
            remaining.add({'append': ref});
          }
        }
      }
    } on FormatException {
      // Malformed line numbers in ordinary text are not code references.
    }
    text = text.replaceAll(_chip, '');
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      if (text[i] == '@' && (i == 0 || text[i - 1].trim().isEmpty)) {
        final file = parseFileReference(text, i);
        if (file == null || file.directory) continue;
        final index = remaining.indexWhere(
          (entry) => entry['path'] == file.path,
        );
        ordered.add(
          index < 0 ? {'path': file.path} : remaining.removeAt(index),
        );
        content
          ..write(text.substring(start, i))
          ..write(_chip);
        start = file.end;
      } else if (text[i] == '[') {
        final refIndex = remaining.indexWhere(
          (entry) =>
              entry['append'] is AppendedText &&
              text.startsWith((entry['append'] as AppendedText).reference, i),
        );
        if (refIndex >= 0) {
          final entry = remaining.removeAt(refIndex);
          ordered.add(entry);
          content
            ..write(text.substring(start, i))
            ..write(_chip);
          start = i + (entry['append'] as AppendedText).reference.length;
          i = start - 1;
          continue;
        }
        final match = imageReferencePattern.matchAsPrefix(text, i);
        if (match == null) continue;
        final number = int.tryParse(match[1]!);
        final index = remaining.indexWhere(
          (entry) => number != null && entry['n'] == number,
        );
        if (index < 0) continue;
        ordered.add(remaining.removeAt(index));
        content
          ..write(text.substring(start, i))
          ..write(_chip);
        start = match.end;
      } else {
        continue;
      }
      i = start - 1;
    }
    content.write(text.substring(start));
    // Resolve the original labels in body order *before* renumbering. Rewriting
    // the message itself would also rewrite literal labels inside code/pastes.
    final used = <(bool, int)>{
      for (final entry in draft.attachments)
        if (entry['append'] case PastedText(:final quoted, :final number))
          (quoted, number),
    };
    for (final entry in remaining.followedBy(ordered)) {
      if (entry['append'] case PastedText ref) {
        var n = ref.number;
        while (!used.add((ref.quoted, n))) {
          n++;
        }
        if (n != ref.number) {
          draft.attachments.add({...entry, 'append': ref.numbered(n)});
          continue;
        }
      }
      draft.attachments.add(entry);
    }
    draft.text += '$_chip ' * remaining.length + content.toString();
  }

  String get polishText {
    var i = 0;
    return text.replaceAllMapped(_chip, (_) {
      final entry = draft.attachments[i++];
      if (entry['path'] case final String path) return fileReferenceText(path);
      if (entry['append'] case final AppendedText ref) return ref.reference;
      return imageReference(entry['n'] as int? ?? i);
    });
  }

  void polished(String result) {
    final previous = draft.attachments.toList();
    draft.attachments.clear();
    draft.text = '';
    appendMessage(draft, result, previous);
    value = TextEditingValue(
      text: draft.text,
      selection: TextSelection.collapsed(offset: draft.text.length),
    );
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = super.buildTextSpan(
      context: context,
      style: style,
      withComposing: withComposing,
    );
    if (draft.attachments.isEmpty) return base;
    final images = draft.attachments.map(_decodeAttachment).toList();
    final gallery = images.nonNulls.toList();
    final spans = <InlineSpan>[];
    var index = 0;
    // Keep Flutter's composing underline on the active part of the text.
    for (final span in (base.children ?? [base]).whereType<TextSpan>()) {
      final part = span.text ?? '';
      var at = 0;
      for (final match in _chip.allMatches(part)) {
        if (match.start > at) {
          spans.add(
            TextSpan(text: part.substring(at, match.start), style: span.style),
          );
        }
        final entry = draft.attachments[index++];
        if (entry['path'] case final String path) {
          spans.add(
            ComposerTokenChip.span(
              ComposerTokenEmbed.file(path).data,
              style ?? small,
            ),
          );
          at = match.end;
          continue;
        }
        if (entry['append'] case final AppendedText ref) {
          final baseStyle = style ?? small;
          final cached = _spans[entry];
          if (cached != null && cached.style == baseStyle) {
            spans.add(cached.span);
          } else {
            final token = switch (ref) {
              CodeReference() => ComposerCodeChip.span(
                ComposerCodeEmbed.of(ref).data,
                baseStyle,
              ),
              PastedText(file: null) => ComposerPastedTextChip.span(
                ComposerPastedTextEmbed.of(ref).data,
                baseStyle,
              ),
              _ => throw StateError('Not an inline reference'),
            };
            _spans[entry] = (style: baseStyle, span: token);
            spans.add(token);
          }
          at = match.end;
          continue;
        }
        final image = images[index - 1];
        final chip = ComposerImageChip(
          number: image?.number ?? index,
          image: image,
          textStyle: style ?? small,
        );
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: image == null
                ? chip
                : _attachmentTile(context, image, gallery, chip),
          ),
        );
        at = match.end;
      }
      if (at < part.length) {
        spans.add(TextSpan(text: part.substring(at), style: span.style));
      }
    }
    return TextSpan(style: style, children: spans);
  }
}
