import "dart:math";

import "package:cake_multisig/multisig_app.dart";
import "package:cake_wallet/entities/balance_display_mode.dart";
import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_card.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_confirming_row.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_glyph.dart";
import "package:cake_wallet/utils/feature_flag.dart";
import "package:cake_wallet/utils/responsive_layout_util.dart";
import "package:cake_wallet/view_model/dashboard/balance_view_model.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_mobx/flutter_mobx.dart";

/// The selected multisig group's card, in place of the wallet's cards. The
/// other groups are listed with the wallets, where another one is chosen, as
/// another wallet is.
class MultisigCardsView extends StatelessWidget {
  const MultisigCardsView({super.key, required this.dashboard, required this.balance});

  final MultisigDashboard dashboard;

  /// The app's balance settings: "hide balance" applies to groups too, and a
  /// long press on the front card switches it, as on the wallet's cards.
  final BalanceViewModel balance;


  double _cardWidth(BuildContext context) => min(
        MediaQuery.sizeOf(context).width * 0.878,
        responsiveLayoutUtil.shouldRenderMobileUI ? 768 : 512,
      );

  @override
  Widget build(BuildContext context) {
    final width = _cardWidth(context);
    final groups = dashboard.groups;
    if (groups.isEmpty) {
      return _EmptyCard(width: width, dashboard: dashboard);
    }

    final meta = dashboard.selected!;
    final open = dashboard.openOf(meta.id);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(child: _tappable(context, meta, width)),
        // Received but not spendable yet, below the card, as the wallet's
        // unconfirmed balance is.
        if (open != null && meta.usable)
          Observer(
            builder: (_) => MultisigConfirmingRow(
              balance: dashboard.balanceOf(open),
              hidden: balance.displayMode == BalanceDisplayMode.hiddenBalance,
            ),
          ),
      ],
    );
  }

  Widget _tappable(BuildContext context, MultisigGroupMeta meta, double width) {
    final open = dashboard.openOf(meta.id);
    return Observer(
      builder: (_) {
        final hidden = balance.displayMode == BalanceDisplayMode.hiddenBalance;
        return Semantics(
          button: true,
          selected: true,
          label: S.of(context).multisig_card_label(
                meta.name,
                "${meta.threshold}",
                "${meta.participants}",
              ),
          hint: hidden
              ? S.of(context).long_press_show_balance
              : S.of(context).long_press_hide_balance,
          child: GestureDetector(
            onLongPress: () {
              balance.switchBalanceValue();
              HapticFeedback.heavyImpact();
            },
            onTap: () {
              HapticFeedback.selectionClick();
              if (!dashboard.unlocked) {
                dashboard.unlock();
              } else {
                dashboard.details(context);
              }
            },
            child: MultisigCard(
              width: width,
              meta: meta,
              unlocked: dashboard.unlocked,
              opening: dashboard.unlocking,
              hidden: hidden,
              syncing: dashboard.isSyncing(meta.id),
              balance: open == null ? null : dashboard.balanceOf(open),
            ),
          ),
        );
      },
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.width, required this.dashboard});

  final double width;
  final MultisigDashboard dashboard;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      width: width,
      height: width * 0.62,
      padding: EdgeInsets.all(width * 0.06),
      decoration: ShapeDecoration(
        color: colors.surfaceContainer,
        shape: RoundedSuperellipseBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MultisigGlyph(size: 28, color: colors.primary),
              const Spacer(),
              IconButton(
                tooltip: S.of(context).multisig_restore_backup,
                visualDensity: VisualDensity.compact,
                onPressed: () => dashboard.restore(context),
                icon: Icon(Icons.settings_backup_restore_rounded, color: colors.onSurfaceVariant),
              ),
              // The test network is for development builds only.
              if (FeatureFlag.hasDevOptions)
                IconButton(
                  tooltip: S.of(context).multisig_settings,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => dashboard.settings(context),
                  icon: Icon(Icons.tune, color: colors.onSurfaceVariant),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(S.of(context).multisig_shared_wallets, style: textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            S.of(context).multisig_shared_wallets_description,
            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
          const Spacer(),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: () => dashboard.create(context),
                  child: Text(S.of(context).multisig_create_group),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => dashboard.join(context),
                  child: Text(S.of(context).multisig_join_group),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
