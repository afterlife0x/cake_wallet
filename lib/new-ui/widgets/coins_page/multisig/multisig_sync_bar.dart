import "package:cake_multisig/multisig_app.dart";
import "package:cake_wallet/di.dart";
import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/top_bar_widget/sync_bar.dart";
import "package:cake_wallet/src/screens/settings/manage_nodes_page.dart";
import "package:cake_wallet/src/widgets/cake_image_widget.dart";
import "package:flutter/material.dart";
import "package:modal_bottom_sheet/modal_bottom_sheet.dart";

/// The selected multisig group's sync, drawn exactly as [SyncBar] draws a
/// wallet's: same pill, colors, icons and localized titles, and the same tap
/// (the node settings, which multisig groups share with the wallets).
///
/// It does not use Cake's `SyncStatus` types: `SyncingSyncStatus` keeps
/// global ETA history for the wallet being synced, which a group's sync must
/// not disturb.
class MultisigSyncBar extends StatelessWidget {
  const MultisigSyncBar({super.key, required this.state});

  final MultisigSyncState state;

  bool get _failed =>
      state.phase == MultisigSyncPhase.failed || state.phase == MultisigSyncPhase.timedOut;

  String _title(BuildContext context) => switch (state.phase) {
        MultisigSyncPhase.connecting => S.of(context).sync_connecting,
        MultisigSyncPhase.syncing => state.blocksLeft == 1
            ? S.of(context).block_remaining
            : S.of(context).Blocks_remaining("${state.blocksLeft ?? ""}"),
        MultisigSyncPhase.synced => S.of(context).sync_synced,
        MultisigSyncPhase.failed => S.of(context).sync_offline,
        MultisigSyncPhase.timedOut => S.of(context).sync_timed_out,
      };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final title = _title(context);
    final Color textColor = _failed
        ? colors.error
        : state.phase == MultisigSyncPhase.synced
            ? SyncBar.syncedColor
            : colors.onSurfaceVariant;
    final Widget? icon = state.phase == MultisigSyncPhase.synced
        ? const Icon(Icons.check, color: SyncBar.syncedColor, size: 12)
        : _failed
            ? CakeImageWidget(
                imageUrl: "assets/new-ui/warning.svg",
                colorFilter: ColorFilter.mode(colors.error, BlendMode.srcIn),
              )
            : null;

    return Semantics(
      button: true,
      label: title,
      hint: S.of(context).manage_nodes,
      onTap: () => _openNodeManagement(context),
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: () => _openNodeManagement(context),
          child: Container(
            height: 36,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9999),
              border: _failed ? null : Border.all(color: colors.surfaceContainerHigh, width: 1),
              color: _failed ? colors.errorContainer.withAlpha(64) : null,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              spacing: 8,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) icon,
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: textColor),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openNodeManagement(BuildContext context) {
    CupertinoScaffold.showCupertinoModalBottomSheet(
      context: context,
      barrierColor: Colors.black.withAlpha(85),
      builder: (context) => FractionallySizedBox(
        child: Material(child: getIt.get<ManageNodesPage>(param1: false)),
      ),
    );
  }
}
