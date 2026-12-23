part of 'main.dart';

// The picker leaves focus in its editor. Give it the key before Enter
// sends a draft or Esc cancels an inline edit.
FocusNode _composerFocus(TextEditingController input) => FocusNode(
  onKeyEvent: (_, event) => input.value.composing.isCollapsed
      ? FloatingRegistry.handleKey(event) ?? KeyEventResult.ignored
      : KeyEventResult.ignored,
);

Widget Function(double, Color) _modelLogo(String brand) =>
    (size, color) => SvgPicture.asset(
      'assets/model_icons/$brand.svg',
      package: 'baocode',
      height: size,
      width: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );

Widget _pluginLogo(double size, Color color) =>
    Icon(Icons.hub_outlined, size: size, color: color);

/// Keep Link option IDs unchanged. The desktop sends display strings in
/// its own language, so translate known choices at the rendering boundary.
class RemoteChoices extends StatelessWidget {
  const RemoteChoices(this.c, this.focus, {super.key, this.tapRegionGroupId});
  final Controller c;
  final FocusNode focus;
  final Object? tapRegionGroupId;

  KernelOption option(BuildContext context, String kind, LinkOption o) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final l10n = AppLocalizations.of(context)!;
    final icon = switch ((kind, o.id)) {
      ('mode', 'ask') => Icons.chat_bubble_outline_rounded,
      ('mode', 'plan') => Icons.checklist_rounded,
      ('mode', _) => Icons.all_inclusive_rounded,
      ('permission', 'default') => Icons.front_hand_outlined,
      ('permission', 'acceptEdits') => Icons.edit_note_rounded,
      ('permission', 'auto') => Icons.shield_outlined,
      ('permission', 'dontAsk') => Icons.do_not_disturb_on_outlined,
      ('permission', 'bypassPermissions') => Icons.gpp_maybe_outlined,
      ('permission', _) => Codicons.shield,
      ('fast', _) => Icons.bolt_rounded,
      ('effort', _) => Codicons.pulse,
      ('context', _) => Codicons.layers,
      _ => Codicons.sparkle,
    };
    final description = kind == 'mode'
        ? switch (o.id) {
            'agent' => zh ? '规划、编辑并运行代码' : 'Plan, edit and run code',
            'ask' => zh ? '讨论问题并提出修改建议' : 'Talk it through, suggest changes',
            'plan' => zh ? '先调研和规划，再实施' : 'Research and plan, then build',
            _ => o.description,
          }
        : o.description;
    final model = kind == 'model';
    final ref = model ? parsePluginModelRef(o.id) : null;
    final plugin = model ? parsePluginGroupId(o.group) ?? ref?.pluginId : null;
    final groupId = o.group ?? (plugin == null ? null : 'plugin:$plugin');
    final groupLabel = o.groupLabel?.trim();
    final source = groupLabel != null && groupLabel.isNotEmpty
        ? groupLabel
        : plugin ?? groupId;
    // Link carries labels, not plugin manifests or icon files. Use only
    // bundled assets; an unknown plugin has a neutral hub mark.
    final sourceBrand = model && source != null
        ? ModelBrand.ofModel(source) ??
              (plugin == null ? null : ModelBrand.ofModel(plugin))
        : null;
    final sourceIcon = plugin == 'antigravity'
        ? (double size, Color _) => Image.asset(
            'assets/provider_logos/antigravity.png',
            package: 'baocode',
            width: size,
            height: size,
          )
        : sourceBrand != null
        ? _modelLogo(sourceBrand)
        : plugin != null
        ? _pluginLogo
        : null;
    final brand = model
        ? ModelBrand.ofModel(o.label) ??
              ModelBrand.ofModel(ref?.modelId ?? o.id)
        : null;
    final group = groupId == null
        ? null
        : KernelOptionGroup(groupId, source!, iconBuilder: sourceIcon);
    final result = KernelOption(
      o.id,
      o.label,
      icon,
      description,
      group: group,
      caution:
          o.caution || (kind == 'permission' && o.id == 'bypassPermissions'),
      iconBuilder: brand != null ? _modelLogo(brand) : sourceIcon,
    );
    return kind == 'permission'
        ? localizedKernelOption(
            l10n,
            'claude-code',
            KernelChoiceKind.permission,
            result,
          )
        : result;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final selection = c.selection;
    const settingsKeys = ['context', 'effort', 'fast'];
    final choices = {
      for (final ch in c.update?.choices ?? <LinkChoice>[])
        if (ch.options.isNotEmpty) ch.kind: ch,
    };
    void choose(
      String kind,
      KernelOption o, {
      KernelOption? target,
      LinkChoice? setting,
      bool inspect = false,
    }) => guard(() async {
      bool current() => context.mounted && c.selection == selection && c.online;
      for (final option in [
        if (target != null && target.id != choices['model']?.selected) target,
        o,
      ]) {
        if (!current()) return;
        if (option.caution &&
            !await confirm(
              context,
              option.label,
              option.description,
              Localizations.localeOf(context).languageCode == 'zh'
                  ? '继续'
                  : 'Continue',
            )) {
          return;
        }
      }
      if (!current()) return;
      if (target != null) {
        if (c.switchingModel != null ||
            c.selectedModel != choices['model']?.selected) {
          return;
        }
        // A toggle means "invert", not "set". A host update while the
        // menu (or the confirmation dialog) was open can reverse its intent.
        if (kind == 'fast' && setting?.options.length == 1) {
          final latest = c
              .modelSettingsFor(target.id)
              ?.where((ch) => ch.kind == kind)
              .firstOrNull;
          if (latest == null ||
              latest.selected != setting?.selected ||
              latest.options.length != 1 ||
              latest.options.single.id != o.id) {
            return;
          }
        }
        await c.chooseModel(
          target.id,
          setting: (
            kind: kind,
            option: LinkOption(id: o.id, label: o.label, caution: o.caution),
          ),
        );
      } else if (kind == 'model') {
        if (c.switchingModel == o.id) return;
        await c.chooseModel(o.id);
        if (inspect &&
            current() &&
            c.switchingModel == null &&
            c.selectedModel == o.id &&
            !c.update!.choices.any(
              (ch) => settingsKeys.contains(ch.kind) && ch.options.isNotEmpty,
            )) {
          toast(ui('此模型没有可调整的设置。'));
        }
      } else {
        await c.act(LinkMethods.choose, {'kind': kind, 'option': o.id});
      }
    });
    List<KernelOption> optionsFor(LinkChoice ch) => [
      for (final o in ch.options) option(context, ch.kind, o),
    ];
    ModelSettingChoice setting(KernelOption model, LinkChoice ch) {
      final options = optionsFor(ch);
      return ModelSettingChoice(
        kind: KernelChoiceKind.values.byName(ch.kind),
        options: options,
        selected: options.where((o) => o.id == ch.selected).firstOrNull,
        toggle: ch.kind == 'fast' && options.length == 1,
        onSelected: (o) => choose(ch.kind, o, target: model, setting: ch),
      );
    }

    final settings = [for (final k in settingsKeys) ?choices[k]];
    List<ModelSettingChoice> settingsFor(KernelOption model) {
      final offered = model.id == choices['model']?.selected
          ? settings
          : c.modelSettingsFor(model.id);
      final loading = c.switchingModel != null;
      if (offered != null && !loading) {
        return [for (final ch in offered) setting(model, ch)];
      }

      // Link cannot inspect an inactive model. Only an explicit click may
      // switch it; the same open submenu then shows the host's actual list.
      return [
        ModelSettingChoice(
          kind: null,
          keepOpen: true,
          options: [
            KernelOption(
              'inspect',
              ui(loading ? '正在切换模型…' : '切换并查看设置'),
              Codicons.settingsGear,
              '',
            ),
          ],
          selected: null,
          onSelected: (_) {
            if (!loading) choose('model', model, inspect: true);
          },
        ),
      ];
    }

    Widget picker(LinkChoice ch) {
      final options = optionsFor(ch);
      final selected =
          options.where((o) => o.id == ch.selected).firstOrNull ??
          options.first;
      final model = ch.kind == 'model';
      Future<void> manage() async {
        final choice = await showIdeModal<KernelOption>(
          context,
          builder: (x) => IdeModal(
            title: l10n.modelsManage,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  clientEnglish
                      ? 'Select a model for this chat. Add models or change providers in BaoCode on the host computer.'
                      : '选择此对话的模型。添加模型或修改服务商配置，请在被控电脑的 BaoCode 中操作。',
                  style: SettingsText.description,
                ),
                gap,
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final o in options)
                        ControlRow(
                          selected: o.id == selected.id,
                          leading:
                              o.iconBuilder?.call(16, AppColors.text) ??
                              Icon(o.icon),
                          title: label(o.label),
                          subtitle: o.group == null
                              ? null
                              : label(o.group!.label),
                          trailing: o.id == selected.id
                              ? const Icon(Codicons.check)
                              : null,
                          onTap: () => Navigator.pop(x, o),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
        if (context.mounted && choice != null && choice.id != selected.id) {
          choose(ch.kind, choice);
        }
      }

      if (model) {
        return _RemoteModelPicker(
          key: ValueKey(selection),
          store: c.store,
          options: options,
          selected: selected,
          settingsOf: settingsFor,
          manage: manage,
          focus: focus,
          tapRegionGroupId: tapRegionGroupId,
          onSelected: (o) => choose(ch.kind, o),
        );
      }
      final permission = ch.kind == 'permission';
      return ComposerPicker(
        key: ValueKey(ch.kind),
        tapRegionGroupId: tapRegionGroupId,
        options: options,
        selected: selected,
        emphasized: ch.kind == 'mode',
        focusNode: focus,
        title: permission ? l10n.composerApprovalTitle('Claude Code') : null,
        menuWidth: permission ? 290 : 248,
        tooltip: ch.kind == 'mode' ? l10n.composerSetMode : null,
        onSelected: (o) => choose(ch.kind, o),
      );
    }

    return LayoutBuilder(
      builder: (_, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: PickersRow(
          maxWidth: box.maxWidth,
          children: [
            for (final k in [
              'mode',
              'permission',
              ...choices.keys.where(
                (k) =>
                    !['mode', 'permission', 'model'].contains(k) &&
                    (!choices.containsKey('model') ||
                        !settingsKeys.contains(k)),
              ),
              'model',
            ])
              if (choices[k] case final ch?) picker(ch),
          ],
        ),
      ),
    );
  }
}

/// One rail per kernel, not per upstream. Link sends only offered models;
/// no local plugin registry, credentials or model catalogue is consulted.
class _RemoteModelPicker extends StatefulWidget {
  const _RemoteModelPicker({
    super.key,
    required this.store,
    required this.options,
    required this.selected,
    required this.settingsOf,
    required this.onSelected,
    required this.manage,
    required this.focus,
    required this.tapRegionGroupId,
  });

  final LinkStore store;
  final List<KernelOption> options;
  final KernelOption selected;
  final List<ModelSettingChoice> Function(KernelOption) settingsOf;
  final ValueChanged<KernelOption> onSelected;
  final VoidCallback manage;
  final FocusNode focus;
  final Object? tapRegionGroupId;

  @override
  State<_RemoteModelPicker> createState() => _RemoteModelPickerState();
}

class _RemoteModelPickerState extends State<_RemoteModelPicker> {
  static const _primary = '_builtin';
  static const _orderKey = ModelPickerRailOrderSetting.settingKey;
  String? _viewed;
  bool _searching = false;
  List<String>? _pendingOrder;

  String _rail(KernelOption option) =>
      parsePluginGroupId(option.group?.id) ??
      parsePluginModelRef(option.id)?.pluginId ??
      _primary;

  List<String> get _order =>
      _pendingOrder ??
      ModelPickerRailOrderSetting.parse(widget.store.appearance[_orderKey]);

  void _reorder(List<String> visible) {
    final next = ModelPickerRailOrderSetting.merge(_order, visible);
    setState(() => _pendingOrder = next);
    guard(() async {
      try {
        await widget.store.appearance.update(_orderKey, next);
      } finally {
        if (mounted && identical(_pendingOrder, next)) {
          setState(() => _pendingOrder = null);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store.appearance,
    builder: (context, _) => _picker(context),
  );

  Widget _picker(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sources = <String, List<KernelOption>>{};
    for (final option in widget.options) {
      (sources[_rail(option)] ??= []).add(option);
    }
    final ids = {
      ..._order.where(sources.containsKey),
      if (sources.containsKey(_primary)) _primary,
      ...sources.keys,
    };
    final dual = ids.length > 1;
    final selected = widget.selected;
    final active = _rail(selected);
    if (!dual || (_viewed != null && !ids.contains(_viewed))) {
      _viewed = null;
      _searching = false;
    }
    final viewed = _viewed ?? active;
    final pane = sources[viewed]!;
    final singleDefault =
        viewed != _primary &&
        pane.length == 1 &&
        parsePluginModelRef(pane.single.id)?.modelId == pluginDefaultModelId;
    final List<KernelOption> options;
    if (_searching) {
      options = [for (final id in ids) ...sources[id]!];
    } else if (singleDefault) {
      final raw = pane.single;
      options = [
        KernelOption(
          raw.id,
          l10n.modelPickerDefaultModel,
          raw.icon,
          raw.description,
          group: raw.group,
          caution: raw.caution,
          iconBuilder: raw.iconBuilder,
        ),
      ];
    } else {
      options = pane;
    }

    final pluginDefault =
        parsePluginModelRef(selected.id)?.modelId == pluginDefaultModelId;
    final label = [
      if (pluginDefault)
        selected.group?.label ?? active
      else ...[
        if (sources[active]!.any(
          (o) => o.label == selected.label && o.group?.id != selected.group?.id,
        ))
          ?selected.group?.label,
        selected.label,
      ],
      for (final s in widget.settingsOf(selected))
        if (s.selected case final value?
            when s.kind != KernelChoiceKind.context || value != s.options.first)
          value.label,
    ].join(' · ');

    return ComposerPicker(
      key: const ValueKey('model'),
      options: options,
      selected: selected,
      label: label,
      pillIconBuilder: active == _primary ? null : selected.group?.iconBuilder,
      describes: false,
      settingsOf: widget.settingsOf,
      tooltip: l10n.composerPickModel,
      menuWidth: 340,
      railWidth: 180,
      searchPlaceholder: l10n.modelsSearch,
      alwaysShowGroups:
          _searching ||
          (viewed == _primary &&
              pane.any(
                (o) => o.group != null && o.group!.id != builtinProviderId,
              )),
      footers: [
        (
          label: l10n.modelsManage,
          icon: Icons.tune_rounded,
          onTap: widget.manage,
        ),
      ],
      railItems: [
        if (dual)
          for (final id in ids)
            if (id == _primary)
              ComposerPickerRailItem(
                id: id,
                label: 'Claude Code',
                iconBuilder: (size, _) => SvgPicture.asset(
                  'assets/provider_logos/claude.svg',
                  package: 'baocode',
                  width: size,
                  height: size,
                ),
              )
            else
              ComposerPickerRailItem(
                id: id,
                label: sources[id]!.first.group?.label ?? id,
                iconBuilder:
                    sources[id]!.first.group?.iconBuilder ?? _pluginLogo,
              ),
      ],
      activeRailId: dual ? active : null,
      viewedRailId: dual ? viewed : null,
      onRailViewed: dual
          ? (id) => setState(() {
              _viewed = id;
              _searching = false;
            })
          : null,
      onQueryChanged: dual
          ? (query) {
              final searching = query.trim().isNotEmpty;
              if (_searching != searching) {
                setState(() => _searching = searching);
              }
            }
          : null,
      onRailReordered: dual ? _reorder : null,
      onMenuOpenChanged: (open) => setState(() {
        _viewed = open ? active : null;
        _searching = false;
      }),
      tapRegionGroupId: widget.tapRegionGroupId,
      focusNode: widget.focus,
      onSelected: (option) => widget.onSelected(
        singleDefault && option.id == pane.single.id ? pane.single : option,
      ),
    );
  }
}
