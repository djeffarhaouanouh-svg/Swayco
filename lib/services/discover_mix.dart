import 'dart:math';

import 'presence_service.dart';
import 'profile_api.dart';

/// Ce que doit montrer une place du fil.
enum DiscoverSlot {
  /// Un profil nouveau ou populaire.
  top,

  /// Quelqu'un du pays que la personne rêve de visiter.
  dream,

  /// Quelqu'un de son propre pays.
  mine,

  /// Quelqu'un du sexe opposé, d'où qu'il vienne.
  opposite,

  /// N'importe qui : c'est ce qui fait le mélange.
  free,
}

/// Après la première carte (nouveau ou populaire), les neuf suivantes : le pays
/// rêvé y est prioritaire. Leur ORDRE est tiré au hasard à chaque fois.
const List<DiscoverSlot> kDiscoverOpening = [
  DiscoverSlot.dream,
  DiscoverSlot.dream,
  DiscoverSlot.dream,
  DiscoverSlot.dream,
  DiscoverSlot.dream,
  DiscoverSlot.mine,
  DiscoverSlot.opposite,
  DiscoverSlot.opposite,
  DiscoverSlot.free,
];

/// Ensuite, par paquets de huit, eux aussi mélangés au hasard.
const List<DiscoverSlot> kDiscoverBlock = [
  DiscoverSlot.dream,
  DiscoverSlot.dream,
  DiscoverSlot.top,
  DiscoverSlot.mine,
  DiscoverSlot.opposite,
  DiscoverSlot.opposite,
  DiscoverSlot.free,
  DiscoverSlot.free,
];

/// Chance qu'une place revienne à un VRAI compte quand il y en a pour elle (la
/// première carte, puis les suivantes).
const double kDiscoverFirstRealShare = 0.5;
const double kDiscoverRealShare = 0.65;

/// Compose le paquet de [limit] cartes à partir de [scored] (profil, score).
///
/// * Les profils boostés sont tout en haut.
/// * La première carte est nouvelle ou populaire ; la suite est un mélange au
///   hasard ([kDiscoverOpening] puis des [kDiscoverBlock]).
/// * Chaque carte est TIRÉE AU SORT parmi celles qui conviennent à sa place :
///   plutôt un vrai compte ([kDiscoverRealShare]), le sexe opposé d'abord (sauf
///   place libre), avec plus de chances pour les personnes en ligne, le score,
///   le cumul « pays rêvé et nouveau / populaire », et un autre pays que la
///   carte d'avant. Jamais « la meilleure » : sinon c'est toujours la même.
/// * La première carte évite [recentTops] (les premières cartes des ouvertures
///   précédentes) tant qu'il y a quelqu'un d'autre.
/// * Sans personne pour une place, elle revient au sexe opposé, sinon à
///   n'importe qui.
List<RemoteProfile> mixDiscoverDeck(
  List<(RemoteProfile, double)> scored, {
  required int limit,
  String myGender = '',
  String myCountry = '',
  String dreamCountry = '',
  bool Function(RemoteProfile) isOnline = isPeerOnline,
  Set<String> recentTops = const {},
  Random? rng,
}) {
  String norm(String s) => s.trim().toLowerCase();
  final home = norm(myCountry);
  final dream = norm(dreamCountry);
  final wanted = switch (myGender) { 'm' => 'f', 'f' => 'm', _ => '' };
  bool isOpposite(RemoteProfile p) => wanted.isNotEmpty && p.gender == wanted;

  final online = {
    for (final s in scored)
      if (isOnline(s.$1)) s.$1.id,
  };
  final scores = {for (final s in scored) s.$1.id: s.$2};
  final seen = <String>{};
  final pool = [
    for (final s in scored)
      if (seen.add(s.$1.id)) s.$1,
  ];
  final random = rng ?? Random();

  final deck = <RemoteProfile>[
    for (final p in pool)
      if (p.isBoosted) p,
  ]..shuffle(random);
  pool.removeWhere((p) => p.isBoosted);
  final boosted = deck.length;

  bool isTop(RemoteProfile p) => p.isNewcomer || p.isPro || p.isPlus;
  bool isDream(RemoteProfile p) => dream.isNotEmpty && norm(p.country) == dream;

  bool fits(DiscoverSlot slot, RemoteProfile p) => switch (slot) {
        DiscoverSlot.top => isTop(p),
        DiscoverSlot.dream => isDream(p),
        DiscoverSlot.mine => home.isNotEmpty && norm(p.country) == home,
        DiscoverSlot.opposite => isOpposite(p),
        DiscoverSlot.free => true,
      };

  /// Tire au sort quelqu'un pour [slot] ; null si personne n'y convient.
  RemoteProfile? draw(DiscoverSlot slot) {
    var fitting = [
      for (final p in pool)
        if (fits(slot, p)) p,
    ];
    if (fitting.isEmpty) return null;
    if (slot != DiscoverSlot.free) {
      final other = fitting.where(isOpposite).toList();
      if (other.isNotEmpty) fitting = other;
    }
    final first = deck.length == boosted;
    if (first) {
      final unseen =
          fitting.where((p) => !recentTops.contains(p.id)).toList();
      if (unseen.isNotEmpty) fitting = unseen;
    }
    final real = fitting.where((p) => !p.isAi).toList();
    final ai = fitting.where((p) => p.isAi).toList();
    final share = first ? kDiscoverFirstRealShare : kDiscoverRealShare;
    final group = real.isNotEmpty &&
            (ai.isEmpty || random.nextDouble() < share)
        ? real
        : ai;

    final countryFree =
        slot != DiscoverSlot.dream && slot != DiscoverSlot.mine;
    final last = deck.isEmpty ? '' : norm(deck.last.country);
    double weight(RemoteProfile p) {
      var w = 1 + max(0, scores[p.id] ?? 0) / 100;
      if (online.contains(p.id)) w *= 3;
      // Pays rêvé ET nouveau ou populaire : les deux se cumulent.
      if ((slot == DiscoverSlot.top && isDream(p)) ||
          (slot == DiscoverSlot.dream && isTop(p))) {
        w *= 3;
      }
      if (countryFree && last.isNotEmpty && norm(p.country) == last) w *= 0.25;
      return w;
    }

    var at = random.nextDouble() *
        group.fold<double>(0, (sum, p) => sum + weight(p));
    for (final p in group) {
      at -= weight(p);
      if (at <= 0) return p;
    }
    return group.last;
  }

  final slots = <DiscoverSlot>[
    DiscoverSlot.top,
    ...[...kDiscoverOpening]..shuffle(random),
  ];
  var place = 0;
  while (deck.length < limit && pool.isNotEmpty) {
    if (place == slots.length) {
      slots.addAll([...kDiscoverBlock]..shuffle(random));
    }
    final slot = slots[place];
    final next = draw(slot) ??
        draw(DiscoverSlot.opposite) ??
        draw(DiscoverSlot.free)!;
    pool.remove(next);
    deck.add(next);
    place++;
  }
  return List<RemoteProfile>.unmodifiable(deck.take(limit));
}

/// Le fil des pays choisis sur le globe ou la rangée de bulles.
///
/// * Les profils boostés restent tout en haut.
/// * Le sexe cherché d'abord : [onlyGender] s'il est choisi, sinon le sexe
///   opposé. Les autres viennent après.
/// * Dans chaque groupe : les vrais comptes en ligne, puis les vrais nouveaux
///   inscrits, puis le reste au hasard (plutôt un vrai, [kDiscoverRealShare]).
///   À chaque rang, l'ordre est tiré au sort.
/// * Avec plusieurs pays, on alterne entre eux ; un pays épuisé sort du tour.
/// * La première carte change : celle qui n'a pas été en tête depuis le plus
///   longtemps ([recentTops], la plus récente d'abord) parmi le sexe cherché.
List<RemoteProfile> mixCountryDeck(
  List<(RemoteProfile, double)> scored, {
  String myGender = '',
  String onlyGender = '',
  bool Function(RemoteProfile) isOnline = isPeerOnline,
  List<String> recentTops = const [],
  Random? rng,
}) {
  final random = rng ?? Random();
  final wanted = onlyGender.isNotEmpty
      ? onlyGender
      : switch (myGender) { 'm' => 'f', 'f' => 'm', _ => '' };
  final seen = <String>{};
  final pool = [
    for (final s in scored)
      if (seen.add(s.$1.id)) s.$1,
  ];

  final deck = <RemoteProfile>[
    for (final p in pool)
      if (p.isBoosted) p,
  ]..shuffle(random);
  final boosted = deck.length;
  pool.removeWhere((p) => p.isBoosted);

  /// Les rangs d'un pays, bout à bout.
  List<RemoteProfile> ranked(List<RemoteProfile> people) {
    final online = <RemoteProfile>[];
    final fresh = <RemoteProfile>[];
    final real = <RemoteProfile>[];
    final ai = <RemoteProfile>[];
    for (final p in people) {
      if (p.isAi) {
        ai.add(p);
      } else if (isOnline(p)) {
        online.add(p);
      } else if (p.isNewcomer) {
        fresh.add(p);
      } else {
        real.add(p);
      }
    }
    for (final list in [online, fresh, real, ai]) {
      list.shuffle(random);
    }
    final rest = <RemoteProfile>[];
    while (real.isNotEmpty || ai.isNotEmpty) {
      final takeReal = real.isNotEmpty &&
          (ai.isEmpty || random.nextDouble() < kDiscoverRealShare);
      rest.add((takeReal ? real : ai).removeLast());
    }
    return [...online, ...fresh, ...rest];
  }

  /// Un de chaque pays à tour de rôle, le tour commençant au hasard.
  List<RemoteProfile> alternate(Iterable<RemoteProfile> people) {
    final byCountry = <String, List<RemoteProfile>>{};
    for (final p in people) {
      byCountry.putIfAbsent(p.country.trim().toLowerCase(), () => []).add(p);
    }
    final queues = [for (final list in byCountry.values) ranked(list)]
      ..shuffle(random);
    final out = <RemoteProfile>[];
    for (var i = 0; queues.any((q) => i < q.length); i++) {
      for (final q in queues) {
        if (i < q.length) out.add(q[i]);
      }
    }
    return out;
  }

  final first = alternate(pool.where((p) => p.gender == wanted));
  final others = alternate(pool.where((p) => p.gender != wanted));
  deck
    ..addAll(first)
    ..addAll(others);

  // La première carte : jamais la même d'un clic à l'autre tant qu'il y a le
  // choix.
  final end = first.isEmpty ? deck.length : boosted + first.length;
  if (end - boosted > 1) {
    int age(RemoteProfile p) {
      final i = recentTops.indexOf(p.id);
      return i < 0 ? recentTops.length : i;
    }

    var best = boosted;
    for (var i = boosted + 1; i < end; i++) {
      if (age(deck[i]) > age(deck[best])) best = i;
    }
    if (best != boosted) deck.insert(boosted, deck.removeAt(best));
  }
  return List<RemoteProfile>.unmodifiable(deck);
}
