import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_glyph.dart";
import "package:cake_wallet/src/widgets/cake_image_widget.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";

/// Switches the main screen between the Monero wallet and its multisig
/// groups, the way the Lightning switcher does for Bitcoin.
class MultisigSwitcher extends StatelessWidget {
  const MultisigSwitcher({
    super.key,
    required this.multisigMode,
    required this.onPressed,
    this.walletSyncProgress,
    this.walletJustSynced = false,
  });

  final bool multisigMode;
  final VoidCallback onPressed;

  /// The wallet's sync, drawn as a ring around the Monero half as the chain
  /// icon draws it: from 0 to 1 while it syncs, null once done.
  final double? walletSyncProgress;

  /// The wallet just finished syncing: the ring shows green a moment.
  final bool walletJustSynced;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // The knob sits under the active glyph, which is drawn in the background
    // colour so it reads as cut out of the knob.
    Color glyphColor(bool active) => active ? colors.surfaceContainer : colors.primary;

    return Semantics(
      button: true,
      toggled: multisigMode,
      label: S.of(context).multisig,
      child: InkWell(
        onTap: () {
          HapticFeedback.mediumImpact();
          onPressed();
        },
        child: Container(
          decoration: ShapeDecoration(
            shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(900)),
            color: colors.surfaceContainer,
          ),
          width: 63,
          height: 36,
          padding: const EdgeInsets.all(4.5),
          child: Stack(
            children: [
              AnimatedContainer(
                margin: EdgeInsets.only(left: multisigMode ? 27 : 0),
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                width: 27,
                height: 27,
                decoration: BoxDecoration(shape: BoxShape.circle, color: colors.primary),
              ),
              // Around the knob, as the chain icon's ring is around it.
              if (walletSyncProgress != null || walletJustSynced)
                ExcludeSemantics(
                  child: SizedBox.square(
                    dimension: 27,
                    child: CircularProgressIndicator(
                      value: walletJustSynced ? 1 : walletSyncProgress,
                      strokeWidth: 2,
                      color: walletJustSynced ? const Color(0xFF12A439) : const Color(0xFFFFB84E),
                    ),
                  ),
                ),
              Row(
                children: [
                  SizedBox.square(
                    dimension: 27,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: CakeImageWidget(
                        imageUrl: "assets/new-ui/balance_card_icons/monero.svg",
                        colorFilter: ColorFilter.mode(glyphColor(!multisigMode), BlendMode.srcIn),
                      ),
                    ),
                  ),
                  SizedBox.square(
                    dimension: 27,
                    child: Center(
                      child: MultisigGlyph(size: 17, color: glyphColor(multisigMode)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
