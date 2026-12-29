import 'package:cake_wallet/generated/i18n.dart';
import 'package:cake_wallet/view_model/guardian_backup_view_model.dart';
import 'package:flutter/material.dart';
import 'package:guardian_transfer/guardian_transfer.dart';

/// Step-by-step handover of one Guardian to a Cupcake custodian.
class CupcakeCustodyWizard extends StatelessWidget {
  const CupcakeCustodyWizard({
    super.key,
    required this.name,
    this.invitation,
    this.confirmedDate,
    required this.step,
    required this.packet,
    required this.busy,
    required this.error,
    required this.onShared,
    this.onHandoff,
    required this.onInput,
    required this.onShowAgain,
    required this.onClose,
    required this.onRestart,
    required this.canShowAgain,
  });

  final String name;
  final String? invitation;
  final int? confirmedDate;
  final CupcakeStep step;
  final String? packet;
  final bool busy;
  final bool canShowAgain;
  final String? error;
  final VoidCallback onShared, onClose, onRestart, onShowAgain;
  final ValueChanged<String> onInput;
  final Future<void> Function(bool waiting)? onHandoff;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = S.of(context);
    final invite = step == CupcakeStep.invite;
    final reply = step == CupcakeStep.reply;
    final sending = invite || step == CupcakeStep.deliver;
    final complete = step == CupcakeStep.complete;
    final issued = guardianOfferDay(invitation);
    final expired = (invite || reply) &&
        issued != null &&
        !DateTime.now().isBefore(issued.add(const Duration(days: 30)));
    final title = switch (step) {
      CupcakeStep.invite => strings.guardian_cupcake_invite_title,
      CupcakeStep.reply => strings.guardian_cupcake_reply_title,
      CupcakeStep.deliver => strings.guardian_cupcake_deliver_title,
      CupcakeStep.receipt => strings.guardian_cupcake_receipt_title,
      CupcakeStep.complete => strings.guardian_custody_confirmed,
    };
    return GuardianWizardLayout(
        body: ListView(
          key: ValueKey(step),
          padding: const EdgeInsets.all(20),
          children: [
            Text(
                complete
                    ? name
                    : strings.guardian_cupcake_step(name, (step.index + 1).toString()),
                style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: complete ? 1 : (step.index + 1) / 4),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 12),
            if (expired) ...[
              Text(strings.guardian_cupcake_invitation_expired),
              GuardianInvitationDates(invitation),
            ] else if (sending && packet != null) ...[
              GuardianMessagePanel(
                  text: packet!,
                  label: title,
                  onHandoff: onHandoff,
                  instructions: invite
                      ? strings.guardian_cupcake_invite_instructions
                      : strings.guardian_cupcake_deliver_instructions),
              if (invite) GuardianInvitationDates(invitation),
              if (!invite) Text(strings.guardian_cupcake_invitation_used),
            ] else if (!complete) ...[
              if (reply) GuardianInvitationDates(invitation),
              if (!reply) Text(strings.guardian_cupcake_awaiting_receipt),
              if (!reply && packet != null)
                GuardianComparisonCode(packet!, strings.guardian_cupcake_delivery_code),
              Text(reply
                  ? strings.guardian_cupcake_reply_instructions
                  : strings.guardian_cupcake_receipt_instructions),
              const SizedBox(height: 16),
              FilledButton.icon(
                  onPressed: busy ? null : () => onInput('paste'),
                  icon: const Icon(Icons.content_paste),
                  label: Text(reply
                      ? strings.guardian_cupcake_paste_reply
                      : strings.guardian_cupcake_paste_receipt)),
              OutlinedButton.icon(
                  onPressed: busy ? null : () => onInput('camera'),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(reply
                      ? strings.guardian_cupcake_scan_reply
                      : strings.guardian_cupcake_scan_receipt)),
              OutlinedButton.icon(
                  onPressed: busy ? null : () => onInput('photo'),
                  icon: const Icon(Icons.photo_outlined),
                  label: Text(strings.guardian_choose_qr_image)),
              if (canShowAgain)
                OutlinedButton.icon(
                    onPressed: busy ? null : onShowAgain,
                    icon: const Icon(Icons.visibility_outlined),
                    label: Text(reply
                        ? strings.guardian_cupcake_show_invitation_again
                        : strings.guardian_cupcake_show_encrypted_again)),
            ] else ...[
              Icon(Icons.verified_outlined, size: 52, color: theme.colorScheme.primary),
              const SizedBox(height: 8),
              Text(strings.guardian_cupcake_verified(name)),
              Text(strings.guardian_confirmed_on(guardianDate(context, confirmedDate))),
            ],
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Semantics(
                      liveRegion: true,
                      child: Text(error!, style: TextStyle(color: theme.colorScheme.error)))),
            const SizedBox(height: 16),
            if (!sending && !expired)
              TextButton(
                  onPressed: busy ? null : onRestart,
                  child: Text(strings.guardian_cupcake_start_new_invitation)),
          ],
        ),
        footer: OverflowBar(
            alignment: complete ? MainAxisAlignment.end : MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            children: [
              if (!complete)
                TextButton(
                    onPressed: busy ? null : onClose, child: Text(strings.guardian_finish_later)),
              if (sending || complete || expired)
                FilledButton.icon(
                    onPressed: busy
                        ? null
                        : (expired
                            ? onRestart
                            : complete
                                ? onClose
                                : onShared),
                    icon: Icon(complete ? Icons.check : Icons.arrow_forward),
                    label: Text(expired
                        ? strings.guardian_cupcake_new_invitation
                        : complete
                            ? strings.done
                            : strings.continue_text)),
            ]));
  }
}
