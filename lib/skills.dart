part of 'main.dart';

const _kinds = {
  'plugin': CustomizationKind.plugins,
  'mcp': CustomizationKind.mcps,
  'skill': CustomizationKind.skills,
  'agent': CustomizationKind.subagents,
};

class SkillsPage extends StatefulWidget {
  const SkillsPage(this.c, {super.key, required this.onClose});
  final Controller c;
  final VoidCallback onClose;
  @override
  State<SkillsPage> createState() => _SkillsPageState();
}

class _SkillsPageState extends State<SkillsPage> {
  final query = TextEditingController();
  String kind = 'skill';
  late String? project = widget.c.project;
  late Future<List<LinkExtension>> items = load();
  Future<List<LinkExtension>> load() async {
    final result = await widget.c.call(LinkMethods.extensions);
    return [
      for (final item in result['items'] as List)
        LinkExtension.fromJson(map(item)),
    ];
  }

  late final SearchQueryDebouncer search;

  @override
  void initState() {
    super.initState();
    search = SearchQueryDebouncer(query, onChanged: () => setState(() {}));
  }

  @override
  void dispose() {
    search.dispose();
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final projects = widget.c.state!.projects;
    final selected = projects.where((p) => p.id == project).firstOrNull;
    return Column(
      children: [
        SizedBox(
          height: AppMetrics.titleBarHeight,
          child: Row(
            children: [
              const SizedBox(width: 12),
              Text(
                l.customizeTitle,
                style: TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const Spacer(),
              tool(Codicons.close, l.commonClose, widget.onClose),
              const SizedBox(width: 8),
            ],
          ),
        ),
        Expanded(
          child: Island(
            color: AppColors.conversationSurface,
            child: WorkspaceWidthBuilder(
              builder: (context, side, _) => Column(
                children: [
                  WorkspaceSearchHeader(
                    controller: query,
                    placeholder: l.customizeSearchPlaceholder,
                    sideInset: side,
                    filters: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SidebarMenu(
                          width: 220,
                          items: () => [
                            SidebarMenuItem(
                              l.customizeUserOnly,
                              icon: Icons.person_outline_rounded,
                              checked: selected == null,
                              onSelected: () => setState(() => project = null),
                            ),
                            for (final p in projects)
                              SidebarMenuItem(
                                p.name,
                                icon: Icons.folder_outlined,
                                checked: p == selected,
                                onSelected: () =>
                                    setState(() => project = p.id),
                              ),
                          ],
                          builder: (_, menu) => CustomizeChip(
                            selected: menu.isOpen,
                            onTap: menu.open,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Codicons.globe,
                                  size: 13,
                                  color: AppColors.textMuted,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 160,
                                    ),
                                    child: Text(
                                      selected == null
                                          ? l.customizeUserOnly
                                          : '${l.customizeScopeUser} + ${selected.name}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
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
                        Container(
                          width: 1,
                          height: 16,
                          color: AppColors.partBorder,
                        ),
                        for (final k in _kinds.entries)
                          CustomizeChip(
                            selected: k.key == kind,
                            onTap: () => setState(() => kind = k.key),
                            child: Text(k.value.label(l)),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: FutureBuilder(
                      future: items,
                      builder: (_, snapshot) {
                        if (snapshot.hasError) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  l.customizeLoadFailed(
                                    describe(snapshot.error!),
                                  ),
                                  style: SettingsText.description,
                                ),
                                IdeButton(
                                  label: ui('刷新'),
                                  icon: Codicons.refresh,
                                  secondary: true,
                                  onPressed: () =>
                                      setState(() => items = load()),
                                ),
                              ],
                            ),
                          );
                        }
                        if (!snapshot.hasData) {
                          return Center(
                            child: Text(
                              ui('加载中…'),
                              style: SettingsText.description,
                            ),
                          );
                        }
                        return list(
                          l,
                          selected,
                          snapshot.data!,
                          search.text.trim().toLowerCase(),
                          side,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget list(
    AppLocalizations l,
    ProjectInfo? selected,
    List<LinkExtension> data,
    String search,
    double side,
  ) {
    final groups = <CustomizationScope, List<Customization>>{};
    if (search.isEmpty) {
      if (kind == 'plugin') {
        groups[CustomizationScope.plugin] = [];
      } else {
        groups[CustomizationScope.user] = [];
        if (selected != null) groups[CustomizationScope.project] = [];
      }
    }
    for (final item in data) {
      if (item.kind != kind ||
          (item.project != null &&
              (selected == null ||
                  (item.project != selected.id &&
                      item.project != selected.path)))) {
        continue;
      }
      if (!'${item.name} ${item.description}'.toLowerCase().contains(search)) {
        continue;
      }
      final scope =
          CustomizationScope.values.asNameMap()[item.scope] ??
          (item.project == null
              ? CustomizationScope.user
              : CustomizationScope.project);
      (groups[scope] ??= []).add(
        Customization(
          kind: _kinds[kind]!,
          scope: scope,
          name: item.name,
          path: '',
          editable: false,
          description: item.description,
          enabled: item.enabled,
        ),
      );
    }
    final scopes = CustomizationScope.values.where(groups.containsKey);
    final detailStyle = TextStyle(color: AppColors.textFaint, fontSize: 12);
    return ScrollEdgeFade(
      fadeLength: 28,
      child: ListView(
        key: ValueKey((kind, selected?.id, search)),
        padding: EdgeInsets.fromLTRB(side, 0, side, 32),
        children: [
          if (groups.isEmpty)
            Text(l.customizeNoMatches, style: SettingsText.description),
          for (final (i, scope) in scopes.indexed)
            if (groups[scope] case final rows?) ...[
              SizedBox(height: i == 0 ? 10 : 20),
              SizedBox(
                height: 26,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        scope.label(l),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text('${rows.length}', style: detailStyle),
                    if (selected != null &&
                        (scope == CustomizationScope.project ||
                            scope == CustomizationScope.local)) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          selected.name,
                          style: detailStyle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    l.customizeEmpty,
                    style: TextStyle(
                      color: AppColors.textFaint,
                      fontSize: 12.5,
                    ),
                  ),
                )
              else
                Container(
                  decoration: BoxDecoration(
                    color: themeColors['editorWidget.background'],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.partBorder),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final (i, item) in rows.indexed) ...[
                        if (i > 0) const Divider(),
                        readOnlyCustomization(item, () => details(l, item)),
                      ],
                    ],
                  ),
                ),
            ],
        ],
      ),
    );
  }

  void details(AppLocalizations l, Customization item) {
    showIdeModal<void>(
      context,
      builder: (_) => IdeModal(
        title: item.name,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  item.kind.label(l),
                  item.scope.label(l),
                  if (item.enabled != null)
                    item.enabled! ? l.customizeEnabled : l.customizeDisabled,
                ].join(' · '),
                style: SettingsText.description,
              ),
              const SizedBox(height: 12),
              SelectableText(
                item.description.isEmpty ? l.customizeEmpty : item.description,
                contextMenuBuilder: ideInputMenu,
                style: SettingsText.label,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
