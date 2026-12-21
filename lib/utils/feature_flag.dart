import 'package:cw_core/utils/proxy_wrapper.dart';
import 'package:cw_core/utils/tor/disabled.dart';
import 'package:flutter/foundation.dart';

class FeatureFlag {
  static const bool isCakePayEnabled = false;
  static const bool isCakePayPurchaseSimulationEnabled = true;
  static const bool isCakePayRedemptionFlowEnabled = false;
  static const bool isExolixEnabled = false;
  static const bool isBackgroundSyncEnabled = true;
  static bool get isInAppTorEnabled => CakeTor.instance is! CakeTorDisabled;
  static const int verificationWordsCount = kDebugMode || kProfileMode ? 0 : 2;
  static const bool hasDevOptions =
      bool.fromEnvironment('hasDevOptions', defaultValue: kDebugMode || kProfileMode);
  static const bool hasBitcoinViewOnly = true;
  static const bool customBackgroundEnabled = false;
  static const bool duressPinEnabled = true;
  static const bool isEVMChainSwitcherEnabled = false;
  static const bool isAutomaticNodeSwitchingEnabled = false;
  /// Monero multisig groups on the home screen of Monero wallets (iOS). Its
  /// test-network settings only exist with [hasDevOptions].
  static const bool isMultisigEnabled = true;
  static const bool androidMultisig = bool.fromEnvironment('CAKE_ANDROID_MULTISIG');
}
