import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'chat_api.dart';
import 'profile_api.dart';
import 'profile_cache.dart';

/// Instantané VISUEL de la liste des conversations, pour peindre quelque
/// chose de réel au lancement au lieu d'un écran vide/squelette le temps que
/// le vrai rechargement réponde ([ChatScreen._reload] reste la seule source
/// de vérité : il tourne exactement comme avant, et remplace ce cache dès
/// qu'il répond).
///
/// Portée volontairement réduite. `_reload()` combine 8 requêtes (matches,
/// derniers messages, blocages des deux côtés, réactions, appels, non-lus…)
/// en plusieurs champs d'état distincts — tout mettre en cache fidèlement
/// risquerait d'afficher un statut de blocage ou de correspondance périmé.
/// Ici, seuls [RemoteProfile] et le dernier [ChatMessage] par conversation
/// sont gardés : exactement ce qu'il faut pour peindre une ligne, rien qui
/// pourrait induire en erreur (pas de statut bloqué/matché mis en cache).
///
/// Réutilise [RemoteProfile.fromMap] / [ChatMessage.fromMap] tels quels au
/// lieu d'un nouveau modèle : les deux sont déjà défensifs sur une map
/// partielle (chaque champ absent retombe sur son défaut), donc ne garder que
/// quelques clés ici est sûr — le reste (bio, is_pro, badges…) s'efface
/// simplement le temps d'un instant, jusqu'à ce que le vrai rechargement les
/// restaure.
/// Parmi les lignes DÉJÀ affichées que la dernière lecture n'a pas ramenées
/// ([carried]), celles qu'on garde.
///
/// [stillThere] : ce que la base répond quand on redemande ces profils, ou
/// `null` si la lecture a échoué. Un échec garde tout (comme avant : un accroc
/// réseau ne fait pas disparaître de conversations) ; une réponse ne garde que
/// les profils qui existent encore, donc un compte supprimé disparaît, avec sa
/// bulle et sa ligne. Le profil frais remplace l'ancien.
List<RemoteProfile> rowsToCarryOver(
  List<RemoteProfile> carried,
  List<RemoteProfile>? stillThere,
) {
  if (stillThere == null) return carried;
  final fresh = {for (final p in stillThere) p.id: p};
  return [
    for (final p in carried)
      if (fresh.containsKey(p.id)) fresh[p.id]!,
  ];
}

abstract final class ChatListCache {
  static const int _maxRows = 30;
  static String _key(String uid) => 'chat_list_cache_v1_$uid';

  /// Les seules colonnes de `profiles` utiles à une ligne de liste. Un
  /// sous-ensemble de [RemoteProfile.columns] : pas besoin de la bio, des
  /// centres d'intérêt, etc. pour un instantané de secours.
  static Map<String, dynamic> _profileSnapshot(RemoteProfile p) => {
    'id': p.id,
    'handle': p.handle,
    'display_name': p.displayName,
    'avatar_color': p.avatarColor,
    'avatar_url': p.avatarUrl,
    'discover_photo_url': p.discoverPhotoUrl,
    'photos': p.photos,
    'language': p.language,
    'country': p.country,
    'is_pro': p.isPro,
    'subscription_tier': p.subscriptionTier,
    'is_ai': p.isAi,
    'is_verified': p.isVerified,
    'hide_online_status': p.hideOnlineStatus,
  };

  static Map<String, dynamic> _messageSnapshot(ChatMessage m) => {
    'id': m.id,
    'conversation_id': m.conversationId,
    'sender': m.senderId,
    'recipient': m.recipientId,
    'body': m.body,
    'created_at': m.createdAt.toUtc().toIso8601String(),
    'image_url': m.imageUrl,
    'audio_url': m.audioUrl,
  };

  /// Sauvegarde best-effort : jamais d'exception qui remonte, un échec
  /// d'écriture locale ne doit pas gêner le reste de l'écran.
  static Future<void> save(
    String uid,
    List<RemoteProfile> friends,
    Map<String, ChatMessage> latestByConv,
  ) async {
    if (uid.isEmpty || friends.isEmpty) return;
    try {
      final rows = <Map<String, dynamic>>[];
      for (final p in friends.take(_maxRows)) {
        final ids = [uid, p.id]..sort();
        final convId = 'dm-${ids[0]}-${ids[1]}';
        rows.add({
          'p': _profileSnapshot(p),
          'm': latestByConv[convId] != null
              ? _messageSnapshot(latestByConv[convId]!)
              : null,
        });
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(uid), jsonEncode(rows));
    } catch (_) {
      // Pas grave : la prochaine sauvegarde réussie remplacera celle-ci, et
      // en pire cas le prochain lancement se contente de ne rien avoir à
      // montrer avant que le vrai rechargement réponde — comme avant ce
      // cache.
    }
  }

  /// Lecture best-effort : `null` sur toute absence ou corruption, jamais
  /// d'exception. L'appelant doit traiter `null` exactement comme « rien en
  /// cache », pas comme une erreur.
  static Future<
      ({List<RemoteProfile> friends, Map<String, ChatMessage> latestByConv})?>
      load(String uid) async {
    if (uid.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(uid));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final friends = <RemoteProfile>[];
      final latestByConv = <String, ChatMessage>{};
      for (final row in decoded) {
        if (row is! Map) continue;
        final pMap = row['p'];
        if (pMap is! Map) continue;
        final profile =
            RemoteProfile.fromMap(Map<String, dynamic>.from(pMap));
        if (profile.id.isEmpty) continue;
        friends.add(profile);
        // De quoi peindre l'en-tête d'un fil ouvert avant que le vrai
        // rechargement ait répondu (partiel : il ne remplace jamais un profil
        // lu en entier).
        ProfileCache.putPartial(profile);
        final mMap = row['m'];
        if (mMap is Map) {
          final msg = ChatMessage.fromMap(Map<String, dynamic>.from(mMap));
          if (msg.conversationId.isNotEmpty) {
            latestByConv[msg.conversationId] = msg;
          }
        }
      }
      if (friends.isEmpty) return null;
      return (friends: friends, latestByConv: latestByConv);
    } catch (_) {
      return null;
    }
  }
}
