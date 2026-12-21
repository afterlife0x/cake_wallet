import 'dart:async';
import 'dart:io';

import 'package:cake_multisig/multisig_app.dart';
import 'package:cake_wallet/generated/i18n.dart';
import 'package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_switcher.dart';
import 'package:cake_wallet/new-ui/widgets/coins_page/multisig/multisig_sync_bar.dart';
import 'package:cake_wallet/new-ui/widgets/coins_page/top_bar_widget/chain_icon.dart';
import 'package:cake_wallet/new-ui/widgets/coins_page/top_bar_widget/lightning_switcher.dart';
import 'package:cake_wallet/new-ui/widgets/coins_page/top_bar_widget/sync_bar.dart';
import "package:cake_wallet/new-ui/widgets/coins_page/wallet_info.dart";
import 'package:cake_wallet/new-ui/widgets/modern_button.dart';
import 'package:cake_wallet/view_model/dashboard/dashboard_view_model.dart';
import 'package:cw_core/sync_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:mobx/mobx.dart';

class TopBar extends StatefulWidget {
  const TopBar({
    required this.onLightningSwitchPress,
    required this.dashboardViewModel,
    required this.onSettingsButtonPress,
    this.multisigMode = false,
    this.onMultisigSwitchPress,
    this.multisig,
    super.key,
  });

  final VoidCallback onLightningSwitchPress;

  /// Shows the Monero/multisig switcher in place of the chain icon.
  final VoidCallback? onMultisigSwitchPress;
  final bool multisigMode;

  /// The multisig groups, while [multisigMode]: the bar then shows the
  /// selected group's name and sync, as it shows the wallet's.
  final MultisigDashboard? multisig;
  final VoidCallback onSettingsButtonPress;
  final DashboardViewModel dashboardViewModel;

  @override
  State<TopBar> createState() => _TopBarState();
}

class _TopBarState extends State<TopBar> {
  static const syncedMessageDuration = Duration(seconds: 3);

  bool showSyncedMessage = false;
  Timer? syncedMessageTimer;
  ReactionDisposer? _statusReactionDisposer;

  bool get replacesWalletName {
    // The sync bar is about the wallet, not its multisig groups.
    if (widget.multisigMode) return false;
    final status = widget.dashboardViewModel.status.runtimeType;
    if (status == SyncedSyncStatus) {
      return showSyncedMessage;
    }

    return widget.dashboardViewModel.isSyncHeavy ||
        SyncBar.progressStatuses.contains(status) ||
        SyncBar.failStatuses.contains(status);
  }

  @override
  void initState() {
    super.initState();
    _bindStatusReaction();
  }

  @override
  void didUpdateWidget(covariant TopBar oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (identical(oldWidget.dashboardViewModel, widget.dashboardViewModel)) {
      return;
    }

    syncedMessageTimer?.cancel();
    syncedMessageTimer = null;
    showSyncedMessage = false;
    _statusReactionDisposer?.call();
    _bindStatusReaction();
  }

  void _bindStatusReaction() {
    _statusReactionDisposer = reaction(
          (_) => widget.dashboardViewModel.status.runtimeType,
          (status) {
        syncedMessageTimer?.cancel();
        syncedMessageTimer = null;

        if (status == SyncedSyncStatus) {
          if (mounted) {
            setState(() => showSyncedMessage = true);
          }
          syncedMessageTimer = Timer(syncedMessageDuration, () {
            syncedMessageTimer = null;
            if (mounted) {
              setState(() => showSyncedMessage = false);
            }
          });
        } else {
          if (mounted) {
            setState(() => showSyncedMessage = false);
          }
        }
      },
    );
  }

  @override
  void dispose() {
    syncedMessageTimer?.cancel();
    syncedMessageTimer = null;
    _statusReactionDisposer?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
        bottom: 10, left: 18, right: 18, top: 10 + _additionalTopPadding(context)),
    child: Observer(
      builder: (_) => Row(
        spacing: 12,
        children: [
          widget.dashboardViewModel.hasLightning
              ? LightningSwitcher(
            lightningMode: widget.dashboardViewModel.lightningMode,
            onLightningSwitchPress: widget.onLightningSwitchPress,
          )
              : widget.onMultisigSwitchPress != null
              ? MultisigSwitcher(
            multisigMode: widget.multisigMode,
            onPressed: widget.onMultisigSwitchPress!,
            // The wallet's own sync, as ChainIcon shows it.
            walletSyncProgress: widget.multisigMode ? null : _walletSyncProgress(),
            walletJustSynced: !widget.multisigMode && showSyncedMessage,
          )
              : ChainIcon(
            iconPath: widget.dashboardViewModel.wallet.currency.flatIconPath ?? "",
            dashboardViewModel: widget.dashboardViewModel,
            isSyncHeavy: widget.dashboardViewModel.isSyncHeavy,
            showSyncedMessage: showSyncedMessage,
          ),
          Expanded(
            child: SizedBox(
              height: 36,
              child: widget.multisigMode && widget.multisig != null
                  ? ListenableBuilder(
                      listenable: widget.multisig!,
                      builder: (context, _) => _multisigStatus(widget.multisig!),
                    )
                  : AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                reverseDuration: Duration.zero,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    ...previousChildren,
                    if (currentChild != null) currentChild,
                  ],
                ),
                child: replacesWalletName
                    ? SyncBar(
                  dashboardViewModel: widget.dashboardViewModel,
                  isSyncHeavy: widget.dashboardViewModel.isSyncHeavy,
                  showSyncedMessage: showSyncedMessage,
                )
                    : Row(
                  children: [
                    Expanded(
                      child: WalletInfoBar(
                        name: widget.dashboardViewModel.wallet.name,
                        hardwareWalletType: widget.dashboardViewModel.wallet.hardwareWalletType,
                      ),
                    ),
                    if (widget.dashboardViewModel.isTorEnabled) ...[
                      const SizedBox(width: 6),
                      SyncBar(
                        dashboardViewModel: widget.dashboardViewModel,
                        isSyncHeavy: widget.dashboardViewModel.isSyncHeavy,
                        showSyncedMessage: showSyncedMessage,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          ModernButton.svg(
            key: const ValueKey("home_page_settings_button_key"),
            iconColor: Theme.of(context).colorScheme.primary,
            size: 36,
            onPressed: () {
              HapticFeedback.mediumImpact();
              widget.onSettingsButtonPress();
            },
            svgPath: "assets/new-ui/top-settings.svg",
            semanticLabel: S.of(context).settings_title,
          ),
        ],
      ),
    ),
  );

  /// The wallet's sync progress while ChainIcon would show its ring, else
  /// null.
  double? _walletSyncProgress() {
    final progress = widget.dashboardViewModel.status.progress();
    final done = !showSyncedMessage && (!widget.dashboardViewModel.isSyncHeavy || progress >= 1);
    return done ? null : progress;
  }

  /// The selected group's name, or its sync while that matters (syncing,
  /// failed, or "Synced" for a moment), as the bar does for a wallet.
  Widget _multisigStatus(MultisigDashboard multisig) {
    final group = multisig.selected;
    final state = group == null ? null : multisig.syncStateOf(group.id);
    final at = state?.at;
    final showBar = state != null &&
        switch (state.phase) {
          MultisigSyncPhase.synced =>
            at != null && DateTime.now().difference(at) < MultisigDashboard.syncedNotice,
          _ => true,
        };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      reverseDuration: Duration.zero,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previousChildren, if (currentChild != null) currentChild],
      ),
      child: showBar
          ? MultisigSyncBar(key: ValueKey(state.phase), state: state)
          : Row(
              key: const ValueKey("name"),
              children: [
                Expanded(
                  child: WalletInfoBar(
                    name: group?.name ?? S.of(context).multisig,
                    hardwareWalletType: null,
                  ),
                ),
              ],
            ),
    );
  }

  //FIXME remove after this gets fixed flutter-side
  double _additionalTopPadding(BuildContext context) {
    if (Platform.isIOS && MediaQuery.viewPaddingOf(context).top < 12) {
      return 24;
    }

    return 0;
  }
}