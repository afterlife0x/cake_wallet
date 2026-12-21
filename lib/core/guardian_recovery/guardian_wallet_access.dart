import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_roster.dart';

/// What the Guardian screen needs from the open wallet. Implemented by
/// `WalletKeysViewModel`, which owns the wallet keys and their access checks.
abstract interface class GuardianWalletAccess {
  String get guardianWalletName;

  /// Splits the wallet recovery secret into [count] shares, [threshold] of
  /// which recover the wallet.
  Future<List<CakeShare>> createGuardianShares(int threshold, int count);

  Future<bool> guardianArchiveExists();

  /// Returns the saved roster after checking that its shares belong to this
  /// wallet, or null when no roster with shares exists.
  Future<GuardianRoster?> readGuardianArchive();

  Future<void> writeGuardianArchive(GuardianRoster roster);
}
