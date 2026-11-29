import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/discover_mix.dart';
import 'package:livekit_translate/services/profile_api.dart';

RemoteProfile _p(
  String id,
  String gender,
  String country, {
  bool ai = true,
  bool boosted = false,
  bool newcomer = false,
  bool popular = false,
}) =>
    RemoteProfile(
      id: id,
      handle: id,
      displayName: id,
      language: 'fr',
      avatarColor: '',
      avatarUrl: '',
      gender: gender,
      country: country,
      isAi: ai,
      boostedUntil:
          boosted ? DateTime.now().add(const Duration(hours: 1)) : null,
      createdAt: newcomer ? DateTime.now() : null,
      isPro: popular,
    );

void main() {
  const countries = ['Japon', 'France', 'Brésil', 'Espagne', 'Colombie'];

  /// 200 comptes IA : 5 pays, un homme sur quatre.
  List<(RemoteProfile, double)> lot(int seed) {
    final r = Random(seed);
    return [
      for (var i = 0; i < 200; i++)
        (_p('a$i', i % 4 == 0 ? 'm' : 'f', countries[i % 5]), r.nextDouble()),
    ];
  }

  List<RemoteProfile> mix(
    List<(RemoteProfile, double)> pool, {
    String gender = 'm',
    String dream = 'Japon',
    Set<String> online = const {},
    int limit = 50,
    int seed = 1,
  }) =>
      mixDiscoverDeck(
        pool,
        limit: limit,
        myGender: gender,
        myCountry: 'France',
        dreamCountry: dream,
        isOnline: (p) => online.contains(p.id),
        rng: Random(seed),
      );

  test('le début donne la priorité au pays rêvé, avec une personne du pays', () {
    for (var seed = 0; seed < 100; seed++) {
      final head = mix(lot(1), seed: seed).take(10).toList();
      expect(head.where((p) => p.country == 'Japon').length,
          greaterThanOrEqualTo(5));
      expect(head.map((p) => p.country), contains('France'));
      expect(head.map((p) => p.country).toSet().length,
          greaterThanOrEqualTo(3));
    }
  });

  test('un homme voit surtout des femmes, une femme surtout des hommes', () {
    final man = mix(lot(2));
    expect(man.take(10).where((p) => p.gender == 'f').length, greaterThanOrEqualTo(8));
    final woman = mix(lot(2), gender: 'f');
    expect(woman.take(10).where((p) => p.gender == 'm').length, greaterThanOrEqualTo(8));
    // Les places libres gardent un mélange.
    expect(woman.where((p) => p.gender == 'f'), isNotEmpty);
  });

  test('l’ordre est au hasard : les mêmes personnes, des places différentes',
      () {
    // Où tombe la personne de son pays dans les dix premières cartes.
    final places = {
      for (var seed = 0; seed < 100; seed++)
        mix(lot(1), seed: seed).indexWhere((p) => p.country == 'France'),
    };
    expect(places.length, greaterThan(5));
  });

  test('un vrai compte passe avant les comptes IA de sa catégorie', () {
    final pool = [
      ...lot(3),
      (_p('jp', 'm', 'Japon', ai: false), -5.0),
      (_p('fr', 'f', 'France', ai: false), -5.0),
    ];
    final deck = mix(pool);
    // Même du même sexe : la place « pays rêvé » prend d'abord le vrai compte.
    expect(deck.take(10).map((p) => p.id), containsAll(['jp', 'fr']));
  });

  test('nouveau ou populaire en haut, boost avant tout', () {
    final pool = [
      ...lot(4),
      (_p('new', 'f', 'Espagne', newcomer: true), -1.0),
    ];
    expect(mix(pool).first.id, 'new');
    expect(
      mix([...pool, (_p('boost', 'f', 'Brésil', boosted: true), -9.0)])
          .first
          .id,
      'boost',
    );
  });

  test('pays rêvé et populaire à la fois : tout en haut', () {
    final deck = mix([
      ...lot(10),
      (_p('ailleurs', 'f', 'Espagne', popular: true), 9.0),
      (_p('reve', 'f', 'Japon', popular: true), -9.0),
    ]);
    expect(deck.first.id, 'reve');
    expect(deck.take(10).map((p) => p.id), contains('ailleurs'));
  });

  test('en ligne d’abord, dans la même catégorie', () {
    // a5 : Japon (5 % 5 == 0), femme.
    final deck = mix(lot(5), online: {'a5'});
    expect(deck.take(10).map((p) => p.id), contains('a5'));
  });

  test('sans pays rêvé : le fil se remplit quand même, sans doublon', () {
    final deck = mix(lot(6), dream: '');
    expect(deck.length, 50);
    expect(deck.map((p) => p.id).toSet().length, 50);
  });

  test('un autre tirage change l’ordre', () {
    List<String> ids(int seed) => [for (final p in mix(lot(seed))) p.id];
    expect(ids(7), isNot(ids(8)));
  });

  test('petit lot ou lot vide, genre inconnu : aucune erreur', () {
    expect(mix(const []), isEmpty);
    expect(mix(lot(9).take(3).toList(), gender: '').length, 3);
  });
}
