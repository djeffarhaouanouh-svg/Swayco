import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/discover_mix.dart';
import 'package:livekit_translate/services/profile_api.dart';

RemoteProfile _p(
  String id,
  String gender,
  String country, {
  bool ai = false,
  bool newcomer = false,
  bool boosted = false,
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
    );

void main() {
  List<RemoteProfile> mix(
    List<RemoteProfile> people, {
    String gender = 'm',
    String only = '',
    Set<String> online = const {},
    List<String> recent = const [],
    int seed = 1,
  }) =>
      mixCountryDeck(
        [for (final p in people) (p, 0.0)],
        myGender: gender,
        onlyGender: only,
        isOnline: (p) => online.contains(p.id),
        recentTops: recent,
        rng: Random(seed),
      );

  final japan = [
    _p('ligne', 'f', 'Japon'),
    _p('nouvelle', 'f', 'Japon', newcomer: true),
    _p('reelle', 'f', 'Japon'),
    for (var i = 0; i < 6; i++) _p('ia$i', 'f', 'Japon', ai: true),
    _p('homme', 'm', 'Japon'),
  ];

  test('vraie en ligne, puis vraie nouvelle ; le même sexe à la fin', () {
    for (var seed = 0; seed < 50; seed++) {
      final deck = mix(japan, online: {'ligne', 'ia0'}, seed: seed);
      expect(deck[0].id, 'ligne');
      expect(deck[1].id, 'nouvelle');
      expect(deck.last.id, 'homme');
      expect(deck.length, japan.length);
    }
  });

  test('le sexe choisi passe avant le sexe opposé', () {
    expect(mix(japan, only: 'm').first.id, 'homme');
  });

  test('plusieurs pays : on alterne', () {
    final people = [
      for (var i = 0; i < 20; i++) _p('j$i', 'f', 'Japon'),
      for (var i = 0; i < 5; i++) _p('b$i', 'f', 'Brésil'),
    ];
    for (var seed = 0; seed < 50; seed++) {
      final head = mix(people, seed: seed).take(10).toList();
      for (var i = 1; i < head.length; i++) {
        expect(head[i].country, isNot(head[i - 1].country));
      }
    }
  });

  test('la première carte change d’un clic à l’autre', () {
    var recent = <String>[];
    final tops = <String>[];
    for (var click = 0; click < 9; click++) {
      final top = mix(japan, online: {'ligne'}, recent: recent, seed: click)
          .first
          .id;
      tops.add(top);
      recent = [top, ...recent.where((id) => id != top)];
    }
    // Neuf femmes, neuf clics : neuf têtes différentes.
    expect(tops.toSet().length, 9);
    expect(tops.first, 'ligne');
    // Au dixième, on revient à la plus ancienne.
    expect(mix(japan, recent: recent).first.id, 'ligne');
  });

  test('un profil boosté reste tout en haut', () {
    final deck = mix([...japan, _p('boost', 'm', 'Japon', boosted: true)]);
    expect(deck.first.id, 'boost');
  });
}
