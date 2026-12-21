part of 'main.dart';

// Flutter treats a WidgetSpan as one U+FFFC. Keep the same offsets in the
// editable value so selection, IME composition and deletion work across chips.
class _ComposerInput extends TextEditingController {
  _ComposerInput(this.c, this.draft) : super(text: draft.text) {
    _remember(value);
  }

  final Controller c;
  final ChatDraft draft;
  static const _chip = '\uFFFC';
  final _undo = Expando<List<Json>>();
  int _last = 0;

  // Link numbers images and appends its own references. Never send the
  // editable placeholders or a second set of references to the host.
  String get message => text.replaceAll('$_chip ', '').replaceAll(_chip, '');
  List<Json> get attachments => [
    for (final image in draft.images) {...image}..remove('n'),
  ];

  int get _lastNumber {
    var last = _last;
    void include(int? n) {
      if (n != null && n > last) last = n;
    }

    for (final image in draft.images) {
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

  void _remember(TextEditingValue state) {
    final images = draft.images;
    if (images.isEmpty) return;
    // Legacy attachments have no number. Give each a stable label before
    // inserting more pictures, including when editing a queued message.
    for (final (i, image) in images.indexed) {
      if (image['n'] == null) {
        _last = _lastNumber + 1;
        images[i] = {...image, 'n': _last};
      }
    }
    // Flutter's undo history retains the editing values, not our attachments.
    _undo[state] = images.toList();
  }

  int _count(String s, int end) => _chip.allMatches(s.substring(0, end)).length;

  @override
  set value(TextEditingValue next) {
    final images = draft.images;
    if (_undo[next] case final restored?) {
      images
        ..clear()
        ..addAll(restored);
    } else if (next.text != text) {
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
    _remember(next);
    super.value = next;
  }

  void insertImages(List<Json> added) {
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : start;
    final first = _count(text, start);
    final prefix = start > 0 && text[start - 1].trim().isNotEmpty ? ' ' : '';
    final inserted = prefix + '$_chip ' * added.length;
    _last = _lastNumber;
    draft.images.replaceRange(first, _count(text, end), [
      for (final image in added) {...image, 'n': ++_last},
    ]);
    value = TextEditingValue(
      text: text.replaceRange(start, end, inserted),
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
  }

  // Sent and queued messages use [Image #N]; older messages can also have
  // unnumbered pictures. Put those first, as the desktop composer does.
  static void appendMessage(ChatDraft draft, String text, List<Json> images) {
    final remaining = images.toList();
    final ordered = <Json>[];
    final content = text.replaceAll(_chip, '').replaceAllMapped(
      imageReferencePattern,
      (match) {
        final number = int.tryParse(match[1]!);
        final index = remaining.indexWhere(
          (image) => number != null && image['n'] == number,
        );
        if (index < 0) return match[0]!;
        ordered.add(remaining.removeAt(index));
        return _chip;
      },
    );
    draft.images
      ..addAll(remaining)
      ..addAll(ordered);
    draft.text += '$_chip ' * remaining.length + content;
  }

  String get polishText {
    var i = 0;
    return text.replaceAllMapped(_chip, (_) {
      final image = draft.images[i++];
      return imageReference(image['n'] as int? ?? i);
    });
  }

  void polished(String result) {
    final previous = draft.images.toList();
    draft.images.clear();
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
    if (draft.images.isEmpty) return base;
    final images = draft.images.map(_decodeAttachment).toList();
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
        final image = images[index++];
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
