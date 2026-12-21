import 'package:flutter/material.dart';

import '../store.dart';
import 'common.dart';

/// Why [group] must stay on this phone, or null if it can be removed. Asked
/// right after a sync, so the balance is the chain's: a group that holds
/// anything, or has a payment in progress, would lose this phone's share of
/// it.
String? whyGroupMustStay(OpenGroup group) {
  final balance = group.wallet.balance();
  if (balance.total > BigInt.zero) {
    return 'This group still holds ${formatXmr(balance.total)} XMR. Send it '
        'all to another wallet first: once the group is removed, this phone '
        'can no longer sign for it.';
  }
  if (group.wallet.pending().isNotEmpty) {
    return 'This group has a payment in progress. Wait until it is in a '
        'block, then try again.';
  }
  return null;
}

/// Asks the user to confirm removing [meta] from this phone, then the app's
/// own confirmation ([MultisigStore.authorize]), and removes it. True if it
/// was removed. Check [whyGroupMustStay] first.
Future<bool> confirmRemoveGroup(
  BuildContext context,
  MultisigStore store,
  MultisigGroupMeta meta,
) async {
  final others = meta.participants - 1;
  final after = meta.threshold > others
      ? 'Nobody could spend XMR sent to this group later: it needs this '
          'phone.'
      : 'XMR sent to this group later could be spent only if '
          '${meta.threshold} of the other $others members sign.';
  final sure = await confirm(
    context,
    'Remove "${meta.name}"?',
    "This deletes this phone's share of the group, and it cannot be undone. "
        '$after',
    yes: 'Remove',
  );
  if (!sure || !context.mounted) return false;
  if (!await store.authorizePayment(context)) return false;
  await store.removeGroup(meta.id);
  return true;
}
