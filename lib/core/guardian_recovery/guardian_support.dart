import 'package:cw_core/wallet_base.dart';
import 'package:cw_core/wallet_type.dart';

/// Whether [wallet] can be split into Guardian shares: a software mainnet
/// Monero wallet, or a Zcash wallet with a 12- or 24-word seed and no
/// passphrase (the recovery secret is the BIP39 entropy).
bool supportsGuardians(WalletBase wallet) {
  if (!wallet.isSoftwareWallet || wallet.isTestnet) return false;
  if (wallet.type == WalletType.monero) return true;
  if (wallet.type != WalletType.zcash || (wallet.passphrase ?? '').isNotEmpty) return false;
  final words = (wallet.seed ?? '').trim().split(RegExp(r'\s+'));
  return words.length == 12 || words.length == 24;
}
