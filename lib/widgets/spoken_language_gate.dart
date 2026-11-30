import 'package:flutter/material.dart';

import '../services/analytics.dart';
import '../services/app_strings.dart';
import '../services/languages.dart';
import '../services/user_prefs.dart';
import 'swayco_popups_extra.dart';
import 'wheel_picker_sheet.dart';

/// La langue de la personne AVANT un appel : celle du compte ([account]), sinon
/// le dernier choix fait pour un appel. Aucune des deux : un pop-up l'explique,
/// puis une roue.
///
/// L'appelant ([required] faux) peut renoncer : `null`, et rien ne doit partir.
/// Celui qui vient de décrocher ([required] vrai) n'a pas d'« Annuler » et
/// repart toujours avec une langue (celle que la roue proposait, au pire).
Future<String?> ensureCallLanguage(
  BuildContext context, {
  required String account,
  bool required = false,
}) async {
  if (account.trim().isNotEmpty) return account.trim();
  final saved = await UserPrefs.loadCallSpokenLang();
  if (saved.lang.isNotEmpty) return saved.lang;
  final suggested = await resolveSpokenLanguage(preselect: '');
  if (!context.mounted) return required ? suggested : null;
  Analytics.track('lang_missing_shown');
  final go = await showSwaycoNotice(
    context: context,
    icon: Icons.translate_rounded,
    message: AppStrings.t('call_lang_missing'),
    buttonLabel: AppStrings.t('call_lang_missing_cta'),
    secondaryLabel: required ? null : AppStrings.t('cancel'),
  );
  if (!required && go != true) return null;
  if (!context.mounted) return required ? suggested : null;
  final langs = callLanguages;
  final start = langs.indexWhere((l) => l.code == suggested);
  final picked = await showWheelPicker(
    context: context,
    title: AppStrings.t('call_lang_missing_cta'),
    emoji: '🗣️',
    labels: [for (final l in langs) '${l.flag}  ${l.label}'],
    initialIndex: start < 0 ? 0 : start,
  );
  if (picked == null && !required) return null;
  final code = picked == null ? suggested : langs[picked].code;
  await UserPrefs.saveCallSpokenLang(code, dontAsk: saved.dontAsk);
  return code;
}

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
