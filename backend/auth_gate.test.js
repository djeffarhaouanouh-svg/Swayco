'use strict';

const test = require('node:test');
const assert = require('node:assert');

const {
  bearerToken,
  roomBindsToUid,
  flagOn,
  verifiedUid,
  resolveCaller,
  clampNotifyText,
  notifyAllowed,
  createSenderLimiter,
} = require('./auth_gate');

/** Requête minimale : les en-têtes, plus le `get()` d'Express. */
function req(headers = {}) {
  const lower = {};
  for (const [k, v] of Object.entries(headers)) lower[k.toLowerCase()] = v;
  return { headers: lower, get: (k) => lower[String(k).toLowerCase()] };
}

/** Faux client Supabase : [token] => uid, tout le reste est invalide. */
function fakeSb(map) {
  return {
    auth: {
      async getUser(token) {
        const uid = map[token];
        if (!uid) return { data: null, error: { message: 'invalid' } };
        return { data: { user: { id: uid } }, error: null };
      },
    },
  };
}

// ── bearerToken ────────────────────────────────────────────────────────────

test('bearerToken lit le jeton, quelle que soit la casse du schéma', () => {
  assert.equal(bearerToken(req({ Authorization: 'Bearer abc' })), 'abc');
  assert.equal(bearerToken(req({ Authorization: 'bearer abc' })), 'abc');
  assert.equal(bearerToken(req({ Authorization: '  Bearer   abc  ' })), 'abc');
});

test('bearerToken rend une chaîne vide quand il n\'y a rien d\'exploitable', () => {
  assert.equal(bearerToken(req()), '');
  assert.equal(bearerToken(req({ Authorization: 'Basic abc' })), '');
  assert.equal(bearerToken(req({ Authorization: 'Bearer' })), '');
  assert.equal(bearerToken({}), '');
});

// ── roomBindsToUid ─────────────────────────────────────────────────────────
//
// C'est le contrôle qui ferme l'écoute d'appel : le salon est public, donc
// seule l'appartenance de l'appelant au salon fait barrage.

const UID_A = '2b7f1c3d-9e4a-4f61-8c22-aa11bb22cc33'; // -> 2b7f1c3d9e4a
const UID_B = '7d6e5f4c-3b2a-4190-8877-665544332211'; // -> 7d6e5f4c3b2a
const ROOM_AB = 'call-2b7f1c3d9e4a-7d6e5f4c3b2a';

test('roomBindsToUid accepte les deux personnes nommées dans le salon', () => {
  assert.equal(roomBindsToUid(ROOM_AB, UID_A), true);
  assert.equal(roomBindsToUid(ROOM_AB, UID_B), true);
});

test('roomBindsToUid refuse un tiers — le scénario d\'écoute', () => {
  const intruder = 'ffffffff-ffff-4fff-8fff-ffffffffffff';
  assert.equal(roomBindsToUid(ROOM_AB, intruder), false);
});

test('roomBindsToUid ne se laisse pas avoir par un préfixe d\'uid', () => {
  // Même début que A sur 11 caractères, 12e différent : doit être refusé.
  const almost = '2b7f1c3d-9e4b-4f61-8c22-aa11bb22cc33';
  assert.equal(roomBindsToUid(ROOM_AB, almost), false);
});

test('roomBindsToUid est insensible à la casse des deux côtés', () => {
  assert.equal(roomBindsToUid(ROOM_AB.toUpperCase(), UID_A.toUpperCase()), true);
});

test('roomBindsToUid refuse une entrée trop courte ou absente', () => {
  assert.equal(roomBindsToUid(ROOM_AB, 'abc'), false);
  assert.equal(roomBindsToUid(ROOM_AB, ''), false);
  assert.equal(roomBindsToUid('', UID_A), false);
  assert.equal(roomBindsToUid(null, UID_A), false);
  assert.equal(roomBindsToUid(ROOM_AB, null), false);
});

test('roomBindsToUid n\'accepte pas une moitié collée au reste du nom', () => {
  // La moitié doit être un segment entier, pas une sous-chaîne.
  assert.equal(roomBindsToUid('call-x2b7f1c3d9e4a-7d6e5f4c3b2a', UID_A), false);
});

// ── flagOn ─────────────────────────────────────────────────────────────────

test('flagOn ne s\'active que sur une valeur explicitement vraie', () => {
  for (const v of ['1', 'true', 'TRUE', 'yes', 'on', ' 1 ']) {
    assert.equal(flagOn(v), true, `${v} devrait activer`);
  }
  for (const v of ['0', 'false', 'no', 'off', '', undefined, null, 'maybe']) {
    assert.equal(flagOn(v), false, `${JSON.stringify(v)} ne devrait pas activer`);
  }
});

// ── verifiedUid ────────────────────────────────────────────────────────────

test('verifiedUid rend l\'uid pour un jeton valide', async () => {
  const sb = fakeSb({ good: UID_A });
  assert.equal(await verifiedUid(req({ Authorization: 'Bearer good' }), sb), UID_A);
});

test('verifiedUid rend null sans jeton, sans client, ou sur jeton inconnu', async () => {
  const sb = fakeSb({ good: UID_A });
  assert.equal(await verifiedUid(req(), sb), null);
  assert.equal(await verifiedUid(req({ Authorization: 'Bearer good' }), null), null);
  assert.equal(await verifiedUid(req({ Authorization: 'Bearer bad' }), sb), null);
});

test('verifiedUid ne laisse pas remonter une panne de Supabase', async () => {
  const boom = { auth: { async getUser() { throw new Error('réseau'); } } };
  assert.equal(await verifiedUid(req({ Authorization: 'Bearer x' }), boom), null);
});

// ── resolveCaller : le passage en deux temps ───────────────────────────────

test('mode tolérant : un appel sans jeton passe, et reste anonyme', async () => {
  const out = await resolveCaller(req(), { sb: fakeSb({}), required: false });
  assert.equal(out.allowed, true);
  assert.equal(out.reason, 'anonymous');
  assert.equal(out.uid, null);
});

test('mode strict : un appel sans jeton est refusé', async () => {
  const out = await resolveCaller(req(), { sb: fakeSb({}), required: true });
  assert.equal(out.allowed, false);
  assert.equal(out.reason, 'unauthenticated');
});

test('un jeton valide donne l\'uid, dans les deux modes', async () => {
  const sb = fakeSb({ good: UID_A });
  for (const required of [false, true]) {
    const out = await resolveCaller(req({ Authorization: 'Bearer good' }), { sb, required });
    assert.equal(out.allowed, true);
    assert.equal(out.reason, 'ok');
    assert.equal(out.uid, UID_A);
  }
});

test('un jeton INVALIDE est refusé même en mode tolérant', async () => {
  // Le point important : tolérer l'absence de jeton ne veut pas dire tolérer
  // une signature fausse.
  const out = await resolveCaller(req({ Authorization: 'Bearer forged' }), {
    sb: fakeSb({ good: UID_A }),
    required: false,
  });
  assert.equal(out.allowed, false);
  assert.equal(out.reason, 'bad_token');
  assert.equal(out.uid, null);
});

test('le secret machine passe sans JWT, et seulement s\'il est exact', async () => {
  const opts = { sb: fakeSb({}), required: true, secret: 's3cr3t' };
  const ok = await resolveCaller(req({ 'x-broadcast-secret': 's3cr3t' }), opts);
  assert.equal(ok.allowed, true);
  assert.equal(ok.reason, 'service');

  const wrong = await resolveCaller(req({ 'x-broadcast-secret': 'nope' }), opts);
  assert.equal(wrong.allowed, false);
  assert.equal(wrong.reason, 'unauthenticated');
});

test('un secret non configuré n\'ouvre pas la porte à un en-tête vide', async () => {
  // Si BROADCAST_SECRET est absent côté serveur, présenter un en-tête vide ne
  // doit pas valoir laissez-passer.
  const out = await resolveCaller(req({ 'x-broadcast-secret': '' }), {
    sb: fakeSb({}),
    required: true,
    secret: '',
  });
  assert.equal(out.allowed, false);
});

// ── clampNotifyText ────────────────────────────────────────────────────────

test('clampNotifyText borne la longueur et rogne les bords', () => {
  assert.equal(clampNotifyText('  salut  ', 120), 'salut');
  assert.equal(clampNotifyText('x'.repeat(500), 120).length, 120);
});

test('clampNotifyText laisse passer ce qui n\'est pas du texte', () => {
  // body/type peuvent être absents : ne pas les transformer en chaîne.
  assert.equal(clampNotifyText(undefined, 10), undefined);
  assert.equal(clampNotifyText(null, 10), null);
});

// ── notifyAllowed : le blocage tient aussi sur l'API ───────────────────────

/** Faux client : blocked_users contient (blocker, blocked). */
function fakeBlocks(pairs) {
  return {
    from(table) {
      assert.equal(table, 'blocked_users');
      const f = { blocker: null, blocked: null };
      const api = {
        select: () => api,
        eq(col, val) {
          f[col] = val;
          return api;
        },
        limit() {
          const hit = pairs.some(
            ([blocker, blocked]) => blocker === f.blocker && blocked === f.blocked,
          );
          return Promise.resolve({ data: hit ? [{ blocker: f.blocker }] : [], error: null });
        },
      };
      return api;
    },
  };
}

test('notifyAllowed refuse l\'expéditeur bloqué par le destinataire', async () => {
  const sb = fakeBlocks([[UID_B, UID_A]]); // B a bloqué A
  const out = await notifyAllowed({ sb, senderUid: UID_A, recipientUid: UID_B });
  assert.equal(out.allowed, false);
  assert.equal(out.reason, 'blocked_by_recipient');
});

test('notifyAllowed laisse passer un inconnu non bloqué — c\'est le produit', async () => {
  // Like, demande d'ami, premier message : écrire à un inconnu est légitime.
  const sb = fakeBlocks([]);
  const out = await notifyAllowed({ sb, senderUid: UID_A, recipientUid: UID_B });
  assert.equal(out.allowed, true);
});

test('notifyAllowed n\'est pas symétrique : A ayant bloqué B peut encore notifier B', async () => {
  // Seul le blocage DU destinataire fait barrage. L'inverse serait un moyen de
  // se couper soi-même des notifications qu'on envoie.
  const sb = fakeBlocks([[UID_A, UID_B]]); // A a bloqué B
  const out = await notifyAllowed({ sb, senderUid: UID_A, recipientUid: UID_B });
  assert.equal(out.allowed, true);
});

test('notifyAllowed autorise quand la base est indisponible', async () => {
  // Une panne de lecture ne doit pas supprimer les notifications légitimes.
  const boom = { from() { throw new Error('réseau'); } };
  const out = await notifyAllowed({ sb: boom, senderUid: UID_A, recipientUid: UID_B });
  assert.equal(out.allowed, true);
  assert.equal(out.reason, 'db_error');
});

test('notifyAllowed exige un destinataire quand il y a un expéditeur', async () => {
  const out = await notifyAllowed({ sb: fakeBlocks([]), senderUid: UID_A, recipientUid: '' });
  assert.equal(out.allowed, false);
  assert.equal(out.reason, 'missing_recipient');
});

test('notifyAllowed ne bloque pas l\'appelant machine (sans uid)', async () => {
  // La console admin n'a pas d'uid : elle notifie au nom de l'équipe.
  const out = await notifyAllowed({ sb: fakeBlocks([[UID_B, UID_A]]), senderUid: null, recipientUid: UID_B });
  assert.equal(out.allowed, true);
});

// ── createSenderLimiter ────────────────────────────────────────────────────

test('le plafond par expéditeur laisse passer max puis refuse', () => {
  const take = createSenderLimiter({ windowMs: 60000, max: 3 });
  const t = 1_000_000;
  assert.equal(take(UID_A, t).allowed, true);
  assert.equal(take(UID_A, t).allowed, true);
  assert.equal(take(UID_A, t).allowed, true);
  const over = take(UID_A, t);
  assert.equal(over.allowed, false);
  assert.ok(over.retryAfter > 0, 'doit indiquer quand réessayer');
});

test('le plafond est par compte, pas global', () => {
  const take = createSenderLimiter({ windowMs: 60000, max: 1 });
  const t = 1_000_000;
  assert.equal(take(UID_A, t).allowed, true);
  assert.equal(take(UID_A, t).allowed, false);
  // B ne doit pas payer pour A.
  assert.equal(take(UID_B, t).allowed, true);
});

test('le plafond se rouvre à la fenêtre suivante', () => {
  const take = createSenderLimiter({ windowMs: 60000, max: 1 });
  const t = 1_000_000;
  assert.equal(take(UID_A, t).allowed, true);
  assert.equal(take(UID_A, t + 59_999).allowed, false);
  assert.equal(take(UID_A, t + 60_000).allowed, true);
});

test('sans uid le plafond ne s\'applique pas', () => {
  const take = createSenderLimiter({ windowMs: 60000, max: 1 });
  assert.equal(take(null).allowed, true);
  assert.equal(take(null).allowed, true);
});
