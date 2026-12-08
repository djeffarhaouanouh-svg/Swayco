import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/services/perf_trace.dart';

/// Un tirage au sort qui rend toujours la même valeur.
class _Fixed implements Random {
  _Fixed(this.value);
  final int value;

  @override
  int nextInt(int max) => value % max;

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;
}

/// La mesure d'ouverture d'un écran (voir [PerfTrace]) : une sur dix seulement
/// part vers `analytics_events`.
void main() {
  final sent = <({String event, Map<String, dynamic> props, int? latency})>[];
  final realSink = PerfTrace.sink;
  final realRandom = PerfTrace.random;

  setUp(() {
    sent.clear();
    PerfTrace.sink = (event, props, latency) =>
        sent.add((event: event, props: props, latency: latency));
  });

  tearDown(() {
    PerfTrace.sink = realSink;
    PerfTrace.random = realRandom;
  });

  test('une mesure tirée au sort part, avec ses étapes et son taux', () {
    PerfTrace.random = _Fixed(0);
    final t = PerfTrace('thread_open')
      ..set('source', 'memory')
      ..mark('first_messages')
      ..send(latencyStep: 'first_messages');
    expect(sent, hasLength(1));
    expect(sent.single.event, 'perf_thread_open');
    expect(sent.single.props['source'], 'memory');
    expect(sent.single.props['sample'], 10);
    expect(sent.single.props.containsKey('first_messages_ms'), isTrue);
    expect(sent.single.latency, sent.single.props['first_messages_ms']);
    expect(t.sampleEvery, 10);
  });

  test('neuf fois sur dix, rien ne part', () {
    for (var roll = 1; roll < 10; roll++) {
      PerfTrace.random = _Fixed(roll);
      PerfTrace('thread_open')
        ..mark('first_messages')
        ..send(latencyStep: 'first_messages');
    }
    expect(sent, isEmpty);
  });

  test('sur 1000 ouvertures, environ une sur dix est envoyée', () {
    PerfTrace.random = Random(42);
    for (var i = 0; i < 1000; i++) {
      PerfTrace('thread_open')
        ..mark('first_messages')
        ..send(latencyStep: 'first_messages');
    }
    expect(sent.length, inInclusiveRange(70, 130));
  });

  test('sampleEvery: 1 envoie tout', () {
    PerfTrace.random = _Fixed(7);
    PerfTrace('boot', sampleEvery: 1)
      ..mark('ready')
      ..send(latencyStep: 'ready');
    expect(sent, hasLength(1));
    expect(sent.single.props['sample'], 1);
  });

  test('une même mesure ne part jamais deux fois', () {
    PerfTrace.random = _Fixed(0);
    final t = PerfTrace('thread_open')..mark('first_messages');
    t.send(latencyStep: 'first_messages');
    t.send(latencyStep: 'first_messages');
    expect(sent, hasLength(1));
  });

  test('la première marque d\'une étape est celle qui compte', () async {
    PerfTrace.random = _Fixed(0);
    final t = PerfTrace('thread_open')..mark('first_messages');
    final first = t.elapsedMs;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    t
      ..mark('first_messages')
      ..send(latencyStep: 'first_messages');
    expect(sent.single.latency, lessThanOrEqualTo(first));
  });
}
