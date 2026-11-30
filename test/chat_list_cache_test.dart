import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:livekit_translate/services/chat_api.dart';
import 'package:livekit_translate/services/chat_list_cache.dart';
import 'package:livekit_translate/services/profile_api.dart';

/// Instantané visuel de la liste de conversations, pour le premier affichage
/// au lancement (voir le commentaire de [ChatListCache]). Purement cosmétique
/// : ces tests vérifient l'aller-retour et sa robustesse, pas une quelconque
/// fraîcheur des données — c'est `_reload()`, inchangé, qui reste la source
/// de vérité.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  RemoteProfile profile(String id, String name) => RemoteProfile.fromMap({
    'id': id,
    'handle': '$name-${id.substring(0, 6)}',
    'display_name': name,
    'avatar_url': 'https://example.test/$id.jpg',
    'photos': <String>[],
    'is_pro': false,
  });

  ChatMessage message({
    required String convId,
    required String sender,
    required String recipient,
    required String body,
  }) => ChatMessage.fromMap({
    'id': 'm-$convId',
    'conversation_id': convId,
    'sender': sender,
    'recipient': recipient,
    'body': body,
    'created_at': DateTime.utc(2026, 11, 30).toIso8601String(),
  });

  test('rien en cache rend null, pas une exception', () async {
    expect(await ChatListCache.load('moi'), isNull);
  });

  test('sauvegarder puis lire retrouve les profils dans le même ordre', () async {
    final a = profile('aaaaaaaa-0000-0000-0000-000000000001', 'Lia');
    final b = profile('bbbbbbbb-0000-0000-0000-000000000002', 'Tochi');
    final latest = {
      'dm-aaaaaaaa-0000-0000-0000-000000000001-moi':
          message(convId: 'dm-aaaaaaaa-0000-0000-0000-000000000001-moi', sender: a.id, recipient: 'moi', body: 'Salut'),
    };

    await ChatListCache.save('moi', [a, b], latest);
    final out = await ChatListCache.load('moi');

    expect(out, isNotNull);
    expect(out!.friends.map((p) => p.id).toList(), [a.id, b.id]);
    expect(out.friends[0].displayName, 'Lia');
    expect(out.friends[1].displayName, 'Tochi');
  });

  test('le dernier message est retrouvé sous la bonne conversation', () async {
    final a = profile('aaaaaaaa-0000-0000-0000-000000000001', 'Lia');
    const convId = 'dm-aaaaaaaa-0000-0000-0000-000000000001-moi';
    final latest = {
      convId: message(convId: convId, sender: a.id, recipient: 'moi', body: 'Coucou'),
    };

    await ChatListCache.save('moi', [a], latest);
    final out = await ChatListCache.load('moi');

    expect(out!.latestByConv[convId]?.body, 'Coucou');
  });

  test('une conversation sans dernier message ne lève pas', () async {
    final a = profile('aaaaaaaa-0000-0000-0000-000000000001', 'Lia');
    await ChatListCache.save('moi', [a], const {});
    final out = await ChatListCache.load('moi');
    expect(out!.friends, hasLength(1));
    expect(out.latestByConv, isEmpty);
  });

  test('deux comptes sur le même appareil ne se mélangent pas', () async {
    final a = profile('aaaaaaaa-0000-0000-0000-000000000001', 'Lia');
    final b = profile('bbbbbbbb-0000-0000-0000-000000000002', 'Tochi');
    await ChatListCache.save('compte-1', [a], const {});
    await ChatListCache.save('compte-2', [b], const {});

    final out1 = await ChatListCache.load('compte-1');
    final out2 = await ChatListCache.load('compte-2');

    expect(out1!.friends.single.displayName, 'Lia');
    expect(out2!.friends.single.displayName, 'Tochi');
  });

  test('une liste vide ne sauvegarde rien (pas de cache fantôme)', () async {
    await ChatListCache.save('moi', const [], const {});
    expect(await ChatListCache.load('moi'), isNull);
  });

  test('un JSON corrompu rend null, jamais une exception', () async {
    SharedPreferences.setMockInitialValues({
      'chat_list_cache_v1_moi': 'ceci n\'est pas du JSON valide {{{',
    });
    expect(await ChatListCache.load('moi'), isNull);
  });

  test('plafonné à 30 lignes : au-delà, le reste est simplement omis', () async {
    final many = [
      for (var i = 0; i < 40; i++)
        profile('aaaaaaaa-0000-0000-0000-${i.toString().padLeft(12, '0')}', 'P$i'),
    ];
    await ChatListCache.save('moi', many, const {});
    final out = await ChatListCache.load('moi');
    expect(out!.friends.length, 30);
  });
}
