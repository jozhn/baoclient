part of 'main.dart';

// The picker leaves focus in its editor. Give it the key before Enter
// sends a draft or Esc cancels an inline edit.
FocusNode _composerFocus(TextEditingController input) => FocusNode(
  onKeyEvent: (_, event) => input.value.composing.isCollapsed
      ? FloatingRegistry.handleKey(event) ?? KeyEventResult.ignored
      : KeyEventResult.ignored,
);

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
    final brand = kind == 'model'
        ? ModelBrand.ofModel(o.label) ?? ModelBrand.ofModel(o.id)
        : null;
    Widget logo(double size, Color color) => SvgPicture.asset(
      'assets/model_icons/$brand.svg',
      package: 'baocode',
      height: size,
      width: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
    final group = o.group == null
        ? null
        : KernelOptionGroup(
            o.group!,
            o.groupLabel ?? o.group!,
            iconBuilder:
                brand != null && o.groupLabel?.toLowerCase() == 'chatgpt'
                ? logo
                : null,
          );
    final result = KernelOption(
      o.id,
      o.label,
      icon,
      description,
      group: group,
      caution:
          o.caution || (kind == 'permission' && o.id == 'bypassPermissions'),
      iconBuilder: brand == null ? null : logo,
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
    final choices = {
      for (final ch in c.update?.choices ?? <LinkChoice>[])
        if (ch.options.isNotEmpty) ch.kind: ch,
    };
    void choose(String kind, KernelOption o) => guard(() async {
      if (o.caution &&
          !await confirm(
            context,
            o.label,
            o.description,
            Localizations.localeOf(context).languageCode == 'zh'
                ? '继续'
                : 'Continue',
          )) {
        return;
      }
      if (!context.mounted || c.selection != selection) return;
      await c.act(LinkMethods.choose, {'kind': kind, 'option': o.id});
    });
    List<KernelOption> optionsFor(LinkChoice ch) => [
      for (final o in ch.options) option(context, ch.kind, o),
    ];
    ModelSettingChoice setting(LinkChoice ch) {
      final options = optionsFor(ch);
      return ModelSettingChoice(
        kind: KernelChoiceKind.values.byName(ch.kind),
        options: options,
        selected: options.where((o) => o.id == ch.selected).firstOrNull,
        toggle: ch.kind == 'fast' && options.length == 1,
        onSelected: (o) => choose(ch.kind, o),
      );
    }

    const settingsKeys = ['context', 'effort', 'fast'];
    final settings = [
      for (final k in settingsKeys)
        if (choices[k] case final ch?) setting(ch),
    ];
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

      final permission = ch.kind == 'permission';
      final pickerLabel = [
        if (model &&
            options.any(
              (o) => o.group != selected.group && o.label == selected.label,
            ))
          ?selected.group?.label,
        selected.label,
        if (model)
          for (final s in settings)
            if (s.selected case final value?
                when s.kind != KernelChoiceKind.context ||
                    value != s.options.first)
              value.label,
      ].join(' · ');
      return ComposerPicker(
        key: ValueKey(ch.kind),
        tapRegionGroupId: tapRegionGroupId,
        options: options,
        selected: selected,
        label: pickerLabel,
        emphasized: ch.kind == 'mode',
        focusNode: focus,
        title: permission ? l10n.composerApprovalTitle('Claude Code') : null,
        menuWidth: permission
            ? 290
            : model
            ? 260
            : 248,
        describes: !model,
        alwaysShowGroups: model && options.any((o) => o.group != null),
        searchPlaceholder: model ? l10n.modelsSearch : null,
        footers: [
          if (model)
            (label: l10n.modelsManage, icon: Icons.tune_rounded, onTap: manage),
        ],
        tooltip: model
            ? l10n.composerPickModel
            : ch.kind == 'mode'
            ? l10n.composerSetMode
            : null,
        settingsOf: model
            ? (o) => o.id == ch.selected ? settings : const []
            : null,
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
