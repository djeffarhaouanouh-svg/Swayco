import 'package:flutter/foundation.dart';

import 'analytics.dart';

/// Fait remonter les erreurs non rattrapées jusqu'au tableau de bord admin.
///
/// Le problème résolu : `main.dart` posait bien un filet global
/// (`runZonedGuarded` + `FlutterError.onError` +
/// `PlatformDispatcher.instance.onError`), mais les trois gestionnaires ne
/// faisaient qu'un `debugPrint` — **qui ne fait rien en release**. En
/// production, toute erreur non rattrapée disparaissait donc sans laisser de
/// trace, et l'app pouvait dysfonctionner sans que personne le sache.
///
/// Pourquoi pas Sentry : le projet a déjà un pipeline d'événements
/// ([Analytics] → `POST /api/events` → `analytics_events` → console admin).
/// Le réutiliser évite une dépendance, un compte externe à créer et un SDK de
/// plus au démarrage. Si le volume d'erreurs justifie un jour un outil dédié,
/// le point d'entrée est ici et nulle part ailleurs.
///
/// Deux pièges traités, car ils rendraient la chose nuisible :
///
///  * **le flot.** Une exception levée dans un `build()` se relève à chaque
///    frame, soit ~60 fois par seconde. Envoyée telle quelle, elle noierait le
///    tampon d'analytics et chasserait les vrais événements. D'où la
///    déduplication par signature, avec un plafond par session.
///  * **la vie privée.** Un message d'exception peut contenir le texte d'un
///    message, une adresse e-mail ou un jeton (`FormatException` sur un corps
///    de requête, erreur d'authentification…). Tout passe donc par
///    [redact], et le texte est tronqué.
abstract final class ErrorReporter {
  /// Nombre de fois qu'une même signature est rapportée par session. Au-delà,
  /// elle est comptée mais plus envoyée : savoir qu'une erreur s'est produite
  /// 3 fois suffit à la diagnostiquer, 2 000 fois n'apprend rien de plus.
  static const int maxPerSignature = 3;

  /// Nombre de signatures distinctes suivies. Garde-fou mémoire : une app qui
  /// part en vrille ne doit pas faire grossir cette table indéfiniment.
  static const int maxSignatures = 50;

  /// Longueur maximale du message d'erreur transmis.
  static const int maxMessageChars = 300;

  /// Nombre de lignes de pile transmises. Les premières portent l'information ;
  /// au-delà c'est le framework.
  static const int stackLines = 6;

  /// Longueur maximale de la pile transmise.
  ///
  /// `backend/analytics.js:110` jette **la totalité** des `props` si leur JSON
  /// dépasse 4000 caractères — sans erreur, sans trace. On aurait alors une
  /// ligne `app_error` vide de tout détail, c'est-à-dire inutile. Message
  /// (300) + pile (1200) + les champs courts laissent une marge confortable.
  static const int maxStackChars = 1200;

  static final Map<String, int> _seen = <String, int>{};

  /// Remet le compteur à zéro. Réservé aux tests.
  @visibleForTesting
  static void resetForTest() => _seen.clear();

  /// Masque ce qui ne doit jamais sortir de l'appareil.
  ///
  /// Volontairement brutal : en cas de doute, on efface. Un message d'erreur
  /// amputé reste diagnosticable ; une adresse e-mail ou un jeton parti dans
  /// une table d'analytics, non.
  @visibleForTesting
  static String redact(String input) {
    var s = input;
    // Jetons porteurs : tout ce qui suit « Bearer ».
    s = s.replaceAll(RegExp(r'Bearer\s+[\w\-\.=]+', caseSensitive: false), 'Bearer [redacted]');
    // Adresses e-mail.
    s = s.replaceAll(
      RegExp(r'[\w\.\-\+]+@[\w\-]+\.[\w\.\-]+'),
      '[email]',
    );
    // JWT (trois segments base64url séparés par des points).
    s = s.replaceAll(
      RegExp(r'ey[\w\-]{8,}\.[\w\-]{8,}\.[\w\-]{8,}'),
      '[jwt]',
    );
    // Toute longue suite opaque : clé, jeton, identifiant de session.
    s = s.replaceAll(RegExp(r'\b[A-Za-z0-9_\-]{40,}\b'), '[token]');
    // UUID : pas secrets, mais ce sont des identifiants de personnes. Le type
    // d'erreur suffit au diagnostic.
    s = s.replaceAll(
      RegExp(
        r'\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b',
        caseSensitive: false,
      ),
      '[uuid]',
    );
    return s;
  }

  /// La signature qui sert à dédupliquer : le type de l'erreur plus la
  /// première ligne de pile applicative. Deux occurrences du même bug au même
  /// endroit partagent une signature, même si le message varie (un index, un
  /// identifiant).
  @visibleForTesting
  static String signature(Object error, StackTrace? stack) {
    final type = error.runtimeType.toString();
    final frame = _firstAppFrame(stack);
    return frame.isEmpty ? type : '$type@$frame';
  }

  static String _firstAppFrame(StackTrace? stack) {
    if (stack == null) return '';
    for (final line in stack.toString().split('\n')) {
      // On cherche la première ligne qui parle de NOTRE code, pas du
      // framework : c'est elle qui situe le bug.
      if (line.contains('package:livekit_translate/')) {
        final m = RegExp(r'package:livekit_translate/([\w/]+\.dart):(\d+)').firstMatch(line);
        if (m != null) return '${m.group(1)}:${m.group(2)}';
      }
    }
    return '';
  }

  static String _trimStack(StackTrace? stack) {
    if (stack == null) return '';
    final lines = stack
        .toString()
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .take(stackLines)
        .toList(growable: false);
    final out = redact(lines.join(' | '));
    return out.length > maxStackChars ? out.substring(0, maxStackChars) : out;
  }

  /// Rapporte une erreur. Ne lève jamais : un gestionnaire d'erreurs qui
  /// échoue est pire que pas de gestionnaire.
  static void report(
    Object error,
    StackTrace? stack, {
    required String source,
    bool fatal = false,
    String? context,
  }) {
    try {
      final sig = signature(error, stack);
      final count = _seen[sig] ?? 0;
      if (count >= maxPerSignature) {
        _seen[sig] = count + 1;
        return;
      }
      if (count == 0 && _seen.length >= maxSignatures) {
        // Table pleine : on ne suit plus de nouvelles signatures, mais celles
        // déjà connues continuent d'être comptées.
        return;
      }
      _seen[sig] = count + 1;

      var message = redact(error.toString());
      if (message.length > maxMessageChars) {
        message = '${message.substring(0, maxMessageChars)}…';
      }

      Analytics.track('app_error', props: {
        'source': source,
        'type': error.runtimeType.toString(),
        'signature': sig,
        'message': message,
        'stack': _trimStack(stack),
        'occurrence': count + 1,
        'fatal': fatal,
        if (context != null && context.isNotEmpty) 'context': redact(context),
      });
    } catch (_) {
      // Rien à faire : on ne va pas rapporter l'échec du rapporteur.
    }
  }

  /// Branche les gestionnaires globaux. Idempotent en pratique (les poser deux
  /// fois écrase simplement le précédent).
  ///
  /// Conserve le comportement d'origine — `debugPrint` et
  /// `FlutterError.presentError` — et ajoute seulement la remontée : en debug,
  /// l'erreur reste visible exactement comme avant.
  static void install() {
    FlutterError.onError = (details) {
      debugPrint('FlutterError: ${details.exception}');
      report(
        details.exception,
        details.stack,
        source: 'flutter',
        context: details.library,
      );
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (e, s) {
      debugPrint('PlatformDispatcher error: $e');
      report(e, s, source: 'platform', fatal: true);
      return true;
    };
  }
}
