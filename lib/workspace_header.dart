part of 'main.dart';

typedef _Visit = ({String? session, String? bot, String? group});

class _ChatNavigation extends ValueNotifier<({bool back, bool forward})> {
  _ChatNavigation() : super((back: false, forward: false));

  final _back = <_Visit>[];
  final _forward = <_Visit>[];
  String? _device;
  _Visit? _current;
  LinkState? _snapshot;

  void sync(Controller c) {
    if (c.device != _device) {
      _device = c.device;
      _back.clear();
      _forward.clear();
      _current = null;
    }
    if (!c.online || c.state == null) return;
    final state = c.state!;
    final here = (
      session: c.bot == null ? c.session : null,
      bot: c.bot,
      group: c.group,
    );
    if (identical(state, _snapshot) && here == _current) return;
    _snapshot = state;
    // Switching chats briefly clears the selection before opening the next.
    if (here.session != null || here.bot != null || here.group != null) {
      if (_current case final before? when before != here) {
        if (_back.lastOrNull != before) _back.add(before);
        if (_back.length > 50) _back.removeAt(0);
        _forward.clear();
      }
      _current = here;
    }
    bool missing(_Visit visit) {
      if (visit.bot != null) return !state.bots.any((b) => b.id == visit.bot);
      if (visit.group != null) {
        return !state.groups.any((g) => g.id == visit.group);
      }
      return !state.sessions.any((s) => s.id == visit.session);
    }

    _back.removeWhere(missing);
    _forward.removeWhere(missing);
    value = (back: _back.isNotEmpty, forward: _forward.isNotEmpty);
  }

  _Visit? move(bool back) {
    final from = back ? _back : _forward;
    if (from.isEmpty) return null;
    if (_current case final here?) (back ? _forward : _back).add(here);
    return _current = from.removeLast();
  }
}

extension _WorkspaceHeader on _WorkbenchState {
  bool navigate(bool back) {
    if (!c.online || searching || devices) return false;
    final visit = navigation.move(back);
    if (visit == null) return false;
    final state = c.state!;
    if (visit.group case final group?) {
      select(() => c.openGroup(group));
    } else if (visit.bot case final id?) {
      final bot = state.bots.firstWhere((b) => b.id == id);
      select(() => c.open(bot.session, null, botId: id));
    } else {
      final session = state.sessions.firstWhere((s) => s.id == visit.session);
      select(() => c.open(session.id, session.project));
    }
    return true;
  }

  Widget workspaceBody({
    required List<Widget> children,
    ProjectInfo? project,
  }) => MouseNavigation(
    onBack: () => navigate(true),
    onForward: () => navigate(false),
    child: Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: fastIde,
          child: ExcludeFocus(
            excluding: fastIde,
            child: Row(children: children),
          ),
        ),
        if (fastIde)
          Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: RemotePanel(
                    c,
                    key: ValueKey((c.selection, previewRevision)),
                    initialFile: previewPath,
                    initialRange: previewRange,
                    changes: panelName == '变更',
                    onClose: closeDock,
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: notices,
                builder: (context, _) => IdeStatusBar(
                  left: [
                    if (project != null)
                      IdeStatusBarItem(
                        project.branch ?? project.name,
                        icon: project.branch == null
                            ? Codicons.folder
                            : Codicons.gitBranch,
                        tooltip: project.path,
                      ),
                  ],
                  right: [
                    IdeStatusBarItem(clientEnglish ? 'Read-only' : '只读'),
                    ideNotificationsStatusItem(
                      notices,
                      l10n: AppLocalizations.of(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
      ],
    ),
  );

  PreferredSizeWidget workspaceHeader(
    double width,
    bool expanded,
    ProjectInfo? project,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final compact = width < 760;
    final menus = TextFieldTapRegion(
      child: HeaderMenuBar(items: commands, compact: compact),
    );
    final toggle = tool(
      fastIde
          ? Codicons.commentDiscussion
          : expanded
          ? Codicons.layoutSidebarLeft
          : Codicons.layoutSidebarLeftOff,
      fastIde
          ? l10n.workspaceBackToChat
          : '${expanded ? ui('收起侧栏') : ui('展开侧栏')} (${primaryKey}B)',
      fastIde ? closeDock : toggleRail,
    );
    return PreferredSize(
      preferredSize: const Size.fromHeight(AppMetrics.headerHeight),
      child: Material(
        color: ThemeSurfaceStyle.current == null
            ? AppColors.sidebarSurface
            : Colors.transparent,
        child: SizedBox(
          height: AppMetrics.headerHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              dragArea(),
              Row(
                children: [
                  const SizedBox(width: 6),
                  if (compact) ...[
                    toggle,
                    const SizedBox(width: 2),
                    menus,
                  ] else ...[
                    menus,
                    const SizedBox(width: 4),
                    toggle,
                  ],
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, space) {
                        if (space.maxWidth < 105) {
                          return space.maxWidth < 22
                              ? const SizedBox.shrink()
                              : Center(
                                  child: tool(
                                    Codicons.search,
                                    l10n.sidebarSearch,
                                    searchChats,
                                  ),
                                );
                        }
                        return Center(
                          child: IdeCommandCenter(
                            label: fastIde && project != null
                                ? project.name
                                : l10n.sidebarSearch,
                            tooltip: fastIde && project != null
                                ? '${l10n.ideSearchProject(project.name)} (${primaryKey}P)'
                                : ChatKeys.titleWithKey(
                                    l10n.sidebarSearch,
                                    ChatCommandIds.search,
                                    ChatKeys.chatLayout,
                                  ),
                            shortcutKeys: Platform.isMacOS
                                ? const ['⌘', 'P']
                                : const ['Ctrl', 'P'],
                            onSearch: searchChats,
                            navigation: navigation,
                            onNavigate: navigate,
                          ),
                        );
                      },
                    ),
                  ),
                  if (Platform.isWindows && width >= 420) pinButton(),
                  const SizedBox(width: 8),
                  if (project != null && width >= 540)
                    fastIde
                        ? IdeHover(
                            message:
                                '${l10n.workspaceBackToChat} ($ideShortcut)',
                            child: BackToChatButton(onPressed: closeDock),
                          )
                        : OpenInEditorButton.remote(
                            project: Project(project.name, project.path),
                            onOpenIde: openFastIde,
                            remoteItems: () => [
                              SidebarMenuItem(
                                'Fast Ide',
                                icon: Codicons.window,
                                detail: clientEnglish ? 'Read-only' : '只读',
                                checked: true,
                                onSelected: openFastIde,
                              ),
                              SidebarMenuItem(
                                ui('项目文件'),
                                icon: Codicons.files,
                                onSelected: () => side('文件'),
                              ),
                              SidebarMenuItem(
                                ui('变更'),
                                icon: Codicons.sourceControl,
                                onSelected: () => side('变更'),
                              ),
                              const SidebarMenuItem.divider(),
                              SidebarMenuItem(
                                ui('设备管理'),
                                icon: Codicons.deviceDesktop,
                                onSelected: manageDevices,
                              ),
                              SidebarMenuItem(
                                ui('远程屏幕'),
                                icon: Codicons.remote,
                                onSelected: screen,
                              ),
                            ],
                          )
                  else if (project != null)
                    tool(
                      Codicons.window,
                      fastIde ? l10n.workspaceBackToChat : 'Fast Ide',
                      fastIde ? closeDock : openFastIde,
                    )
                  else
                    tool(Codicons.deviceDesktop, ui('设备管理'), manageDevices),
                  const SizedBox(width: 10),
                  if (Platform.isWindows) caption(context),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
