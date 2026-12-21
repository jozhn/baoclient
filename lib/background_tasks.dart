part of 'main.dart';

class _AgentLayer {
  _AgentLayer(this.feed, TickerProvider vsync)
    : controller = AnimationController(
        vsync: vsync,
        duration: ConversationLayer.duration,
      );

  final SubagentFeed feed;
  final AnimationController controller;
  late final animation = ConversationLayer.curve(controller);
  final backFocus = FocusNode();
  final minimapRoom = ValueNotifier(false);
  bool leaving = false;

  void dispose() {
    animation.dispose();
    controller.dispose();
    backFocus.dispose();
    minimapRoom.dispose();
    feed.dispose();
  }
}

class _BackgroundTasks extends StatelessWidget {
  const _BackgroundTasks({
    required this.feed,
    required this.stateKey,
    required this.openPath,
  });
  final RemoteFeed feed;
  final Object stateKey;
  final ValueChanged<List<String>> openPath;

  @override
  Widget build(BuildContext context) {
    final host = SessionLinks.of(context);
    if (host is! LinkedChats) return _strip(context, const [], null);
    return ValueListenableBuilder(
      valueListenable: host.handedFrom(feed),
      builder: (context, handed, _) => _strip(context, handed, host),
    );
  }

  Widget _strip(
    BuildContext context,
    List<HandedConversation> handed,
    SessionLinkHost? host,
  ) {
    final c = feed.c;
    final update = c.update;
    if (update == null || c.selection != feed._selection) {
      return const SizedBox.shrink();
    }
    final running = {
      for (final t in update.tasks)
        if (t.status == 'running') t.id: t,
    };
    if (running.isEmpty && !ActivityStrip.showsHanded(handed)) {
      return const SizedBox.shrink();
    }
    final tasks = [
      for (final t in running.values)
        KernelTask(
          id: t.id,
          kind:
              KernelTaskKind.values.asNameMap()[t.kind] ?? KernelTaskKind.other,
          description: t.description,
          status: CommandStatus.running,
          startedAt: t.startedAt,
          toolUseId: t.toolUseId,
          stoppable: t.stoppable,
          summary: t.summary,
        ),
    ];
    final agents = {
      for (final task in tasks)
        if (task.kind == KernelTaskKind.agent)
          task.id: ChatSession.findTaskAgent(feed, task),
    };
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ActivityStrip(
        stateKey: stateKey,
        tasks: tasks,
        handed: handed,
        onOpenHanded: (chat) => host?.open(chat.id),
        changes: const [],
        onKeep: () {},
        detailOf: (task) => switch (agents[task.id]) {
          final match? =>
            AgentStep.latest(match.agent, l10n: l10n) ?? task.summary,
          null => task.summary,
        },
        canOpenTask: (task) =>
            agents[task.id] != null ||
            running[task.id]!.output ||
            (task.kind == KernelTaskKind.agent && feed.hasEarlierHistory),
        onOpenTask: (task) => guard(() async {
          final link = running[task.id]!;
          if (task.kind == KernelTaskKind.agent) {
            final match = agents[task.id] ?? await feed.findEarlierAgent(task);
            if (!context.mounted || feed.c.selection != feed._selection) return;
            if (match != null) {
              openPath(match.path);
              return;
            }
          }
          if (link.output) {
            await output(context, c, link);
          } else {
            toast(ui('未找到该子任务的对话记录'));
          }
        }),
        onStopTask: (task) =>
            guard(() => c.act(LinkMethods.stopTask, {'task': task.id})),
      ),
    );
  }
}
