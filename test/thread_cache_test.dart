import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:livekit_translate/services/chat_api.dart';
import 'package:livekit_translate/services/thread_cache.dart';

/// Le cache d'affichage des fils (voir [ThreadCache]) et la fusion de la fin
/// d'un fil relue par le sondage de secours ([mergeMessageTail]).
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ThreadCache.clearMemory();
  });

  ChatMessage msg(
    int n, {
    String conv = 'dm-a-b',
    String sender = 'a',
    String body = '',
    String? deletedAt,
    String? editedAt,
  }) =>
      ChatMessage.fromMap({
        'id': '$n',
        'conversation_id': conv,
        'sender': sender,
        'recipient': sender == 'a' ? 'b' : 'a',
        'sender_name': sender,
        'body': body.isEmpty ? 'message $n' : body,
        'created_at':
            DateTime.utc(2026, 12, 1).add(Duration(minutes: n)).toIso8601String(),
        'language': 'fr',
        'deleted_at': ?deletedAt,
        'edited_at': ?editedAt,
      });

  List<ChatMessage> range(int from, int to, {String conv = 'dm-a-b'}) =>
      [for (var i = from; i <= to; i++) msg(i, conv: conv)];

  group('ChatMessage.toMap', () {
    test('aller-retour fidèle, champs optionnels compris', () {
      final m = ChatMessage.fromMap({
        'id': '42',
        'conversation_id': 'dm-a-b',
        'sender': 'a',
        'recipient': 'b',
        'sender_name': 'Lia',
        'body': 'Salut',
        'created_at': '2026-12-01T10:00:00.000Z',
        'language': 'fr',
        'image_url': 'https://example.test/i.jpg',
        'audio_url': 'https://example.test/a.m4a',
        'audio_duration_ms': 3200,
        'discover_photo': 'https://example.test/d.jpg',
        'special': true,
        'reply_to_id': '7',
        'edited_at': '2026-12-01T10:05:00.000Z',
      });
      final back = ChatMessage.fromMap(m.toMap());
      expect(back.id, '42');
      expect(back.senderId, 'a');
      expect(back.recipientId, 'b');
      expect(back.senderName, 'Lia');
      expect(back.body, 'Salut');
      expect(back.createdAt, m.createdAt);
      expect(back.language, 'fr');
      expect(back.imageUrl, m.imageUrl);
      expect(back.audioUrl, m.audioUrl);
      expect(back.audioDurationMs, 3200);
      expect(back.discoverPhoto, m.discoverPhoto);
      expect(back.special, isTrue);
      expect(back.replyToId, '7');
      expect(back.editedAt, m.editedAt);
      expect(back.deletedAt, isNull);
    });
  });

  group('ThreadCache', () {
    test('rien en cache rend null', () async {
      expect(ThreadCache.peek('moi', 'dm-a-b'), isNull);
      expect(await ThreadCache.load('moi', 'dm-a-b'), isNull);
    });

    test('la mémoire rend la liste entière, sans attendre', () async {
      final rows = range(1, 100);
      await ThreadCache.save('moi', 'dm-a-b', rows);
      expect(ThreadCache.peek('moi', 'dm-a-b'), hasLength(100));
    });

    test("l'appareil garde les 40 derniers, dans l'ordre", () async {
      await ThreadCache.save('moi', 'dm-a-b', range(1, 100));
      ThreadCache.clearMemory(); // comme un lancement à froid
      final out = await ThreadCache.load('moi', 'dm-a-b');
      expect(out, hasLength(40));
      expect(out!.first.id, '61');
      expect(out.last.id, '100');
    });

    test('deux comptes sur le même appareil ne se voient pas', () async {
      await ThreadCache.save('compte-1', 'dm-a-b', range(1, 3));
      ThreadCache.clearMemory();
      expect(await ThreadCache.load('compte-2', 'dm-a-b'), isNull);
      expect(await ThreadCache.load('compte-1', 'dm-a-b'), hasLength(3));
    });

    test("un fil ne rend jamais les messages d'un autre", () async {
      await ThreadCache.save('moi', 'dm-a-b', range(1, 3));
      await ThreadCache.save('moi', 'dm-a-c', range(4, 5, conv: 'dm-a-c'));
      ThreadCache.clearMemory();
      final out = await ThreadCache.load('moi', 'dm-a-c');
      expect(out!.map((m) => m.id), ['4', '5']);
    });

    test('drop oublie le fil, en mémoire et sur l\'appareil', () async {
      await ThreadCache.save('moi', 'dm-a-b', range(1, 3));
      await ThreadCache.drop('moi', 'dm-a-b');
      expect(ThreadCache.peek('moi', 'dm-a-b'), isNull);
      expect(await ThreadCache.load('moi', 'dm-a-b'), isNull);
    });

    test('une liste vide efface le cache (pas de fil fantôme)', () async {
      await ThreadCache.save('moi', 'dm-a-b', range(1, 3));
      await ThreadCache.save('moi', 'dm-a-b', const []);
      expect(await ThreadCache.load('moi', 'dm-a-b'), isNull);
    });

    test('au-delà de 20 fils, les plus anciens tombent de l\'appareil',
        () async {
      for (var i = 0; i < 25; i++) {
        await ThreadCache.save('moi', 'dm-$i', range(1, 2, conv: 'dm-$i'));
      }
      ThreadCache.clearMemory();
      expect(await ThreadCache.load('moi', 'dm-0'), isNull);
      expect(await ThreadCache.load('moi', 'dm-4'), isNull);
      expect(await ThreadCache.load('moi', 'dm-5'), isNotNull);
      expect(await ThreadCache.load('moi', 'dm-24'), isNotNull);
      final prefs = await SharedPreferences.getInstance();
      final kept = prefs
          .getKeys()
          .where((k) => k.startsWith('thread_cache_v1:moi:'))
          .length;
      expect(kept, 20);
    });

    test('un JSON corrompu rend null, jamais une exception', () async {
      SharedPreferences.setMockInitialValues({
        'thread_cache_v1:moi:dm-a-b': 'pas du JSON {{{',
      });
      expect(await ThreadCache.load('moi', 'dm-a-b'), isNull);
    });
  });

  group('mergeMessageTail', () {
    test('une fin plus courte que demandé est toute la conversation', () {
      final out = mergeMessageTail(range(1, 3), range(1, 5), window: 30);
      expect(out!.map((m) => m.id), ['1', '2', '3', '4', '5']);
    });

    test('rien de neuf : la liste est rendue à l\'identique', () {
      final current = range(1, 100);
      final out = mergeMessageTail(current, range(71, 100), window: 30);
      expect(out, hasLength(100));
      expect(sameMessages(out!, current), isTrue);
    });

    test('un nouveau message se pose à la fin, le début est gardé', () {
      final current = range(1, 100);
      final out = mergeMessageTail(current, range(72, 101), window: 30);
      expect(out, hasLength(101));
      expect(out!.first.id, '1');
      expect(out.last.id, '101');
      expect(sameMessages(out, current), isFalse);
    });

    test('un texte arrivé après coup dans la fin est repris', () {
      final current = range(1, 100);
      final tail = [
        ...range(71, 99),
        msg(100, body: 'texte du vocal transcrit'),
      ];
      final out = mergeMessageTail(current, tail, window: 30);
      expect(out!.last.body, 'texte du vocal transcrit');
      expect(sameMessages(out, current), isFalse);
    });

    test('un message de la fin effacé pour de bon disparaît', () {
      final current = range(1, 100);
      // Le 95 n'existe plus : la fin relue recule d'un cran (70 → 100 sans 95).
      final tail = [...range(70, 94), ...range(96, 100)];
      final out = mergeMessageTail(current, tail, window: 30);
      expect(out, hasLength(99));
      expect(out!.any((m) => m.id == '95'), isFalse);
    });

    test('plus de nouveaux messages que la fin : null, il faut tout relire',
        () {
      final out = mergeMessageTail(range(1, 50), range(100, 129), window: 30);
      expect(out, isNull);
    });

    test('rien à l\'écran et une fin pleine : null, il faut tout relire', () {
      expect(mergeMessageTail(const [], range(1, 30), window: 30), isNull);
    });

    test('une conversation vide rend une liste vide, pas null', () {
      expect(mergeMessageTail(range(1, 3), const [], window: 30), isEmpty);
    });
  });

  group('findSentMessage', () {
    ChatMessage pending(String body) => ChatMessage(
          id: '${kLocalMessagePrefix}1',
          conversationId: 'dm-a-b',
          senderId: 'a',
          senderName: 'a',
          body: body,
          createdAt: DateTime.now(),
        );

    test('pas encore arrivé : null, la bulle reste', () {
      final rows = range(1, 5);
      expect(
        findSentMessage(
          rows,
          pending: pending('salut'),
          knownIds: {for (final m in rows) m.id},
        ),
        isNull,
      );
    });

    test('le nouveau message de moi au même texte confirme la bulle', () {
      final before = range(1, 5);
      final rows = [...before, msg(6, body: 'salut')];
      final sent = findSentMessage(
        rows,
        pending: pending('salut'),
        knownIds: {for (final m in before) m.id},
      );
      expect(sent?.id, '6');
    });

    test('un ancien message au même texte ne confirme rien', () {
      // « ok » déjà dit hier : ce n'est pas la confirmation du « ok » d'à
      // l'instant.
      final before = [...range(1, 4), msg(5, body: 'ok')];
      expect(
        findSentMessage(
          before,
          pending: pending('ok'),
          knownIds: {for (final m in before) m.id},
        ),
        isNull,
      );
    });

    test("le même texte écrit par l'autre ne confirme rien", () {
      final before = range(1, 5);
      final rows = [...before, msg(6, sender: 'b', body: 'salut')];
      expect(
        findSentMessage(
          rows,
          pending: pending('salut'),
          knownIds: {for (final m in before) m.id},
        ),
        isNull,
      );
    });

    test('deux « ok » coup sur coup ont chacun leur confirmation', () {
      final before = range(1, 5);
      final rows = [...before, msg(6, body: 'ok'), msg(7, body: 'ok')];
      final known = {for (final m in before) m.id};
      final first = findSentMessage(rows, pending: pending('ok'), knownIds: known);
      final second = findSentMessage(
        rows,
        pending: pending('ok'),
        knownIds: known,
        claimed: {first!.id},
      );
      expect({first.id, second!.id}, {'6', '7'});
    });
  });

  group('sameMessages', () {
    test('une suppression douce se voit, même sans texte avant', () {
      final a = [ChatMessage.fromMap({...msg(1).toMap(), 'body': ''})];
      final b = [
        ChatMessage.fromMap({
          ...msg(1).toMap(),
          'body': '',
          'deleted_at': '2026-12-02T00:00:00.000Z',
        }),
      ];
      expect(sameMessages(a, b), isFalse);
    });

    test('une modification se voit', () {
      final a = [msg(1)];
      final b = [msg(1, editedAt: '2026-12-02T00:00:00.000Z')];
      expect(sameMessages(a, b), isFalse);
    });

    test('deux lectures identiques sont les mêmes', () {
      expect(sameMessages(range(1, 10), range(1, 10)), isTrue);
    });
  });
}
