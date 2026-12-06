'use strict';

/**
 * Règles de la route /translation/fix qui ne dépendent pas du modèle.
 *
 * Relevé en production le 2026-12-06, sur du français parlé :
 *   « OK » / « ok » / « Ok top »  → le modèle répond « incompréhensible » : la
 *                                    phrase est SUPPRIMÉE, rien n'est traduit ni
 *                                    prononcé. Le mot n'est pas du français, et le
 *                                    prompt demande de remplacer « tout mot qui ne
 *                                    colle pas » par un homophone.
 *   « je savais pas »             → « je ne savais pas » : le français parlé était
 *                                    « corrigé » en français écrit.
 */

// « OK » seul, sous toutes ses formes courantes : ok, OK, Okay, okey, oké, okk,
// o.k., avec ou sans ponctuation. Rien d'autre : « ok top » passe par le modèle,
// qui a désormais la consigne de ne pas le refuser (voir [FR_HINT]).
const BARE_OK = /^\s*(?:o\.?k\.?|okay|okey|oké|okk+|ok+a+y+)\s*[!.?…,;:]*\s*$/i;

/** Vrai si [text] n'est qu'un « OK ». */
function isBareOk(text) {
  return typeof text === 'string' && BARE_OK.test(text);
}

/** Consigne ajoutée au prompt de réparation pour le français. Courte exprès : chaque
 * jeton au-delà du préfixe mis en cache est facturé à chaque appel. */
const FR_HINT =
  '\nFrench: liaison slides the word boundary, so a real word lands where '
  + 'none fits ("ton loyer" -> "ton roi"). Re-cut the sounds, not the letters. '
  + 'Spoken French is not wrong: keep "je sais pas", slang and interjections '
  + '(ouais, bah, hein, mdr) and OK/okay/top/cool exactly as said; never refuse '
  + 'a short sentence because of such a word. Fix only what the recogniser misheard.';

module.exports = { isBareOk, FR_HINT };
