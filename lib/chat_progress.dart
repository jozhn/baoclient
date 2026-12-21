part of 'main.dart';

KernelGoal? _remoteGoal(Map<String, Object?>? data) {
  if (data == null) return null;
  final condition = data['condition'];
  if (condition is! String || condition.trim().isEmpty) return null;
  final state = GoalState.values
      .where((s) => s.name == data['state'])
      .firstOrNull;
  if (state == null) return null;
  int? number(String key) => switch (data[key]) {
    final int n when n >= 0 => n,
    _ => null,
  };
  final setAt = number('setAt');
  final duration = number('duration');
  return KernelGoal(
    condition,
    state: state,
    checks: number('checks') ?? 0,
    lastReason: data['reason'] is String ? data['reason'] as String : null,
    setAt: setAt == null || setAt > 8640000000000000
        ? null
        : DateTime.fromMillisecondsSinceEpoch(setAt),
    duration: duration == null ? null : Duration(milliseconds: duration),
    tokens: number('tokens'),
  );
}

// Link only reports goals. Remember a dismissal on this client's conversation
// draft so the same finished goal stays hidden across updates and tab switches.
final _dismissedGoal = Expando<(String, DateTime?, GoalState)>();

class ChatProgress extends StatefulWidget {
  const ChatProgress({
    super.key,
    required this.feed,
    required this.stateKey,
    required this.update,
  });

  final RemoteFeed feed;
  final ChatDraft stateKey;
  final LinkSessionUpdate? update;

  @override
  State<ChatProgress> createState() => _ChatProgressState();
}

class _ChatProgressState extends State<ChatProgress> {
  @override
  Widget build(BuildContext context) {
    final feed = widget.feed;
    final update = widget.update;
    final draft = widget.stateKey;
    final goal = _remoteGoal(update?.goal);
    final id = goal == null ? null : (goal.condition, goal.setAt, goal.state);
    if (update != null && _dismissedGoal[draft] != id) {
      _dismissedGoal[draft] = null;
    }
    final board = todoBoardOf(feed.itemCount, feed.itemAt, running: feed.live);
    final panels = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TodoDock(key: ObjectKey(draft), stateKey: draft, board: board),
        if (goal != null && _dismissedGoal[draft] != id)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GoalPanel(
              key: ValueKey((draft, id)),
              stateKey: draft,
              goal: goal,
              activity: switch (update) {
                LinkSessionUpdate(interaction: _?) => GoalActivity.needsYou,
                LinkSessionUpdate(live: true) => GoalActivity.working,
                _ => GoalActivity.waiting,
              },
              onDismiss: () => setState(() => _dismissedGoal[draft] = id),
            ),
          ),
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .32,
      ),
      child: SingleChildScrollView(
        primary: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Leave room for the desktop panels' fixed status and action rows.
            final width = constraints.maxWidth.clamp(420.0, double.infinity);
            return FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(width: width, child: panels),
            );
          },
        ),
      ),
    );
  }
}
