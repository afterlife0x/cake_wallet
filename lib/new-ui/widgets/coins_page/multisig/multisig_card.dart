import "package:cake_multisig/multisig_app.dart";
import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_glyph.dart";
import "package:flutter/material.dart";

/// The multisig groups' colour, on their cards and in the wallet list.
const multisigAccent = Color(0xFFFF8A3D);

/// A multisig group's card on the main screen. It is deliberately unlike the
/// wallet's own cards: dark, with the multisig mark, the signatures needed
/// and one dot per member.
class MultisigCard extends StatelessWidget {
  const MultisigCard({
    super.key,
    required this.width,
    required this.meta,
    this.balance,
    this.syncing = false,
    this.unlocked = false,
    this.opening = false,
    this.hidden = false,
  });

  final double width;
  final MultisigGroupMeta meta;

  /// Null while the groups are locked or the group could not be opened.
  final MultisigBalance? balance;
  final bool syncing;
  final bool unlocked;

  /// The groups are being opened: no balance yet, and no failure either.
  final bool opening;

  /// The app's "hide balance" mode: amounts are masked, as on its cards.
  final bool hidden;

  static const _masked = "●●●●●●";

  static const _accent = multisigAccent;
  static const _text = Colors.white;
  static final _muted = Colors.white.withValues(alpha: 0.62);

  @override
  Widget build(BuildContext context) {
    final height = width * 0.62;
    final pad = width * 0.055;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: width,
      height: height,
      decoration: ShapeDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2B1B12), Color(0xFF16110F), Color(0xFF3A1F0E)],
          stops: [0, 0.55, 1],
        ),
        shape: RoundedSuperellipseBorder(
          side: BorderSide(color: _accent.withValues(alpha: 0.45), width: 1),
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      child: Stack(
        children: [
          // Watermark.
          Positioned(
            right: -width * 0.06,
            bottom: -width * 0.08,
            child: ExcludeSemantics(
              child: MultisigGlyph(size: width * 0.5, color: _accent.withValues(alpha: 0.08)),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The first row is what shows of a card behind the front one.
                Row(
                  children: [
                    const MultisigGlyph(size: 20, color: _accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        meta.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium
                            ?.copyWith(color: _text, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (meta.network != Network.mainnet) ...[
                      _Chip(text: networkLabel(meta.network).toUpperCase(), color: _muted),
                      const SizedBox(width: 6),
                    ],
                    _Chip(
                      text: S.of(context).multisig_threshold(
                            "${meta.threshold}",
                            "${meta.participants}",
                          ),
                      color: _accent,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(left: 28),
                  child: Text(
                    S.of(context).multisig_wallet.toUpperCase(),
                    style: textTheme.labelSmall?.copyWith(
                      color: _accent,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.4,
                    ),
                  ),
                ),
                const Spacer(),
                _balance(context),
                const Spacer(),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _Members(meta: meta),
                    const SizedBox(width: 8),
                    Expanded(child: _status(context)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _balance(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final balance = this.balance;
    if (balance == null) {
      if (opening) {
        return SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: _muted),
        );
      }
      return Row(
        children: [
          Icon(Icons.lock_outline, size: 18, color: _muted),
          const SizedBox(width: 6),
          Text(
            unlocked ? S.of(context).multisig_could_not_open : S.of(context).multisig_tap_to_unlock,
            style: textTheme.bodyMedium?.copyWith(color: _muted),
          ),
        ],
      );
    }
    // The amount and "XMR" share a baseline; the sync indicator is centred
    // on the amount, not hung from the baseline.
    return Row(
      children: [
        Flexible(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    // What can be spent now, as the wallet's card shows its
                    // available balance: money still confirming is shown
                    // below the card, money in a pending payment in the
                    // footer.
                    hidden ? _masked : formatXmr(balance.spendable),
                    style: textTheme.headlineMedium
                        ?.copyWith(color: _text, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text("XMR", style: textTheme.titleSmall?.copyWith(color: _muted)),
            ],
          ),
        ),
        if (syncing) ...[
          const SizedBox(width: 12),
          Semantics(
            label: S.of(context).multisig_syncing,
            child: SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: _muted),
            ),
          ),
        ],
      ],
    );
  }

  Widget _status(BuildContext context) => Text(
        _footer(context),
        textAlign: TextAlign.end,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: _muted),
      );

  String _footer(BuildContext context) {
    final strings = S.of(context);
    if (!meta.complete) {
      return strings.multisig_not_confirmed;
    }
    if (!meta.verified) {
      return strings.multisig_check_in_person;
    }
    final balance = this.balance;
    if (balance == null) {
      return "";
    }
    String amount(BigInt value) => hidden ? _masked : formatXmr(value);
    if (balance.reserved > BigInt.zero) {
      return strings.multisig_pending_amount(amount(balance.reserved));
    }
    // Money still confirming has its own row below the card.
    if (balance.locked > BigInt.zero) {
      final blocks = balance.blocksToUnlock;
      return blocks == null ? "" : strings.multisig_minutes_left("${blocks * 2}");
    }
    return strings.multisig_all_spendable;
  }
}

String networkLabel(Network network) => switch (network) {
      Network.mainnet => "Mainnet",
      Network.stagenet => "Stagenet",
      Network.testnet => "Testnet",
    };

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: ShapeDecoration(
          shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: 0.6))),
        ),
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
        ),
      );
}

/// One dot per member; this phone's is filled and ringed.
class _Members extends StatelessWidget {
  const _Members({required this.meta});

  final MultisigGroupMeta meta;

  @override
  Widget build(BuildContext context) {
    final others = meta.participants - 1;
    return Semantics(
      label: others == 1
          ? S.of(context).multisig_members_one
          : S.of(context).multisig_members_many("$others"),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 1; i <= meta.participants; i++)
            Container(
              width: 14,
              height: 14,
              margin: const EdgeInsets.only(right: 4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i == meta.me ? MultisigCard._accent : Colors.white.withValues(alpha: 0.22),
                border: i == meta.me
                    ? Border.all(color: Colors.white.withValues(alpha: 0.9), width: 1.5)
                    : null,
              ),
            ),
          const SizedBox(width: 2),
          ExcludeSemantics(
            child: Text(
              S.of(context).multisig_you_and("$others"),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: MultisigCard._muted),
            ),
          ),
        ],
      ),
    );
  }
}
