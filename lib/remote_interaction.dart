part of 'main.dart';

// The receiving half of BaoCode's InteractionCodec.encode. A malformed
// preview must never turn into an approval with its details missing.
interaction.ApprovalPreview? _remotePreview(Object? preview) =>
    switch (preview) {
      null => null,
      {'t': 'command', 'command': final String command} =>
        interaction.CommandPreview(
          command,
          description: (preview as Map)['description'] as String?,
        ),
      {'t': 'text', 'text': final String text} => interaction.TextPreview(text),
      {'t': 'diff', 'path': final String path, 'lines': final List lines} =>
        interaction.DiffPreview(path, [
          for (final line in lines)
            switch (line) {
              [final int type, final int number, final String text]
                  when type >= 0 && type < DiffLineType.values.length =>
                DiffLine(DiffLineType.values[type], number, text),
              _ => throw const FormatException(),
            },
        ]),
      _ => throw const FormatException(),
    };

interaction.Question _remoteQuestion(Json question) {
  final other = question['other'] as String?;
  final options = [
    for (final option in (question['options'] as List).cast<Json>())
      interaction.QuestionOption(
        option['label'] as String,
        description: option['description'] as String? ?? '',
        preview: option['preview'] as String?,
      ),
  ];
  if (options.isEmpty && other == null) throw const FormatException();
  return interaction.Question(
    prompt: question['prompt'] as String,
    header: question['header'] as String? ?? '',
    options: options,
    allowMultiple: question['multiple'] as bool? ?? false,
    allowOther: other != null,
    // An empty string asks the desktop panel for its localized default.
    otherLabel: other == '' ? null : other,
  );
}

interaction.InteractionRequest? _remoteRequest(Json request) {
  try {
    final id = request['id'] as String;
    if (id.isEmpty) return null;
    final title = request['title'] as String;
    switch (request['t']) {
      case 'approval':
        final always = request['always'] as String?;
        return interaction.ApprovalRequest(
          id: id,
          title: title,
          toolName: request['tool'] as String,
          reason: request['reason'] as String?,
          preview: _remotePreview(request['preview']),
          alwaysAllowLabel: always != null && always.trim().isNotEmpty
              ? always
              : null,
        );
      case 'question':
        final questions = request['questions'] as List;
        if (questions.isEmpty) return null;
        return interaction.QuestionRequest(
          id: id,
          title: title,
          questions: questions.cast<Json>().map(_remoteQuestion).toList(),
        );
    }
  } on TypeError {
    return null;
  } on FormatException {
    return null;
  }
  return null;
}

Json? _remoteAnswer(
  interaction.InteractionRequest request,
  interaction.InteractionAnswer answer,
) => switch ((request, answer)) {
  (
    interaction.QuestionRequest(),
    interaction.QuestionAnswer(:final picks, :final skipped),
  ) =>
    {'t': 'question', if (skipped) 'skipped': true else 'picks': picks},
  (
    interaction.ApprovalRequest(:final alwaysAllowLabel),
    interaction.ApprovalAnswer(:final decision, :final message),
  )
      when decision != interaction.ApprovalDecision.allowAlways ||
          alwaysAllowLabel != null =>
    {
      't': 'approval',
      'decision': decision.name,
      if (decision == interaction.ApprovalDecision.deny) 'message': ?message,
    },
  _ => null,
};

class RemoteInteractionPanel extends StatelessWidget {
  const RemoteInteractionPanel({
    super.key,
    required this.controller,
    required this.request,
    this.onError,
  });

  final Controller controller;
  final Json request;
  final ValueChanged<Object>? onError;

  @override
  Widget build(BuildContext context) {
    final selection = controller.selection;
    // Link can resend the same request in a fresh snapshot. Retain the step,
    // selections and text only while the entire request still matches.
    final snapshot = jsonEncode(request);
    return _PendingInteraction(
      key: ValueKey((controller, selection, snapshot)),
      panel: this,
      selection: selection,
      snapshot: snapshot,
    );
  }
}

class _PendingInteraction extends StatefulWidget {
  const _PendingInteraction({
    required super.key,
    required this.panel,
    required this.selection,
    required this.snapshot,
  });

  final RemoteInteractionPanel panel;
  final String selection;
  final String snapshot;

  @override
  State<_PendingInteraction> createState() => _PendingInteractionState();
}

class _PendingInteractionState extends State<_PendingInteraction>
    with ChatKeyTarget {
  late final _request = _remoteRequest(widget.panel.request);
  bool _submitted = false;

  // InteractionPanel normally accepts key repeats. Holding Enter or a digit
  // across two requests must not confirm the next tool as focus moves to it.
  KeyEventResult _guardRepeat(KeyEvent event) {
    if (event is KeyRepeatEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter ||
            event.logicalKey == LogicalKeyboardKey.space ||
            int.tryParse(event.character ?? '') != null)) {
      final targets = ChatKeys.focusedTargets();
      if (targets.contains(this) &&
          ChatKeys.lookupOf(targets)(ChatContextKeys.inInteraction) == true) {
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  void initState() {
    super.initState();
    if (_request is interaction.ApprovalRequest) {
      FocusManager.instance.addEarlyKeyEventHandler(_guardRepeat);
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_guardRepeat);
    super.dispose();
  }

  bool get _current {
    if (!mounted) return false;
    final c = widget.panel.controller;
    return c.online &&
        c.selection == widget.selection &&
        c.session != null &&
        c.update?.session == c.session &&
        jsonEncode(c.update?.interaction) == widget.snapshot;
  }

  Future<void> _submit(interaction.InteractionAnswer answer) async {
    if (_submitted || !_current) return;
    final request = _request!;
    final payload = _remoteAnswer(request, answer);
    if (payload == null) return;
    // The acknowledgement and next session update can arrive in either order.
    // Stay locked until replaced, unless this very request failed.
    setState(() => _submitted = true);
    try {
      await widget.panel.controller.act(LinkMethods.answer, {
        'request': request.id,
        'answer': payload,
      });
    } catch (error) {
      if (!_current) return;
      setState(() => _submitted = false);
      (widget.panel.onError ?? toast)(error);
    }
  }

  @override
  Object? chatContextKey(String key) =>
      key == ChatContextKeys.hasToolConfirmation
      ? _request is interaction.ApprovalRequest && !_submitted
      : null;

  @override
  Map<String, VoidCallback> get chatCommands => {
    if (_request is interaction.ApprovalRequest && !_submitted) ...{
      ChatCommandIds.acceptTool: () => _submit(
        const interaction.ApprovalAnswer(
          interaction.ApprovalDecision.allowOnce,
        ),
      ),
      ChatCommandIds.skipTool: () => _submit(
        const interaction.ApprovalAnswer(interaction.ApprovalDecision.deny),
      ),
    },
  };

  @override
  Widget build(BuildContext context) {
    final request = _request;
    if (request == null) {
      return Text(
        clientEnglish
            ? 'Unsupported interaction. Review it on the host.'
            : '无法显示此请求，请在主机上查看。',
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .45,
      ),
      child: SingleChildScrollView(
        primary: false,
        child: IgnorePointer(
          ignoring: _submitted,
          child: ExcludeFocus(
            excluding: _submitted,
            child: InteractionPanel(request: request, onAnswer: _submit),
          ),
        ),
      ),
    );
  }
}
