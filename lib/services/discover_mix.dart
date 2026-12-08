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

/// Chance qu'une place revienne à un VRAI compte ACTIF quand il y en a pour
/// elle (la première carte, puis les suivantes).
const double kDiscoverFirstRealShare = 0.5;
const double kDiscoverRealShare = 0.65;

/// Sans connexion depuis plus longtemps, un vrai compte est tenu pour inactif.
const Duration kDiscoverActiveWindow = Duration(days: 7);

/// Cette personne se connecte-t-elle encore ?
///
/// La règle du fil était « les vrais comptes avant les comptes IA », sans
/// regarder s'ils venaient encore : on tombait sans cesse sur des gens qui
/// n'ont pas ouvert l'app depuis des mois, à qui écrire ne mène à rien. Or
/// mieux vaut un compte IA qui répond qu'une vraie personne qui ne viendra
/// pas. L'ordre est donc désormais : les vrais comptes ACTIFS, puis les
/// comptes IA, et les vrais comptes inactifs tout à la fin.
///
/// Actif veut dire :
///  * vu dans les [kDiscoverActiveWindow] derniers jours ;
///  * ou inscrit depuis moins de trois jours (il vient d'arriver) ;
///  * ou statut en ligne masqué — celui-là n'écrit JAMAIS sa dernière
///    connexion (voir [ProfileApi.touchLastSeen]) : on ne peut pas savoir, et
///    choisir la discrétion ne doit pas faire disparaître quelqu'un du fil.
///
/// Un compte qui n'a jamais été vu (aucune date) et ne masque rien n'a jamais
/// ouvert l'app depuis que la présence existe : inactif. Un compte IA répond
/// toujours : il n'est jamais « inactif ».
bool isDiscoverActive(RemoteProfile p, {DateTime? now}) {
  if (p.isAi || p.hideOnlineStatus || p.isNewcomer) return true;
  final seen = p.lastSeen;
  return seen != null &&
      (now ?? DateTime.now()).difference(seen) <= kDiscoverActiveWindow;
}

/// Range des comptes inactifs pour la FIN du fil : toujours un tirage au sort
/// (jamais un ordre fixe), mais qui favorise ceux qu'on a vus le plus
/// récemment — parti depuis dix jours passe le plus souvent avant parti
/// depuis six mois, et avant jamais venu. [prefer] double les chances (le sexe
/// cherché).
List<RemoteProfile> _orderDormant(
  List<RemoteProfile> people,
  Random random, {
  bool Function(RemoteProfile)? prefer,
}) {
  final now = DateTime.now();
  double weight(RemoteProfile p) {
    final seen = p.lastSeen;
    var w = seen == null ? 1.0 : 1 + 60 / max(1, now.difference(seen).inDays);
    if (prefer != null && prefer(p)) w *= 2;
    return w;
  }

  final left = [...people];
  final out = <RemoteProfile>[];
  while (left.isNotEmpty) {
    var at = random.nextDouble() *
        left.fold<double>(0, (sum, p) => sum + weight(p));
    var pick = left.length - 1;
    for (var i = 0; i < left.length; i++) {
      at -= weight(left[i]);
      if (at <= 0) {
        pick = i;
        break;
      }
    }
    out.add(left.removeAt(pick));
  }
  return out;
}

/// Compose le paquet de [limit] cartes à partir de [scored] (profil, score).
///
/// * Les profils boostés sont tout en haut.
/// * La première carte est nouvelle ou populaire ; la suite est un mélange au
///   hasard ([kDiscoverOpening] puis des [kDiscoverBlock]).
/// * Chaque carte est TIRÉE AU SORT parmi celles qui conviennent à sa place :
///   plutôt un vrai compte actif ([kDiscoverRealShare]), sinon un compte IA ;
///   le sexe opposé d'abord (sauf place libre), avec plus de chances pour les
///   personnes en ligne, le score, le cumul « pays rêvé et nouveau /
///   populaire », et un autre pays que la carte d'avant. Jamais « la
///   meilleure » : sinon c'est toujours la même.
/// * La première carte évite [recentTops] (les premières cartes des ouvertures
///   précédentes) tant qu'il y a quelqu'un d'autre.
/// * Sans personne pour une place, elle revient au sexe opposé, sinon à
///   n'importe qui.
/// * Les vrais comptes INACTIFS ([isDiscoverActive]) ne prennent aucune de ces
///   places : ils viennent tout à la fin, une fois les actifs et les comptes
///   IA passés. Personne ne disparaît du fil ; on arrête seulement de les
///   montrer avant des gens qui répondent.
List<RemoteProfile> mixDiscoverDeck(
  List<(RemoteProfile, double)> scored, {
  required int limit,
  String myGender = '',
  String myCountry = '',
  String dreamCountry = '',
  bool Function(RemoteProfile) isOnline = isPeerOnline,
  bool Function(RemoteProfile) isActive = isDiscoverActive,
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

  // Les vrais comptes inactifs sortent du tirage : ils ne prennent la place de
  // personne et reviennent tout à la fin. (En ligne à l'instant vaut actif,
  // quoi que dise la date.)
  final dormant = [
    for (final p in pool)
      if (!p.isAi && !online.contains(p.id) && !isActive(p)) p,
  ];
  if (dormant.isNotEmpty) {
    final out = {for (final p in dormant) p.id};
    pool.removeWhere((p) => out.contains(p.id));
  }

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
  // La fin du fil : les inactifs, s'il reste de la place.
  if (deck.length < limit && dormant.isNotEmpty) {
    deck.addAll(_orderDormant(dormant, random, prefer: isOpposite));
  }
  return List<RemoteProfile>.unmodifiable(deck.take(limit));
}

/// Le fil des pays choisis sur le globe ou la rangée de bulles.
///
/// * Les profils boostés restent tout en haut.
/// * Le sexe cherché d'abord : [onlyGender] s'il est choisi, sinon le sexe
///   opposé. Les autres viennent après.
/// * Dans chaque groupe : les vrais comptes en ligne, puis les vrais nouveaux
///   inscrits, puis le reste au hasard (plutôt un vrai compte actif,
///   [kDiscoverRealShare], sinon un compte IA). À chaque rang, l'ordre est
///   tiré au sort.
/// * Les vrais comptes INACTIFS ([isDiscoverActive]) ferment chaque groupe :
///   après les actifs et les comptes IA de tous les pays choisis.
/// * Avec plusieurs pays, on alterne entre eux ; un pays épuisé sort du tour.
/// * La première carte change : celle qui n'a pas été en tête depuis le plus
///   longtemps ([recentTops], la plus récente d'abord) parmi le sexe cherché —
///   jamais un compte inactif tant qu'il y a quelqu'un d'autre.
List<RemoteProfile> mixCountryDeck(
  List<(RemoteProfile, double)> scored, {
  String myGender = '',
  String onlyGender = '',
  bool Function(RemoteProfile) isOnline = isPeerOnline,
  bool Function(RemoteProfile) isActive = isDiscoverActive,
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
  List<RemoteProfile> rotate(
    Iterable<RemoteProfile> people,
    List<RemoteProfile> Function(List<RemoteProfile>) order,
  ) {
    final byCountry = <String, List<RemoteProfile>>{};
    for (final p in people) {
      byCountry.putIfAbsent(p.country.trim().toLowerCase(), () => []).add(p);
    }
    final queues = [for (final list in byCountry.values) order(list)]
      ..shuffle(random);
    final out = <RemoteProfile>[];
    for (var i = 0; queues.any((q) => i < q.length); i++) {
      for (final q in queues) {
        if (i < q.length) out.add(q[i]);
      }
    }
    return out;
  }

  /// Un groupe (le sexe cherché, ou les autres) : d'abord ceux qui répondent —
  /// vrais comptes actifs et comptes IA, pays alternés —, puis les vrais
  /// comptes inactifs, pays alternés eux aussi. [live] : combien sont dans la
  /// première partie.
  ({List<RemoteProfile> all, int live}) alternate(
    Iterable<RemoteProfile> people,
  ) {
    bool dormant(RemoteProfile p) => !p.isAi && !isOnline(p) && !isActive(p);
    final live = rotate(people.where((p) => !dormant(p)), ranked);
    final asleep = rotate(
      people.where(dormant),
      (list) => _orderDormant(list, random),
    );
    return (all: [...live, ...asleep], live: live.length);
  }

  final wantedGroup = alternate(pool.where((p) => p.gender == wanted));
  final otherGroup = alternate(pool.where((p) => p.gender != wanted));
  final first = wantedGroup.all;
  final others = otherGroup.all;
  deck
    ..addAll(first)
    ..addAll(others);

  // La première carte : jamais la même d'un clic à l'autre tant qu'il y a le
  // choix. Elle se choisit parmi ceux qui répondent ; un compte inactif ne
  // prend la tête que s'il n'y a personne d'autre.
  final head = first.isEmpty ? otherGroup : wantedGroup;
  final end = boosted + (head.live > 0 ? head.live : head.all.length);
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
