import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import 'analytics.dart';

// Le puits de journal des chemins appel / STT / présence — environ quatre-vingts
// points d'appel.
//
// NORMALEMENT MUET EN RELEASE, et c'est le point. `debugPrint` n'est pas
// retiré par le compilateur : en release il écrit quand même dans le journal
// système, donc une build de magasin racontait tout l'appel dans logcat — les
// phrases dites, leur traduction, les langues, les prénoms des contacts. Ça ne
// se voit pas dans l'app et ça sort quand même de l'app.
//
// `showOnScreenInRelease` lève ce silence VOLONTAIREMENT, pour un seul build
// de diagnostic (2026-11-29 : traduction muette sur Android, impossible à
// diagnostiquer à distance puisque rien ne remontait). À `false` par défaut —
// REMETTRE à `false` avant tout envoi public : ce drapeau affiche en clair,
// sur l'écran de la personne qui teste, ce qui se dit pendant l'appel.
//
// Une seule exception permanente en release, drapeau ou pas : le CHOIX DU
// MOTEUR STT (Apple, repli cloud, modèle, détecteur de voix). Ces lignes ne
// contiennent aucune phrase, et sans elles on ne sait pas pourquoi un appel a
// basculé sur le cloud. Liste blanche stricte, plafonnée par lancement,
// envoyée à `analytics_events` (`stt_debug`) — inchangé par ce drapeau.
//
// Usage: DebugOverlay.log('[sway-rt] something happened');
abstract final class DebugOverlay {
  /// Lève le silence release pour CE build de diagnostic. Voir l'avertissement
  /// ci-dessus. `false` avant tout envoi public.
  static const bool showOnScreenInRelease = false;

  // Uniquement des lignes de sélection de moteur : jamais `stt phrase`,
  // `stt partial`, `stt final`, `stt orig`, `stt translate`… (elles portent du
  // texte dit).
  static final RegExp _engineChoice = RegExp(
    r'^stt (engine|Apple|Android|NO |model|VAD|START|fallback|LOAD|provider|load)',
  );
  static const int _maxReleaseEvents = 40;
  static int _releaseSent = 0;

  /// Lignes gardées pour le panneau à l'écran (voir [DebugOverlayPanel]).
  /// Alimenté uniquement quand [showOnScreenInRelease] est vrai ou qu'on
  /// tourne hors release — jamais en production normale.
  static const int _maxOnScreenLines = 400;
  static final ValueNotifier<List<String>> lines = ValueNotifier(<String>[]);

  /// Lignes qui ne doivent JAMAIS atterrir sur ce panneau, même en diagnostic.
  /// `presence:` est un battement périodique qui liste tous les comptes en
  /// ligne par leur prénom — un détail d'autres utilisateurs, sans aucune
  /// valeur pour diagnostiquer l'appel, et qui n'a rien à faire sur l'écran
  /// de la personne qui teste.
  static final RegExp _neverOnScreen = RegExp(r'^presence:');

  static void log(String msg) {
    if (kReleaseMode) {
      if (_releaseSent < _maxReleaseEvents && _engineChoice.hasMatch(msg)) {
        _releaseSent++;
        Analytics.track(
          'stt_debug',
          props: {'msg': msg.length > 200 ? msg.substring(0, 200) : msg},
        );
      }
      if (!showOnScreenInRelease) return;
    } else {
      debugPrint('[DBG] $msg');
    }
    if (_neverOnScreen.hasMatch(msg)) return;
    final ts = DateTime.now().toIso8601String().substring(11, 19);
    final next = [...lines.value, '$ts  $msg'];
    lines.value =
        next.length > _maxOnScreenLines
            ? next.sublist(next.length - _maxOnScreenLines)
            : next;
  }
}

/// Panneau de diagnostic à l'écran — build de test uniquement, voir
/// [DebugOverlay.showOnScreenInRelease].
///
/// Posé en haut de l'écran, replié à une ligne par défaut (pour ne pas gêner
/// l'appel), déplié au tap pour lire défiler le journal. Le texte est
/// sélectionnable (sélection tactile standard) et un bouton copie tout le
/// journal d'un coup, pour le coller directement dans un message.
///
/// Rend `SizedBox.shrink()` sans rien écouter quand le drapeau est bas, donc
/// son coût est nul une fois le diagnostic terminé et le drapeau repassé à
/// `false` — pas besoin de retirer ce widget des écrans qui le montent.
class DebugOverlayPanel extends StatefulWidget {
  const DebugOverlayPanel({super.key});

  @override
  State<DebugOverlayPanel> createState() => _DebugOverlayPanelState();
}

class _DebugOverlayPanelState extends State<DebugOverlayPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    if (!DebugOverlay.showOnScreenInRelease && kReleaseMode) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<List<String>>(
      valueListenable: DebugOverlay.lines,
      builder: (context, lines, _) {
        final text = lines.join('\n');
        return SafeArea(
          child: Material(
            color: Colors.black.withValues(alpha: 0.82),
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.bug_report_rounded,
                        color: Colors.amber,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Diagnostic (${lines.length})',
                          style: const TextStyle(
                            color: Colors.amber,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      // Copie tout le journal, même replié : plus simple et
                      // plus fiable qu'une sélection manuelle sur un long texte.
                      IconButton(
                        icon: const Icon(
                          Icons.copy_rounded,
                          color: Colors.white70,
                          size: 18,
                        ),
                        tooltip: 'Copier tout',
                        onPressed: text.isEmpty
                            ? null
                            : () {
                                Clipboard.setData(ClipboardData(text: text));
                                ScaffoldMessenger.maybeOf(context)
                                    ?.showSnackBar(
                                  const SnackBar(
                                    content: Text('Journal copié'),
                                    duration: Duration(seconds: 1),
                                  ),
                                );
                              },
                      ),
                      IconButton(
                        icon: Icon(
                          _expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: Colors.white70,
                          size: 20,
                        ),
                        tooltip: _expanded ? 'Replier' : 'Déplier',
                        onPressed: () =>
                            setState(() => _expanded = !_expanded),
                      ),
                    ],
                  ),
                  if (_expanded)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 260),
                      child: Scrollbar(
                        child: SingleChildScrollView(
                          reverse: true,
                          padding: const EdgeInsets.only(bottom: 4),
                          child: SelectableText(
                            text.isEmpty ? '(vide)' : text,
                            style: const TextStyle(
                              color: Colors.greenAccent,
                              fontSize: 11,
                              fontFamily: 'monospace',
                              height: 1.3,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
