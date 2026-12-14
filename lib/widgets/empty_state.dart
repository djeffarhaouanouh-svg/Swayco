import 'package:flutter/material.dart';

import '../theme/swayco_theme.dart';
import 'pressable.dart';

/// Ce qu'on montre quand une liste est vide POUR DE BON — par opposition à
/// `PageLoader`, qui dit « ça arrive », et `LoadFailedView`, qui dit « ça a
/// raté ».
///
/// Le même bloc était recopié dans quatre écrans (profils enregistrés,
/// bloqués, demandes, Messages) : même rond, même titre, même ligne grise,
/// avec des tailles qui avaient déjà divergé.
///
/// Et surtout : [action] existe parce qu'un état vide sans bouton est un
/// cul-de-sac. Quelqu'un qui vient de s'inscrire ouvre Messages, lit « pas
/// encore d'amis » et n'a rien à toucher. C'est le moment le plus fragile de
/// toute l'app ; il doit porter la sortie, pas seulement le constat.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String? hint;

  /// Le bouton. Les deux vont ensemble : un libellé sans geste ne sert à rien.
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final avecAction = actionLabel != null && onAction != null;
    return Align(
      // Remonté, pas centré : sous la barre du bas, le centre exact de la
      // zone paraît trop bas.
      alignment: const Alignment(0, -0.5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: SC.menu, shape: BoxShape.circle),
              child: Icon(icon, color: SC.textMuted, size: 34),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: SC.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (hint != null && hint!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: SC.textMuted,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ],
            if (avecAction) ...[
              const SizedBox(height: 22),
              Pressable(
                bounce: true,
                onTap: onAction,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 26,
                    vertical: 13,
                  ),
                  // Le même couple que le filledButtonTheme des DEUX thèmes :
                  // fond jaune, texte sombre. Pas accentFg, qui vire au bleu
                  // en clair et rendrait ce texte illisible.
                  decoration: BoxDecoration(
                    color: SC.accent,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text(
                    actionLabel!,
                    style: TextStyle(
                      color: SC.onAccent,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
