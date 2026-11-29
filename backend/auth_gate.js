'use strict';

/**
 * Identité de l'appelant pour les routes qui n'en vérifiaient aucune.
 *
 * Trois routes partaient sans contrôle d'identité :
 *
 *   * `POST /livekit/token` — délivre un jeton LiveKit `canSubscribe`. Le nom
 *     de salon n'est pas un secret : `CallLauncher.roomNameFor()` le dérive des
 *     deux `profiles.id`, que tout client reçoit déjà dans le fil Discover. Un
 *     tiers pouvait donc calculer le salon d'un appel en cours et s'y abonner.
 *   * `POST /api/notify` — envoie une notification qui s'affiche sous le nom et
 *     l'icône de Swayco, vers n'importe quel `recipientUid`.
 *   * `POST /translation/*` — dépense les clés DeepSeek / OpenAI / Grok.
 *
 * Toutes les versions déjà installées appellent ces routes **sans** jeton.
 * Exiger l'authentification d'un coup les casserait toutes. D'où le passage en
 * deux temps porté par ce module :
 *
 *   1. aujourd'hui — le jeton est vérifié quand il est présent, et son absence
 *      est journalisée (`[auth-gate]`) sans refuser la requête ;
 *   2. quand les clients sont à jour — on pose la variable d'environnement
 *      correspondante à `1` et l'absence de jeton devient un 401.
 *
 * Un jeton présent mais invalide est refusé **dans les deux cas** : il n'y a
 * aucune raison de tolérer une signature fausse.
 */

/** Le jeton brut de `Authorization: Bearer <jwt>`, ou '' s'il n'y en a pas. */
function bearerToken(req) {
  const raw = req && req.headers ? req.headers.authorization : '';
  const m = typeof raw === 'string' ? /^Bearer\s+(.+)$/i.exec(raw.trim()) : null;
  return m ? m[1].trim() : '';
}

/**
 * Le salon [roomName] désigne-t-il bien l'utilisateur [uid] ?
 *
 * `roomNameFor()` côté Flutter construit `call-<a>-<b>` où chaque moitié est
 * l'uuid sans tirets tronqué à 12 caractères, les deux triés. On refait le
 * calcul et on cherche la moitié de l'appelant parmi les segments.
 *
 * 12 hex = 48 bits. C'est assez pour qu'une collision soit hors de portée d'un
 * attaquant qui voudrait fabriquer un compte tombant sur la même moitié.
 */
function roomBindsToUid(roomName, uid) {
  if (typeof roomName !== 'string' || typeof uid !== 'string') return false;
  const short = uid.replace(/-/g, '').toLowerCase().slice(0, 12);
  if (short.length < 12) return false;
  return roomName.toLowerCase().split('-').includes(short);
}

/** `true` si la variable d'environnement vaut 1/true/yes/on. */
function flagOn(value) {
  return /^(1|true|yes|on)$/i.test(String(value || '').trim());
}

/**
 * Vérifie le jeton auprès de Supabase et rend l'uid, ou null.
 *
 * [sb] est le client service-role ; on l'injecte pour que les tests n'aient
 * besoin ni de réseau ni de clé.
 */
async function verifiedUid(req, sb) {
  const token = bearerToken(req);
  if (!token || !sb) return null;
  try {
    const { data, error } = await sb.auth.getUser(token);
    if (error || !data || !data.user) return null;
    return data.user.id || null;
  } catch (_) {
    return null;
  }
}

/**
 * Résout l'identité de l'appelant et dit s'il faut le laisser passer.
 *
 * Rend `{ uid, allowed, reason }` :
 *   * `uid`     — l'uid vérifié, ou null ;
 *   * `allowed` — faut-il traiter la requête ;
 *   * `reason`  — `'ok'`, `'anonymous'` (toléré, journalisé), `'bad_token'`
 *                 (jeton présent et invalide), `'unauthenticated'` (absent,
 *                 et la route l'exige désormais).
 *
 * Options : `sb` le client Supabase, `required` l'état du drapeau,
 * `secret`/`secretHeader` pour un appelant machine (console admin), `route`
 * pour la ligne de journal.
 */
async function resolveCaller(req, { sb, required = false, secret = '', secretHeader = 'x-broadcast-secret', route = '' } = {}) {
  // Appelant machine : la console admin agit au nom de l'équipe, pas d'un
  // utilisateur, donc elle n'a aucun JWT à présenter. Même modèle que
  // /api/notify-official.
  if (secret) {
    const given = req && typeof req.get === 'function'
      ? req.get(secretHeader)
      : (req && req.headers ? req.headers[secretHeader] : '');
    if (given && String(given) === String(secret)) {
      return { uid: null, allowed: true, reason: 'service' };
    }
  }

  const token = bearerToken(req);
  if (!token) {
    if (required) return { uid: null, allowed: false, reason: 'unauthenticated' };
    // Journalisé pour mesurer le parc restant avant de poser le drapeau.
    console.warn(`[auth-gate] ${route || 'route'}: appel sans jeton (toléré)`);
    return { uid: null, allowed: true, reason: 'anonymous' };
  }

  const uid = await verifiedUid(req, sb);
  if (!uid) {
    // Un jeton faux est refusé même en mode tolérant.
    console.warn(`[auth-gate] ${route || 'route'}: jeton invalide, refusé`);
    return { uid: null, allowed: false, reason: 'bad_token' };
  }
  return { uid, allowed: true, reason: 'ok' };
}

/**
 * Coupe un texte de notification à [max] caractères.
 *
 * Le titre et le corps viennent du client, et c'est voulu : les 12 langues de
 * l'app sont traduites côté client (`app_strings.dart`), le serveur ne saurait
 * pas les reconstruire. On borne donc la longueur au lieu du contenu, pour
 * qu'un corps de 50 ko ne serve pas de véhicule à un pavé de hameçonnage.
 */
function clampNotifyText(value, max) {
  if (typeof value !== 'string') return value;
  const s = value.trim();
  return s.length > max ? s.slice(0, max) : s;
}

/**
 * [senderUid] a-t-il le droit de notifier [recipientUid] ?
 *
 * Le seul interdit véritable est le blocage : écrire à un inconnu est au
 * contraire le cœur du produit (like, demande d'ami, premier message), donc
 * restreindre les destinataires casserait Swayco. En revanche une personne
 * bloquée ne doit pas retrouver sa victime en passant directement par l'API,
 * en contournant l'écran qui l'en empêche.
 *
 * Rend `{ allowed, reason }`. En cas de panne de lecture, on autorise : une
 * indisponibilité de la base ne doit pas supprimer les notifications
 * légitimes (la notification est de toute façon « best effort » côté app).
 */
async function notifyAllowed({ sb, senderUid, recipientUid }) {
  if (!senderUid) return { allowed: true, reason: 'no_sender' };
  if (!recipientUid) return { allowed: false, reason: 'missing_recipient' };
  if (senderUid === recipientUid) return { allowed: true, reason: 'self' };
  if (!sb) return { allowed: true, reason: 'no_db' };
  try {
    const { data, error } = await sb
      .from('blocked_users')
      .select('blocker')
      .eq('blocker', recipientUid)
      .eq('blocked', senderUid)
      .limit(1);
    if (error) return { allowed: true, reason: 'db_error' };
    if (Array.isArray(data) && data.length > 0) {
      return { allowed: false, reason: 'blocked_by_recipient' };
    }
    return { allowed: true, reason: 'ok' };
  } catch (_) {
    return { allowed: true, reason: 'db_error' };
  }
}

/**
 * Plafond par expéditeur, en mémoire.
 *
 * Les rate-limits existants sont par IP : ils n'arrêtent pas un compte qui
 * change d'adresse, et pénalisent au contraire un foyer où deux personnes
 * partagent le wifi. Compter par uid vérifié borne ce qu'un compte peut
 * envoyer, indépendamment du réseau.
 *
 * En mémoire, donc par instance : c'est un garde-fou contre l'abus de masse,
 * pas un quota comptable. Remis à zéro à chaque redéploiement, ce qui est
 * acceptable pour cet usage.
 */
function createSenderLimiter({ windowMs = 60000, max = 30 } = {}) {
  const hits = new Map();
  return function take(uid, now = Date.now()) {
    if (!uid) return { allowed: true, remaining: max };
    const slot = hits.get(uid);
    if (!slot || now >= slot.reset) {
      hits.set(uid, { count: 1, reset: now + windowMs });
      return { allowed: true, remaining: max - 1 };
    }
    if (slot.count >= max) {
      return { allowed: false, remaining: 0, retryAfter: Math.ceil((slot.reset - now) / 1000) };
    }
    slot.count += 1;
    // Purge opportuniste : sans elle la Map grossit indéfiniment avec les uid
    // vus une seule fois.
    if (hits.size > 10000) {
      for (const [k, v] of hits) if (now >= v.reset) hits.delete(k);
    }
    return { allowed: true, remaining: max - slot.count };
  };
}

module.exports = {
  bearerToken,
  roomBindsToUid,
  flagOn,
  verifiedUid,
  resolveCaller,
  clampNotifyText,
  notifyAllowed,
  createSenderLimiter,
};
