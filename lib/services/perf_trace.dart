import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'analytics.dart';
import 'debug_overlay.dart';

/// Mesure du temps d'ouverture d'un écran, étape par étape.
///
/// `DebugOverlay.log` est muet en release : les mesures partent donc aussi
/// vers `analytics_events` (événement `perf_<écran>`), sans aucun contenu —
/// seulement des durées, en millisecondes depuis l'ouverture, et l'origine
/// des données affichées. C'est ce qui permet de comparer avant / après sur de
/// vrais téléphones, au lieu de deviner.
///
/// Lecture, côté base :
/// ```sql
/// select props->>'source' as source,
///        percentile_cont(0.5) within group (order by latency_ms) as p50,
///        percentile_cont(0.9) within group (order by latency_ms) as p90,
///        count(*)
/// from analytics_events
/// where event = 'perf_thread_open' and created_at > now() - interval '7 days'
/// group by 1;
/// ```
///
/// **Une mesure sur [sampleEvery] seulement est envoyée** (une sur dix par
/// défaut). Un fil s'ouvre des dizaines de fois par jour et par personne : une
/// ligne à chaque fois grossirait `analytics_events` pour rien. Les médianes
/// et les 90ᵉ centiles se lisent très bien sur un dixième des ouvertures ;
/// pour retrouver un NOMBRE d'ouvertures, multiplier par `props->>'sample'`.
class PerfTrace {
  PerfTrace(this.screen, {this.sampleEvery = 10})
    : _watch = Stopwatch()..start();

  final String screen;

  /// Une mesure envoyée sur combien (1 = toutes).
  final int sampleEvery;

  /// Le tirage au sort de l'échantillon. Remplaçable dans les tests.
  @visibleForTesting
  static Random random = Random();

  /// Ce qui reçoit une mesure retenue : [Analytics.track], sauf dans les tests.
  @visibleForTesting
  static void Function(String event, Map<String, dynamic> props, int? latencyMs)
  sink = _toAnalytics;

  static void _toAnalytics(
    String event,
    Map<String, dynamic> props,
    int? latencyMs,
  ) => Analytics.track(event, props: props, latencyMs: latencyMs);

  final Stopwatch _watch;
  final Map<String, int> _marks = {};
  final Map<String, Object> _props = {};
  bool _sent = false;

  int get elapsedMs => _watch.elapsedMilliseconds;

  /// Note l'instant de [step] (une seule fois : la première compte).
  void mark(String step) => _marks.putIfAbsent(step, () => elapsedMs);

  void set(String key, Object value) => _props[key] = value;

  /// Envoie la mesure, une seule fois. [latencyStep] : l'étape dont la durée
  /// sert de `latency_ms` (celle qu'on veut suivre dans le temps).
  void send({required String latencyStep}) {
    if (_sent) return;
    _sent = true;
    _watch.stop();
    final props = <String, dynamic>{
      ..._props,
      for (final e in _marks.entries) '${e.key}_ms': e.value,
      'sample': sampleEvery,
    };
    // Le journal de débogage, lui, voit chaque ouverture (il ne quitte pas
    // l'appareil).
    DebugOverlay.log('perf $screen: $props');
    if (sampleEvery > 1 && random.nextInt(sampleEvery) != 0) return;
    sink('perf_$screen', props, _marks[latencyStep]);
  }
}
