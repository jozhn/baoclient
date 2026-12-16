part of 'main.dart';

// BaoCode 2.0.13 uses a flat button. The pinned sidebar has a raised one.
class _NewChatButton extends StatelessWidget {
  const _NewChatButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context)!.sidebarNewAgent;
    final foreground = AppColors.text;
    final card = AppColors.code;
    final hover = Color.alphaBlend(AppColors.bubbleHover, card);
    return IdeHover(
      message: ChatKeys.titleWithKey(
        label,
        ChatCommandIds.newChat,
        ChatKeys.chatLayout,
      ),
      excludeFromSemantics: true,
      child: HoverBuilder(
        cursor: SystemMouseCursors.click,
        builder: (context, hovered) => GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: hovered ? hover : card,
              borderRadius: BorderRadius.circular(Islands.controlRadius),
              border: Border.all(color: Islands.border),
            ),
            child: Row(
              children: [
                Icon(Icons.add_rounded, size: 16, color: foreground),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(color: foreground, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

ThreadStatus _sidebarStatus(Controller c, SessionSummary s) =>
    switch (s.status) {
      LinkSessionStatus.running => ThreadStatus.running,
      LinkSessionStatus.needsInput => ThreadStatus.needsInput,
      LinkSessionStatus.idle =>
        c.isUnread(s) ? ThreadStatus.unread : ThreadStatus.idle,
    };

class _SessionGroup {
  _SessionGroup(this.id, this.label, [this.project]);
  final String id, label;
  final ProjectInfo? project;
  final sessions = <SessionSummary>[];
  bool draft = false;
}

List<_SessionGroup> _sidebarGroups(
  Controller c,
  SidebarGrouping grouping,
  String filter,
  AppLocalizations l10n,
) {
  final state = c.state!;
  final pinned = _SessionGroup('pinned', l10n.sidebarPinned);
  final groups = switch (grouping) {
    SidebarGrouping.project => {
      for (final pinned in [true, false])
        for (final p in state.projects)
          if ((p.pinned == true) == pinned)
            p.id: _SessionGroup('project-${p.id}', p.name, p),
    },
    SidebarGrouping.time => {
      'today': _SessionGroup('today', l10n.sidebarToday),
      'yesterday': _SessionGroup('yesterday', l10n.sidebarYesterday),
      'week': _SessionGroup('week', l10n.sidebarPrevious7Days),
      'older': _SessionGroup('older', l10n.sidebarOlder),
    },
    SidebarGrouping.status => {
      'needsInput': _SessionGroup('needsInput', l10n.sidebarNeedsInput),
      'running': _SessionGroup('running', l10n.sidebarRunning),
      'unread': _SessionGroup('unread', l10n.sidebarUnread),
      'idle': _SessionGroup('idle', l10n.sidebarDone),
    },
  };
  final now = DateTime.now();
  final today = DateUtils.dateOnly(now);
  if (c.project != null &&
      c.session != null &&
      c.summary == null &&
      filter == '全部') {
    final key = switch (grouping) {
      SidebarGrouping.project => c.project!,
      SidebarGrouping.time => 'today',
      SidebarGrouping.status => 'idle',
    };
    groups[key]?.draft = true;
  }
  for (final s in state.sessions) {
    if (filter == '运行中' && s.status != LinkSessionStatus.running ||
        filter == '待处理' && s.status != LinkSessionStatus.needsInput ||
        filter == '已置顶' && !s.pinned) {
      continue;
    }
    if (s.pinned) {
      pinned.sessions.add(s);
      continue;
    }
    final key = switch (grouping) {
      SidebarGrouping.project => s.project,
      SidebarGrouping.status => _sidebarStatus(c, s).name,
      SidebarGrouping.time => switch (today
          .difference(DateUtils.dateOnly(s.updatedAt))
          .inDays) {
        <= 0 => 'today',
        1 => 'yesterday',
        <= 7 => 'week',
        _ => 'older',
      },
    };
    groups[key]?.sessions.add(s);
  }
  if (grouping != SidebarGrouping.project) {
    for (final group in groups.values) {
      group.sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
  }
  return [
    if (pinned.sessions.isNotEmpty) pinned,
    for (final group in groups.values)
      if (group.draft ||
          group.sessions.isNotEmpty ||
          group.project != null && filter == '全部')
        group,
  ];
}

Widget _groupHeader(
  Controller c,
  _SessionGroup group,
  List<SidebarMenuItem> Function(ProjectInfo) projectMenu,
  ValueChanged<String> create, {
  required bool collapsed,
  required VoidCallback? onToggle,
}) {
  final p = group.project;
  final statuses = <ThreadStatus, int>{};
  if (collapsed) {
    for (final s in group.sessions) {
      final status = _sidebarStatus(c, s);
      if (status != ThreadStatus.idle) {
        statuses[status] = (statuses[status] ?? 0) + 1;
      }
    }
  }
  return KeyedSubtree(
    key: ValueKey(group.id),
    child: Sidebar.groupHeader(
      label: group.label,
      count: group.sessions.length,
      collapsed: collapsed,
      statuses: statuses,
      onToggle: onToggle,
      project: p == null ? null : Project(p.name, p.path),
      pinned: p?.pinned == true,
      located: collapsed && group.sessions.any((s) => s.id == c.session),
      onCreate: p == null ? null : () => create(p.id),
      menu: p == null ? null : () => projectMenu(p),
    ),
  );
}

Widget _sessionRow(
  Controller c,
  SessionSummary s,
  AppLocalizations l10n, {
  required String? projectName,
  required bool selected,
  required VoidCallback onOpen,
  required Future<void> Function(String) onAction,
}) {
  final status = _sidebarStatus(c, s);
  final title = s.title.isEmpty ? l10n.agentUntitled : s.title;
  final time = relativeTime(s.updatedAt, DateTime.now(), l10n);
  final pin = s.pinned ? l10n.sidebarUnpin : l10n.sidebarPin;
  return menu(
    {
      'rename': ui('重命名'),
      'pin': pin,
      'archive': l10n.sidebarArchive,
      'delete': ui('删除'),
    },
    onAction,
    key: ValueKey('session-${s.id}'),
    row: (popup) => IdeListRow(
      tooltip: '$title · $time',
      selected: selected,
      keepSelectionActive: true,
      onTap: onOpen,
      onDoubleTap: () => guard(() => onAction('rename')),
      builder: (_, hover) {
        final color = selected
            ? IdeListColors.activeSelectionForeground
            : hover
            ? IdeListColors.hoverForeground
            : IdeListColors.foreground;
        return Padding(
          padding: const EdgeInsets.only(left: 8, right: 6),
          child: Row(
            children: [
              SizedBox(
                width: 14,
                child: Center(
                  child: StatusIndicator(
                    status,
                    key: status == ThreadStatus.unread
                        ? ValueKey('unread-${s.id}')
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: title),
                      if (projectName != null)
                        TextSpan(
                          text: '  $projectName',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: selected ? color : AppColors.textFaint,
                            fontWeight: FontWeight.normal,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  strutStyle: const StrutStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    forceStrutHeight: true,
                  ),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: color,
                    fontWeight: status == ThreadStatus.unread
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (hover || popup.isOpen) ...[
                SidebarIconButton(
                  icon: s.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  tooltip: pin,
                  size: 20,
                  onTap: () => guard(() => onAction('pin')),
                ),
                SidebarIconButton(
                  icon: Icons.inventory_2_outlined,
                  tooltip: l10n.sidebarArchive,
                  size: 20,
                  onTap: () => guard(() => onAction('archive')),
                ),
              ] else if (SidebarTimes.shown.value)
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 26),
                  child: Text(
                    status == ThreadStatus.needsInput ? '' : time,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: TextStyle(fontSize: 11, color: AppColors.textFaint),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

Widget _agentsBar(
  BuildContext context,
  Controller c,
  SidebarGrouping grouping,
  String filter,
  ValueChanged<SessionSummary> open, {
  required ValueChanged<SidebarGrouping> onGroup,
  required ValueChanged<String> onFilter,
  required bool expand,
  required VoidCallback? toggleAll,
}) {
  final l10n = AppLocalizations.of(context)!;
  return Padding(
    padding: const EdgeInsets.fromLTRB(14, 6, 6, 2),
    child: Row(
      children: [
        Expanded(
          child: Text(
            filter == '全部' ? l10n.sidebarAgents : ui(filter),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.textFaint,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        _attentionButton(context, c, open),
        if (toggleAll != null)
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: SidebarIconButton(
              icon: expand ? SvgIcons.expandAll : SvgIcons.collapseAll,
              tooltip: expand ? l10n.sidebarExpandAll : l10n.sidebarCollapseAll,
              size: 20,
              onTap: toggleAll,
            ),
          ),
        SidebarMenu(
          width: 168,
          placement: (side: FloatingSide.bottom, align: FloatingAlign.end),
          items: () => [
            for (final value in SidebarGrouping.values)
              SidebarMenuItem(
                value.localizedLabel(l10n),
                icon: value.icon,
                checked: value == grouping,
                onSelected: () => onGroup(value),
              ),
            const SidebarMenuItem.divider(),
            for (final value in ['全部', '运行中', '待处理', '已置顶'])
              SidebarMenuItem(
                ui(value),
                checked: filter == value,
                onSelected: () => onFilter(value),
              ),
          ],
          builder: (_, menu) => HoverBuilder(
            cursor: SystemMouseCursors.click,
            builder: (_, hovered) => GestureDetector(
              onTap: menu.open,
              child: Container(
                height: 20,
                padding: const EdgeInsets.only(left: 6, right: 2),
                decoration: BoxDecoration(
                  color: hovered || menu.isOpen
                      ? AppColors.hover
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      grouping.localizedBy(l10n),
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 14,
                      color: AppColors.textFaint,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _attentionButton(
  BuildContext context,
  Controller c,
  ValueChanged<SessionSummary> open,
) {
  final l10n = AppLocalizations.of(context)!;
  final sessions = c.state!.sessions;
  final waiting = sessions.any((s) => s.status == LinkSessionStatus.needsInput);
  final unread = sessions.any(c.isUnread);
  return SidebarAttentionButton.remote(
    badge: waiting
        ? ThreadStatus.needsInput
        : unread
        ? ThreadStatus.unread
        : null,
    popover: (close) {
      final now = DateTime.now();
      final projects = {for (final p in c.state!.projects) p.id: p.name};
      final active = <SessionSummary>[], recent = <SessionSummary>[];
      for (final s in sessions) {
        if (_sidebarStatus(c, s) != ThreadStatus.idle) {
          active.add(s);
        } else if (s.pinned ||
            now.difference(s.updatedAt) <= sidebarAttentionColdStartWindow) {
          recent.add(s);
        }
      }
      const order = [
        ThreadStatus.needsInput,
        ThreadStatus.unread,
        ThreadStatus.running,
      ];
      int rank(SessionSummary s) => order.indexOf(_sidebarStatus(c, s));
      int newest(SessionSummary a, SessionSummary b) =>
          b.updatedAt.compareTo(a.updatedAt);
      active.sort(
        (a, b) =>
            rank(a) == rank(b) ? newest(a, b) : rank(a).compareTo(rank(b)),
      );
      recent.sort(newest);
      return Container(
        key: sidebarAttentionPopoverKey,
        width: 312,
        constraints: const BoxConstraints(maxHeight: 420),
        decoration: BoxDecoration(
          color: themeColors['menu.background'],
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: themeColors['menu.border']),
          boxShadow: [
            BoxShadow(
              color: themeColors['widget.shadow'],
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (unread)
                Align(
                  alignment: Alignment.centerRight,
                  child: IdeButton(
                    label: l10n.sidebarAttentionMarkAllRead,
                    secondary: true,
                    onPressed: () {
                      close();
                      c.markAllViewed();
                    },
                  ),
                ),
              if (active.isEmpty && recent.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    l10n.sidebarAttentionEmpty,
                    style: small,
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final s in [
                ...active,
                ...recent.take(sidebarAttentionMaxRecent),
              ])
                ControlRow(
                  leading: StatusIndicator(_sidebarStatus(c, s)),
                  title: label(s.title.isEmpty ? l10n.agentUntitled : s.title),
                  subtitle: label(projects[s.project] ?? s.project),
                  trailing: Text(
                    relativeTime(s.updatedAt, now, l10n),
                    style: TextStyle(color: AppColors.textFaint, fontSize: 11),
                  ),
                  onTap: () {
                    close();
                    open(s);
                  },
                ),
            ],
          ),
        ),
      );
    },
  );
}
