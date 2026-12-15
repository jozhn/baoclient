part of 'main.dart';

class _RemoteAgent implements PaletteAgent {
  _RemoteAgent(this.session, this.project, this.shownStatus);
  final SessionSummary session;
  @override
  final Project project;
  @override
  final ThreadStatus shownStatus;
  @override
  String get id => session.id;
  @override
  DateTime get updatedAt => session.updatedAt;
  @override
  String localizedTitle(AppLocalizations l10n) =>
      session.title.isEmpty ? l10n.agentUntitled : session.title;
}

// Only index messages already received. Opening other sessions to fetch
// text would change their read state and subscriptions on the paired host.
class _LoadedMessages implements ConversationSearch {
  _LoadedMessages(this.c);
  final Controller c;
  @override
  Future<void> prepare() async {}
  @override
  Future<List<ConversationHit>> search(String query, {int limit = 50}) async {
    final id = c.session;
    final hits = <ConversationHit>[];
    if (id != null && c.bot == null) {
      for (final text in c.messageText) {
        if (findIn(id, text, query) case final hit?) {
          hits.add(hit);
          break;
        }
      }
    }
    for (final key in c.recentText.keys.toList().reversed) {
      if (hits.length >= limit) break;
      if (key == id) continue;
      if (findIn(key, c.recentText[key]!, query) case final hit?) {
        hits.add(hit);
      }
    }
    return hits;
  }
}

extension _Palette on _WorkbenchState {
  Future<void> showPalette() async {
    if (searching || !c.online) return;
    final state = c.state!;
    final device = c.device;
    final projects = {for (final p in state.projects) p.id: p};
    final project = projects[c.project];
    final labels = AppLocalizations.of(context)!;
    final sessions = [...state.sessions]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final agents = [
      for (final s in sessions)
        _RemoteAgent(
          s,
          Project(projects[s.project]?.name ?? s.project, s.project),
          switch (s.status) {
            LinkSessionStatus.running => ThreadStatus.running,
            LinkSessionStatus.needsInput => ThreadStatus.needsInput,
            _ => c.isUnread(s) ? ThreadStatus.unread : ThreadStatus.idle,
          },
        ),
    ];
    final mod = Platform.isMacOS ? '⌘' : 'Ctrl+';
    final actions = [
      PaletteAction(
        id: 'new',
        label: labels.sidebarNewAgent,
        icon: Codicons.add,
        keybinding: '${mod}N',
        run: newChat,
      ),
      PaletteAction(
        id: 'skills',
        label: labels.sidebarCustomize,
        icon: Codicons.plug,
        run: () {
          if (!skills) showSkills();
        },
      ),
      PaletteAction(
        id: 'settings',
        label: labels.cmdOpenSettings,
        icon: Codicons.settingsGear,
        keybinding: '$mod,',
        run: manageDevices,
      ),
      PaletteAction(
        id: 'theme',
        label: labels.cmdColorTheme,
        icon: Codicons.symbolColor,
        keybinding: Platform.isMacOS ? '⌘K ⌘T' : 'Ctrl+K Ctrl+T',
        run: chooseColorTheme,
      ),
      PaletteAction(
        id: 'screen',
        label: ui('远程屏幕'),
        icon: Codicons.deviceDesktop,
        run: screen,
      ),
      if (project != null) ...[
        PaletteAction(
          id: 'files',
          label: ui('项目文件'),
          icon: Codicons.files,
          run: () => side('文件'),
        ),
        PaletteAction(
          id: 'changes',
          label: ui('变更'),
          icon: Codicons.sourceControl,
          run: () => side('变更'),
        ),
      ],
    ];
    final settings = [
      for (final item in _Section.values)
        PaletteAction(
          id: 'settings.${item.name}',
          label: clientEnglish ? item.en : item.zh,
          icon: item.icon,
          matchesKeyword: item.matches,
          run: () => openSettings(item),
        ),
    ];
    final root = paths.join(paths.current, project?.name ?? 'project');
    final indexedPaths = <String, String>{};
    final index = project == null
        ? null
        : IdeFileIndex(
            IdeFileService(root),
            root,
            lister: (_, base) async {
              final result = await c.call(LinkMethods.files, {
                'project': project.id,
              });
              for (final name
                  in (result['paths'] as List? ?? []).whereType<String>()) {
                final path = paths.joinAll([base, ...name.split('/')]);
                indexedPaths[path] = name;
              }
              return IdeFileListing(
                indexedPaths.keys.toList(),
                truncated: result['truncated'] == true,
              );
            },
          );
    void openAgent(PaletteAgent agent, [String? query]) {
      if (c.state?.sessions.any((s) => s.id == agent.id) != true) return;
      pendingSearch = query == null ? null : (id: agent.id!, query: query);
      if (c.session != agent.id || c.bot != null) {
        select(() => c.open(agent.id, agent.project.path));
      } else if (skills) {
        showSkills();
      }
      if (query != null) revealMatch();
    }

    scaffold.currentState?.closeDrawer();
    setSearching(true);
    VoidCallback? picked;
    try {
      await showIdeModal<void>(
        context,
        alignment: Alignment.topCenter,
        builder: (ctx) => DefaultAssetBundle(
          bundle: _PanelAssets.instance,
          child: SearchPalette(
            agents: agents,
            conversations: _LoadedMessages(c),
            files: index,
            actions: actions,
            settings: settings,
            recentActions: recentActions,
            onPick: (run) {
              picked = run;
              Navigator.of(ctx).pop();
            },
            onOpenAgent: openAgent,
            onFindInAgent: openAgent,
            onOpenFile: (path) {
              if (project?.id == c.project && indexedPaths.containsKey(path)) {
                side('文件', path: indexedPaths[path]);
              }
            },
            onRunAction: (action) {
              recentActions
                ..remove(action.id)
                ..insert(0, action.id);
              action.run();
            },
          ),
        ),
      );
    } finally {
      index?.dispose();
      if (mounted) setSearching(false);
    }
    if (mounted && c.online && c.device == device) picked?.call();
  }
}
