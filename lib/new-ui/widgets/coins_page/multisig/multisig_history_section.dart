import "package:cake_multisig/multisig_app.dart";
import "package:cake_wallet/entities/balance_display_mode.dart";
import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/assets_history/history_tile_base.dart";
import "package:cake_wallet/src/widgets/cake_image_widget.dart";
import "package:cake_wallet/view_model/dashboard/balance_view_model.dart";
import "package:flutter/material.dart";
import "package:flutter_mobx/flutter_mobx.dart";

/// The selected group's pending payments and history, in the same tiles as
/// the wallet's own history. One line per payment: change is not shown.
class MultisigHistorySection extends StatelessWidget {
  const MultisigHistorySection({super.key, required this.dashboard, required this.balance});

  final MultisigDashboard dashboard;

  /// The app's balance settings: in "hide balance" mode amounts show as
  /// "---", as in the wallet's history.
  final BalanceViewModel balance;

  static const _masked = "---";

  @override
  Widget build(BuildContext context) => Observer(builder: _build);

  Widget _build(BuildContext context) {
    final hidden = balance.displayMode == BalanceDisplayMode.hiddenBalance;
    String amount(BigInt value) => hidden ? _masked : formatXmr(value);
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final meta = dashboard.selected;
    final group = dashboard.selectedGroup;

    Widget message(String text) => Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Center(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
        );

    final children = <Widget>[];
    final error = meta == null ? dashboard.error : dashboard.errorFor(meta.id) ?? dashboard.error;
    if (error != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(error, style: textTheme.bodySmall?.copyWith(color: colors.error)),
        ),
      );
    }

    if (meta == null) {
      // The empty card explains what multisig is.
    } else if (group == null) {
      children.add(
        dashboard.unlocking
            ? const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Center(child: CircularProgressIndicator.adaptive()),
              )
            : dashboard.unlocked
                ? message(S.of(context).multisig_group_not_opened)
                : Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: FilledButton.tonalIcon(
                        onPressed: dashboard.unlocking ? null : dashboard.unlock,
                        icon: const Icon(Icons.lock_open),
                        label: Text(S.of(context).multisig_unlock_to_see),
                      ),
                    ),
                  ),
      );
    } else {
      final pending = dashboard.pendingOf(group);
      final activity = dashboard.activityOf(group);
      if (pending.isNotEmpty) {
        children.add(_header(context, S.of(context).multisig_pending));
        for (var i = 0; i < pending.length; i++) {
          final p = pending[i];
          final published = dashboard.isPublished(group, p);
          children.add(
            HistoryTileBase(
              title: S.of(context).sent,
              date: published
                  ? S.of(context).multisig_waiting_for_block
                  : S.of(context).multisig_being_signed,
              amount: "-${amount(p.payments)} XMR",
              amountFiat: S.of(context).multisig_fee(amount(p.fee)),
              leadingIcon: _icon(context, incoming: false, pending: true),
              roundedTop: i == 0,
              roundedBottom: i == pending.length - 1,
              bottomSeparator: i != pending.length - 1,
            ),
          );
        }
        children.add(const SizedBox(height: 18));
      }
      children.add(_header(context, S.of(context).history));
      if (activity.isEmpty) {
        children.add(
          message(
            dashboard.isSyncing(group.meta.id)
                ? S.of(context).multisig_syncing
                : S.of(context).multisig_history_empty,
          ),
        );
      }
      for (var i = 0; i < activity.length; i++) {
        final line = activity[i];
        final confirmations = line.confirmations;
        children.add(
          HistoryTileBase(
            title: line.incoming ? S.of(context).received : S.of(context).sent,
            date: confirmations == null || confirmations >= 10
                ? S.of(context).multisig_block("${line.block}")
                : S.of(context).multisig_confirmations("$confirmations"),
            amount: "${line.incoming ? "+" : "-"}${amount(line.amount)} XMR",
            amountFiat: line.fee == null ? "" : S.of(context).multisig_fee(amount(line.fee!)),
            primaryTextColor: line.incoming ? Colors.green : null,
            leadingIcon: _icon(
              context,
              incoming: line.incoming,
              pending: confirmations != null && confirmations < 10,
            ),
            roundedTop: i == 0,
            roundedBottom: i == activity.length - 1,
            bottomSeparator: i != activity.length - 1,
          ),
        );
      }
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      sliver: SliverList.list(children: children),
    );
  }

  Widget _header(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(left: 8, bottom: 8),
        child: Text(
          text,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );

  Widget _icon(BuildContext context, {required bool incoming, required bool pending}) {
    final path = incoming
        ? (pending ? "assets/new-ui/history-receiving.svg" : "assets/new-ui/history-received.svg")
        : (pending ? "assets/new-ui/history-sending.svg" : "assets/new-ui/history-sent.svg");
    return ExcludeSemantics(
      child: CakeImageWidget(
        imageUrl: path,
        colorFilter: ColorFilter.mode(
          incoming ? Colors.green : Theme.of(context).colorScheme.inverseSurface.withAlpha(175),
          BlendMode.srcIn,
        ),
      ),
    );
  }
}
