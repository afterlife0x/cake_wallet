import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_archive.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_export_staging.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_share_file.dart';
import 'package:cake_wallet/entities/qr_scanner.dart';
import 'package:cake_wallet/generated/i18n.dart';
import 'package:cake_wallet/src/screens/base_page.dart';
import 'package:cake_wallet/src/screens/guardian_recovery/cupcake_custody_wizard.dart';
import 'package:cake_wallet/src/widgets/alert_with_one_action.dart';
import 'package:cake_wallet/src/widgets/alert_with_two_actions.dart';
import 'package:cake_wallet/src/widgets/base_text_form_field.dart';
import 'package:cake_wallet/src/widgets/primary_button.dart';
import 'package:cake_wallet/src/widgets/standard_checkbox.dart';
import 'package:cake_wallet/utils/share_util.dart';
import 'package:cake_wallet/utils/show_pop_up.dart';
import 'package:cake_wallet/view_model/guardian_backup_view_model.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:guardian_transfer/guardian_transfer.dart';
import 'package:share_plus/share_plus.dart';

Future<String?> _scanGuardianQr(BuildContext context) =>
    presentQRScanner(context, showManualInput: false);

/// Guardian backup of the open wallet, or wallet recovery from Guardian shares
/// when [viewModel] has no wallet. Recovery pops with a `RestoredWallet`.
class GuardianRecoveryPage extends BasePage {
  GuardianRecoveryPage(this.viewModel, {this.scanQr = _scanGuardianQr});

  final GuardianBackupViewModel viewModel;
  final GuardianScanner scanQr;

  @override
  String get title => S.current.guardians;

  @override
  Widget body(BuildContext context) => _GuardianBody(viewModel, scanQr);
}

/// Asks whether to protect an exported share. Returns null when cancelled and
/// a null passphrase when the user exports the share without encryption.
Future<({String? passphrase})?> showGuardianExportProtection(BuildContext context) =>
    showPopUp<({String? passphrase})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ExportProtectionDialog(),
    );

// Dialogs own their controllers so they outlive the closing animation.
class _ExportProtectionDialog extends StatefulWidget {
  const _ExportProtectionDialog();

  @override
  State<_ExportProtectionDialog> createState() => _ExportProtectionDialogState();
}

class _ExportProtectionDialogState extends State<_ExportProtectionDialog> {
  final _password = TextEditingController();
  final _repeated = TextEditingController();
  var _encrypt = true;
  var _invalid = false;

  @override
  void dispose() {
    _password.clear();
    _repeated.clear();
    _password.dispose();
    _repeated.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _password.text;
    if (_encrypt &&
        (value.length < GuardianShareFile.minPassphraseLength || value != _repeated.text)) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop((passphrase: _encrypt ? value : null));
  }

  @override
  Widget build(BuildContext context) {
    final strings = S.of(context);
    final minimum = GuardianShareFile.minPassphraseLength.toString();
    return AlertWithTwoActions(
      alertTitle: strings.guardian_export_title,
      alertContent: '',
      alertBarrierDismissible: false,
      alertContentTextWidget: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StandardCheckbox(
            key: const ValueKey('guardian_export_encrypt_checkbox'),
            value: _encrypt,
            caption: strings.guardian_export_protect,
            onChanged: (value) => setState(() {
              _encrypt = value;
              _invalid = false;
            }),
          ),
          const SizedBox(height: 12),
          if (_encrypt) ...[
            Text(strings.guardian_export_passphrase_hint(minimum)),
            const SizedBox(height: 12),
            BaseTextFormField(
              key: const ValueKey('guardian_export_passphrase'),
              controller: _password,
              hintText: strings.guardian_passphrase,
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
            ),
            const SizedBox(height: 8),
            BaseTextFormField(
              key: const ValueKey('guardian_export_passphrase_repeat'),
              controller: _repeated,
              hintText: strings.guardian_repeat_passphrase,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              onSubmit: (_) => _submit(),
            ),
            if (_invalid)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(strings.guardian_export_passphrase_invalid(minimum),
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ] else
            Text(strings.guardian_export_unprotected_warning,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
      leftButtonText: strings.cancel,
      rightButtonText: strings.continue_text,
      actionLeftButton: () => Navigator.of(context).pop(),
      actionRightButton: _submit,
      alertRightActionButtonKey: const ValueKey('guardian_export_continue'),
    );
  }
}

/// Asks for the passphrase of one encrypted share. Pops with the decrypted
/// CakeShare bytes, or with null when the user skips it.
class _UnlockShareDialog extends StatefulWidget {
  const _UnlockShareDialog(this.envelope, this.source, this.onUnlocked);
  final Uint8List envelope;
  final String source;
  final ValueChanged<String> onUnlocked;

  @override
  State<_UnlockShareDialog> createState() => _UnlockShareDialogState();
}

class _UnlockShareDialogState extends State<_UnlockShareDialog> {
  final _password = TextEditingController();
  String? _message;
  var _unlocking = false;

  @override
  void dispose() {
    _password.clear();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_unlocking) return;
    final strings = S.of(context);
    final value = _password.text;
    if (value.isEmpty) {
      setState(() => _message = strings.guardian_enter_passphrase);
      return;
    }
    setState(() {
      _unlocking = true;
      _message = null;
    });
    try {
      final opened = await GuardianShareFile.decrypt(widget.envelope, value);
      if (!mounted) {
        zeroize(opened);
        return;
      }
      widget.onUnlocked(value);
      Navigator.of(context).pop(opened);
    } on GuardianSharePassphraseException {
      if (mounted) {
        setState(() {
          _unlocking = false;
          _message = strings.guardian_wrong_passphrase;
        });
      }
    } on FormatException {
      if (mounted) {
        setState(() {
          _unlocking = false;
          _message = strings.guardian_damaged_share;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = S.of(context);
    return AlertWithTwoActions(
      alertTitle: strings.guardian_passphrase_required,
      alertContent: '',
      alertBarrierDismissible: false,
      alertContentTextWidget: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.guardian_share_protected(widget.source)),
          const SizedBox(height: 12),
          BaseTextFormField(
            key: const ValueKey('guardian_import_passphrase'),
            controller: _password,
            hintText: strings.guardian_passphrase,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            enabled: !_unlocking,
            onSubmit: (_) => _submit(),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(_message!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            ),
          if (_unlocking) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      leftButtonText: strings.skip,
      rightButtonText: strings.unlock,
      actionLeftButton: () {
        if (!_unlocking) Navigator.of(context).pop();
      },
      actionRightButton: _submit,
      alertRightActionButtonKey: const ValueKey('guardian_import_unlock'),
    );
  }
}

class _GuardianBody extends StatefulWidget {
  const _GuardianBody(this.viewModel, this.scanQr);
  final GuardianBackupViewModel viewModel;
  final GuardianScanner scanQr;

  @override
  State<_GuardianBody> createState() => _GuardianBodyState();
}

class _GuardianBodyState extends State<_GuardianBody> {
  GuardianBackupViewModel get vm => widget.viewModel;
  DateTime? _lastExport;
  int? _lastExportIndex;

  @override
  void initState() {
    super.initState();
    vm.init();
  }

  @override
  void dispose() {
    vm.dispose();
    super.dispose();
  }

  Future<bool> _confirm(String title, String content, String action) async =>
      await showPopUp<bool>(
        context: context,
        builder: (dialog) => AlertWithTwoActions(
          alertTitle: title,
          alertContent: content,
          leftButtonText: S.of(dialog).cancel,
          rightButtonText: action,
          actionLeftButton: () => Navigator.of(dialog).pop(false),
          actionRightButton: () => Navigator.of(dialog).pop(true),
        ),
      ) ==
      true;

  // Export ----------------------------------------------------------------

  Future<void> _exportSaved(int index, {required bool downloadFile}) async {
    final share = vm.savedShare(index);
    if (share == null) {
      await showPopUp<void>(
        context: context,
        builder: (dialog) => AlertWithOneAction(
          alertTitle: S.of(dialog).guardian_share_unavailable_title,
          alertContent: S.of(dialog).guardian_share_unavailable,
          buttonText: S.of(dialog).ok,
          buttonAction: () => Navigator.of(dialog).pop(),
        ),
      );
      return;
    }
    if (downloadFile) {
      await _download(share);
      return;
    }
    final qr = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(S.of(sheet).guardian_share_file),
              onTap: () => Navigator.pop(sheet, false)),
          ListTile(
              leading: const Icon(Icons.qr_code_2),
              title: Text(S.of(sheet).guardian_share_qr_image),
              onTap: () => Navigator.pop(sheet, true)),
        ]),
      ),
    );
    if (qr != null && mounted) await _export(share, qr);
  }

  Future<void> _download(CakeShare share) async {
    final protection = await showGuardianExportProtection(context);
    if (protection == null || !mounted) return;
    final bytes = await vm.exportPayload(share, passphrase: protection.passphrase, qr: false);
    try {
      final name = 'guardian-${share.shareIndex}.cake';
      final saved = Platform.isIOS
          ? await guardianChannel.invokeMethod<bool>('download', {'name': name, 'bytes': bytes}) ==
              true
          : await FilePicker.platform.saveFile(
                  dialogTitle: S.current.guardian_save_share, fileName: name, bytes: bytes) !=
              null;
      if (saved && mounted) await vm.markExported(share.shareIndex, qr: false);
    } finally {
      zeroize(bytes);
    }
  }

  Future<void> _export(CakeShare share, bool qr) async {
    final previous = _lastExport;
    if (previous != null &&
        _lastExportIndex != share.shareIndex &&
        DateTime.now().difference(previous) < const Duration(seconds: 5)) {
      final proceed = await _confirm(
        S.of(context).guardian_different_destination_title,
        S.of(context).guardian_different_destination(vm.threshold.toString()),
        S.of(context).continue_text,
      );
      if (!proceed || !mounted) return;
    }
    final protection = await showGuardianExportProtection(context);
    if (protection == null || !mounted) return;
    final bytes = await vm.exportPayload(share, passphrase: protection.passphrase, qr: qr);
    Directory? temp;
    String? stageToken;
    try {
      final name = 'guardian-${share.shareIndex}.${qr ? 'png' : 'cake'}';
      final String path;
      if (Platform.isIOS) {
        final staged = await guardianChannel
            .invokeMapMethod<String, String>('stage', {'name': name, 'bytes': bytes});
        if (staged == null) return;
        stageToken = staged['token']!;
        path = staged['path']!;
      } else {
        temp = await GuardianExportStaging.create();
        path = (await File('${temp.path}/$name').writeAsBytes(bytes, flush: true)).path;
      }
      if (!mounted) return;
      final result = await ShareUtil.shareFile(filePath: path, fileName: name, context: context);
      var confirmed = result.status == ShareResultStatus.success;
      if (!confirmed && mounted) {
        confirmed = await showPopUp<bool>(
              context: context,
              builder: (dialog) => AlertWithTwoActions(
                alertTitle: S.of(dialog).guardian_share_result_title,
                alertContent: S.of(dialog).guardian_share_result,
                leftButtonText: S.of(dialog).guardian_not_yet,
                rightButtonText: S.of(dialog).guardian_saved_or_sent,
                actionLeftButton: () => Navigator.of(dialog).pop(false),
                actionRightButton: () => Navigator.of(dialog).pop(true),
              ),
            ) ==
            true;
      }
      if (confirmed && mounted) {
        _lastExport = DateTime.now();
        _lastExportIndex = share.shareIndex;
        await vm.markExported(share.shareIndex, qr: qr);
      }
    } finally {
      zeroize(bytes);
      if (stageToken != null) await guardianChannel.invokeMethod<void>('removeStage', stageToken);
      if (temp != null) await temp.delete(recursive: true);
    }
  }

  // Import ----------------------------------------------------------------

  /// Adds one file or QR payload. Encrypted payloads ask for their passphrase.
  Future<void> _importPayload(Uint8List bytes, String source, List<CakeShare> batch) async {
    if (!GuardianShareFile.isEncrypted(bytes)) {
      vm.addShare(bytes, batch);
      return;
    }
    final plaintext = await vm.openWithRememberedPassphrase(bytes) ??
        (mounted
            ? await showPopUp<Uint8List>(
                context: context,
                barrierDismissible: false,
                builder: (_) => _UnlockShareDialog(bytes, source, vm.rememberPassphrase),
              )
            : null);
    if (plaintext != null) vm.addShare(plaintext, batch);
  }

  /// Reads a Guardian QR from the camera or, when available, from a saved image.
  Future<({String code, String source})?> _readGuardianQr() async {
    var fromImage = false;
    // Android has no QR image decoder in the Guardian transfer plugin.
    if (vm.transferAvailable && GuardianTransfer.canOpenQrImage) {
      final choice = await showModalBottomSheet<bool>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: Text(S.of(sheet).guardian_scan_with_camera),
                onTap: () => Navigator.pop(sheet, false)),
            ListTile(
                leading: const Icon(Icons.image_outlined),
                title: Text(S.of(sheet).guardian_choose_qr_image),
                onTap: () => Navigator.pop(sheet, true)),
          ]),
        ),
      );
      if (choice == null || !mounted) return null;
      fromImage = choice;
    }
    // The Guardian transfer plugin already decodes a QR image picked from Photos.
    final code = fromImage
        ? await GuardianTransfer.channel.invokeMethod<String>('photo')
        : await widget.scanQr(context);
    if (code == null || !mounted) return null;
    if (code.isEmpty) throw const FormatException('No QR code found in the image.');
    return (
      code: code,
      source: fromImage ? S.current.guardian_this_qr_image : S.current.guardian_this_qr_code,
    );
  }

  Future<void> _importShares(bool qr) async {
    final batch = <CakeShare>[];
    final failed = <String, Object>{};
    // A file that fails must not keep the others out.
    Future<void> tryImport(Uint8List bytes, String source) async {
      try {
        await _importPayload(bytes, source, batch);
      } on Exception catch (error) {
        failed[source] = error;
      }
    }

    try {
      if (qr) {
        final scanned = await _readGuardianQr();
        if (scanned != null) {
          if (scanned.code.length > 1660) throw const FormatException();
          final bytes = base64Url.decode(scanned.code);
          try {
            await _importPayload(bytes, scanned.source, batch);
          } finally {
            zeroize(bytes);
          }
        }
      } else if (Platform.isIOS || Platform.isAndroid) {
        // The native picker checks names, count and sizes before reading, and
        // reads each file with a bound (AppDelegate.swift, GuardianFileImport.java).
        final files = await guardianChannel.invokeListMethod<Uint8List>('import') ?? [];
        try {
          for (var i = 0; i < files.length; i++) {
            if (!mounted) return;
            await tryImport(
                files[i],
                files.length == 1
                    ? S.current.guardian_this_file
                    : S.current.guardian_file_of(
                        (i + 1).toString(), files.length.toString()));
          }
        } finally {
          for (final bytes in files) {
            zeroize(bytes);
          }
        }
      } else {
        // Desktop: the picker returns the original paths.
        final files =
            await FilePicker.platform.pickFiles(type: FileType.any, allowMultiple: true);
        for (final item in files?.files ?? <PlatformFile>[]) {
          if (!mounted) return;
          if (item.path == null ||
              !item.name.toLowerCase().endsWith('.cake') ||
              item.size > GuardianShareFile.maxEncryptedBytes) {
            failed[item.name] = const FormatException();
            continue;
          }
          final handle = await File(item.path!).open();
          try {
            final bytes = await handle.read(GuardianShareFile.maxEncryptedBytes + 1);
            try {
              await tryImport(bytes, item.name);
            } finally {
              zeroize(bytes);
            }
          } finally {
            await handle.close();
          }
        }
      }
      if (failed.isNotEmpty) throw GuardianImportException(failed);
    } finally {
      // Keep every share that was already validated, even if another file
      // fails, so the user does not have to import and unlock it again.
      if (mounted) vm.commitImported(batch);
      for (final s in batch) {
        s.dispose();
      }
    }
  }

  Future<void> _recover() async {
    final (wallet: restored, :rejected) = await vm.recover();
    if (rejected.isNotEmpty && mounted) {
      await showPopUp<void>(
        context: context,
        builder: (dialog) => AlertWithOneAction(
          alertTitle: S.of(dialog).guardian_rejected_title,
          alertContent: S.of(dialog).guardian_rejected_shares(rejected.join(', ')),
          buttonText: S.of(dialog).ok,
          buttonAction: () => Navigator.of(dialog).pop(),
        ),
      );
    }
    if (!mounted) {
      restored.clearGuardianShares();
      return;
    }
    Navigator.of(context).pop(restored);
  }

  // Cupcake custody -------------------------------------------------------

  Future<void> _openCustody(int index, {bool restart = false}) async {
    if (restart &&
        !await _confirm(S.of(context).guardian_cupcake_restart_title,
            S.of(context).guardian_cupcake_restart, S.of(context).guardian_cupcake_start_again)) {
      return;
    }
    await vm.openCustody(index, restart: restart);
  }

  Future<void> _readCustody(CakeShare share, String source) async {
    final reply = vm.custodyStep == CupcakeStep.reply;
    final strings = S.of(context);
    try {
      final text = await GuardianTransfer.read(
          context, reply ? 'custody-key' : 'receipt', widget.scanQr,
          inputSource: source,
          verifyPrompt: reply
              ? strings.guardian_cupcake_verify_reply(share.shareIndex.toString())
              : null);
      if (!mounted || text == null) return;
      if (reply) {
        await vm.prepareCupcake(share, text);
      } else {
        await vm.confirmCupcake(share.shareIndex, text);
      }
    } catch (_) {
      vm.setCustodyError(reply
          ? strings.guardian_cupcake_reply_error
          : strings.guardian_cupcake_receipt_error);
    }
  }

  Future<void> _receiveCupcake() async {
    final text = await GuardianTransfer.read(context, 'recovery-reply', widget.scanQr,
        verifyPrompt: S.of(context).guardian_cupcake_verify_return);
    if (text == null || !mounted) return;
    await vm.acceptCupcakeRecovery(text);
  }

  Future<void> _shareNearby(CakeShare share) async {
    final index = share.shareIndex;
    final key = '$index';
    // Like restarting an invitation: the previous custodian keeps their copy.
    if ((vm.custodyOffers.containsKey(key) || vm.custodyProofs.containsKey(key)) &&
        !await _confirm(S.of(context).guardian_cupcake_restart_title,
            S.of(context).guardian_cupcake_restart, S.of(context).guardian_cupcake_start_again)) {
      return;
    }
    if (!mounted) return;
    final before = vm.custodySnapshot(index);
    final completed = await GuardianNearby.share(context, vm.nearbySender(share));
    if (!completed) await vm.restoreUnsealedCustody(index, before);
  }

  Widget _nearbyAction(CakeShare share, {bool compact = false}) {
    final label = guardianStrings(context).nearbyShare;
    final action = vm.busy ? null : () => vm.run(() => _shareNearby(share));
    return compact
        ? IconButton(
            key: ValueKey('guardian_share_nearby_${share.shareIndex}'),
            tooltip: label,
            onPressed: action,
            icon: const Icon(Icons.tap_and_play, size: 20),
          )
        : FilledButton.tonalIcon(
            key: ValueKey('guardian_share_nearby_${share.shareIndex}'),
            onPressed: action,
            icon: const Icon(Icons.tap_and_play),
            label: Text(label));
  }

  Widget _cupcakeAction(CakeShare share, {bool compact = false}) {
    final index = share.shareIndex;
    final strings = S.of(context);
    final label = vm.custodyConfirmed.contains(index)
        ? strings.guardian_cupcake_view
        : vm.custodyOffers.containsKey('$index') || vm.custodyProofs.containsKey('$index')
            ? strings.guardian_cupcake_continue
            : strings.guardian_cupcake_set_up;
    final action = vm.busy ? null : () => vm.run(() => _openCustody(index));
    return compact
        ? IconButton(
            tooltip: label,
            onPressed: action,
            icon: Builder(
              builder: (context) => SvgPicture.asset(
                'assets/images/cupcake.svg',
                width: 20,
                height: 20,
                colorFilter: ColorFilter.mode(IconTheme.of(context).color!, BlendMode.srcIn),
              ),
            ),
          )
        : FilledButton.icon(
            onPressed: action, icon: const Icon(Icons.shield_outlined), label: Text(label));
  }

  // Build -----------------------------------------------------------------

  Widget _button(String text, Future<void> Function() action, {bool enabled = true}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: PrimaryButton(
          text: text,
          color: Theme.of(context).colorScheme.primary,
          textColor: Theme.of(context).colorScheme.onPrimary,
          isDisabled: vm.busy || !enabled,
          onPressed: () => vm.run(action),
        ),
      );

  Widget _number(String label, int value, int min, int max, ValueChanged<int> change) => ListTile(
        title: Text(label),
        trailing: SizedBox(
          width: 96,
          child: DropdownButton<int>(
            isExpanded: true,
            alignment: Alignment.center,
            value: value,
            items: [
              for (var i = min; i <= max; i++)
                DropdownMenuItem(value: i, child: Center(child: Text('$i'))),
            ],
            onChanged: vm.busy
                ? null
                : (i) {
                    if (i != null) change(i);
                  },
          ),
        ),
      );

  String _status(int index) {
    final strings = S.of(context);
    if (vm.savedShare(index) == null) return strings.guardian_status_not_imported;
    if (vm.delivered.contains(index)) {
      return vm.custodyConfirmed.contains(index)
          ? strings.guardian_custody_confirmed
          : strings.guardian_status_shared;
    }
    return vm.custodyProofs.containsKey('$index')
        ? strings.guardian_status_awaiting_receipt
        : strings.guardian_status_not_shared;
  }

  /// Puts the actions below the name where they would leave it too little room.
  Widget _nameAndActions(List<Widget> name, List<Widget> actions) {
    final room = MediaQuery.sizeOf(context).width - kMinInteractiveDimension * actions.length;
    return room < MediaQuery.textScalerOf(context).scale(170)
        ? Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Row(children: name),
            Row(mainAxisSize: MainAxisSize.min, children: actions),
          ])
        : Row(children: [...name, ...actions]);
  }

  List<Widget> _savedRoster() {
    final colors = Theme.of(context).colorScheme;
    final strings = S.of(context);
    return [
      Text(strings.guardian_required_of(vm.threshold.toString(), vm.total.toString())),
      const SizedBox(height: 12),
      for (var i = 1; i <= vm.total; i++)
        Container(
          key: ValueKey('saved_guardian_$i'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: _nameAndActions([
            Icon(Icons.person_outline, size: 20, color: colors.primary),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(vm.guardianName(i),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 2),
                Text(_status(i),
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: colors.onSurfaceVariant)),
              ],
            )),
          ], [
            if (vm.nearbyAvailable && vm.savedShare(i) != null)
              _nearbyAction(vm.savedShare(i)!, compact: true),
            if (vm.transferAvailable && vm.savedShare(i) != null)
              _cupcakeAction(vm.savedShare(i)!, compact: true),
            IconButton(
              tooltip: strings.guardian_download_file,
              icon: const Icon(Icons.file_download_outlined, size: 20),
              onPressed: vm.busy ? null : () => vm.run(() => _exportSaved(i, downloadFile: true)),
            ),
            IconButton(
              tooltip: strings.guardian_share,
              icon: const Icon(Icons.ios_share_outlined, size: 20),
              onPressed: vm.busy ? null : () => vm.run(() => _exportSaved(i, downloadFile: false)),
            ),
          ]),
        ),
      Text(vm.shares.isNotEmpty
          ? (Platform.isIOS
              ? strings.guardian_saved_ios
              : strings.guardian_saved_encrypted)
          : strings.guardian_saved_names_only),
      _button(strings.done, () async {
        if (mounted) Navigator.of(context).pop(vm.allDelivered);
      }),
      TextButton.icon(
        icon: const Icon(Icons.refresh, size: 18),
        label: Text(strings.guardian_create_new_shares),
        onPressed: vm.busy
            ? null
            : () async {
                final proceed = await _confirm(strings.guardian_create_new_shares_title,
                    strings.guardian_create_new_shares_warning, strings.continue_text);
                if (mounted && proceed) vm.startNewSet();
              },
      ),
    ];
  }

  Widget _shareCard(CakeShare s) {
    final colors = Theme.of(context).colorScheme;
    final strings = S.of(context);
    final index = s.shareIndex;
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(0, 36),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      textStyle: Theme.of(context).textTheme.labelMedium,
      visualDensity: VisualDensity.standard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    return Container(
      key: ValueKey('guardian_card_$index'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Icon(Icons.person_outline, size: 20, color: colors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(strings.guardian_default_name(index.toString()),
                  style: Theme.of(context).textTheme.titleSmall),
            ),
            if (!vm.delivered.contains(index) && vm.custodyProofs.containsKey('$index'))
              Flexible(child: Text(strings.guardian_status_awaiting_receipt)),
            if (vm.delivered.contains(index)) ...[
              Icon(Icons.check_circle_outline, size: 18, color: colors.primary),
              const SizedBox(width: 4),
              Text(_status(index), style: Theme.of(context).textTheme.labelMedium),
            ],
          ]),
          const SizedBox(height: 12),
          Text(strings.name, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 6),
          BaseTextFormField(
            key: ValueKey('guardian_name_$index'),
            initialValue: vm.guardianName(index),
            enabled: !vm.busy,
            onChanged: (v) => vm.rename(index, v),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (vm.nearbyAvailable) _nearbyAction(s),
              if (vm.transferAvailable) _cupcakeAction(s),
              TextButton.icon(
                style: buttonStyle,
                onPressed: vm.busy ? null : () => vm.run(() => _export(s, false)),
                icon: Icon(
                    vm.sharedFiles.contains(index)
                        ? Icons.check_circle_outline
                        : Icons.description_outlined,
                    size: 16),
                label: Text(strings.guardian_share_file),
              ),
              TextButton.icon(
                style: buttonStyle,
                onPressed: vm.busy ? null : () => vm.run(() => _export(s, true)),
                icon: Icon(
                    vm.sharedQr.contains(index) ? Icons.check_circle_outline : Icons.qr_code_2,
                    size: 16),
                label: Text(strings.guardian_share_qr),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _newRoster() {
    final strings = S.of(context);
    return [
      Text(strings.guardian_give_each_share(vm.threshold.toString())),
      if (vm.shares.isEmpty) ...[
        _number(strings.guardian_count, vm.total, 3, 255, vm.setTotal),
        _number(strings.guardian_required_to_recover, vm.threshold, 3, vm.total, vm.setThreshold),
        _button(strings.guardian_create_shares, vm.createShares),
      ] else ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
              strings.guardian_shared_of(vm.deliveredCount.toString(), vm.total.toString()),
              style: Theme.of(context).textTheme.titleSmall),
        ),
        for (final s in vm.shares) _shareCard(s),
        _button(strings.guardian_finish, () async {
          await vm.save();
          if (mounted) Navigator.of(context).pop(true);
        }, enabled: vm.allDelivered),
      ],
    ];
  }

  List<Widget> _restore() {
    final strings = S.of(context);
    final shares = vm.shares;
    return [
      Text(strings.guardian_restore_instructions),
      Text(strings.guardian_restore_protected_hint),
      if (vm.transferAvailable) ...[
        Text(strings.guardian_cupcake_request_hint),
        _button(strings.guardian_cupcake_request,
            () => GuardianTransfer.requestRecovery(context)),
        _button(strings.guardian_cupcake_receive, _receiveCupcake),
      ],
      _button(strings.guardian_choose_files, () => _importShares(false)),
      _button(strings.guardian_scan_qr, () => _importShares(true)),
      if (shares.isNotEmpty) ...[
        Text(strings.guardian_imported_of(
            shares.length.toString(), shares.first.threshold.toString())),
        if (shares.length < shares.first.threshold)
          Text(strings.guardian_need_more(
              shares.length.toString(), shares.first.threshold.toString())),
        for (final s in shares)
          ListTile(
            title: Text(strings.guardian_share_number(s.shareIndex.toString())),
            trailing: IconButton(
              icon: const Icon(Icons.close),
              onPressed: vm.busy ? null : () => vm.removeImported(s),
            ),
          ),
        _button(strings.guardian_continue_restore, _recover,
            enabled: shares.length >= shares.first.threshold),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Observer(builder: (context) {
        final colors = Theme.of(context).colorScheme;
        final strings = S.of(context);
        if (vm.loading && !vm.isRestore) return const Center(child: CircularProgressIndicator());
        if (vm.rosterLoadFailed) {
          return Center(
              child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(vm.error ?? strings.guardian_error_unlock_roster),
          ));
        }
        final index = vm.activeCustody;
        final custodyShare = index == null ? null : vm.savedShare(index);
        if (vm.transferAvailable && index != null && custodyShare != null) {
          return CupcakeCustodyWizard(
            name: vm.guardianName(index),
            step: vm.custodyStep,
            invitation: vm.custodyOffers['$index'],
            confirmedDate: vm.confirmedAt['$index'],
            busy: vm.busy,
            error: vm.error,
            packet: vm.custodyStep == CupcakeStep.invite
                ? vm.custodyOffers['$index']
                : vm.encryptedPacket,
            canShowAgain: vm.custodyOffers.containsKey('$index'),
            onInput: (source) => vm.run(() => _readCustody(custodyShare, source)),
            onHandoff: (waiting) => vm.markHandoff(index, waiting),
            onShared: () => vm.run(() => vm.handoffShared(index)),
            onShowAgain: () => vm.run(() => vm.showCustodyAgain(index)),
            onClose: () => vm.run(vm.closeCustody),
            onRestart: () => vm.run(() => _openCustody(index, restart: true)),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (!vm.isRestore) ...[
              Text(vm.walletName, style: Theme.of(context).textTheme.titleMedium),
              if (vm.hasRoster)
                Text(strings.guardian_created_on(guardianDate(context, vm.createdAt))),
              if (vm.restoredAt != null)
                Text(strings.guardian_imported_on(guardianDate(context, vm.restoredAt))),
              const SizedBox(height: 12),
              if (vm.hasRoster && vm.viewingSavedRoster) ..._savedRoster() else ..._newRoster(),
            ] else
              ..._restore(),
            if (vm.error != null) Text(vm.error!, style: TextStyle(color: colors.error)),
          ],
        );
      });
}
