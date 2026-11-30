#!/usr/bin/env node
/**
 * Diagnostic en LECTURE SEULE pour « l'appel refuse alors qu'on s'est déjà
 * parlé » (signalé le 2026-11-30, iOS).
 *
 * N'écrit RIEN. Ne corrige RIEN. Ne fait que montrer ce qui existe
 * réellement en base pour deux comptes donnés, pour établir la vraie cause
 * avant d'envisager quoi que ce soit — la première hypothèse (ancien
 * identifiant par-installation avant la bascule vers Supabase Auth) n'est PAS
 * confirmée : le commentaire du code source ne garantit pas que ce chemin a
 * servi en production.
 *
 * ── Ce qu'il vérifie ─────────────────────────────────────────────────────
 *
 * CallLauncher.roomNameFor / le gate d'appel utilisent :
 *   conversation_id = 'dm-' + [idA, idB].sort().join('-')
 * (lib/services/call_launcher.dart, lib/services/chat_api.dart).
 *
 * Pour les deux comptes donnés, ce script :
 *   1. calcule le conversation_id que l'app calculerait AUJOURD'HUI ;
 *   2. cherche tous les messages où (sender, recipient) = (A, B) ou (B, A),
 *      SANS filtrer par conversation_id, et liste les conversation_id
 *      réellement trouvés ;
 *   3. compare : les messages existent-ils sous le conversation_id calculé,
 *      sous un autre, ou pas du tout ?
 *
 * Trois verdicts possibles, selon ce qui sort :
 *   - Des messages existent SOUS LE conversation_id calculé → le gate
 *     d'appel a un autre bug, pas un souci d'identifiant.
 *   - Des messages existent entre ces deux comptes mais SOUS UN AUTRE
 *     conversation_id → confirme un changement de format historique (la
 *     piste d'hier), et là seulement une vraie migration a du sens.
 *   - Aucun message entre ces deux comptes, sous aucun conversation_id →
 *     l'échange précédent n'était probablement qu'un appel, jamais un
 *     message texte — pas un bug, le gate fait ce qu'il doit.
 *
 * ── Usage ────────────────────────────────────────────────────────────────
 *
 *   $env:SUPABASE_URL = "https://xxxx.supabase.co"
 *   $env:SUPABASE_SERVICE_ROLE_KEY = "<Settings -> API -> service_role>"
 *   node scripts/diagnose_call_gate.mjs <handle-ou-id-A> <handle-ou-id-B>
 *
 * Accepte un handle (ex. lenny-b7f044) ou un uuid directement pour chaque
 * compte — résolu automatiquement.
 */

const url = (process.env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
const key = (process.env.SUPABASE_SERVICE_ROLE_KEY || '').trim();

function die(message) {
  console.error(`\n  ✗ ${message}\n`);
  process.exit(1);
}

if (!url) die('SUPABASE_URL manquante.');
if (!key) die('SUPABASE_SERVICE_ROLE_KEY manquante (Settings → API → service_role).');
if (key.startsWith('sb_publishable_') || key.includes('anon')) {
  die('Cette clé ressemble à la clé PUBLIABLE, pas à la clé service role. '
    + 'Avec elle le RLS bloque tout : le diagnostic serait silencieusement vide.');
}

const [rawA, rawB] = process.argv.slice(2);
if (!rawA || !rawB) {
  die('Usage: node scripts/diagnose_call_gate.mjs <handle-ou-id-A> <handle-ou-id-B>');
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function sb(path) {
  const res = await fetch(`${url}/rest/v1/${path}`, {
    headers: { apikey: key, Authorization: `Bearer ${key}` },
  });
  if (!res.ok) {
    throw new Error(`${path} → HTTP ${res.status} ${(await res.text()).slice(0, 300)}`);
  }
  return res.json();
}

/** Résout un handle OU un uuid déjà donné vers { id, handle, display_name }. */
async function resolveAccount(raw) {
  if (UUID_RE.test(raw)) {
    const rows = await sb(`profiles?id=eq.${raw}&select=id,handle,display_name`);
    if (rows.length === 0) throw new Error(`aucun profil pour l'id ${raw}`);
    return rows[0];
  }
  const rows = await sb(`profiles?handle=eq.${encodeURIComponent(raw)}&select=id,handle,display_name`);
  if (rows.length === 0) throw new Error(`aucun profil pour le handle "${raw}"`);
  if (rows.length > 1) throw new Error(`plusieurs profils pour le handle "${raw}" (ne devrait pas arriver)`);
  return rows[0];
}

function describe(acc) {
  return `${acc.display_name || '(sans nom)'} — handle=${acc.handle} — id=${acc.id}`;
}

async function main() {
  console.log('\n  Résolution des comptes…');
  const a = await resolveAccount(rawA);
  const b = await resolveAccount(rawB);
  console.log(`  A : ${describe(a)}`);
  console.log(`  B : ${describe(b)}`);

  const computedConvId = `dm-${[a.id, b.id].sort().join('-')}`;
  console.log(`\n  conversation_id calculé par l'app AUJOURD'HUI : ${computedConvId}`);

  console.log('\n  Recherche de TOUS les messages entre ces deux comptes, sans filtrer par conversation_id…');
  const orFilter = `and(sender.eq.${a.id},recipient.eq.${b.id}),and(sender.eq.${b.id},recipient.eq.${a.id})`;
  const rows = await sb(
    `messages?or=(${orFilter})&select=id,conversation_id,sender,recipient,created_at,body`
      + `&order=created_at.asc`,
  );

  if (rows.length === 0) {
    console.log('\n  ── VERDICT ──────────────────────────────────────────────');
    console.log('  Aucun message trouvé entre ces deux comptes, sous aucun');
    console.log('  conversation_id. Leur précédent échange n\'était très');
    console.log('  probablement qu\'un APPEL, jamais un message texte reçu.');
    console.log('  Dans ce cas le gate d\'appel fait exactement ce qu\'il doit :');
    console.log('  ce n\'est pas un bug.\n');
    return;
  }

  const convIds = [...new Set(rows.map((r) => r.conversation_id))];
  console.log(`\n  ${rows.length} message(s) trouvé(s), sous ${convIds.length} conversation_id distinct(s) :`);
  for (const cid of convIds) {
    const count = rows.filter((r) => r.conversation_id === cid).length;
    const matches = cid === computedConvId ? '  ← CELUI CALCULÉ AUJOURD\'HUI' : '  ← DIFFÉRENT de celui calculé';
    console.log(`    ${cid}  (${count} message(s))${matches}`);
  }

  console.log('\n  Premier et dernier message trouvés :');
  const first = rows[0];
  const last = rows[rows.length - 1];
  for (const r of [first, last]) {
    const from = r.sender === a.id ? 'A' : 'B';
    const preview = (r.body || '').slice(0, 60);
    console.log(`    ${r.created_at}  [${from}→]  conv=${r.conversation_id}  "${preview}"`);
  }

  console.log('\n  ── VERDICT ──────────────────────────────────────────────');
  if (convIds.includes(computedConvId)) {
    console.log('  Des messages EXISTENT sous le conversation_id que l\'app');
    console.log('  calcule aujourd\'hui. Le gate d\'appel (ChatApi.hasMessage)');
    console.log('  devrait donc les trouver — si l\'appel est quand même');
    console.log('  refusé, le bug est ailleurs que dans l\'identifiant :');
    console.log('  vérifier le filtre `from:` (sender) exact, ou le RLS côté');
    console.log('  `authenticated` sur SELECT messages en conditions réelles.');
  } else {
    console.log('  Des messages existent bien entre ces deux comptes, mais');
    console.log('  SOUS UN AUTRE conversation_id que celui calculé');
    console.log('  aujourd\'hui. C\'est la confirmation d\'un changement de');
    console.log('  format historique — et SEULEMENT dans ce cas une vraie');
    console.log('  migration de données a du sens. Lequel des deux formats');
    console.log('  est l\'ancien reste à déterminer en regardant la date du');
    console.log('  premier message listé ci-dessus.');
  }
  console.log('');
}

main().catch((e) => die(e.stack || e.message));
