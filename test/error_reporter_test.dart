import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/services/error_reporter.dart';

/// Les deux garanties du rapporteur d'erreurs.
///
/// 1. **Rien de privé ne sort.** Un message d'exception peut contenir une
///    adresse e-mail, un jeton ou l'identifiant d'une personne. Une table
///    d'analytics n'est pas l'endroit pour ça, et une fois inséré c'est trop
///    tard.
/// 2. **Pas de flot.** Une exception dans un `build()` se relève à chaque
///    frame. Sans déduplication elle noierait le tampon d'analytics et
///    chasserait les vrais événements.
void main() {
  setUp(ErrorReporter.resetForTest);

  group('expurgation', () {
    test('une adresse e-mail ne sort jamais', () {
      final out = ErrorReporter.redact(
        'PostgrestException: duplicate key for djeffar.haouanouh@gmail.com',
      );
      expect(out, contains('[email]'));
      expect(out, isNot(contains('@gmail.com')));
      expect(out, isNot(contains('djeffar')));
    });

    test('un jeton Bearer ne sort jamais', () {
      final out = ErrorReporter.redact(
        'HTTP 401 with header Authorization: Bearer sb_secret_abcdefgh12345678',
      );
      expect(out, contains('[redacted]'));
      expect(out, isNot(contains('sb_secret_abcdefgh12345678')));
    });

    test('un JWT ne sort jamais', () {
      final out = ErrorReporter.redact(
        'bad token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dBjftJeZ4CVPmB92K27uhbUJU1p1r_wW1gFWFOEjXk',
      );
      expect(out, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
    });

    test('un identifiant de personne (uuid) ne sort jamais', () {
      final out = ErrorReporter.redact(
        'no profile row for 2b7f1c3d-9e4a-4f61-8c22-aa11bb22cc33',
      );
      expect(out, contains('[uuid]'));
      expect(out, isNot(contains('2b7f1c3d')));
    });

    test('toute longue suite opaque est masquée', () {
      final out = ErrorReporter.redact('key=${'A' * 48} failed');
      expect(out, contains('[token]'));
      expect(out, isNot(contains('A' * 48)));
    });

    test('le texte utile survit : une erreur reste diagnosticable', () {
      final out = ErrorReporter.redact(
        'TimeoutException after 0:00:12.000000: livekit/token timed out',
      );
      expect(out, contains('TimeoutException'));
      expect(out, contains('livekit/token timed out'));
    });

    test('expurger un texte sans rien de sensible ne le change pas', () {
      const clean = 'RangeError (index): Invalid value: Not in range 0..4';
      expect(ErrorReporter.redact(clean), clean);
    });
  });

  group('signature', () {
    test('situe l\'erreur dans NOTRE code, pas dans le framework', () {
      final stack = StackTrace.fromString(
        '#0      List.[] (dart:core-patch/growable_array.dart:264:36)\n'
        '#1      DiscoverScreen.build (package:livekit_translate/screens/discover_screen.dart:412:19)\n'
        '#2      StatefulElement.build (package:flutter/src/widgets/framework.dart:5713:27)',
      );
      final sig = ErrorReporter.signature(RangeError('x'), stack);
      expect(sig, contains('screens/discover_screen.dart:412'));
    });

    test('deux occurrences du même bug partagent une signature', () {
      final stack = StackTrace.fromString(
        '#0      ChatApi.send (package:livekit_translate/services/chat_api.dart:461:7)',
      );
      // Messages différents (un identifiant varie), même endroit.
      final a = ErrorReporter.signature(StateError('row 1 missing'), stack);
      final b = ErrorReporter.signature(StateError('row 2 missing'), stack);
      expect(a, b);
    });

    test('des endroits différents donnent des signatures différentes', () {
      final s1 = StackTrace.fromString(
        '#0      A.b (package:livekit_translate/services/chat_api.dart:10:1)',
      );
      final s2 = StackTrace.fromString(
        '#0      A.b (package:livekit_translate/services/profile_api.dart:10:1)',
      );
      expect(
        ErrorReporter.signature(StateError('x'), s1),
        isNot(ErrorReporter.signature(StateError('x'), s2)),
      );
    });

    test('sans pile, le type seul fait la signature', () {
      expect(ErrorReporter.signature(StateError('x'), null), 'StateError');
    });
  });

  group('robustesse', () {
    test('report n\'explose pas sans pile ni contexte', () {
      // Un gestionnaire d'erreurs qui lève est pire que pas de gestionnaire.
      expect(
        () => ErrorReporter.report(StateError('x'), null, source: 'test'),
        returnsNormally,
      );
    });

    test('report encaisse une erreur dont toString() lève', () {
      expect(
        () => ErrorReporter.report(_NastyError(), null, source: 'test'),
        returnsNormally,
      );
    });

    test('un flot de la même erreur est encaissé sans broncher', () {
      // Le scénario réel : exception dans un build(), ~60 fois par seconde.
      final stack = StackTrace.fromString(
        '#0      X.build (package:livekit_translate/screens/x.dart:1:1)',
      );
      expect(() {
        for (var i = 0; i < 1000; i++) {
          ErrorReporter.report(StateError('boom'), stack, source: 'flutter');
        }
      }, returnsNormally);
    });
  });
}

/// Une erreur hostile : son `toString()` lève.
class _NastyError implements Exception {
  @override
  String toString() => throw StateError('toString a levé');
}
