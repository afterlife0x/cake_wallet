import "package:cake_wallet/new-ui/widgets/modal_grab_handle.dart";
import "package:cake_wallet/src/widgets/cake_image_widget.dart";
import "package:cake_wallet/src/widgets/new_list_row/list_Item_style_wrapper.dart";
import "package:flutter/material.dart";

/// The frame of the multisig sheets: the app's grab handle, a title, and
/// content that scrolls rather than being cut off on a small screen.
class MultisigSheetFrame extends StatelessWidget {
  const MultisigSheetFrame({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .9),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          gradient: LinearGradient(
            colors: [colors.surface, colors.surfaceDim],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ModalGrabHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 20),
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
                  ),
                ),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Rows grouped as in the app's lists: rounded at the ends, divided between.
class MultisigListSection extends StatelessWidget {
  const MultisigListSection({super.key, required this.rows});

  final List<MultisigListRow> rows;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (final (index, row) in rows.indexed)
            row._styled(isFirst: index == 0, isLast: index == rows.length - 1),
        ],
      );
}

/// One row of the multisig sheets, in the style of the app's list rows, with
/// a leading icon of one size and weight on every row.
class MultisigListRow extends StatelessWidget {
  const MultisigListRow({
    super.key,
    required this.leading,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailingText,
    this.semanticsLabel,
    this.selected = false,
    this.destructive = false,
    this.showArrow = true,
    this.isFirst = true,
    this.isLast = true,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final String? semanticsLabel;
  final VoidCallback onTap;

  /// Marks the row with a check instead of an arrow.
  final bool selected;
  final bool destructive;
  final bool showArrow;
  final bool isFirst;
  final bool isLast;

  MultisigListRow _styled({required bool isFirst, required bool isLast}) => MultisigListRow(
        key: key,
        leading: leading,
        title: title,
        subtitle: subtitle,
        trailingText: trailingText,
        semanticsLabel: semanticsLabel,
        onTap: onTap,
        selected: selected,
        destructive: destructive,
        showArrow: showArrow,
        isFirst: isFirst,
        isLast: isLast,
      );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = destructive ? colors.error : null;
    final subtitle = this.subtitle;
    final trailingText = this.trailingText;
    return Semantics(
      button: true,
      selected: selected,
      label: semanticsLabel,
      child: ListItemStyleWrapper(
        isFirstInSection: isFirst,
        isLastInSection: isLast,
        // Leading icon: the divider starts after it, as on the app's rows.
        iconPath: "",
        onTap: onTap,
        builder: (context, textStyle, labelStyle) => Row(
          spacing: 14,
          children: [
            IconTheme(
              data: IconThemeData(size: 22, color: accent ?? colors.onSurfaceVariant),
              child: SizedBox.square(dimension: 24, child: Center(child: leading)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textStyle.copyWith(
                          fontWeight: FontWeight.w500, color: accent ?? textStyle.color)),
                  if (subtitle != null)
                    Text(subtitle, style: labelStyle.copyWith(fontSize: 12)),
                ],
              ),
            ),
            if (trailingText != null) Text(trailingText, style: labelStyle),
            if (selected)
              Icon(Icons.check_rounded, color: colors.primary, size: 22)
            else if (showArrow)
              // As on the app's own rows.
              CakeImageWidget(
                imageUrl: "assets/new-ui/arrow_forward.svg",
                height: 14,
                color: colors.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }
}
