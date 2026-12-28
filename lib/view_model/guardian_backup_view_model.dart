import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_archive.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_device_auth.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_keys.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_roster.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_share_file.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_share_qr.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_wallet_access.dart';
import 'package:cake_wallet/generated/i18n.dart';
import 'package:cake_wallet/view_model/restore/restore_mode.dart';
import 'package:cake_wallet/view_model/restore/restore_wallet.dart';
import 'package:cake_wallet/wallet_types.g.dart';
import 'package:cw_core/wallet_type.dart';
import 'package:guardian_transfer/guardian_transfer.dart';
import 'package:mobx/mobx.dart';

part 'guardian_backup_view_model.g.dart';

/// Custody fields of one Guardian, see [GuardianBackupViewModelBase.custodySnapshot].
typedef GuardianCustodySnapshot = ({String? offer, String? proof, bool confirmed, bool delivered});

/// Files that could not be imported, by the name shown to the user.
final class GuardianImportException implements Exception {
  const GuardianImportException(this.causes);

  final Map<String, Object> causes;
}

/// Steps of handing one Guardian to a Cupcake custodian.
enum CupcakeStep { invite, reply, deliver, receipt, complete }

/// Guardian backup of the open wallet ([wallet] set) or recovery of a wallet
/// from Guardian shares ([wallet] null).
class GuardianBackupViewModel = GuardianBackupViewModelBase with _$GuardianBackupViewModel;

abstract class GuardianBackupViewModelBase with Store {
  GuardianBackupViewModelBase({this.wallet});

  final GuardianWalletAccess? wallet;

  bool get isRestore => wallet == null;

  String get walletName => wallet?.guardianWalletName ?? '';

  /// Shares held in memory. They are wiped in [dispose].
  final shares = ObservableList<RecoveryShare>();
  final names = ObservableMap<int, String>();
  final delivered = ObservableSet<int>();
  final sharedFiles = ObservableSet<int>();
  final sharedQr = ObservableSet<int>();
  final custodyProofs = ObservableMap<String, String>();
  final custodyOffers = ObservableMap<String, String>();
  final custodyConfirmed = ObservableSet<int>();
  final confirmedAt = ObservableMap<String, int>();
  // Only outgoing messages still to be shared need a marker. Older rosters
  // already have enough information to resume at the reply or receipt.
  final toShare = ObservableSet<int>();

  @observable
  int? activeCustody;

  @observable
  int? createdAt;

  @observable
  int? restoredAt;

  @observable
  CupcakeStep custodyStep = CupcakeStep.invite;

  @observable
  String? encryptedPacket;

  @observable
  bool transferAvailable = false;

  /// "Share nearby" with Cupcake: iOS 17+ with Secure Enclave, like custody.
  @observable
  bool nearbyAvailable = false;

  @observable
  bool loading = true;

  @observable
  bool hasRoster = false;

  @observable
  bool viewingSavedRoster = false;

  @observable
  bool rosterLoadFailed = false;

  @observable
  int threshold = 3;

  @observable
  int total = 5;

  @observable
  bool busy = false;

  @observable
  String? error;

  Timer? _nameSave;
  bool _disposed = false;
  Future<void> _saveQueue = Future.value();

  // Last passphrase that opened a share on this screen. Guardians often use
  // the same passphrase; a different one is requested only when this fails.
  String? _importPassphrase;

  @computed
  int get deliveredCount => delivered.length;

  @computed
  bool get allDelivered => delivered.length == total;

  String guardianName(int index) {
    final name = (names[index] ?? '').trim();
    return name.isEmpty ? S.current.guardian_default_name(index.toString()) : name;
  }

  RecoveryShare? savedShare(int index) {
    for (final share in shares) {
      if (share.shareIndex == index) return share;
    }
    return null;
  }

  CupcakeStep resumeStep(int index) {
    if (custodyConfirmed.contains(index)) return CupcakeStep.complete;
    if (custodyProofs.containsKey('$index')) {
      return toShare.contains(index) ? CupcakeStep.deliver : CupcakeStep.receipt;
    }
    return toShare.contains(index) ? CupcakeStep.invite : CupcakeStep.reply;
  }

  @action
  void setThreshold(int value) => threshold = value;

  @action
  void setTotal(int value) {
    total = value;
    if (threshold > value) threshold = value;
  }

  /// Runs [task] with the busy flag set and maps failures to a user message.
  @action
  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    busy = true;
    error = null;
    try {
      await task();
    } catch (failure) {
      error = _describe(failure);
    } finally {
      busy = false;
    }
  }

  static String _describe(Object failure) => switch (failure) {
        GuardianImportException(:final causes) => [
            for (final entry in causes.entries) '${entry.key}: ${_describe(entry.value)}'
          ].join('\n'),
        CorruptShareException() => S.current.guardian_error_corrupt_share,
        IncompatibleSharesException() => S.current.guardian_error_other_backup,
        IdentityMismatch() => S.current.guardian_error_shares_do_not_fit,
        FormatException() => S.current.guardian_error_incompatible_share,
        _ => S.current.guardian_error_operation_failed,
      };

  @action
  Future<void> init() async {
    unawaited(GuardianTransfer.available.then((ok) => runInAction(() => transferAvailable = ok)));
    unawaited(GuardianNearby.available.then((ok) => runInAction(() => nearbyAvailable = ok)));
    await _loadRoster();
  }

  @action
  Future<void> _loadRoster() async {
    GuardianRoster? raw;
    try {
      final source = wallet;
      if (source == null) return;
      raw = await source.readGuardianArchive();
      if (raw == null || _disposed) return;
      final roster = raw.metadata;
      final savedThreshold = roster['threshold'] as int;
      final entries = List<String>.from(roster['names'] as List);
      if (savedThreshold < 3 || savedThreshold > entries.length || entries.length > 255) {
        throw const FormatException('Invalid guardian roster.');
      }
      threshold = savedThreshold;
      total = entries.length;
      for (var i = 0; i < total; i++) {
        names[i + 1] = entries[i];
      }
      delivered.addAll(List<int>.from(roster['delivered'] as List));
      sharedFiles.addAll(List<int>.from(roster['files'] as List? ?? []));
      sharedQr.addAll(List<int>.from(roster['qr'] as List? ?? []));
      custodyProofs.addAll(Map<String, String>.from(roster['cupcakeProofs'] as Map? ?? {}));
      custodyOffers.addAll(Map<String, String>.from(roster['cupcakeOffers'] as Map? ?? {}));
      custodyConfirmed.addAll(List<int>.from(roster['cupcakeConfirmed'] as List? ?? []));
      final archived = raw.shares;
      if (archived.isNotEmpty) {
        // Restoring with a threshold subset only imports the shares the user
        // supplied. Keep those exact shares exportable afterwards.
        if (archived.length < threshold || archived.length > total) {
          throw const FormatException('Incomplete backup.');
        }
        final indexes = <int>{};
        String? label;
        for (final bytes in archived) {
          RecoveryShare? share;
          try {
            share = RecoveryShare.fromBytes(bytes);
            if (share.threshold != threshold ||
                share.totalShares != total ||
                !indexes.add(share.shareIndex) ||
                (label != null && label != share.userLabel)) {
              throw const FormatException('Incompatible guardian share.');
            }
            label = share.userLabel;
            shares.add(share);
            share = null;
          } finally {
            share?.dispose();
          }
        }
      }
      toShare.addAll(List<int>.from(roster['cupcakeToShare'] as List? ?? []));
      createdAt = roster['createdAt'] as int?;
      restoredAt = roster['importedAt'] as int?;
      confirmedAt.addAll(Map<String, int>.from(roster['cupcakeConfirmedAt'] as Map? ?? {}));
      final active = roster['cupcakeActive'];
      if (active is int &&
          savedShare(active) != null &&
          (custodyOffers.containsKey('$active') || custodyProofs.containsKey('$active'))) {
        activeCustody = active;
        await resumeCustody(active);
      }
      hasRoster = true;
      viewingSavedRoster = roster['setupComplete'] != false;
    } catch (_) {
      for (final share in shares) {
        share.dispose();
      }
      shares.clear();
      rosterLoadFailed = true;
      error = S.current.guardian_error_unlock_roster;
    } finally {
      raw?.dispose();
      loading = false;
    }
  }

  Future<void> _persistRoster() {
    final source = wallet;
    if (source == null || !hasRoster) return Future.value();
    final serialized = <Uint8List>[];
    try {
      for (final share in shares) {
        serialized.add(share.toBytes());
      }
    } catch (_) {
      for (final bytes in serialized) {
        zeroize(bytes);
      }
      rethrow;
    }
    final data = GuardianRoster({
      'threshold': threshold,
      // Stored as entered. The localized default is only shown in the UI.
      'names': [for (var i = 1; i <= total; i++) names[i] ?? ''],
      'delivered': delivered.toList(),
      'files': sharedFiles.toList(),
      'qr': sharedQr.toList(),
      'cupcakeProofs': Map.of(custodyProofs),
      'cupcakeOffers': Map.of(custodyOffers),
      if (activeCustody != null) 'cupcakeActive': activeCustody,
      'cupcakeToShare': toShare.toList(),
      if (createdAt != null) 'createdAt': createdAt,
      if (restoredAt != null) 'importedAt': restoredAt,
      'cupcakeConfirmedAt': Map.of(confirmedAt),
      'cupcakeConfirmed': custodyConfirmed.toList(),
      'setupComplete': viewingSavedRoster || delivered.length == total,
    }, serialized);
    final next = _saveQueue.then((_) async {
      try {
        await source.writeGuardianArchive(data);
      } finally {
        data.dispose();
      }
    });
    _saveQueue = next.catchError((Object _) {});
    return next;
  }

  /// Saves the current state, for example before leaving the screen.
  Future<void> save() => _persistRoster();

  @action
  Future<void> createShares() async {
    final created = await wallet!.createGuardianShares(threshold, total);
    if (_disposed) {
      for (final share in created) {
        share.dispose();
      }
      return;
    }
    createdAt = DateTime.now().millisecondsSinceEpoch;
    shares.addAll(created);
    hasRoster = true;
    try {
      await _persistRoster();
    } catch (_) {
      hasRoster = false;
      for (final share in shares) {
        share.dispose();
      }
      shares.clear();
      rethrow;
    }
  }

  /// Discards the current set so that a new one can be created. Older sets
  /// still recover the wallet; they are not revoked.
  @action
  void startNewSet() {
    for (final share in shares) {
      share.dispose();
    }
    shares.clear();
    hasRoster = false;
    viewingSavedRoster = false;
    delivered.clear();
    custodyProofs.clear();
    custodyOffers.clear();
    toShare.clear();
    activeCustody = null;
    custodyConfirmed.clear();
    confirmedAt.clear();
    createdAt = null;
    restoredAt = null;
    sharedFiles.clear();
    sharedQr.clear();
  }

  @action
  void rename(int index, String value) {
    names[index] = value;
    _nameSave?.cancel();
    _nameSave = Timer(const Duration(milliseconds: 400), () {
      _persistRoster().catchError((Object _) {
        runInAction(() => error = S.current.guardian_error_save_names);
      });
    });
  }

  /// File or QR payload for one share. Without [passphrase] the payload is the
  /// raw RecoveryShare. The caller owns and wipes the result.
  Future<Uint8List> exportPayload(RecoveryShare share, {String? passphrase, required bool qr}) async {
    final exported = await GuardianShareFile.export(share, passphrase: passphrase);
    if (!qr) return exported;
    try {
      return await GuardianShareQr.png(exported);
    } finally {
      zeroize(exported);
    }
  }

  @action
  Future<void> markExported(int index, {required bool qr}) async {
    delivered.add(index);
    (qr ? sharedQr : sharedFiles).add(index);
    await _persistRoster();
  }

  /// Validates one RecoveryShare and adds it to [batch]. Always wipes [bytes].
  void addShare(Uint8List bytes, List<RecoveryShare> batch) {
    RecoveryShare? next;
    try {
      if (bytes.length > GuardianShareFile.maxPlaintextBytes) throw const FormatException();
      final candidate = RecoveryShare.fromBytes(bytes);
      next = candidate;
      final imported = [...shares, ...batch];
      if (candidate.threshold < 3 || utf8.encode(candidate.userLabel).length > maxLabelBytes) {
        throw const FormatException('Unsupported share.');
      }
      if (imported.any((s) =>
          s.userLabel != candidate.userLabel ||
          s.threshold != candidate.threshold ||
          s.totalShares != candidate.totalShares)) {
        throw IncompatibleSharesException(imported.length);
      }
      if (imported.any((s) => s.shareIndex == candidate.shareIndex)) {
        throw const FormatException('Duplicate share.');
      }
      batch.add(candidate);
      next = null;
    } finally {
      next?.dispose();
      zeroize(bytes);
    }
  }

  /// Keeps every share of [batch] that was already validated.
  @action
  void commitImported(List<RecoveryShare> batch) {
    if (_disposed) {
      for (final share in batch) {
        share.dispose();
      }
    } else {
      shares.addAll(batch);
    }
    batch.clear();
  }

  @action
  void removeImported(RecoveryShare share) {
    shares.remove(share);
    share.dispose();
  }

  /// Opens [envelope] with the last passphrase that worked, if any.
  Future<Uint8List?> openWithRememberedPassphrase(Uint8List envelope) async {
    final remembered = _importPassphrase;
    if (remembered == null) return null;
    try {
      return await GuardianShareFile.decrypt(envelope, remembered);
    } on GuardianSharePassphraseException {
      return null;
    }
  }

  void rememberPassphrase(String passphrase) {
    if (!_disposed) _importPassphrase = passphrase;
  }

  /// Reconstructs the wallet, even if some of the imported shares were changed. The
  /// shares stay here until it works, so that a wrong one does not make the user
  /// collect the others again. `rejected` holds the indexes that do not fit. The
  /// returned wallet keeps serialized copies of the others until its Guardian archive
  /// is written.
  Future<({RestoredWallet wallet, List<int> rejected})> recover() async {
    final archivedShares = <Uint8List>[];
    var transferred = false;
    try {
      for (final share in shares) {
        archivedShares.add(share.toBytes());
      }
      final indexes = [for (final share in shares) share.shareIndex];
      final recoveredThreshold = shares.first.threshold;
      final recoveredTotal = shares.first.totalShares;
      final (keys: material, :rejected) = await GuardianKeys.recoverTolerant(archivedShares);
      final type = material.seed == null ? WalletType.monero : WalletType.zcash;
      if (!availableWalletTypes.contains(type)) throw UnsupportedError('Wallet type unavailable');
      // The archive of the restored wallet must not hand out a wrong share again.
      for (var i = indexes.length - 1; i >= 0; i--) {
        if (rejected.contains(indexes[i])) zeroize(archivedShares.removeAt(i));
      }
      final restored = RestoredWallet(
        type: type,
        restoreMode: material.seed == null ? WalletRestoreMode.keys : WalletRestoreMode.seed,
        address: material.address,
        spendKey: material.spend,
        viewKey: material.view,
        mnemonicSeed: material.seed,
        height: material.height,
        guardianShares: archivedShares,
        guardianThreshold: recoveredThreshold,
        guardianTotal: recoveredTotal,
      );
      runInAction(() {
        for (final share in shares) {
          share.dispose();
        }
        shares.clear();
      });
      transferred = true;
      return (wallet: restored, rejected: rejected);
    } finally {
      if (!transferred) {
        for (final bytes in archivedShares) {
          zeroize(bytes);
        }
      }
    }
  }

  // Cupcake custody -------------------------------------------------------

  @action
  Future<void> openCustody(int index, {bool restart = false}) async {
    final key = '$index';
    final previous = custodyOffers[key];
    final previousProof = custodyProofs[key];
    String? offer = previous;
    if (restart || (previous == null && previousProof == null)) {
      offer = await GuardianTransfer.call<String>('offer', {'text': restart ? '' : previous ?? ''});
    }
    final previousActive = activeCustody;
    final wasConfirmed = custodyConfirmed.contains(index);
    final wasDelivered = delivered.contains(index);
    if (offer != null) custodyOffers[key] = offer;
    if (restart) {
      custodyProofs.remove(key);
      custodyConfirmed.remove(index);
      if (wasConfirmed && !sharedFiles.contains(index) && !sharedQr.contains(index)) {
        delivered.remove(index);
      }
    }
    final newPresentation = (restart || offer != previous) && toShare.add(index);
    activeCustody = index;
    _nameSave?.cancel();
    try {
      await _persistRoster();
    } catch (_) {
      if (newPresentation) toShare.remove(index);
      activeCustody = previousActive;
      if (previous == null) {
        custodyOffers.remove(key);
      } else {
        custodyOffers[key] = previous;
      }
      if (previousProof != null) custodyProofs[key] = previousProof;
      if (wasConfirmed) custodyConfirmed.add(index);
      if (wasDelivered) delivered.add(index);
      rethrow;
    }
    encryptedPacket = null;
    await resumeCustody(index);
  }

  /// Encrypts the share for the Cupcake that sent [request] and returns the
  /// packet, or null when device authentication was cancelled.
  @action
  Future<String?> prepareCupcake(RecoveryShare share, String request) async {
    final offer = custodyOffers['${share.shareIndex}'];
    if (offer == null) throw const FormatException();
    final allowed = Platform.isAndroid
        ? await GuardianDeviceAuth.android()
        : await guardianChannel.invokeMethod<bool>('authorize') == true;
    if (!allowed) return null;
    final bytes = share.toBytes();
    try {
      final packet = await GuardianTransfer.channel
          .invokeMapMethod<String, String>('send', {'share': bytes, 'text': request, 'offer': offer});
      if (packet == null) return null;
      final index = share.shareIndex;
      final key = index.toString();
      final previous = custodyProofs[key];
      final proof = packet['proof']!;
      if (previous != proof) {
        _nameSave?.cancel();
        custodyProofs[key] = proof;
        final newPresentation = toShare.add(index);
        final wasConfirmed = custodyConfirmed.remove(index);
        final wasOnlyDelivery = wasConfirmed &&
            !sharedFiles.contains(index) &&
            !sharedQr.contains(index) &&
            delivered.remove(index);
        try {
          await _persistRoster();
        } catch (_) {
          if (previous == null) {
            custodyProofs.remove(key);
          } else {
            custodyProofs[key] = previous;
          }
          if (wasConfirmed) custodyConfirmed.add(index);
          if (wasOnlyDelivery) delivered.add(index);
          if (newPresentation) toShare.remove(index);
          rethrow;
        }
      }
      encryptedPacket = packet['text']!;
      custodyStep = CupcakeStep.deliver;
      return encryptedPacket;
    } finally {
      zeroize(bytes);
    }
  }

  /// Starts a new invitation for [index] without opening the custody wizard,
  /// for the nearby flow. Like restarting an invitation, a previous custodian
  /// keeps their copy.
  @action
  Future<String> beginNearbyCustody(int index) async {
    final key = '$index';
    final previousOffer = custodyOffers[key];
    final previousProof = custodyProofs[key];
    final wasConfirmed = custodyConfirmed.contains(index);
    final wasDelivered = delivered.contains(index);
    final offer = await GuardianTransfer.call<String>('offer', {'text': ''});
    custodyOffers[key] = offer;
    custodyProofs.remove(key);
    custodyConfirmed.remove(index);
    if (wasConfirmed && !sharedFiles.contains(index) && !sharedQr.contains(index)) {
      delivered.remove(index);
    }
    _nameSave?.cancel();
    try {
      await _persistRoster();
    } catch (_) {
      if (previousOffer == null) {
        custodyOffers.remove(key);
      } else {
        custodyOffers[key] = previousOffer;
      }
      if (previousProof != null) custodyProofs[key] = previousProof;
      if (wasConfirmed) custodyConfirmed.add(index);
      if (wasDelivered) delivered.add(index);
      rethrow;
    }
    return offer;
  }

  /// Custody state of one Guardian, to undo an interrupted nearby share.
  GuardianCustodySnapshot custodySnapshot(int index) => (
        offer: custodyOffers['$index'],
        proof: custodyProofs['$index'],
        confirmed: custodyConfirmed.contains(index),
        delivered: delivered.contains(index),
      );

  /// Puts back the custody state from before an interrupted nearby share,
  /// unless the Guardian was already sealed for a custodian: that record is
  /// kept so its receipt can still be verified later.
  @action
  Future<void> restoreUnsealedCustody(int index, GuardianCustodySnapshot before) async {
    final key = '$index';
    if (custodyProofs[key] != null) return;
    if (before.offer == null) {
      custodyOffers.remove(key);
    } else {
      custodyOffers[key] = before.offer!;
    }
    if (before.proof != null) custodyProofs[key] = before.proof!;
    if (before.confirmed) custodyConfirmed.add(index);
    if (before.delivered) delivered.add(index);
    await _persistRoster();
  }

  /// The Cake Wallet side of "Share nearby" for [share].
  GuardianNearbySender nearbySender(RecoveryShare share) => _NearbySender(this, share);

  @action
  Future<void> confirmCupcake(int index, String receipt) async {
    final proof = await GuardianTransfer.call<String>('fingerprint', {'text': receipt});
    if (proof != custodyProofs['$index']) throw const FormatException();
    _nameSave?.cancel();
    final previousDate = confirmedAt['$index'];
    confirmedAt['$index'] = DateTime.now().millisecondsSinceEpoch;
    final newConfirmation = custodyConfirmed.add(index);
    final newDelivery = delivered.add(index);
    try {
      await _persistRoster();
    } catch (_) {
      if (previousDate != null) {
        confirmedAt['$index'] = previousDate;
      } else {
        confirmedAt.remove('$index');
      }
      if (newConfirmation) custodyConfirmed.remove(index);
      if (newDelivery) delivered.remove(index);
      rethrow;
    }
    custodyStep = CupcakeStep.complete;
  }

  @action
  Future<void> showCustodyAgain(int index) async {
    final offer = custodyOffers['$index'];
    if (offer == null) return;
    if (custodyStep == CupcakeStep.reply) {
      final valid = await GuardianTransfer.call<String>('offer', {'text': offer});
      if (valid != offer) {
        error = S.current.guardian_error_invitation_expired;
        return;
      }
      custodyStep = CupcakeStep.invite;
    } else {
      encryptedPacket = await GuardianTransfer.channel
          .invokeMethod<String>('outgoing', {'text': offer, 'proof': custodyProofs['$index']});
      if (encryptedPacket == null) {
        error = S.current.guardian_error_delivery_unavailable;
        return;
      }
      custodyStep = CupcakeStep.deliver;
    }
  }

  @action
  Future<void> resumeCustody(int index) async {
    custodyStep = resumeStep(index);
    if (custodyStep == CupcakeStep.receipt) {
      final offer = custodyOffers['$index'];
      if (offer != null) {
        try {
          encryptedPacket = await GuardianTransfer.channel
              .invokeMethod<String>('outgoing', {'text': offer, 'proof': custodyProofs['$index']});
        } catch (_) {
          encryptedPacket = null;
        }
      }
      return;
    }
    if (custodyStep != CupcakeStep.deliver) return;
    // Reopen only the ciphertext for this invitation and verified local proof.
    custodyStep = CupcakeStep.receipt;
    try {
      await showCustodyAgain(index);
    } catch (_) {
      error = S.current.guardian_error_reopen_encrypted;
    }
  }

  @action
  Future<void> markHandoff(int index, bool waiting) async {
    final changed = waiting ? toShare.remove(index) : toShare.add(index);
    if (!changed) return;
    try {
      await _persistRoster();
    } catch (_) {
      if (waiting) {
        toShare.add(index);
      } else {
        toShare.remove(index);
      }
      rethrow;
    }
  }

  @action
  Future<void> handoffShared(int index) async {
    await markHandoff(index, true);
    custodyStep = custodyStep == CupcakeStep.invite ? CupcakeStep.reply : CupcakeStep.receipt;
  }

  @action
  Future<void> closeCustody() async {
    final index = activeCustody;
    activeCustody = null;
    try {
      await _persistRoster();
    } catch (_) {
      activeCustody = index;
      rethrow;
    }
    encryptedPacket = null;
  }

  /// Adds the share returned by a Cupcake custodian for this recovery.
  @action
  Future<void> acceptCupcakeRecovery(String reply) async {
    final bytes = await GuardianTransfer.call<Uint8List>('accept', {
      'purpose': 'recovery',
      'text': reply,
      if (shares.isNotEmpty)
        'existing': {
          'label': shares.first.userLabel,
          'threshold': shares.first.threshold,
          'total': shares.first.totalShares,
          'indexes': shares.map((s) => s.shareIndex).toList(),
        },
    });
    final batch = <RecoveryShare>[];
    addShare(bytes, batch);
    commitImported(batch);
  }

  @action
  void setCustodyError(String message) => error = message;

  void dispose() {
    _disposed = true;
    _importPassphrase = null;
    _nameSave?.cancel();
    for (final share in shares) {
      share.dispose();
    }
  }
}

class _NearbySender implements GuardianNearbySender {
  _NearbySender(this._viewModel, this._share);
  final GuardianBackupViewModelBase _viewModel;
  final RecoveryShare _share;

  @override
  Future<String> createOffer() => _viewModel.beginNearbyCustody(_share.shareIndex);

  @override
  Future<String> seal(String reply) async =>
      await _viewModel.prepareCupcake(_share, reply) ??
      (throw StateError('Device authentication was cancelled.'));

  @override
  Future<void> confirmReceipt(String receipt) =>
      _viewModel.confirmCupcake(_share.shareIndex, receipt);
}
