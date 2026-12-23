part of 'main.dart';

typedef _Query = ({int start, bool file, String query});

_Query? _composerQuery(TextEditingValue value) {
  final caret = value.selection.extentOffset;
  final text = value.text;
  bool boundary(String ch) => ch.trim().isEmpty || ch == _ComposerInput._chip;
  if (!value.composing.isCollapsed ||
      !value.selection.isCollapsed ||
      caret < 1 ||
      caret > text.length ||
      caret < text.length && !boundary(text[caret])) {
    return null;
  }
  for (var i = caret - 1; i >= 0 && caret - i <= 256; i--) {
    if (boundary(text[i])) break;
    if (i > 0 && !boundary(text[i - 1])) continue;
    if (text[i] != '@' && text[i] != '/') break;
    return (
      start: i,
      file: text[i] == '@',
      query: text.substring(i + 1, caret),
    );
  }
  return null;
}

// The host lists its index and its published customizations, not completions.
// Filter locally: neither a partial prompt nor a query crosses the link.
Future<List<Suggestion>> _published(Controller c, bool file) async {
  final project = c.project;
  final root = _projectRoot(c);
  if (file) {
    final result = await c.call(LinkMethods.files, {'project': project});
    final invalid = RegExp(r'[\x00-\x1f"\uFFFC]|^/|/$|(^|/)\.\.(/|$)');
    return [
      for (final path in (result['paths'] as List).whereType<String>().take(
        LinkLimits.files,
      ))
        if (path.isNotEmpty && !invalid.hasMatch(path))
          Suggestion(
            kind: SuggestionKind.file,
            label: path.substring(path.lastIndexOf('/') + 1),
            detail: path.contains('/')
                ? path.substring(0, path.lastIndexOf('/'))
                : '',
            path: path,
          ),
    ];
  }
  final result = await c.call(LinkMethods.extensions);
  final names = <String>{};
  final skills = <Suggestion>[];
  for (final raw in result['items'] as List) {
    final item = LinkExtension.fromJson(map(raw));
    if (item.kind != 'skill' || item.enabled == false) continue;
    if (item.project != null) {
      if (item.project != project && item.project != root) continue;
    } else if (item.scope != 'user' && item.scope != 'plugin') {
      continue;
    }
    if (!item.name.split(':').every(isCustomizationName) ||
        !names.add(item.name)) {
      continue;
    }
    skills.add(
      Suggestion(
        kind: SuggestionKind.command,
        label: item.name,
        detail: item.description,
        icon: Codicons.mention,
      ),
    );
  }
  return skills;
}

List<SuggestionMatch> _rankPublished(List<Suggestion> entries, _Query trigger) {
  final query = trigger.query;
  if (!trigger.file) return rankSuggestions(entries, query);
  if (query.isEmpty) {
    return [
      for (final file in entries.take(40)) SuggestionMatch(file, const []),
    ];
  }
  final files = <(int, SuggestionMatch)>[];
  for (final file in entries) {
    final label = fuzzyMatch(file.label, query);
    final match = label ?? fuzzyMatch(file.value, query);
    if (match == null) continue;
    files.add((match.score, SuggestionMatch(file, label?.indexes ?? const [])));
  }
  files.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final (_, match) in files.take(40)) match];
}

class _ComposerSuggestions extends StatefulWidget {
  const _ComposerSuggestions(this.paste, this.builder, this.tapRegion);
  final _ComposerPaste paste;
  final Widget Function(VoidCallback changed) builder;
  final Object? tapRegion;

  @override
  State<_ComposerSuggestions> createState() => _ComposerSuggestionsState();
}

class _ComposerSuggestionsState extends State<_ComposerSuggestions> {
  _ComposerPaste get paste => widget.paste;
  _ComposerInput get input => paste.input;
  Controller get c => input.c;
  late final selection = c.selection;
  late final project = c.project;
  final _cache = <bool, ({DateTime until, Future<List<Suggestion>> entries})>{};
  Timer? _debounce;
  TextEditingValue? _pending;
  _Query? _trigger;
  List<SuggestionMatch> _matches = const [];
  int _index = 0;

  bool get _active =>
      mounted &&
      paste.canEdit() &&
      paste.focus.hasFocus &&
      c.online &&
      c.group == null &&
      c.selection == selection &&
      c.project == project;

  @override
  void initState() {
    super.initState();
    input.addListener(_inputChanged);
    paste.focus.addListener(_invalidate);
    c.addListener(_invalidate);
  }

  void _invalidate() {
    if (!c.online || selection != c.selection || project != c.project) {
      _cache.clear();
    }
    if (_pending != null && !_active) _close();
  }

  void _inputChanged() {
    final before = _pending;
    final value = input.value;
    if (before == null || before == value) return;
    if (!_active) return _close();
    if (!before.composing.isCollapsed && before.text == value.text) {
      // A commit without a text change doesn't fire TextField.onChanged.
      if (value.composing.isCollapsed) _changed();
      return;
    }
    if (_trigger != null && before.text != value.text) {
      // onChanged follows this notification synchronously for user edits.
      // Only keep the key handler if it confirms a new query below.
      scheduleMicrotask(() {
        if (mounted && identical(_pending, before)) _close();
      });
      return;
    }
    _close();
  }

  void _close() {
    _debounce?.cancel();
    _pending = null;
    FloatingRegistry.closePopover(this);
    _trigger = null;
    if (_matches.isNotEmpty) setState(() => _matches = const []);
  }

  @override
  void dispose() {
    input.removeListener(_inputChanged);
    paste.focus.removeListener(_invalidate);
    c.removeListener(_invalidate);
    FloatingRegistry.closePopover(this);
    _debounce?.cancel();
    super.dispose();
  }

  // Only user edits (including their eventual IME commit) start a lookup.
  void _changed() {
    if (!_active) return;
    final value = input.value;
    final trigger = _composerQuery(value);
    if (trigger == null || trigger.file && project == null) {
      _close();
      if (!value.composing.isCollapsed) _pending = value;
      return;
    }
    // Keep an open menu's key ownership while filtering the same token, but
    // never show or accept its previous matches. A fresh query doesn't own
    // Enter until results appear: a typed command can still be sent directly.
    if (_trigger?.start == trigger.start && _trigger?.file == trigger.file) {
      _debounce?.cancel();
      _trigger = trigger;
      if (_matches.isNotEmpty) setState(() => _matches = const []);
    } else {
      _close();
    }
    _pending = value;
    final file = trigger.file;
    if (_cache[file]?.until.isBefore(DateTime.now()) == true) {
      _cache.remove(file);
    }
    _debounce = Timer(
      Duration(milliseconds: _cache.containsKey(file) ? 35 : 180),
      () async {
        bool current() =>
            _active && identical(_pending, value) && input.value == value;
        if (!current()) return;
        final source = _cache.putIfAbsent(
          file,
          () => (
            until: DateTime.now().add(const Duration(seconds: 30)),
            entries: _published(c, file),
          ),
        );
        final List<Suggestion> entries;
        try {
          entries = await source.entries;
        } on Object {
          // Offline, unsupported or denied: leave the user's text alone.
          if (current()) _close();
          return;
        }
        if (!current()) return;
        if (_trigger == null && FloatingRegistry.isPopoverOpen) {
          _close();
          return;
        }
        _matches = _rankPublished(entries, trigger);
        if (_matches.isEmpty) {
          _close();
          return;
        }
        _index = 0;
        FloatingRegistry.openPopover(this, _close, onKey: _key);
        setState(() => _trigger = trigger);
      },
    );
  }

  KeyEventResult? _key(KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (!_active || keys.isShiftPressed) return null;
    final key = event.logicalKey;
    if (keys.isAltPressed || keys.isControlPressed || keys.isMetaPressed) {
      // Both editors treat any non-Shift Enter as a send shortcut.
      return key == LogicalKeyboardKey.enter ? KeyEventResult.handled : null;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _close();
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      if (_matches.isNotEmpty && event is! KeyUpEvent) {
        final delta = key == LogicalKeyboardKey.arrowUp ? -1 : 1;
        setState(() => _index = (_index + delta) % _matches.length);
      }
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.tab) {
      if (event is KeyDownEvent) _select(_index);
    } else {
      return null;
    }
    return KeyEventResult.handled;
  }

  void _select(int index) {
    final trigger = _trigger;
    if (trigger == null ||
        !_active ||
        _pending != input.value ||
        index >= _matches.length) {
      return;
    }
    final item = _matches[index].suggestion;
    final at = TextSelection(
      baseOffset: trigger.start,
      extentOffset: input.selection.end,
    );
    _close();
    if (trigger.file) {
      paste.insert([
        {'path': item.value},
      ], at: at);
    } else {
      // An advertised skill isn't a claim that the current agent supports a
      // command. Insert editable text, not an action or a local command token.
      input.value = input.value.replaced(at, '/${item.value} ');
      input.selection = TextSelection.collapsed(
        offset: at.start + item.value.length + 2,
      );
      paste.onInserted();
      paste.focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) => FloatingLayer(
    visible: _matches.isNotEmpty,
    exitDuration: Duration.zero,
    tapRegionGroupId: EditableText,
    outerTapRegionGroupId: widget.tapRegion,
    onTapOutside: _close,
    builder: (_) => SuggestionMenu(
      title: _trigger?.file == true
          ? (clientEnglish ? 'Remote project files' : '远端项目文件')
          : (clientEnglish
                ? 'Skills shared by the host · inserts text only'
                : '仅展示远端公开的技能 · 只插入文本'),
      matches: _matches,
      highlighted: _index,
      onHighlight: (index) => setState(() => _index = index),
      onSelect: _select,
    ),
    child: widget.builder(_changed),
  );
}
