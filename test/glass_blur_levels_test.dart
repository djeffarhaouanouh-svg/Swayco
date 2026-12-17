import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Le flou d'une SURFACE en verre se prend dans `SC.blurThin` /
/// `blurRegular` / `blurThick`. Avant, chaque écran posait le sien en dur :
/// seize valeurs de 1,5 à 45, et le même bouton « agrandir » était flouté à
/// 12 dans le profil et à 20 dans le passeport.
///
/// Ce test interdit une dix-septième valeur. Les sigmas en dur qui RESTENT
/// sont listés ici un par un, avec leur raison : ce ne sont pas des surfaces
/// en verre mais des effets (voile de modale, fond d'appel flouté, halo
/// décoratif, ombre), dont le flou appartient à l'effet lui-même.
///
/// Si ce test casse : soit tu as posé un sigma en dur sur une surface en
/// verre — prends `SC.blur*` à la place — soit tu as ajouté un vrai effet,
/// et sa ligne va dans la liste ci-dessous avec sa raison.
void main() {
  /// chemin relatif -> sigmas en dur autorisés, et pourquoi.
  const effetsAutorises = <String, List<double>>{
    // Discover : le halo coloré derrière la pastille audio de la carte (7), la
    // copie FLOUE de la photo qui remplit le bas de la carte en mode écriture
    // (28), et le petit halo derrière le drapeau du pays (6) — des effets, pas
    // des surfaces en verre.
    'lib/widgets/discover_feed.dart': [7, 28, 6],
    // Le fond d'appel : la vidéo du correspondant, floutée et désaturée.
    'lib/screens/call_screen.dart': [36],
    // Le voile troué qui met une bulle en avant pendant la réponse.
    'lib/widgets/chat_reply_widgets.dart': [10],
    // Les « blobs » décoratifs de l'onboarding.
    'lib/widgets/sway_onb_kit.dart': [45],
    // L'ombre portée de l'avion, en SVG flouté.
    'lib/widgets/globe_voyage_screen.dart': [30],
    // Le voile derrière une bulle soulevée.
    'lib/widgets/online_bubbles.dart': [14],
    // Le voile de la modale « langue ».
    'lib/widgets/language_check_dialog.dart': [6],
    // Le voile très léger derrière les pop-ups d'onboarding.
    'lib/widgets/onb_popups.dart': [1.5],
    // La barre de navigation Apple : son verre est réglé à la main, et il
    // est volontairement HORS de l'harmonisation. Ne pas y toucher.
    'lib/widgets/glass_nav_bar.dart': [28],
  };

  test('aucun sigma en dur sur une surface en verre', () {
    final dir = Directory('lib');
    expect(dir.existsSync(), isTrue, reason: 'lancé depuis la racine du dépôt');

    // sigmaX: suivi d'un nombre littéral (pas d'une variable ni de SC.blur*).
    final re = RegExp(r'sigmaX:\s*([0-9]+(?:\.[0-9]+)?)\s*[,)]');

    final enTrop = <String>[];
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final rel = f.path.replaceAll(r'\', '/');
      final autorises = effetsAutorises[rel] ?? const <double>[];
      final restants = [...autorises];
      for (final m in re.allMatches(f.readAsStringSync())) {
        final v = double.parse(m.group(1)!);
        if (restants.remove(v)) continue;
        enTrop.add('$rel : sigma $v');
      }
    }

    expect(
      enTrop,
      isEmpty,
      reason: 'Sigma en dur hors de la liste des effets. Une surface en verre '
          'prend SC.blurThin / blurRegular / blurThick ; un vrai effet '
          'nouveau se déclare dans effetsAutorises, avec sa raison.\n'
          '${enTrop.join('\n')}',
    );
  });

  test('les trois niveaux restent distincts et ordonnés', () {
    final src = File('lib/theme/swayco_theme.dart').readAsStringSync();
    double lire(String nom) {
      final m = RegExp('$nom = ([0-9.]+);').firstMatch(src);
      expect(m, isNotNull, reason: '$nom a disparu du thème');
      return double.parse(m!.group(1)!);
    }

    final thin = lire('blurThin');
    final regular = lire('blurRegular');
    final thick = lire('blurThick');
    expect(thin, lessThan(regular));
    expect(regular, lessThan(thick));
  });
}
