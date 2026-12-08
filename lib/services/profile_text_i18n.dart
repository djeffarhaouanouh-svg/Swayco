import 'app_strings.dart';
import 'translation_api.dart';

/// In-memory cache of translated free-text profile fields (bio today).
/// Key: `profileId|field|toLang` → translated string.
final Map<String, String> _kProfileTextCache = {};

/// In-flight requests so two widgets asking for the same bio don't double-hit
/// the API.
final Map<String, Future<String>> _kProfileTextInflight = {};

String _cacheKey(String profileId, String field, String to) =>
    '$profileId|$field|$to';

/// Les textes revenus inchangés (déjà dans la bonne langue, ou échec) : on les
/// montre tout de suite la fois suivante, sans cesser de réessayer.
final Set<String> _kProfileTextUnchanged = {};

/// Ce qu'on peut afficher sans attendre, ou null si la traduction manque.
String? peekProfileText({
  required String text,
  required String profileId,
  required String field,
  String fromLang = '',
}) {
  final trimmed = text.trim();
  final to = AppStrings.currentBcp47.value;
  final from = fromLang.trim().toLowerCase().split('-').first;
  if (trimmed.isEmpty || (from.isNotEmpty && from == to)) return text;
  final key = '${_cacheKey(profileId, field, to)}|$trimmed';
  return _kProfileTextCache[key] ??
      (_kProfileTextUnchanged.contains(key) ? text : null);
}

/// Pour les tests : une traduction déjà en cache, sans réseau.
void debugSeedProfileText({
  required String text,
  required String profileId,
  required String field,
  required String translated,
}) {
  final to = AppStrings.currentBcp47.value;
  _kProfileTextCache['${_cacheKey(profileId, field, to)}|${text.trim()}'] =
      translated;
}

/// Translate a free-text profile field into the viewer's UI language.
///
/// Skips the network when [fromLang] matches the viewer, when [text] is empty,
/// or when a cached result already exists. On any failure the original [text]
/// is returned (same contract as chat auto-translate).
Future<String> translateProfileText({
  required String text,
  required String profileId,
  required String field,
  String fromLang = '',
}) async {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return text;

  final to = AppStrings.currentBcp47.value;
  final from = fromLang.trim().toLowerCase().split('-').first;
  if (from.isNotEmpty && from == to) return text;

  // Le texte fait partie de la clé : une bio modifiée se retraduit.
  final key = '${_cacheKey(profileId, field, to)}|$trimmed';
  final cached = _kProfileTextCache[key];
  if (cached != null) return cached;

  final inflight = _kProfileTextInflight[key];
  if (inflight != null) return inflight;

  final future = () async {
    final translated = await fetchTextTranslation(
      text: trimmed,
      to: to,
      from: from.isEmpty ? null : from,
    );
    // Texte rendu tel quel = souvent un échec : ne pas le figer pour la session.
    if (translated != trimmed) {
      _kProfileTextCache[key] = translated;
    } else {
      _kProfileTextUnchanged.add(key);
    }
    return translated;
  }();

  _kProfileTextInflight[key] = future;
  try {
    return await future;
  } finally {
    _kProfileTextInflight.remove(key);
  }
}
