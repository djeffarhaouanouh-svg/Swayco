'use strict';

// Il y a TOUJOURS des comptes IA en ligne.
//
// Pourquoi : la bulle « En ligne » de Discover montre des visages d'IA et son
// filtre ne garde que les personnes en ligne. « Personne en ligne » est un état
// qui ne doit jamais arriver (décidé par Djeffar, 2026-12-17) — pour AUCUN pays
// ni genre choisi dans la rangée.
//
// Ce qui existait ne suffisait pas : le job pg_cron (migration 0112) met ~1 %
// des IA « vues à l'instant » toutes les 5 minutes, TOUTES EN MÊME TEMPS. La
// fenêtre « en ligne » est de 3 minutes : elles étaient donc en ligne 3 minutes,
// puis plus personne pendant 2 minutes, et ainsi de suite.
//
// Ici, chaque minute, on rafraîchit `last_seen` d'un petit groupe d'IA qui
// change doucement : chacune reste ~15 minutes (6 % de chances de partir à
// chaque minute), et on complète pour qu'il y en ait au moins MIN_PER_CELL par
// pays ET par genre (une « case » = un pays × un genre), puis jusqu'à TARGET en
// tout. Choisir un pays dans la rangée, ou un genre avec lui, trouve donc
// toujours des visages et des cartes en ligne. Les pays qui n'ont pas d'IA d'un
// genre (le Japon n'a que des femmes) n'ont évidemment personne de ce genre.
//
// Rien d'autre n'est touché : seule la colonne `last_seen` des comptes
// `is_ai = true`, comme le fait déjà le job pg_cron et chaque réponse d'IA.

const TICK_MS = Number(process.env.AI_PRESENCE_EVERY_MS || 60 * 1000);
// « En ligne » côté app = 180 s (PresenceService.onlineWindow). On rafraîchit
// chaque minute : ceux vus depuis moins de 150 s sont donc ceux du groupe actuel.
const CURRENT_WINDOW_MS = 150 * 1000;
const MIN_PER_CELL = Number(process.env.AI_PRESENCE_MIN_PER_CELL || 3);
const TARGET = Number(process.env.AI_PRESENCE_TARGET || 60);
const LEAVE_PROBABILITY = Number(process.env.AI_PRESENCE_LEAVE || 0.06);
const ROSTER_REFRESH_MS = 30 * 60 * 1000;
const CHUNK = 100;

/** La « case » d'un compte : son pays et son genre (m, f, ou x). */
function cellOf(a) {
  const country = String(a.country || '').trim().toLowerCase();
  const gender = a.gender === 'm' || a.gender === 'f' ? a.gender : 'x';
  return `${country}|${gender}`;
}

/**
 * Choisit qui doit être en ligne la minute qui vient.
 *
 * @param roster   [{ id, country, gender }] tous les comptes IA
 * @param online   Set des ids actuellement en ligne
 * @param rng      () => [0, 1)
 * @returns        Set des ids à rafraîchir
 */
function choosePresence({
  roster,
  online,
  minPerCell = MIN_PER_CELL,
  target = TARGET,
  leaveProbability = LEAVE_PROBABILITY,
  rng = Math.random,
}) {
  const byId = new Map(roster.map((a) => [a.id, a]));
  const cells = new Map();
  for (const a of roster) {
    const k = cellOf(a);
    if (!cells.has(k)) cells.set(k, []);
    cells.get(k).push(a.id);
  }

  // 1. Ceux qui sont déjà là restent, sauf quelques-uns qui s'en vont.
  const keep = new Set();
  for (const id of online) {
    if (byId.has(id) && rng() >= leaveProbability) keep.add(id);
  }

  const pickFrom = (ids) => {
    const free = ids.filter((id) => !keep.has(id));
    if (free.length === 0) return null;
    return free[Math.floor(rng() * free.length) % free.length];
  };

  // 2. Chaque case a au moins `minPerCell` comptes en ligne (ou tous, s'il y en a
  //    moins).
  for (const ids of cells.values()) {
    let have = ids.filter((id) => keep.has(id)).length;
    while (have < Math.min(minPerCell, ids.length)) {
      const id = pickFrom(ids);
      if (id === null) break;
      keep.add(id);
      have += 1;
    }
  }

  // 3. Et assez de monde en tout : on complète au hasard, dans les cases dont il
  //    reste des comptes, une à tour de rôle (pour ne pas vider un seul pays).
  const keys = [...cells.keys()];
  let guard = 0;
  while (keep.size < Math.min(target, roster.length) && guard++ < 10000) {
    const k = keys[Math.floor(rng() * keys.length) % keys.length];
    const id = pickFrom(cells.get(k));
    if (id !== null) keep.add(id);
  }
  return keep;
}

async function loadRoster(sb) {
  const roster = [];
  for (let from = 0; ; from += 1000) {
    const { data, error } = await sb
      .from('profiles')
      .select('id, country, gender')
      .eq('is_ai', true)
      .range(from, from + 999);
    if (error) throw new Error(error.message);
    roster.push(...(data || []));
    if (!data || data.length < 1000) break;
  }
  return roster;
}

function start({ supabase }) {
  if (process.env.AI_PRESENCE_OFF === '1') {
    console.log('[ai-presence] off (AI_PRESENCE_OFF=1)');
    return;
  }
  const state = { roster: null, rosterAt: 0, ticks: 0 };

  async function tick() {
    const sb = supabase();
    if (!sb) return;
    if (!state.roster || Date.now() - state.rosterAt > ROSTER_REFRESH_MS) {
      state.roster = await loadRoster(sb);
      state.rosterAt = Date.now();
    }
    if (state.roster.length === 0) return;
    const since = new Date(Date.now() - CURRENT_WINDOW_MS).toISOString();
    const { data, error } = await sb
      .from('profiles')
      .select('id')
      .eq('is_ai', true)
      .gt('last_seen', since)
      .limit(3000);
    if (error) throw new Error(error.message);
    const online = new Set((data || []).map((r) => r.id));
    const keep = [...choosePresence({ roster: state.roster, online })];
    const now = new Date().toISOString();
    for (let i = 0; i < keep.length; i += CHUNK) {
      const { error: e } = await sb
        .from('profiles')
        .update({ last_seen: now })
        .in('id', keep.slice(i, i + CHUNK));
      if (e) throw new Error(e.message);
    }
    state.ticks += 1;
    if (state.ticks === 1 || state.ticks % 30 === 0) {
      console.log(
        `[ai-presence] ${keep.length} comptes IA en ligne ` +
          `(${online.size} déjà là, ${state.roster.length} au total)`,
      );
    }
  }

  const run = () =>
    tick().catch((e) =>
      console.error('[ai-presence] tick failed:', e?.message || e));
  // Un premier battement quelques secondes après le démarrage, puis chaque minute.
  setTimeout(run, 5000).unref?.();
  setInterval(run, TICK_MS).unref?.();
  console.log(
    `[ai-presence] on: ${MIN_PER_CELL} par pays et par genre, ${TARGET} en tout`,
  );
}

module.exports = { start, choosePresence, cellOf };
