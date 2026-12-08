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
  // Dernière connexion d'un vrai compte : il y a une heure par défaut (un
  // compte qui vient). [never] : jamais venu.
  Duration seen = const Duration(hours: 1),
  bool never = false,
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
      lastSeen: ai || never ? null : DateTime.now().subtract(seen),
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

  group('comptes inactifs', () {
    final withDormant = [
      _p('partie', 'f', 'Japon', seen: const Duration(days: 60)),
      _p('jamais', 'f', 'Japon', never: true),
      ...japan,
    ];

    test('une vraie inactive passe après les IA, avant l\'autre sexe', () {
      for (var seed = 0; seed < 50; seed++) {
        final ids = [
          for (final p in mix(withDormant, online: {'ligne'}, seed: seed)) p.id,
        ];
        // Neuf femmes qui répondent (3 vraies, 6 IA), puis les deux inactives,
        // puis l'homme.
        expect(ids.length, withDormant.length);
        expect(ids.sublist(9, 11).toSet(), {'partie', 'jamais'});
        expect(ids.last, 'homme');
        for (var i = 0; i < 6; i++) {
          expect(ids.indexOf('ia$i'), lessThan(9));
        }
      }
    });

    test('une inactive ne prend jamais la tête tant qu\'il y a quelqu\'un',
        () {
      var recent = <String>[];
      for (var click = 0; click < 30; click++) {
        final top =
            mix(withDormant, recent: recent, seed: click).first.id;
        expect(top, isNot('partie'));
        expect(top, isNot('jamais'));
        recent = [top, ...recent.where((id) => id != top)];
      }
    });

    test('plusieurs pays : les inactifs d\'un pays après les actifs de tous',
        () {
      final people = [
        _p('j-active', 'f', 'Japon'),
        for (var i = 0; i < 3; i++)
          _p('j-partie$i', 'f', 'Japon', seen: Duration(days: 30 + i)),
        for (var i = 0; i < 6; i++) _p('b$i', 'f', 'Brésil'),
      ];
      for (var seed = 0; seed < 50; seed++) {
        final ids = [for (final p in mix(people, seed: seed)) p.id];
        expect(ids.length, 10);
        expect(
          ids.sublist(7).toSet(),
          {'j-partie0', 'j-partie1', 'j-partie2'},
        );
      }
    });

    test('que des inactifs : ils sont tous là, et l\'un d\'eux ouvre', () {
      final people = [
        for (var i = 0; i < 5; i++)
          _p('p$i', 'f', 'Japon', seen: Duration(days: 20 + i)),
      ];
      final deck = mix(people);
      expect(deck.length, 5);
      expect(deck.map((p) => p.id).toSet().length, 5);
    });

    test('en ligne à l\'instant vaut actif', () {
      final people = [
        _p('revenue', 'f', 'Japon', seen: const Duration(days: 90)),
        for (var i = 0; i < 4; i++) _p('ia$i', 'f', 'Japon', ai: true),
      ];
      expect(mix(people, online: {'revenue'}).first.id, 'revenue');
    });
  });
}
