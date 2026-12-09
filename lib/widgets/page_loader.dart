import 'package:flutter/material.dart';

import '../theme/swayco_theme.dart';

/// L'indicateur de chargement d'une PAGE entière : centré, à la couleur
/// d'accent.
///
/// Il était recopié à la main dans chaque écran (profil, demandes, vues de
/// profil, profils enregistrés, liste des bloqués) : six copies de la même
/// ligne, qu'une retouche aurait fait diverger. Un seul endroit désormais.
///
/// À n'utiliser que lorsqu'il n'y a vraiment RIEN à montrer. Une page qui sait
/// déjà quelque chose (un profil en mémoire, la dernière liste vue) le peint
/// d'abord et relit ensuite — voir `ProfileCache`, `ThreadCache`,
/// `ChatListCache`. Et un chargement qui a échoué se dit avec `LoadFailedView`,
/// pas avec un indicateur qui tourne.
class PageLoader extends StatelessWidget {
  const PageLoader({super.key});

  @override
  Widget build(BuildContext context) =>
      Center(child: CircularProgressIndicator(color: SC.accentFg));
}
