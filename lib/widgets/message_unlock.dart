import 'dart:async';

import 'package:flutter/material.dart';

import '../screens/paywall_screen.dart' show showMessagesProSheet;
import '../services/analytics.dart';
import '../services/app_strings.dart';
import '../services/message_lock.dart';
import '../services/profile_api.dart';
import '../services/rewarded_video.dart';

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
      unawaited(_openWithAd(context, myId, peerId, onUnlocked));
    },
  );
  // Fermée après un achat : tout est ouvert.
  if (!watching && !await MessageLock.isLocked(myId, peerId)) onUnlocked();
}

/// Pub vue jusqu'au bout : la conversation s'ouvre. Pas de pub disponible : un
/// message, rien n'est ouvert.
Future<void> _openWithAd(
  BuildContext context,
  String myId,
  String peerId,
  VoidCallback onUnlocked,
) async {
  if (!RewardedVideo.isAvailable) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppStrings.t('msg_lock_video_soon'))),
    );
    return;
  }
  if (!await RewardedVideo.show()) return;
  Analytics.track('ad_watched', props: {'source': 'message_unlock'});
  await MessageUnlocks.add(myId, peerId);
  onUnlocked();
}
