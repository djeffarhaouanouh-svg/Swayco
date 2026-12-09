import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:livekit_translate/services/translation_cache.dart';

/// Le cache des traductions sur l'appareil, et sa borne : seules celles des
/// 40 fils ouverts le plus récemment sont gardées (voir [TranslationCache]).
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TranslationCache.debugReset();
  });

  Future<void> put(String conv, {String lang = 'fr', String id = '1'}) =>
      TranslationCache.put(
        convId: conv,
        lang: lang,
        messageId: id,
        translated: 'traduction de $conv/$id',
      );

  /// Comme un lancement à froid : la mémoire est vide, l'appareil garde tout.
  void coldStart() => TranslationCache.debugReset();

  Future<Set<String>> storedThreads() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getKeys().where((k) => k.startsWith('xl8:')).toSet();
  }

  test('une traduction gardée se relit après un redémarrage', () async {
    await put('dm-a-b', id: '7');
    coldStart();
    final out = await TranslationCache.load('dm-a-b', 'fr');
    expect(out, {'7': 'traduction de dm-a-b/7'});
  });

  test('peek rend ce qui est en mémoire sans attendre, vide sinon', () async {
    expect(TranslationCache.peek('dm-a-b', 'fr'), isEmpty);
    await put('dm-a-b');
    expect(TranslationCache.peek('dm-a-b', 'fr'), hasLength(1));
  });

  test('des traductions qui arrivent ensemble sur un fil neuf sont TOUTES gardées',
      () async {
    // Ouvrir un fil jamais traduit lance ses traductions d'un coup : leurs
    // écritures se croisent. Chacune repartait avec sa propre copie et écrasait
    // les autres — une seule survivait au redémarrage.
    await Future.wait([
      for (var i = 0; i < 12; i++) put('dm-a-b', id: '$i'),
    ]);
    expect(TranslationCache.peek('dm-a-b', 'fr'), hasLength(12));
    coldStart();
    expect(await TranslationCache.load('dm-a-b', 'fr'), hasLength(12));
  });

  test('un message rendu inchangé n\'est plus redemandé de la session', () {
    expect(TranslationCache.isUnchanged('dm-a-b', 'fr', '7'), isFalse);
    TranslationCache.noteUnchanged('dm-a-b', 'fr', '7');
    expect(TranslationCache.isUnchanged('dm-a-b', 'fr', '7'), isTrue);
    // Ni un autre message, ni une autre langue, ni un autre fil.
    expect(TranslationCache.isUnchanged('dm-a-b', 'fr', '8'), isFalse);
    expect(TranslationCache.isUnchanged('dm-a-b', 'es', '7'), isFalse);
    expect(TranslationCache.isUnchanged('dm-a-c', 'fr', '7'), isFalse);
  });

  test('« inchangé » n\'est PAS gardé sur l\'appareil : redemandé au lancement',
      () async {
    TranslationCache.noteUnchanged('dm-a-b', 'fr', '7');
    coldStart();
    expect(TranslationCache.isUnchanged('dm-a-b', 'fr', '7'), isFalse);
    expect(await storedThreads(), isEmpty);
  });

  test('la langue est dans la clé : une autre langue repart de vide', () async {
    await put('dm-a-b', lang: 'fr');
    expect(await TranslationCache.load('dm-a-b', 'es'), isEmpty);
  });

  test('au-delà de 40 fils, les plus anciens tombent', () async {
    for (var i = 0; i < 45; i++) {
      await put('dm-$i');
    }
    final kept = await storedThreads();
    expect(kept, hasLength(40));
    expect(kept.contains('xl8:fr:dm-0'), isFalse);
    expect(kept.contains('xl8:fr:dm-4'), isFalse);
    expect(kept.contains('xl8:fr:dm-5'), isTrue);
    expect(kept.contains('xl8:fr:dm-44'), isTrue);
    // Et la mémoire ne les ressert pas non plus.
    expect(TranslationCache.peek('dm-0', 'fr'), isEmpty);
    coldStart();
    expect(await TranslationCache.load('dm-0', 'fr'), isEmpty);
    expect(await TranslationCache.load('dm-44', 'fr'), hasLength(1));
  });

  test('rouvrir un vieux fil le garde : c\'est l\'usage qui compte', () async {
    for (var i = 0; i < 40; i++) {
      await put('dm-$i');
    }
    // Le plus ancien est rouvert (lecture), puis cinq nouveaux fils arrivent.
    coldStart();
    expect(await TranslationCache.load('dm-0', 'fr'), hasLength(1));
    for (var i = 40; i < 45; i++) {
      await put('dm-$i');
    }
    final kept = await storedThreads();
    expect(kept, hasLength(40));
    expect(kept.contains('xl8:fr:dm-0'), isTrue, reason: 'rouvert, donc gardé');
    expect(kept.contains('xl8:fr:dm-1'), isFalse);
    expect(kept.contains('xl8:fr:dm-5'), isFalse);
    expect(kept.contains('xl8:fr:dm-6'), isTrue);
  });

  test('toutes les traductions d\'un même fil ne prennent qu\'une place',
      () async {
    for (var i = 0; i < 39; i++) {
      await put('dm-$i');
    }
    for (var m = 0; m < 60; m++) {
      await put('dm-bavard', id: '$m');
    }
    expect(await storedThreads(), hasLength(40));
    expect(await TranslationCache.load('dm-bavard', 'fr'), hasLength(60));
    expect(await TranslationCache.load('dm-0', 'fr'), hasLength(1));
  });

  test('ouvrir un fil sans traduction ne prend la place d\'aucun autre',
      () async {
    for (var i = 0; i < 40; i++) {
      await put('dm-$i');
    }
    // Quarante fils de même langue ouverts : rien à garder pour eux.
    for (var i = 0; i < 40; i++) {
      expect(await TranslationCache.load('dm-vide-$i', 'fr'), isEmpty);
    }
    expect(await storedThreads(), hasLength(40));
    expect((await storedThreads()).contains('xl8:fr:dm-0'), isTrue);
  });

  test('les entrées d\'avant la borne sont adoptées, puis bornées', () async {
    // Un appareil mis à jour : 60 fils gardés, aucun ordre d'usage connu.
    SharedPreferences.setMockInitialValues({
      for (var i = 0; i < 60; i++)
        'xl8:fr:vieux-$i': jsonEncode({'1': 'ancienne traduction $i'}),
      'autre_preference': 'intacte',
    });
    TranslationCache.debugReset();
    await put('dm-nouveau');
    final kept = await storedThreads();
    expect(kept, hasLength(40));
    expect(kept.contains('xl8:fr:dm-nouveau'), isTrue);
    // Rien d'autre que des traductions n'est touché.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('autre_preference'), 'intacte');
  });

  test('une entrée corrompue rend vide, jamais une exception', () async {
    SharedPreferences.setMockInitialValues({'xl8:fr:dm-a-b': 'pas du JSON {{'});
    TranslationCache.debugReset();
    expect(await TranslationCache.load('dm-a-b', 'fr'), isEmpty);
  });
}
