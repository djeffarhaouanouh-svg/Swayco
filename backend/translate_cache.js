'use strict';

// Small in-memory cache for /translation/text answers.
//
// Why it exists: the app re-asks for the SAME translation far more often than
// it looks. A message the engine returns unchanged ("ok", "😂", a first name)
// is never stored on the phone — the client cannot tell "translates to itself"
// from "the request failed", so it asks again, up to three times, every time
// the conversation is opened. A second device or a reinstall re-asks for the
// whole thread. Each of those is a paid upstream call and 300–900 ms of wait
// for an answer we already produced.
//
// The key is a hash of the exact prompt (model + system prompt + user turn,
// which already carries the languages, the genders and the conversation
// history), so a hit is only ever served for a request that would have sent
// byte-for-byte the same thing upstream. Nothing is persisted: the cache lives
// in this process's memory, is bounded in size and in age, and a restart
// simply starts it empty. No Redis, no extra service.

const crypto = require('crypto');

/**
 * @param {{max?: number, ttlMs?: number, now?: () => number}} [opts]
 */
function createTranslateCache({
  max = 5000,
  ttlMs = 6 * 60 * 60 * 1000,
  now = Date.now,
} = {}) {
  // A Map keeps insertion order: the first key is the least recently used.
  const map = new Map();
  let hits = 0;
  let misses = 0;

  /** Stable key for a list of prompt parts. The text itself is not kept. */
  function keyOf(parts) {
    return crypto
      .createHash('sha256')
      .update(JSON.stringify(parts))
      .digest('base64');
  }

  function get(key) {
    const entry = map.get(key);
    if (!entry || entry.exp <= now()) {
      if (entry) map.delete(key);
      misses++;
      return undefined;
    }
    // Refresh recency.
    map.delete(key);
    map.set(key, entry);
    hits++;
    return entry.value;
  }

  function set(key, value) {
    // Never remember an empty answer: that is a failure, not a translation.
    if (typeof value !== 'string' || value.length === 0) return;
    map.delete(key);
    map.set(key, { value, exp: now() + ttlMs });
    while (map.size > max) {
      map.delete(map.keys().next().value);
    }
  }

  return {
    keyOf,
    get,
    set,
    stats: () => ({ size: map.size, hits, misses }),
  };
}

module.exports = { createTranslateCache };
