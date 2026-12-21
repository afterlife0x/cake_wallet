import "package:cake_multisig/multisig_app.dart";
import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/unconfirmed_balance_widget.dart";
import "package:cw_core/crypto_currency.dart";
import "package:flutter/material.dart";
import "package:modal_bottom_sheet/modal_bottom_sheet.dart";

/// Money a group received that is not spendable yet, below its card, as the
/// wallet shows its unconfirmed balance: it is not in the card's amount, and
/// it moves there once it has 10 confirmations. Tapping it explains why.
class MultisigConfirmingRow extends StatelessWidget {
  const MultisigConfirmingRow({super.key, required this.balance, required this.hidden});

  final MultisigBalance balance;
  final bool hidden;

  /// Blocks a received output waits before it can be spent.
  static const _confirmations = 10;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final show = balance.locked > BigInt.zero;
    final left = balance.blocksToUnlock;
    final progress = left == null ? null : (_confirmations - left).clamp(0, _confirmations) / _confirmations;
    final amount = "${hidden ? "****" : formatXmr(balance.locked)} XMR";
    return AnimatedSize(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !show
          ? const SizedBox(width: double.infinity)
          : Column(
              children: [
                const SizedBox(height: 12, width: double.infinity),
                Container(
                  width: MediaQuery.sizeOf(context).width * 0.87,
                  height: 48,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => showMaterialModalBottomSheet<void>(
                        backgroundColor: Colors.transparent,
                        context: context,
                        builder: (_) => UnconfirmedBalanceModal(
                          balance: amount,
                          currencyIconPath: CryptoCurrency.xmr.iconPath ?? "",
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                backgroundColor: colors.primary.withAlpha(50),
                                color: colors.primary,
                                value: progress,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text.rich(
                                TextSpan(children: [
                                  TextSpan(text: amount, style: TextStyle(color: colors.primary)),
                                  TextSpan(text: " ${S.of(context).confirming}"),
                                ]),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
