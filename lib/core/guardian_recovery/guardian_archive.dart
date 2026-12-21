import 'dart:convert';
import 'dart:io';

import 'package:cake_backup/backup.dart' as backup;
import 'package:cake_wallet/core/guardian_recovery/guardian_roster.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cw_core/utils/print_verbose.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

const guardianChannel = MethodChannel('com.cake_wallet/guardians');

/// The wallet's Guardian archive.
///
/// Access is gated by Cake's own authentication of the Guardians screen (the
/// Cake PIN, or the biometrics the user enabled in Cake), as for the seed:
/// opening or exporting asks for nothing else.
/// - iOS: sealed by a Secure Enclave key of this device (no backup, no
///   prompt, usable while the device is unlocked, kept if the passcode is
///   removed). Archives sealed by the first key, which required Face ID or the
///   passcode at every use and disappeared with the passcode, open once with
///   that prompt and are sealed again with the current key.
/// - Android and other platforms: encrypted with the wallet password.
class GuardianArchive {
  GuardianArchive(this.file, {required this.password, required this.directPassword});

  final File file;
  final String password;
  final bool directPassword;

  /// Current Secure Enclave key (`com.cake_wallet.guardians.archive.v2`).
  static const _enclaveVersion = 0x48;

  /// First Secure Enclave key (`...archive.v1`): `.userPresence`, deleted by iOS
  /// when the passcode is removed. Read only, to migrate.
  static const _legacyEnclaveVersion = 0x47;
  static const _maxBytes = 1024 * 1024;

  // defaultTargetPlatform, not Platform, so tests can run the iOS paths.
  static bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<GuardianRoster?> read() async {
    if (!await file.exists()) return null;
    final handle = await file.open();
    final Uint8List encrypted;
    try {
      encrypted = await handle.read(_maxBytes + 1);
    } finally {
      await handle.close();
    }
    if (encrypted.isEmpty || encrypted.length > _maxBytes) throw const FormatException();
    final version = encrypted.first;
    final Uint8List plaintext;
    if (version == _enclaveVersion || version == _legacyEnclaveVersion) {
      if (!_isIOS) throw const FormatException();
      // 'openLegacy' is the only call that still shows the device owner prompt
      // (the first key requires it); [needsMigration] then reports true.
      plaintext = await guardianChannel.invokeMethod<Uint8List>(
              version == _enclaveVersion ? 'open' : 'openLegacy',
              Uint8List.sublistView(encrypted, 1)) ??
          (throw const FormatException());
    } else {
      if (version != backup.lowEntropyVersion && version != backup.highEntropyVersion) {
        throw const FormatException();
      }
      plaintext = await backup.decrypt(password, encrypted);
    }
    final GuardianRoster roster;
    try {
      roster = GuardianRoster.decode(plaintext);
    } finally {
      zeroize(plaintext);
    }
    if (_isIOS) {
      // Idempotent. [write] protects the file only after the rename, so a
      // failure there is completed at the next opening (the content is sealed
      // either way).
      try {
        await guardianChannel.invokeMethod<void>('protectArchive', file.path);
      } catch (error) {
        printV('Guardian archive: protection still pending: $error');
      }
    }
    return roster;
  }

  Future<void> write(GuardianRoster data) async {
    final bytes = data.encode();
    try {
      if (bytes.length > _maxBytes - 1024) throw const FormatException();
      final Uint8List encrypted;
      if (_isIOS) {
        final sealed = await guardianChannel.invokeMethod<Uint8List>('seal', bytes) ??
            (throw const FormatException());
        encrypted = Uint8List(sealed.length + 1)
          ..[0] = _enclaveVersion
          ..setAll(1, sealed);
      } else {
        encrypted = await backup.encrypt(password, bytes, highEntropyPassphrase: !directPassword);
      }
      // Each writer owns a separate staging file. The old archive remains readable
      // until the replacement has been written and flushed.
      final stage = await file.parent.createTemp('.guardians-');
      try {
        final pending = await File('${stage.path}/archive').writeAsBytes(encrypted, flush: true);
        await pending.rename(file.path);
        if (_isIOS) await guardianChannel.invokeMethod<void>('protectArchive', file.path);
      } finally {
        await stage.delete(recursive: true);
      }
    } finally {
      zeroize(bytes);
    }
  }

  static const fileName = 'guardians.enc';
  static const _stagePrefix = '.guardians-rename-';
  static const _intentName = 'intent.json';

  /// Moves the archive out of [walletDirectory] before the wallet is renamed to
  /// [renamedTo], since the rename may recreate or delete that directory. The
  /// staging directory records both wallet directory names before the archive
  /// moves, so [reconcileInterrupted] can return it after a crash mid-rename.
  /// Names, not paths: the app container moves on iOS updates and restores.
  static Future<File?> detach(String walletDirectory, {required String renamedTo}) async {
    final archive = File('$walletDirectory/$fileName');
    if (!await archive.exists()) return null;
    final typeDirectory = Directory(walletDirectory).parent;
    final stage = await typeDirectory.createTemp(_stagePrefix);
    await File('${stage.path}/$_intentName').writeAsString(
        jsonEncode({'from': p.basename(walletDirectory), 'to': renamedTo}),
        flush: true);
    return archive.rename('${stage.path}/$fileName');
  }

  /// Puts a [staged] archive into [walletDirectory] after a rename.
  static Future<void> attach(File staged, String walletDirectory) async {
    final target = File('$walletDirectory/$fileName');
    if (await target.exists()) {
      throw const FileSystemException('A guardian archive already exists for this wallet.');
    }
    await staged.rename(target.path);
    await staged.parent.delete(recursive: true);
    if (_isIOS) await guardianChannel.invokeMethod<void>('protectArchive', target.path);
  }

  /// Finishes wallet renames interrupted between [detach] and [attach]. Call at
  /// startup, before any wallet is opened. A staged archive is removed only once
  /// it sits in a wallet directory; anything ambiguous stays staged. Never throws.
  static Future<void> reconcileInterrupted(Directory walletsRoot) async {
    try {
      if (!await walletsRoot.exists()) return;
      final typeDirectories = await walletsRoot.list(followLinks: false).toList();
      for (final typeDirectory in typeDirectories.whereType<Directory>()) {
        final stages = await typeDirectory
            .list(followLinks: false)
            .where((entry) => entry is Directory && p.basename(entry.path).startsWith(_stagePrefix))
            .cast<Directory>()
            .toList();
        for (final stage in stages) {
          try {
            await _reconcileStage(stage);
          } catch (error) {
            printV('Guardian archive: could not reconcile ${stage.path}: $error');
          }
        }
      }
    } catch (error) {
      printV('Guardian archive: reconciliation skipped: $error');
    }
  }

  static Future<void> _reconcileStage(Directory stage) async {
    final staged = File('${stage.path}/$fileName');
    if (!await staged.exists()) {
      // The crash came before the archive left the wallet, or after attach moved it.
      await stage.delete(recursive: true);
      return;
    }
    final intent = File('${stage.path}/$_intentName');
    if (!await intent.exists()) return; // Staged by an older build: leave it untouched.
    final paths = jsonDecode(await intent.readAsString()) as Map<String, dynamic>;
    final targets = <String>[];
    // Resolved against the stage's own type directory. Older builds wrote
    // absolute paths, which go stale when the data root moves: only their last
    // component is used.
    final typeDirectory = stage.parent.path;
    final directories = [paths['from'] as String, paths['to'] as String].map((recorded) {
      final name = p.basename(recorded);
      if (name.isEmpty || name == '.' || name == '..') {
        throw const FormatException('Invalid wallet name in a rename journal.');
      }
      return p.join(typeDirectory, name);
    }).toList();
    for (final directory in directories) {
      if (await _holdsWalletFiles(directory) && !await File('$directory/$fileName').exists()) {
        targets.add(directory);
      }
    }
    if (targets.isEmpty) return;
    // Both directories hold wallet files only while the rename has copied the old
    // directory but not yet deleted it; either may be the live wallet, so both
    // get the archive.
    for (final directory in targets.skip(1)) {
      final copy = await staged.copy('$directory/$fileName');
      if (_isIOS) await guardianChannel.invokeMethod<void>('protectArchive', copy.path);
    }
    await attach(staged, targets.first);
  }

  static Future<bool> _holdsWalletFiles(String path) async {
    final directory = Directory(path);
    if (!await directory.exists()) return false;
    return !(await directory.list(followLinks: false).isEmpty);
  }

  /// True on iOS while the archive is not sealed by the current key: the
  /// caller writes it again after a successful [read].
  Future<bool> needsMigration() async {
    if (!_isIOS) return false;
    final handle = await file.open();
    try {
      return await handle.readByte() != _enclaveVersion;
    } finally {
      await handle.close();
    }
  }

  /// Deletes the first Secure Enclave key once no archive under [walletsRoot]
  /// (`<type>/<wallet>/guardians.enc`, and archives staged by a wallet rename)
  /// is sealed by it. iOS only. Never throws.
  ///
  /// Conservative: every directory on the way is listed, so one that cannot be
  /// read raises instead of looking empty (`exists` would only answer false);
  /// an archive that cannot be opened, a link, or anything else unexpected
  /// keeps the key.
  static Future<void> retireLegacyKeyIfUnused(Directory walletsRoot) async {
    if (!_isIOS) return;
    try {
      if (await _mayHoldLegacyArchive(walletsRoot)) return;
      await guardianChannel.invokeMethod<void>('retireLegacyKey');
    } catch (error) {
      printV('Guardian archive: legacy key kept: $error');
    }
  }

  static Future<bool> _mayHoldLegacyArchive(Directory walletsRoot) async {
    if (!await walletsRoot.exists()) {
      // `exists` is also false when the path cannot be checked: confirm the
      // absence through the parent's listing.
      final name = p.basename(walletsRoot.path);
      await for (final entry in walletsRoot.parent.list(followLinks: false)) {
        if (p.basename(entry.path) == name) return true;
      }
      return false;
    }
    await for (final typeDirectory in walletsRoot.list(followLinks: false)) {
      if (typeDirectory is Link) return true;
      if (typeDirectory is! Directory) continue;
      await for (final wallet in typeDirectory.list(followLinks: false)) {
        if (wallet is Link) return true;
        if (wallet is! Directory) continue;
        await for (final entry in wallet.list(followLinks: false)) {
          if (p.basename(entry.path) != fileName) continue;
          if (entry is! File) return true;
          final handle = await entry.open();
          try {
            if (await handle.readByte() == _legacyEnclaveVersion) return true;
          } finally {
            await handle.close();
          }
        }
      }
    }
    return false;
  }
}
