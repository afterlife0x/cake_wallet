import "package:cake_multisig/multisig_app.dart";
import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/action_row/coin_action_button.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_receive_sheet.dart";
import "package:cake_wallet/src/widgets/cake_image_widget.dart";
import "package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_sheet.dart";
import "package:cake_wallet/src/widgets/new_list_row/new_list_section.dart";
import "package:cake_wallet/utils/feature_flag.dart";
import "package:flutter/material.dart";

/// The main screen's actions for the selected multisig group, in the same
/// place and style as the wallet's own Send, Receive, Swap and Scan.
class MultisigActionRow extends StatelessWidget {
  const MultisigActionRow({super.key, required this.dashboard});

  final MultisigDashboard dashboard;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final hasGroup = dashboard.selected != null;
    // Without a group the empty card offers creating and joining one.
    if (!hasGroup) {
      return const SizedBox.shrink();
    }

    Widget svg(String path) => CakeImageWidget(
          imageUrl: path,
          colorFilter: ColorFilter.mode(primary, BlendMode.srcIn),
        );

    Future<void> needsUnlock(Future<void> Function() action) async {
      if (!dashboard.unlocked) {
        await dashboard.unlock();
      }
      if (dashboard.unlocked) {
        await action();
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: MediaQuery.sizeOf(context).width * 0.05,
        children: [
          CoinActionButton(
            key: const ValueKey("home_page_multisig_send_button_key"),
            icon: svg("assets/new-ui/send.svg"),
            label: S.of(context).send,
            action: () => needsUnlock(() => dashboard.send(context)),
          ),
          CoinActionButton(
            key: const ValueKey("home_page_multisig_receive_button_key"),
            icon: svg("assets/new-ui/receive.svg"),
            label: S.of(context).receive,
            action: () => needsUnlock(() => showMultisigReceiveSheet(context, dashboard)),
          ),
          CoinActionButton(
            key: const ValueKey("home_page_multisig_sign_button_key"),
            icon: Icon(Icons.draw_outlined, color: primary),
            label: S.of(context).multisig_sign,
            action: () => needsUnlock(() => dashboard.sign(context)),
          ),
          CoinActionButton(
            key: const ValueKey("home_page_multisig_more_button_key"),
            icon: Icon(Icons.more_horiz, color: primary),
            label: S.of(context).multisig_more,
            action: () => _more(context),
          ),
        ],
      ),
    );
  }

  Future<void> _more(BuildContext context) async {
    final group = dashboard.selected;
    final strings = S.of(context);
    String? choice;
    void choose(BuildContext sheet, String value) {
      choice = value;
      Navigator.of(sheet).pop();
    }

    await showModalBottomSheet<void>(
      context: context,
      // Sized by its content and scrollable, so that no option is cut off on
      // a small screen.
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheet) => MultisigSheetFrame(
        title: group?.name ?? strings.multisig,
        children: [
          if (group != null) ...[
            MultisigListSection(rows: [
              MultisigListRow(
                leading: const Icon(Icons.info_outline_rounded),
                title: strings.multisig_group_details,
                subtitle: strings.multisig_group_details_hint,
                onTap: () => choose(sheet, "details"),
              ),
              MultisigListRow(
                leading: const Icon(Icons.save_alt_rounded),
                title: strings.multisig_back_up_share,
                subtitle: group.backedUp == null
                    ? strings.multisig_backup_missing
                    : strings.multisig_backup_done,
                onTap: () => choose(sheet, "backup"),
              ),
              MultisigListRow(
                leading: const Icon(Icons.sync_alt_rounded),
                title: strings.multisig_update_with_member,
                subtitle: strings.multisig_update_with_member_hint,
                onTap: () => choose(sheet, "update"),
              ),
              MultisigListRow(
                leading: const Icon(Icons.edit_outlined),
                title: strings.multisig_rename_group,
                onTap: () => choose(sheet, "rename"),
              ),
            ]),
          ],
          const SizedBox(height: NewListSections.sectionSpacing),
          MultisigListSection(rows: [
            MultisigListRow(
              leading: const Icon(Icons.add_rounded),
              title: strings.multisig_create_a_group,
              onTap: () => choose(sheet, "create"),
            ),
            MultisigListRow(
              leading: const Icon(Icons.group_add_outlined),
              title: strings.multisig_join_a_group,
              onTap: () => choose(sheet, "join"),
            ),
            MultisigListRow(
              leading: const Icon(Icons.settings_backup_restore_rounded),
              title: strings.multisig_restore_backup,
              onTap: () => choose(sheet, "restore"),
            ),
            // The test network is for development builds only.
            if (FeatureFlag.hasDevOptions)
              MultisigListRow(
                leading: const Icon(Icons.tune_rounded),
                title: strings.multisig_settings,
                subtitle: strings.multisig_test_network,
                onTap: () => choose(sheet, "settings"),
              ),
          ]),
          if (group != null) ...[
            const SizedBox(height: NewListSections.sectionSpacing),
            MultisigListSection(rows: [
              MultisigListRow(
                leading: const Icon(Icons.delete_outline_rounded),
                title: strings.multisig_remove_group,
                subtitle: strings.multisig_remove_group_hint,
                destructive: true,
                showArrow: false,
                onTap: () => choose(sheet, "remove"),
              ),
            ]),
          ],
        ],
      ),
    );
    if (!context.mounted) {
      return;
    }
    Future<void> unlocked(Future<void> Function() action) async {
      if (!dashboard.unlocked) {
        await dashboard.unlock();
      }
      if (dashboard.unlocked && context.mounted) {
        await action();
      }
    }

    switch (choice) {
      case "details":
        await unlocked(() => dashboard.details(context));
      case "backup":
        await unlocked(() => dashboard.backup(context));
      case "update":
        await unlocked(() => dashboard.updateWithMember(context));
      case "rename":
        await dashboard.rename(context);
      case "restore":
        await dashboard.restore(context);
      case "create":
        await dashboard.create(context);
      case "join":
        await dashboard.join(context);
      case "settings":
        await dashboard.settings(context);
      case "remove":
        await dashboard.remove(context);
    }
  }
}
