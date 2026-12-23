part of 'main.dart';

const _kinds = {
  'skill': CustomizationKind.skills,
  'mcp': CustomizationKind.mcps,
  'agent': CustomizationKind.subagents,
  'plugin': CustomizationKind.plugins,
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
  final searchFocus = FocusNode();
  late final SearchQueryDebouncer search;
  late String? project = widget.c.project;
  late Future<List<LinkExtension>> items = load();
  CustomizationKind kind = CustomizationKind.skills;
  CustomizationKind? searchKind;
  Customization? open;

  Future<List<LinkExtension>> load() async {
    final result = await widget.c.call(LinkMethods.extensions);
    return [
      for (final item in result['items'] as List)
        LinkExtension.fromJson(map(item)),
    ];
  }

  @override
  void initState() {
    super.initState();
    search = SearchQueryDebouncer(
      query,
      onChanged: () => setState(() {
        // Search across all Link kinds until narrowed by a tab. Clearing the
        // query returns to the category the user was browsing before search.
        if (search.text.trim().isEmpty) searchKind = null;
      }),
    );
    HardwareKeyboard.instance.addHandler(handleKey);
  }

  void back() => setState(() => open = null);

  // Clicking a card need not move focus out of the workbench. Give Escape
  // one owner for the whole page, independent of which widget has focus.
  bool handleKey(KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (!mounted ||
        event is! KeyDownEvent ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        keys.isShiftPressed ||
        FloatingRegistry.isPopoverOpen ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (open != null) {
        back();
      } else if (searchFocus.hasFocus) {
        final composing = query.value.composing;
        if (composing.isValid && !composing.isCollapsed) return false;
        query.clear();
        searchFocus.unfocus();
      } else {
        widget.onClose();
      }
      return true;
    }
    if (event.logicalKey != LogicalKeyboardKey.slash ||
        open != null ||
        searchFocus.hasFocus ||
        FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return false;
    }
    searchFocus.requestFocus();
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(handleKey);
    search.dispose();
    searchFocus.dispose();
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
            child: switch (open) {
              final item? => details(l, item, selected),
              null => WorkspaceWidthBuilder(
                builder: (context, side, width) {
                  final available = width - 2 * side;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      header(l, selected, side, available),
                      Expanded(
                        child: FutureBuilder(
                          future: items,
                          builder: (_, snapshot) {
                            if (snapshot.hasError) {
                              return Center(
                                child: SingleChildScrollView(
                                  padding: EdgeInsets.all(side),
                                  child: Column(
                                    children: [
                                      Text(
                                        l.customizeLoadFailed(
                                          describe(snapshot.error!),
                                        ),
                                        style: SettingsText.description,
                                      ),
                                      IdeButton(
                                        label: l.commonRefresh,
                                        icon: Codicons.refresh,
                                        secondary: true,
                                        onPressed: () => setState(() {
                                          items = load();
                                        }),
                                      ),
                                    ],
                                  ),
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
                              side,
                              available,
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            },
          ),
        ),
      ],
    );
  }

  Widget header(
    AppLocalizations l,
    ProjectInfo? selected,
    double side,
    double width,
  ) {
    final compact = width < 680;
    final searching = search.text.trim().isNotEmpty;
    final scope = SidebarMenu(
      width: 228,
      items: () => [
        SidebarMenuItem(
          l.customizeUserOnly,
          icon: Icons.person_outline_rounded,
          checked: selected == null,
          onSelected: () => setState(() => project = null),
        ),
        for (final p in widget.c.state!.projects)
          SidebarMenuItem(
            p.name,
            icon: Icons.folder_outlined,
            checked: p == selected,
            onSelected: () => setState(() => project = p.id),
          ),
      ],
      builder: (_, menu) => HoverBuilder(
        cursor: SystemMouseCursors.click,
        builder: (_, hovered) => GestureDetector(
          onTap: menu.open,
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: hovered || menu.isOpen ? SettingsColors.hover : null,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Codicons.folder, size: 13, color: AppColors.textMuted),
                const SizedBox(width: 6),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      selected == null
                          ? l.customizeUserOnly
                          : '${l.customizeScopeUser} + ${selected.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SettingsText.description,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Codicons.chevronDown,
                  size: 12,
                  color: AppColors.textFaint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final field = CompactSearchField(
      controller: query,
      focusNode: searchFocus,
      placeholder: l.customizeSearchPlaceholder,
      expand: compact,
      onSubmit: search.flush,
      onClear: query.clear,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 20, side, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                l.sidebarCustomize,
                style: SettingsText.title.copyWith(fontSize: 20, height: 1.2),
              ),
              const SizedBox(width: 10),
              Flexible(child: scope),
              if (!compact) ...[const Spacer(), field],
            ],
          ),
          if (compact) ...[const SizedBox(height: 10), field],
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SettingsSegmented<CustomizationKind?>(
              value: searching ? searchKind : kind,
              options: [
                if (searching) (value: null, label: l.pluginsFilterAll),
                for (final k in _kinds.values) (value: k, label: k.label(l)),
              ],
              onChanged: (value) => setState(() {
                if (searching) {
                  searchKind = value;
                } else {
                  kind = value!;
                }
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget list(
    AppLocalizations l,
    ProjectInfo? selected,
    List<LinkExtension> data,
    double side,
    double width,
  ) {
    final filter = search.text.trim().toLowerCase();
    final category = filter.isEmpty ? kind : searchKind;
    final groups = <CustomizationScope, List<Customization>>{};
    if (filter.isEmpty) {
      if (kind == CustomizationKind.plugins) {
        groups[CustomizationScope.plugin] = [];
      } else {
        groups[CustomizationScope.user] = [];
        if (selected != null) groups[CustomizationScope.project] = [];
      }
    }
    final scopes = CustomizationScope.values.asNameMap();
    for (final item in data) {
      final type = _kinds[item.kind];
      if (type == null || (category != null && type != category)) continue;
      // Link hosts send either the project ID or its path.
      if (item.project != null &&
          item.project != selected?.id &&
          item.project != selected?.path) {
        continue;
      }
      if (filter.isNotEmpty &&
          !item.name.toLowerCase().contains(filter) &&
          !item.description.toLowerCase().contains(filter)) {
        continue;
      }
      final scope =
          scopes[item.scope] ??
          (item.project == null
              ? CustomizationScope.user
              : CustomizationScope.project);
      (groups[scope] ??= []).add(
        Customization(
          kind: type,
          scope: scope,
          name: item.name,
          path: '',
          editable: false,
          description: item.description,
          enabled: item.enabled,
        ),
      );
    }
    if (groups.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l.customizeNoMatches, style: SettingsText.description),
            TextButton(
              onPressed: query.clear,
              child: Text(l.pluginsClearSearch),
            ),
          ],
        ),
      );
    }
    return ScrollEdgeFade(
      child: CustomScrollView(
        key: PageStorageKey((category, selected?.id, filter)),
        slivers: [
          for (final scope in CustomizationScope.values)
            if (groups[scope] case final rows?) ...[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side + 4, 22, side, 10),
                sliver: SliverToBoxAdapter(
                  child: PluginSectionHeading(
                    title: scopeLabel(l, scope, selected),
                    count: rows.length,
                  ),
                ),
              ),
              if (rows.isEmpty)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  sliver: SliverToBoxAdapter(
                    child: SettingsCard(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            l.customizeEmpty,
                            style: SettingsText.description,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: width < 560 ? 1 : 2,
                      mainAxisExtent: 68,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                    ),
                    itemCount: rows.length,
                    itemBuilder: (_, i) => readOnlyCustomization(
                      rows[i],
                      () => setState(() => open = rows[i]),
                    ),
                  ),
                ),
            ],
          const SliverToBoxAdapter(child: SizedBox(height: 72)),
        ],
      ),
    );
  }

  String scopeLabel(
    AppLocalizations l,
    CustomizationScope scope,
    ProjectInfo? p,
  ) {
    final label = scope.label(l);
    return p != null &&
            (scope == CustomizationScope.project ||
                scope == CustomizationScope.local)
        ? '$label · ${p.name}'
        : label;
  }

  Widget details(
    AppLocalizations l,
    Customization item,
    ProjectInfo? selected,
  ) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) back();
      },
      child: PluginDetailFrame(
        handleEscape: false,
        title: item.name,
        backLabel: item.kind.label(l),
        fallbackIcon: item.kind.icon,
        onBack: back,
        children: [
          PluginDetailHero(
            title: item.name,
            fallbackIcon: item.kind.icon,
            description: [
              scopeLabel(l, item.scope, selected),
              if (item.enabled case final enabled?)
                enabled ? l.customizeEnabled : l.customizeDisabled,
              l.customizeReadOnlyShort,
            ].join(' · '),
          ),
          SelectableText(
            item.description.isEmpty ? l.customizeEmpty : item.description,
            contextMenuBuilder: ideInputMenu,
            style: SettingsText.label,
          ),
        ],
      ),
    );
  }
}
