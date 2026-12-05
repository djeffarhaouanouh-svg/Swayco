import 'package:flutter/material.dart';

import '../services/analytics.dart';
import '../services/app_strings.dart';
import '../services/languages.dart';
import '../services/user_prefs.dart';
import 'language_check_dialog.dart';
import 'wheel_picker_sheet.dart';

/// La langue de la personne AVANT un appel : celle du compte ([account]), sinon
/// le dernier choix fait pour un appel. Aucune des deux : un pop-up l'explique,
/// puis une roue.
///
/// Elle peut renoncer : `null`, et rien ne doit partir. (Au décroché, c'est
/// l'écran d'appel qui demande, une fois dans l'appel.)
Future<String?> ensureCallLanguage(
  BuildContext context, {
  required String account,
}) async {
  if (account.trim().isNotEmpty) return account.trim();
  final saved = await UserPrefs.loadCallSpokenLang();
  if (saved.lang.isNotEmpty) return saved.lang;
  final suggested = await resolveSpokenLanguage(preselect: '');
  if (!context.mounted) return null;
  Analytics.track('lang_missing_shown');
  final go = await showSwaycoLanguageMissing(context: context);
  if (go != true || !context.mounted) return null;
  final langs = callLanguages;
  final start = langs.indexWhere((l) => l.code == suggested);
  final picked = await showWheelPicker(
    context: context,
    title: AppStrings.t('call_lang_missing_cta'),
    emoji: '🗣️',
    labels: [for (final l in langs) '${l.flag}  ${l.label}'],
    initialIndex: start < 0 ? 0 : start,
  );
  if (picked == null) return null;
  final code = langs[picked].code;
  await UserPrefs.saveCallSpokenLang(code, dontAsk: saved.dontAsk);
  return code;
}

/// La langue parlée pour un appel qui PART (ou une invitation) : le pop-up
/// « Quelle langue vas-tu parler ? », présélectionné sur la langue du compte
/// ([account]). Pas de pop-up quand la personne a coché « Ne plus me
/// demander » (la langue mémorisée sert), ni quand elle vient de choisir sa
/// langue dans le warning orange (aucune langue définie).
///
/// `null` : elle renonce, rien ne doit partir.
Future<String?> chooseCallLanguage(
  BuildContext context, {
  required String account,
}) async {
  final before = await UserPrefs.loadCallSpokenLang();
  final hadLanguage =
      account.trim().isNotEmpty || before.lang.trim().isNotEmpty;
  if (!context.mounted) return null;
  final base = await ensureCallLanguage(context, account: account);
  if (base == null) return null;
  // Tout juste choisie dans le warning : on ne redemande pas.
  if (!hadLanguage) return base;
  if (before.dontAsk) return resolveSpokenLanguage(preselect: base);
  if (!context.mounted) return null;
  final initial = catalogueCallLanguage(account).isNotEmpty
      ? catalogueCallLanguage(account)
      : await resolveSpokenLanguage(preselect: base);
  if (!context.mounted) return null;
  Analytics.track('call_lang_ask_shown', props: {'incoming': false});
  final choice = await showCallLanguageChoice(
    context: context,
    initial: initial,
  );
  if (choice == null) return null;
  await UserPrefs.saveCallSpokenLang(choice.lang, dontAsk: choice.dontAsk);
  Analytics.track('call_lang_ask_done', props: {
    'incoming': false,
    'changed': choice.lang != initial,
    'dont_ask': choice.dontAsk,
  });
  return choice.lang;
}

/// [code] ramené à une langue de la roue d'appel (`ja-JP` → `ja`, `pt` →
/// `pt-BR` / `pt-PT`), ou `''` si elle n'y est pas.
String catalogueCallLanguage(String code) {
  if (code.trim().isEmpty) return '';
  final wanted = callLanguageCode(code.trim());
  for (final c in [wanted, wanted.split(RegExp('[-_]')).first.toLowerCase()]) {
    if (callLanguages.any((l) => l.code == c)) return c;
  }
  return '';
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
