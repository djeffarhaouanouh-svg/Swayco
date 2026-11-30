import 'package:flutter/material.dart';

import '../screens/paywall_screen.dart';
import '../services/analytics.dart';
import '../services/new_contacts.dart';
import '../services/revenue_cat.dart';
import 'new_contact_limit_dialog.dart';

/// À appeler avant d'écrire à quelqu'un. `false` : la limite du jour est
/// atteinte (l'écran Pro a été proposé, et refusé). [count] faux : voir
/// [NewContacts.take].
Future<bool> allowNewContact(
  BuildContext context, {
  required String meId,
  required String peerId,
  required String source,
  String peerName = '',
  bool count = true,
}) async {
  if (await NewContacts.take(meId: meId, peerId: peerId, count: count)) {
    return true;
  }
  if (!context.mounted) return false;
  Analytics.track('new_contacts_limit', props: {'source': source});
  final goPro = await showNewContactLimitDialog(
    context,
    name: peerName,
    limit: NewContacts.freeLimit,
  );
  if (!goPro || !context.mounted) return false;
  Analytics.track('paywall_open', props: {'source': source});
  await showPaywallSheet(context, source: source);
  return RevenueCat.proActive.value;
}
