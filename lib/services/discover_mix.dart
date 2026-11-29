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

/// Compose le paquet de [limit] cartes à partir de [scored] (profil, score ; le
/// score contient le hasard qui rebat les cartes à chaque ouverture).
///
/// * Les profils boostés sont tout en haut.
/// * La première carte est nouvelle ou populaire ; la suite est un mélange au
///   hasard ([kDiscoverOpening] puis des [kDiscoverBlock]).
/// * Pour une place : un VRAI compte avant un compte IA, puis le sexe opposé
///   (sauf place libre), puis qui cumule pays rêvé et nouveau / populaire, puis
///   une personne en ligne, puis le score.
/// * Sans personne pour une place (pas de pays rêvé, plus personne de là-bas),
///   la place revient au sexe opposé, sinon à n'importe qui.
/// * Deux cartes de suite du même pays sont évitées hors des places « pays ».
List<RemoteProfile> mixDiscoverDeck(
  List<(RemoteProfile, double)> scored, {
  required int limit,
  String myGender = '',
  String myCountry = '',
  String dreamCountry = '',
  bool Function(RemoteProfile) isOnline = isPeerOnline,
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
  final sorted = [...scored]..sort((a, b) => b.$2.compareTo(a.$2));
  final seen = <String>{};
  final pool = [
    for (final s in sorted)
      if (seen.add(s.$1.id)) s.$1,
  ];

  final deck = <RemoteProfile>[
    for (final p in pool)
      if (p.isBoosted) p,
  ];
  pool.removeWhere((p) => p.isBoosted);

  bool isTop(RemoteProfile p) => p.isNewcomer || p.isPro || p.isPlus;
  bool isDream(RemoteProfile p) => dream.isNotEmpty && norm(p.country) == dream;

  bool fits(DiscoverSlot slot, RemoteProfile p) => switch (slot) {
        DiscoverSlot.top => isTop(p),
        DiscoverSlot.dream => isDream(p),
        DiscoverSlot.mine => home.isNotEmpty && norm(p.country) == home,
        DiscoverSlot.opposite => isOpposite(p),
        DiscoverSlot.free => true,
      };

  RemoteProfile? best(DiscoverSlot slot) {
    final countryFree =
        slot != DiscoverSlot.dream && slot != DiscoverSlot.mine;
    final last = deck.isEmpty ? '' : norm(deck.last.country);
    RemoteProfile? found;
    var foundRank = -1;
    for (final p in pool) {
      if (!fits(slot, p)) continue;
      // Pays rêvé ET nouveau ou populaire : les deux se cumulent.
      final both = (slot == DiscoverSlot.top && isDream(p)) ||
          (slot == DiscoverSlot.dream && isTop(p));
      final rank = (p.isAi ? 0 : 16) +
          (slot != DiscoverSlot.free && isOpposite(p) ? 8 : 0) +
          (both ? 4 : 0) +
          (online.contains(p.id) ? 2 : 0) +
          (countryFree && last.isNotEmpty && norm(p.country) == last ? 0 : 1);
      // À rang égal, le premier (meilleur score) reste.
      if (rank > foundRank) {
        found = p;
        foundRank = rank;
      }
    }
    return found;
  }

  final random = rng ?? Random();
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
    final next = best(slot) ??
        best(DiscoverSlot.opposite) ??
        best(DiscoverSlot.free)!;
    pool.remove(next);
    deck.add(next);
    place++;
  }
  return List<RemoteProfile>.unmodifiable(deck.take(limit));
}
