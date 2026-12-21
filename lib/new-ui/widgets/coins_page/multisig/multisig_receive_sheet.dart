import "package:cake_multisig/multisig_app.dart";
import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/new-ui/modal_navigator.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_card.dart";
import "package:cake_wallet/new-ui/widgets/modal_page_wrapper.dart";
import "package:cake_wallet/new-ui/widgets/new_primary_button.dart";
import "package:cake_wallet/new-ui/widgets/receive_page/receive_top_bar.dart";
import "package:cake_wallet/src/screens/receive/widgets/qr_image.dart";
import "package:cake_wallet/utils/show_bar.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:modal_bottom_sheet/modal_bottom_sheet.dart";

/// The selected group's address, with its QR code, in the same modal page
/// as the wallet's Receive.
Future<void> showMultisigReceiveSheet(BuildContext context, MultisigDashboard dashboard) async {
  final group = dashboard.selectedGroup;
  if (group == null) {
    return;
  }
  final page = _MultisigReceivePage(group: group, address: dashboard.addressOf(group));
  await CupertinoScaffold.showCupertinoModalBottomSheet<void>(
    context: context,
    barrierColor: Colors.black.withAlpha(60),
    builder: (sheet) => Material(
      child: ModalNavigator(parentContext: sheet, rootPage: page),
    ),
  );
}

class _MultisigReceivePage extends StatelessWidget {
  const _MultisigReceivePage({required this.group, required this.address});

  final OpenGroup group;

  /// Null until every member confirmed the group and it was checked.
  final String? address;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final address = this.address;
    final meta = group.meta;

    return ModalPageWrapper(
      topBar: ModalTopBar(
        title: S.of(context).receive,
        subtitle: meta.name,
        leadingIcon: const Icon(Icons.close),
        leadingSemanticLabel: S.of(context).close,
        onLeadingPressed: () => Navigator.of(context, rootNavigator: true).pop(),
      ),
      content: Column(
        children: [
          Text(
            S.of(context).multisig_receive_title("${meta.threshold}", "${meta.participants}"),
            style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          ),
          if (meta.network != Network.mainnet) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: ShapeDecoration(
                color: colors.tertiaryContainer,
                shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: Text(
                S.of(context).multisig_test_coins_warning(networkLabel(meta.network)),
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(color: colors.onTertiaryContainer),
              ),
            ),
          ],
          const SizedBox(height: 20),
          if (address == null)
            Text(
              S.of(context).multisig_address_not_ready,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            )
          else ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: ShapeDecoration(
                color: Colors.white,
                shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(20)),
              ),
              child: QrImage(
                data: address,
                size: 220,
                semanticsLabel: S.of(context).multisig_address_qr(meta.name),
              ),
            ),
            const SizedBox(height: 16),
            SelectableText(
              address,
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(fontFamily: "monospace"),
            ),
          ],
        ],
      ),
      bottomContent: address == null
          ? null
          : NewPrimaryButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: address));
                if (context.mounted) {
                  await showBar<void>(context, S.of(context).copied_to_clipboard);
                }
              },
              text: S.of(context).copy_address,
              color: colors.primary,
              textColor: colors.onPrimary,
            ),
    );
  }
}
