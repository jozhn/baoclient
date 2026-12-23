part of 'main.dart';

/// Link sends a snapshot, not account controls. Refresh is acknowledged by
/// the RPC; the new values arrive separately in the session update.
class RemoteQuota extends StatelessWidget {
  const RemoteQuota(
    this.c, {
    super.key,
    this.onOpen,
    this.onTick,
    this.now = DateTime.now,
  });

  final Controller c;
  final VoidCallback? onOpen, onTick;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    final update = c.update;
    final quota = update?.quota;
    final accounts = _quotaRows(quota?['accounts']);
    if (!c.online ||
        update == null ||
        update.session != c.session ||
        accounts.isEmpty) {
      return const SizedBox.shrink();
    }
    final model = update.choices.where((o) => o.kind == 'model').firstOrNull;
    return _QuotaPill(
      key: ValueKey((c, c.selection, model?.selected, quota?['provider'])),
      controller: c,
      snapshot: update,
      now: now,
      // Link forces a refresh. For Claude's own windows this can launch
      // an agent, so leave that to an explicit click. Plugins can also
      // omit the account name; distinguish those by their model ref.
      autoRefresh:
          parsePluginModelRef(model?.selected) != null ||
          accounts.length > 1 ||
          accounts.single.keys.any((key) => key != 'windows'),
      onOpen: onOpen,
      onTick: onTick,
      provider: _quotaText(quota?['provider']),
      back: _quotaTime(quota?['back']),
      accounts: accounts,
    );
  }
}

List<Json> _quotaRows(Object? value) =>
    value is List ? value.whereType<Json>().toList() : const [];

String _quotaText(Object? value) => value is String ? value.trim() : '';

DateTime? _quotaTime(Object? value) =>
    value is int && value > 0 && value <= 8640000000000000
    ? DateTime.fromMillisecondsSinceEpoch(value)
    : null;

// A reset is not a measurement. In particular, Link substitutes 100 for
// expired Claude windows. Only trust a new account sample past a boundary.
DateTime? _quotaExpiry(Json account, DateTime? back, [Json? window]) {
  final until = _quotaTime(account['until']) ?? back;
  final deadline = _quotaTime(window?['resets']) ?? until;
  final at = _quotaTime(account['at']);
  final left = window?['left'];
  if (at != null &&
      deadline != null &&
      !at.isBefore(deadline) &&
      (window == null || left is num && left > 0)) {
    return null;
  }
  return deadline;
}

// Shared by the pill, its overlay and the context usage meters. Preserve
// window order and names without changing the controller's snapshot.
List<Json> _quotaWindows(Json account, DateTime now, DateTime? back) => [
  for (final w in _quotaRows(account['windows']))
    if (_quotaExpiry(account, back, w) case final at? when !at.isAfter(now))
      {...w, 'left': null}
    else
      w,
];

// Never expose email domains, account IDs or raw provider error messages.
// Keep the ordinal to distinguish accounts even when masked names collide.
String _quotaName(Json account, int index) {
  final local = _quotaText(account['name']).split('@').first.characters;
  final prefix = local.take(local.length > 3 ? 2 : 1);
  return local.isEmpty ? '#${index + 1}' : '$prefix*** #${index + 1}';
}

class _QuotaPill extends StatefulWidget {
  const _QuotaPill({
    required super.key,
    required this.controller,
    required this.snapshot,
    required this.now,
    required this.autoRefresh,
    required this.onOpen,
    required this.onTick,
    required this.provider,
    required this.back,
    required this.accounts,
  });

  final Controller controller;
  final LinkSessionUpdate snapshot;
  final DateTime Function() now;
  final bool autoRefresh;
  final VoidCallback? onOpen, onTick;
  final String provider;
  final DateTime? back;
  final List<Json> accounts;

  @override
  State<_QuotaPill> createState() => _QuotaPillState();
}

class _QuotaPillState extends State<_QuotaPill> with WidgetsBindingObserver {
  final region = Object();
  final focus = FocusNode();
  bool open = false, refreshing = false, failed = false;
  Timer? timer;
  DateTime? requestedThrough;
  bool hidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    hidden = _hidden(WidgetsBinding.instance.lifecycleState);
    watch();
  }

  @override
  void didUpdateWidget(_QuotaPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshot != widget.snapshot) watch();
  }

  bool _hidden(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    hidden = _hidden(state);
    tick();
  }

  void tick() {
    if (!hidden) {
      setState(() {});
      // The context panel displays the same windows outside this subtree.
      widget.onTick?.call();
    }
    watch();
  }

  void watch() {
    timer?.cancel();
    if (hidden) return;
    final now = widget.now();
    // Keep relative time labels current, but wake earlier at an exact reset.
    var next = now.add(const Duration(minutes: 1));
    DateTime? due;
    void check(DateTime? at, {bool ask = true}) {
      if (at == null) return;
      if (at.isAfter(now)) {
        if (at.isBefore(next)) next = at;
      } else if (ask && (due == null || at.isAfter(due!))) {
        due = at;
      }
    }

    for (final a in widget.accounts) {
      final enabled = a['off'] != true;
      final at = _quotaTime(a['at']);
      if (widget.back case final back?) {
        check(back, ask: enabled && (at == null || at.isBefore(back)));
      }
      check(_quotaExpiry(a, widget.back), ask: enabled);
      for (final w in _quotaRows(a['windows'])) {
        check(_quotaExpiry(a, widget.back, w), ask: enabled);
      }
    }
    // Timer rounds down to milliseconds. Round up instead of spinning in
    // the final fraction of a millisecond before a reset.
    final delay = next.difference(now).inMicroseconds;
    timer = Timer(Duration(milliseconds: (delay + 999) ~/ 1000), tick);
    final deadline = due;
    if (!widget.autoRefresh || deadline == null || alreadyAsked(deadline)) {
      return;
    }
    // The same stale payload can arrive on every streamed word, including
    // after a failed refresh. Only a later deadline can trigger another RPC.
    final snapshot = widget.snapshot;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          hidden ||
          !widget.controller.online ||
          widget.controller.update != snapshot ||
          widget.controller.session != snapshot.session ||
          alreadyAsked(deadline)) {
        return;
      }
      requestedThrough = widget.now();
      unawaited(refresh());
    });
  }

  bool alreadyAsked(DateTime deadline) =>
      requestedThrough != null && !deadline.isAfter(requestedThrough!);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    focus.dispose();
    super.dispose();
  }

  void toggle() {
    if (!open) {
      widget.onOpen?.call();
      focus.requestFocus();
    }
    setState(() => open = !open);
  }

  Future<void> refresh() async {
    if (refreshing) return;
    setState(() {
      refreshing = true;
      failed = false;
    });
    try {
      await widget.controller.act(LinkMethods.quota);
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final zh = l.localeName.startsWith('zh');
    final error = zh ? '额度刷新失败' : 'Quota refresh failed';
    final now = widget.now();
    final back = widget.back;
    final accounts = [
      for (final a in widget.accounts)
        {...a, 'windows': _quotaWindows(a, now, back)},
    ];
    final multiple = accounts.length > 1;
    final enabled = accounts.where((a) => a['off'] != true);
    DateTime? until(Json a) {
      final at = _quotaTime(a['until']);
      return at != null && at.isAfter(now) ? at : null;
    }

    final allOut = back != null && back.isAfter(now);
    final candidates = enabled.where((a) => until(a) == null);
    final unknown =
        !allOut &&
        candidates.any((a) {
          final deadline = _quotaExpiry(a, back);
          return deadline != null && !deadline.isAfter(now) ||
              _quotaRows(a['windows']).any((w) => w['left'] == null);
        });
    final free = allOut ? 0 : candidates.length;
    final available = unknown
        ? null
        : l.quotaBarAvailable(free, enabled.length);
    final status = allOut
        ? l.quotaBarAllOut(resetTime(back, l, now: now))
        : free == 0
        ? l.quotaBarNone
        : null;
    // A lone plan can report windows without identifying any account.
    final current = accounts.where((a) => a['current'] == true).firstOrNull;
    final selected = current ?? (multiple ? null : accounts.single);
    final windows = _quotaRows(selected?['windows']);
    final warning =
        status != null ||
        selected?['off'] == true ||
        selected != null && until(selected) != null ||
        windows.any((w) => w['left'] is num && w['left'] <= 10);
    final label = [
      if (status != null)
        status
      else ...[
        if (multiple && available != null) available,
        if (multiple && available == null && current == null)
          l.modelsAccountQuotaUnknown,
        if (multiple && current != null)
          _quotaName(current, accounts.indexOf(current)),
        if (selected?['off'] == true)
          l.modelsAccountDisabled
        else if (selected != null && until(selected) != null)
          l.quotaBarBackAt(resetTime(until(selected)!, l, now: now))
        else if (selected != null && windows.isEmpty)
          l.modelsAccountQuotaUnknown
        else
          for (final (i, w) in windows.indexed) _quotaWindow(l, w, i),
      ],
    ].join(' · ');
    final heading = widget.provider.isEmpty
        ? l.modelsAccounts
        : widget.provider;
    final color = warning ? AppColors.caution : AppColors.textMuted;
    return CallbackShortcuts(
      bindings: {
        if (open) const SingleActivator(LogicalKeyboardKey.escape): toggle,
      },
      child: FloatingLayer(
        visible: open,
        placement: (side: FloatingSide.top, align: FloatingAlign.end),
        tapRegionGroupId: region,
        onTapOutside: () {
          if (open) toggle();
        },
        builder: (_) => OpticalDialogSurface.wrap(
          width: 336,
          constraints: const BoxConstraints(maxHeight: 420),
          borderRadius: BorderRadius.circular(8),
          showTopHighlight: false,
          showTopAura: false,
          withMaterial: true,
          fallbackDecoration: BoxDecoration(
            color: IdeMenuColors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: IdeMenuColors.border),
          ),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.fromLTRB(12, 6, 10, 12),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: AppColors.text,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            heading,
                            if (multiple && enabled.isNotEmpty) ?available,
                          ].join(' · '),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        tooltip: l.quotaBarRefresh,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                        padding: EdgeInsets.zero,
                        iconSize: 15,
                        color: AppColors.text,
                        onPressed: refreshing ? null : refresh,
                        icon: Icon(
                          refreshing ? Codicons.clock : Codicons.refresh,
                        ),
                      ),
                    ],
                  ),
                  if (status != null)
                    Text(status, style: TextStyle(color: color)),
                  if (failed)
                    Text(
                      error,
                      style: TextStyle(color: themeColors['errorForeground']),
                    ),
                  for (final (i, a) in accounts.indexed)
                    _quotaAccount(l, a, i, multiple, until(a), now, error),
                ],
              ),
            ),
          ),
        ),
        child: TapRegion(
          groupId: region,
          child: IdeHover(
            message: '$heading · $label',
            position: IdeHoverPosition.above,
            child: LayoutBuilder(
              builder: (_, bounds) {
                final compact = bounds.maxWidth < 72;
                final radius = BorderRadius.circular(11);
                final icon = Icon(
                  warning ? Codicons.warning : Codicons.dashboard,
                  size: 13,
                  color: color,
                );
                return TextButton(
                  focusNode: focus,
                  onPressed: toggle,
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: color,
                  ),
                  child: HoverBuilder(
                    builder: (_, hovered) => OpticalControlSurface(
                      tier: OpticalControlTier.menuTrigger,
                      hovered: hovered,
                      selected: open,
                      height: 22,
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 0 : 6,
                      ),
                      borderRadius: radius,
                      fallbackDecoration: BoxDecoration(
                        color: open
                            ? themeColors['toolbar.activeBackground']
                            : hovered
                            ? themeColors['toolbar.hoverBackground']
                            : Colors.transparent,
                        borderRadius: radius,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (compact)
                            Flexible(child: FittedBox(child: icon))
                          else ...[
                            icon,
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: color,
                                  fontSize: 12,
                                  fontWeight: FontWeight.normal,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

String _quotaWindow(AppLocalizations l, Json window, int index) {
  final minutes = window['minutes'];
  final label = [
    if (minutes is int && minutes > 0)
      minutes % 60 != 0
          ? l.modelsDurationMinutes(minutes)
          : quotaWindowName(l, minutes),
    if (_quotaText(window['name']).isNotEmpty) _quotaText(window['name']),
  ].join(' ');
  final name = label.isNotEmpty
      ? label
      : index == 0
      ? l.modelsQuotaShortWindow
      : l.modelsQuotaLongWindow;
  final left = window['left'];
  return left is num && left >= 0 && left <= 100
      ? l.quotaBarWindowLeft(quotaLabelBeforeText(l, name), left.round())
      : '$name · ${l.modelsAccountQuotaUnknown}';
}

Widget _quotaLine(AppLocalizations l, Json window, int index, DateTime now) {
  final text = [
    _quotaWindow(l, window, index),
    if (_quotaTime(window['resets']) case final reset? when reset.isAfter(now))
      quotaResets(l, reset, now),
  ].join(' · ');
  final left = window['left'];
  if (left is! num || !left.isFinite || left < 0 || left > 100) {
    return Text(text);
  }
  final track = Color.alphaBlend(
    AppColors.textFaint.withValues(alpha: .22),
    IdeMenuColors.background,
  );
  final tint = left <= 10
      ? themeColors['errorForeground']
      : left <= 30
      ? AppColors.caution
      : AppColors.added;
  final bg = track.computeLuminance() + .05;
  final fg = Color.alphaBlend(tint, track).computeLuminance() + .05;
  final color = fg / bg >= 3 || bg / fg >= 3
      ? tint
      : bg > .22
      ? Colors.black
      : Colors.white;
  return Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Row(
      children: [
        ExcludeSemantics(
          child: SizedBox(
            width: 72,
            child: LinearProgressIndicator(
              minHeight: 4,
              value: left / 100,
              color: color,
              backgroundColor: track,
              borderRadius: BorderRadius.circular(2),
              stopIndicatorRadius: 0,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 11.5))),
      ],
    ),
  );
}

Widget _quotaAccount(
  AppLocalizations l,
  Json account,
  int index,
  bool multiple,
  DateTime? until,
  DateTime now,
  String error,
) {
  final windows = _quotaRows(account['windows']);
  final plan = _quotaText(account['plan']);
  final at = _quotaTime(account['at']);
  final muted = TextStyle(color: AppColors.textMuted, fontSize: 11);
  final title = [
    if (multiple || _quotaText(account['name']).isNotEmpty)
      _quotaName(account, index),
    if (account['current'] == true) l.quotaBarThisChat,
    if (plan.isNotEmpty) plan,
  ].join(' · ');
  return Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty)
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (account['off'] == true || until != null)
          Text(
            [
              if (account['off'] == true) l.modelsAccountDisabled,
              if (until != null)
                l.quotaBarBackAt(resetTime(until, l, now: now)),
            ].join(' · '),
            style: TextStyle(color: AppColors.caution),
          ),
        if (windows.isEmpty) Text(l.modelsAccountQuotaUnknown, style: muted),
        for (final (i, w) in windows.indexed) _quotaLine(l, w, i, now),
        if (_quotaText(account['error']).isNotEmpty)
          Text(error, style: TextStyle(color: themeColors['errorForeground'])),
        if (at != null)
          Text(
            l.modelsQuotaLastUpdated(resetTime(at, l, now: now)),
            style: muted,
          ),
      ],
    ),
  );
}
