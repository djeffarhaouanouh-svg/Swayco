import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_api.dart';
import 'friendship_api.dart';
import 'profile_api.dart';
import 'revenue_cat.dart';

/// Le cadenas des messages : quelqu'un qui n'est pas mon ami m'écrit et je ne
/// lui ai jamais écrit. Dès que j'ai répondu (ou si c'est moi qui ai commencé),
/// tout est visible.
///
/// Les femmes voient tout, gratuitement : le cadenas ne concerne que les
/// hommes. Pour eux, Pro (RevenueCat sur téléphone, l'abonnement du compte sur
/// le web) ouvre tout ; une vidéo récompensée ouvre une conversation.
class MessageLock {
  MessageLock(
    this.myId, {
    required this.alwaysOpen,
    required this.accountPro,
    required this.unlocked,
  });

  final String myId;
  final bool alwaysOpen;
  final bool accountPro;
  final Set<String> unlocked;

  /// La dernière lecture, pour trancher sans attendre les cas évidents.
  static MessageLock? _last;

  /// Déjà connu comme libre (Pro, femme, conversation ouverte).
  static bool knownOpen(String myId, String peerId) {
    if (RevenueCat.proActive.value) return true;
    final l = _last;
    return l != null && l.myId == myId && l.isOpen(peerId);
  }

  static Future<MessageLock> load(String myId) async {
    final me = await ProfileApi.fetchById(myId);
    return _last = MessageLock(
      myId,
      // Profil illisible : on ne verrouille rien.
      alwaysOpen: me == null || me.gender == 'f',
      accountPro: (me?.isPro ?? false) || (me?.isPlus ?? false),
      unlocked: await MessageUnlocks.load(myId),
    );
  }

  /// Rien n'est verrouillé pour moi.
  bool get opensAll =>
      alwaysOpen || accountPro || RevenueCat.proActive.value;

  bool isOpen(String peerId) => opensAll || unlocked.contains(peerId);

  /// La conversation avec [peerId] est-elle sous cadenas ? Au moindre doute
  /// (lecture ratée), non.
  static Future<bool> isLocked(String myId, String peerId) =>
      _isLocked(myId, peerId)
          .timeout(const Duration(seconds: 8), onTimeout: () => false);

  static Future<bool> _isLocked(String myId, String peerId) async {
    if (myId.isEmpty || peerId.isEmpty || myId == peerId) return false;
    try {
      final lock = await load(myId);
      if (lock.isOpen(peerId)) return false;
      final ids = [myId, peerId]..sort();
      final conv = 'dm-${ids[0]}-${ids[1]}';
      if (await ChatApi.hasMessage(conv, from: myId) != false) return false;
      if (await ChatApi.hasMessage(conv, from: peerId) != true) return false;
      final mine = await FriendshipApi.fetchMine(myId);
      return !mine.any((f) => f.status == 'accepted' && f.peerOf(myId) == peerId);
    } catch (e) {
      debugPrint('MessageLock.isLocked failed: $e');
      return false;
    }
  }
}

/// Les conversations ouvertes avec une vidéo récompensée, une par vidéo,
/// retenues par compte sur cet appareil.
abstract final class MessageUnlocks {
  static String _key(String myId) => 'message_unlocked_$myId';

  static Future<Set<String>> load(String myId) async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_key(myId)) ?? const <String>[]).toSet();
  }

  static Future<void> add(String myId, String peerId) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = (prefs.getStringList(_key(myId)) ?? const <String>[]).toSet()
      ..add(peerId);
    await prefs.setStringList(_key(myId), ids.toList());
  }
}
