'use strict';

/**
 * Portillon des appels au fournisseur de traduction (DeepSeek).
 *
 * DeepSeek limite le nombre de requêtes SIMULTANÉES d'après le solde du compte :
 * « Your current concurrency is 8, which exceeds your concurrency limit of 8
 * based on your remaining balance » (relevé le 2026-12-06). Une rafale de
 * messages — 4 ou 5 qui arrivent d'un coup dans un fil — dépassait la limite :
 * les premiers passaient, les autres recevaient un 429, et l'app les laissait
 * dans leur langue d'origine.
 *
 * Ici :
 *   - au plus MAX requêtes en vol en même temps (le reste ATTEND son tour au
 *     lieu d'échouer), le même plafond pour tout le processus — traduction du
 *     chat, phrases d'appel et réponses des comptes IA partagent le compte ;
 *   - un 429 est retenté avec un court délai, au lieu d'être renvoyé tel quel.
 *
 * Le plafond (6) laisse de la marge sous la limite de 8. À relever avec
 * UPSTREAM_CONCURRENCY quand le solde (donc la limite) monte.
 */

const MAX = Math.max(1, Number(process.env.UPSTREAM_CONCURRENCY) || 6);
const RETRIES = 3;
const TIMEOUT_MS = 30000;

let active = 0;
const waiting = [];

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function acquire() {
  if (active < MAX) {
    active++;
    return;
  }
  // La place est transmise telle quelle à l'attendant : `active` ne bouge pas.
  await new Promise((resolve) => waiting.push(resolve));
}

function release() {
  // Le DERNIER arrivé passe en premier : ouvrir un long fil demande ses
  // anciens messages d'abord, et le nouveau — celui qu'on regarde — attendait
  // derrière tous les autres. Même chose pour une phrase d'appel.
  const next = waiting.pop();
  if (next) next();
  else active--;
}

/**
 * `fetch` derrière le portillon. [fetchImpl] ne sert qu'aux tests.
 * Rend la dernière réponse, 429 compris si les essais sont épuisés.
 */
async function gatedFetch(url, init, fetchImpl = fetch) {
  await acquire();
  try {
    for (let attempt = 0; ; attempt++) {
      // Jamais sans fin : une réponse qui ne vient pas gardait sa place.
      const res = await fetchImpl(url, {
        ...init,
        signal: init?.signal ?? AbortSignal.timeout(TIMEOUT_MS),
      });
      if (res.status !== 429 || attempt >= RETRIES) return res;
      await sleep(250 * 2 ** attempt + Math.random() * 150);
    }
  } finally {
    release();
  }
}

module.exports = {
  gatedFetch,
  _state: () => ({ active, waiting: waiting.length, max: MAX }),
};
