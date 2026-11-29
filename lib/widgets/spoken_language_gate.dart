import '../services/languages.dart';
import '../services/app_strings.dart';
import '../services/user_prefs.dart';

/// Quelle langue on va parler pendant l'appel — répondu SANS rien demander.
///
/// Il y avait ici un dialogue obligatoire avant chaque appel. Il n'a plus lieu
/// d'être : la langue se change désormais en pleine conversation, sur la
/// pastille scindée du dock (moitié gauche = ce que je parle), donc la faire
/// demander avant de décrocher ne faisait que retarder l'appel — et pendant ce
/// temps-là, l'autre attend.
///
/// La dernière langue réellement utilisée en appel d'abord : le dernier choix
/// est la déclaration d'intention la plus récente. Sinon la langue de
/// l'interface, qui suit le compte : [preselect] (la langue du compte) la donne
/// même avant que l'interface soit synchronisée ; si l'application n'a pas de
/// textes dans cette langue, c'est l'interface affichée qui compte.
///
/// Ce que ça pilote est inchangé : le tag est minté dans le token LiveKit (donc
/// l'app d'en face sait depuis quelle langue traduire) et il choisit le
/// recogniser embarqué.
Future<String> resolveSpokenLanguage({required String preselect}) async {
  final saved = await UserPrefs.loadCallSpokenLang();
  // `pt` nu → `pt-BR` ou `pt-PT` (la ligne de la roue) selon l'interface.
  final wanted = callLanguageCode(saved.lang.isNotEmpty
      ? saved.lang
      : (AppStrings.hasLanguage(preselect)
          ? preselect
          : AppStrings.currentBcp47.value));
  // Toujours une langue du catalogue : le reste de la chaîne (recogniser, voix)
  // n'en connaît pas d'autres.
  // « ja-JP » vaut « ja » : le compte peut porter la région.
  for (final code in [wanted, wanted.split(RegExp('[-_]')).first.toLowerCase()]) {
    if (callLanguages.any((l) => l.code == code)) return code;
  }
  return callLanguages.first.code;
}
