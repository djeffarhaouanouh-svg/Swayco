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
  // Dernière connexion d'un vrai compte : il y a une heure par défaut (un
  // compte qui vient). [never] : jamais venu.
  Duration seen = const Duration(hours: 1),
  bool never = false,
  bool hidden = false,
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
      lastSeen: ai || never ? null : DateTime.now().subtract(seen),
      hideOnlineStatus: hidden,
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
    Set<String> recentTops = const {},
  }) =>
      mixDiscoverDeck(
        pool,
        limit: limit,
        myGender: gender,
        myCountry: 'France',
        dreamCountry: dream,
        isOnline: (p) => online.contains(p.id),
        recentTops: recentTops,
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

  /// Sur 200 ouvertures, combien de fois [id] est dans les [head] premières.
  int seenIn(List<(RemoteProfile, double)> pool, String id,
      {int head = 10, Set<String> online = const {}}) {
    var n = 0;
    for (var seed = 0; seed < 200; seed++) {
      if (mix(pool, seed: seed, online: online)
          .take(head)
          .any((p) => p.id == id)) {
        n++;
      }
    }
    return n;
  }

  test('les vrais comptes sortent souvent, pas toujours à la même place', () {
    final pool = [
      ...lot(3),
      (_p('jp', 'f', 'Japon', ai: false), 0.0),
      (_p('es', 'f', 'Espagne', ai: false), 0.0),
    ];
    expect(seenIn(pool, 'jp'), greaterThan(150));
    expect(seenIn(pool, 'es'), greaterThan(120));
    expect(seenIn(pool, 'jp', head: 1), lessThan(60));
  });

  test('la première carte change : jamais toujours la même', () {
    // Le cas vécu : une seule vraie femme populaire parmi les comptes IA.
    final pool = [
      ...lot(4),
      for (var i = 0; i < 30; i++)
        (_p('pop$i', 'f', countries[i % 5], popular: true), 0.0),
      (_p('seule', 'f', 'Brésil', ai: false, popular: true), 500.0),
    ];
    final tops = [for (var s = 0; s < 200; s++) mix(pool, seed: s).first.id];
    expect(tops.toSet().length, greaterThan(15));
    expect(tops.where((id) => id == 'seule').length, lessThan(130));
  });

  test('d’une ouverture à l’autre, la première carte n’est pas reprise', () {
    final pool = [
      ...lot(4),
      (_p('a', 'f', 'Brésil', popular: true), 0.0),
      (_p('b', 'f', 'Japon', popular: true), 0.0),
      (_p('c', 'f', 'Espagne', newcomer: true), 0.0),
    ];
    for (var s = 0; s < 50; s++) {
      expect(mix(pool, seed: s, recentTops: {'a', 'b'}).first.id, 'c');
    }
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

  test('pays rêvé et populaire à la fois : plus souvent en haut', () {
    final pool = [
      ...lot(10),
      (_p('ailleurs', 'f', 'Espagne', popular: true), 0.0),
      (_p('reve', 'f', 'Japon', popular: true), 0.0),
    ];
    expect(seenIn(pool, 'reve', head: 1),
        greaterThan(seenIn(pool, 'ailleurs', head: 1)));
  });

  test('en ligne : plus de chances, dans la même catégorie', () {
    // a5 : Japon (5 % 5 == 0), femme.
    expect(seenIn(lot(5), 'a5', online: {'a5'}),
        greaterThan(seenIn(lot(5), 'a5') + 20));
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

  group('comptes inactifs', () {
    test('la règle : vu cette semaine, tout juste inscrit ou statut masqué', () {
      const day = Duration(days: 1);
      expect(isDiscoverActive(_p('a', 'f', 'Japon', ai: false)), isTrue);
      expect(
        isDiscoverActive(_p('b', 'f', 'Japon', ai: false, seen: day * 6)),
        isTrue,
      );
      expect(
        isDiscoverActive(_p('c', 'f', 'Japon', ai: false, seen: day * 8)),
        isFalse,
      );
      // Jamais venu, et ne masque rien : n'a jamais ouvert l'app.
      expect(
        isDiscoverActive(_p('d', 'f', 'Japon', ai: false, never: true)),
        isFalse,
      );
      // Statut masqué : la date n'est jamais écrite, on ne peut pas savoir.
      expect(
        isDiscoverActive(
          _p('e', 'f', 'Japon', ai: false, never: true, hidden: true),
        ),
        isTrue,
      );
      // Inscrit aujourd'hui : il vient d'arriver.
      expect(
        isDiscoverActive(
          _p('f', 'f', 'Japon', ai: false, never: true, newcomer: true),
        ),
        isTrue,
      );
      // Un compte IA répond toujours.
      expect(isDiscoverActive(_p('g', 'f', 'Japon')), isTrue);
    });

    test('un vrai compte inactif passe après tous les actifs et toutes les IA',
        () {
      final pool = [
        (_p('partie', 'f', 'Japon', ai: false, seen: const Duration(days: 40)),
            900.0),
        (_p('jamais', 'f', 'Japon', ai: false, never: true, popular: true),
            900.0),
        ...lot(3),
        (_p('active', 'f', 'Espagne', ai: false), 0.0),
      ];
      for (var seed = 0; seed < 100; seed++) {
        // Le fil entier : 201 qui répondent, puis les deux inactives — malgré
        // leur score, le pays rêvé et le badge populaire.
        final deck = mix(pool, seed: seed, limit: 400);
        expect(deck.length, 203);
        expect(
          deck.skip(201).map((p) => p.id).toSet(),
          {'partie', 'jamais'},
        );
        // Et dans les cinquante premières cartes : aucune des deux.
        final head = mix(pool, seed: seed).map((p) => p.id);
        expect(head, isNot(contains('partie')));
        expect(head, isNot(contains('jamais')));
      }
    });

    test('la vraie personne active garde sa priorité sur les comptes IA', () {
      final pool = [
        ...lot(3),
        (_p('active', 'f', 'Japon', ai: false), 0.0),
        (_p('partie', 'f', 'Japon', ai: false, seen: const Duration(days: 40)),
            0.0),
      ];
      expect(seenIn(pool, 'active'), greaterThan(150));
      expect(seenIn(pool, 'partie'), 0);
    });

    test('en ligne à l\'instant vaut actif, quoi que dise la date', () {
      final pool = [
        ...lot(3),
        (_p('revenue', 'f', 'Japon', ai: false, seen: const Duration(days: 90)),
            0.0),
      ];
      expect(seenIn(pool, 'revenue', online: {'revenue'}), greaterThan(150));
    });

    test('statut masqué : jamais relégué', () {
      final pool = [
        ...lot(3),
        (_p('discrete', 'f', 'Japon', ai: false, never: true, hidden: true),
            0.0),
      ];
      expect(seenIn(pool, 'discrete'), greaterThan(150));
    });

    test('un profil boosté inactif reste en haut : le boost est payé', () {
      final pool = [
        ...lot(3),
        (_p('boost', 'f', 'Brésil',
            ai: false, never: true, boosted: true), 0.0),
      ];
      expect(mix(pool).first.id, 'boost');
    });

    test('que des inactifs : le fil se remplit quand même, sans doublon', () {
      final pool = [
        for (var i = 0; i < 12; i++)
          (_p('p$i', i.isEven ? 'f' : 'm', countries[i % 5],
              ai: false, seen: Duration(days: 10 + i)), 0.0),
      ];
      final deck = mix(pool);
      expect(deck.length, 12);
      expect(deck.map((p) => p.id).toSet().length, 12);
    });

    test('la fin du fil reste un tirage, qui favorise les plus récents', () {
      final pool = [
        (_p('recente', 'f', 'Japon', ai: false, seen: const Duration(days: 8)),
            0.0),
        (_p('ancienne', 'f', 'Japon',
            ai: false, seen: const Duration(days: 300)), 0.0),
      ];
      var recentFirst = 0;
      for (var seed = 0; seed < 200; seed++) {
        if (mix(pool, seed: seed).first.id == 'recente') recentFirst++;
      }
      // Le plus souvent — mais pas toujours : jamais un ordre fixe.
      expect(recentFirst, greaterThan(140));
      expect(recentFirst, lessThan(200));
    });
  });
}
