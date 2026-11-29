import 'dart:async';

import 'package:flutter/material.dart';

import '../screens/paywall_screen.dart' show showMessagesProSheet;
import '../services/analytics.dart';
import '../services/app_strings.dart';
import '../services/message_lock.dart';
import '../services/profile_api.dart';
import '../services/revenue_cat.dart';
import '../services/rewarded_video.dart';
import 'swayco_popups_extra.dart';

/// La feuille d'ouverture d'une conversation sous cadenas : Pro (tout) ou une
/// vidéo ([peer] seulement). [onUnlocked] part dès que la conversation avec
/// [peer] est ouverte.
Future<void> showMessageUnlockSheet(
  BuildContext context, {
  required String myId,
  required String peerId,
  required VoidCallback onUnlocked,
  List<RemoteProfile?> senders = const [],
}) async {
  unawaited(RewardedVideo.preload());
  var watching = false;
  await showMessagesProSheet(
    context,
    senders: senders,
    onWatchAd: () {
      watching = true;
      unawaited(openWithAd(context, myId, peerId, onUnlocked));
    },
  );
  // Fermée après un achat : on n'ouvre que sur une preuve, jamais parce qu'une
  // lecture a échoué (mode avion).
  if (!watching && await _isPro(myId)) onUnlocked();
}

Future<bool> _isPro(String myId) async {
  if (RevenueCat.proActive.value) return true;
  try {
    final me = await ProfileApi.fetchById(myId);
    return (me?.isPro ?? false) || (me?.isPlus ?? false);
  } catch (_) {
    return false;
  }
}

/// Pub vue jusqu'au bout : la conversation s'ouvre. Pas de pub disponible : un
/// message, rien n'est ouvert.
Future<void> openWithAd(
  BuildContext context,
  String myId,
  String peerId,
  VoidCallback onUnlocked,
) async {
  // La vidéo finit peut-être de charger : on lui laisse quelques secondes.
  if (!RewardedVideo.isAvailable) {
    unawaited(RewardedVideo.preload());
    for (var i = 0; i < 16 && !RewardedVideo.isAvailable; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
  if (!context.mounted) return;
  if (!RewardedVideo.isAvailable) {
    // Une boîte, pas un bandeau : il serait caché sous le voile du fil.
    await showSwaycoNotice(
      context: context,
      icon: Icons.play_circle_outline_rounded,
      message: AppStrings.t('msg_lock_video_soon'),
      buttonLabel: 'OK',
    );
    return;
  }
  if (!await RewardedVideo.show()) return;
  Analytics.track('ad_watched', props: {'source': 'message_unlock'});
  await MessageUnlocks.add(myId, peerId);
  onUnlocked();
}
