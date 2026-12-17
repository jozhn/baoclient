part of 'main.dart';

/// A compact workbench row supporting an optional second line.
class ControlRow extends StatelessWidget {
  const ControlRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onContextMenu,
    this.selected = false,
    this.tileColor,
  });
  final Widget title;
  final Widget? subtitle, leading, trailing;
  final VoidCallback? onTap;
  final ValueChanged<Offset>? onContextMenu;
  final bool selected;
  final Color? tileColor;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: tileColor ?? Colors.transparent,
    child: IdeListRow(
      height: subtitle == null ? 32 : 46,
      selected: selected,
      keepSelectionActive: true,
      onTap: onTap,
      onContextMenu: onContextMenu,
      builder: (_, hover) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 7)],
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DefaultTextStyle.merge(
                    style: TextStyle(
                      fontSize: 12.5,
                      color: hover
                          ? IdeListColors.hoverForeground
                          : AppColors.text,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    child: title,
                  ),
                  if (subtitle != null)
                    DefaultTextStyle.merge(
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      child: subtitle!,
                    ),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    ),
  );
}

Widget toggleRow({
  required Text title,
  required bool value,
  required ValueChanged<bool> onChanged,
}) => ControlRow(
  title: title,
  onTap: () => onChanged(!value),
  trailing: IdeSwitch(
    value: value,
    semanticLabel: title.data!,
    onChanged: onChanged,
  ),
);
Widget checkRow({
  required Text title,
  Widget? subtitle,
  required bool value,
  required ValueChanged<bool> onChanged,
}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 5),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      IdeCheckbox(
        label: title.data!,
        checked: value,
        onChanged: () => onChanged(!value),
      ),
      if (subtitle != null)
        Padding(
          padding: const EdgeInsets.only(left: 23),
          child: DefaultTextStyle.merge(
            style: small.copyWith(color: AppColors.textMuted),
            child: subtitle,
          ),
        ),
    ],
  ),
);

class Field extends StatefulWidget {
  const Field({
    super.key,
    this.initialValue = '',
    this.placeholder,
    this.autofocus = false,
    this.maxLines = 1,
    this.onChanged,
  });
  final String initialValue;
  final String? placeholder;
  final bool autofocus;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  @override
  State<Field> createState() => _FieldState();
}

class _FieldState extends State<Field> {
  late final ctrl = TextEditingController(text: widget.initialValue);
  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IdeInputBox(
    controller: ctrl,
    autofocus: widget.autofocus,
    maxLines: widget.maxLines,
    onChanged: widget.onChanged,
    placeholder: widget.placeholder,
    radius: Islands.controlRadius,
  );
}
