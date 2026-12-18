/// Wire tokens whose spelling predates the Swayco naming.
///
/// The peer on the other end of a call may be running an app build from the
/// stores, and those builds read the legacy key off the LiveKit data channel.
/// We therefore publish both spellings and accept either on receipt. Once
/// builds up to 6.1.6 have aged out, delete [kLegacyLocalTtsFlag] and the two
/// call sites that emit it.
library;

/// Set on a caption packet when the payload carries no audio and the receiver
/// must synthesise speech itself.
const String kLocalTtsFlag = 'localTts';

/// Pre-rename spelling of [kLocalTtsFlag]. Emit-only compatibility.
const String kLegacyLocalTtsFlag = 'kokoro';

/// The language the sentence was SPOKEN in (`lang` is the one it is sent in).
/// Absent from builds older than 2026-12-18.
const String kSpokenLangKey = 'src';

/// Vrai quand la phrase a été dite dans la langue où on l'écoute : il n'y a
/// rien à traduire, la voix de synthèse ne ferait que répéter ce qu'on vient
/// d'entendre (décidé le 2026-12-18). Langue inconnue (ancienne version en
/// face) : faux, on lit comme avant. `pt-BR` et `pt-PT` sont la même langue.
bool spokenInListenedLanguage(Object? spoken, Object? listened) {
  String base(Object? v) =>
      (v?.toString() ?? '').trim().toLowerCase().split(RegExp('[-_]')).first;
  final s = base(spoken);
  return s.isNotEmpty && s == base(listened);
}
