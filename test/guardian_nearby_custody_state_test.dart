// An interrupted "Share nearby" must not erase the custody state of a
// Guardian that is already held by another custodian.
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_roster.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_wallet_access.dart';
import 'package:cake_wallet/view_model/guardian_backup_view_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guardian_transfer/guardian_transfer.dart';

class _Wallet implements GuardianWalletAccess {
  Future<List<CakeShare>>? creation;
  var writes = 0;
  @override
  String get guardianWalletName => 'Test';
  @override
  Future<List<CakeShare>> createGuardianShares(int threshold, int count) =>
      creation ?? Future.value(<CakeShare>[]);
  @override
  Future<bool> guardianArchiveExists() async => false;
  @override
  Future<GuardianRoster?> readGuardianArchive() async => null;
  @override
  Future<void> writeGuardianArchive(GuardianRoster roster) async {
    writes++;
    roster.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
        if (call.method == 'offer') return 'cake-guardian.1.offer.NEW';
        return null;
      }));
  tearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));

  GuardianBackupViewModel confirmedGuardian(_Wallet wallet) {
    final vm = GuardianBackupViewModel(wallet: wallet)
      ..hasRoster = true
      ..custodyOffers['2'] = 'cake-guardian.1.offer.OLD'
      ..custodyProofs['2'] = 'old-proof';
    vm.custodyConfirmed.add(2);
    vm.delivered.add(2);
    return vm;
  }

  test('leaving during creation disposes the late result without saving it', () async {
    final wallet = _Wallet();
    final vm = GuardianBackupViewModel(wallet: wallet);
    final created = await const CakeRecoveryEngine().splitSecret(
        secret: Uint8List(32)..[0] = 1, threshold: 3, totalShares: 5, userLabel: 'test');
    wallet.creation = Future.value(created);
    final pending = vm.createShares();
    vm.dispose();
    await pending;
    expect(wallet.writes, 0);
    expect(vm.shares, isEmpty);
    for (final share in created) {
      expect(share.checksum, everyElement(0));
    }
  });

  test('an interrupted nearby share restores the previous custody', () async {
    final wallet = _Wallet();
    final vm = confirmedGuardian(wallet);
    final before = vm.custodySnapshot(2);
    expect(await vm.beginNearbyCustody(2), 'cake-guardian.1.offer.NEW');
    expect(vm.custodyConfirmed.contains(2), isFalse);

    await vm.restoreUnsealedCustody(2, before);
    expect(vm.custodyOffers['2'], 'cake-guardian.1.offer.OLD');
    expect(vm.custodyProofs['2'], 'old-proof');
    expect(vm.custodyConfirmed.contains(2), isTrue);
    expect(vm.delivered.contains(2), isTrue);
    expect(wallet.writes, 2, reason: 'both changes are saved to the archive');
  });

  test('a Guardian already sealed for the new custodian keeps its new record', () async {
    final vm = confirmedGuardian(_Wallet());
    final before = vm.custodySnapshot(2);
    await vm.beginNearbyCustody(2);
    vm.custodyProofs['2'] = 'new-proof'; // set by prepareCupcake after sealing

    await vm.restoreUnsealedCustody(2, before);
    expect(vm.custodyOffers['2'], 'cake-guardian.1.offer.NEW');
    expect(vm.custodyProofs['2'], 'new-proof');
  });
}
