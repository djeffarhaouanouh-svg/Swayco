'use strict';

// Run with: node --test backend/translate_cache.test.js

const test = require('node:test');
const assert = require('node:assert/strict');

const { createTranslateCache } = require('./translate_cache');

test('a miss then a hit for the exact same prompt', () => {
  const c = createTranslateCache();
  const k = c.keyOf(['model', 'sys', 'user']);
  assert.equal(c.get(k), undefined);
  c.set(k, 'Bonjour');
  assert.equal(c.get(k), 'Bonjour');
  assert.deepEqual(c.stats(), { size: 1, hits: 1, misses: 1 });
});

test('any difference in the prompt is a different entry', () => {
  const c = createTranslateCache();
  c.set(c.keyOf(['m', 'sys', 'Target language: fr\nhello']), 'bonjour');
  // Same text, other target language / other history / other model.
  assert.equal(c.get(c.keyOf(['m', 'sys', 'Target language: es\nhello'])), undefined);
  assert.equal(c.get(c.keyOf(['m2', 'sys', 'Target language: fr\nhello'])), undefined);
  assert.equal(c.get(c.keyOf(['m', 'sys2', 'Target language: fr\nhello'])), undefined);
});

test('the key does not depend on how the parts are split', () => {
  const c = createTranslateCache();
  // ['ab', 'c'] and ['a', 'bc'] must not collide.
  assert.notEqual(c.keyOf(['ab', 'c']), c.keyOf(['a', 'bc']));
});

test('an empty answer is never remembered', () => {
  const c = createTranslateCache();
  const k = c.keyOf(['x']);
  c.set(k, '');
  c.set(k, undefined);
  assert.equal(c.get(k), undefined);
  assert.equal(c.stats().size, 0);
});

test('an entry expires after its ttl', () => {
  let t = 1000;
  const c = createTranslateCache({ ttlMs: 100, now: () => t });
  const k = c.keyOf(['x']);
  c.set(k, 'v');
  t += 99;
  assert.equal(c.get(k), 'v');
  t += 2;
  assert.equal(c.get(k), undefined);
  assert.equal(c.stats().size, 0);
});

test('bounded: the least recently used entry goes first', () => {
  const c = createTranslateCache({ max: 2 });
  const [a, b, d] = ['a', 'b', 'd'].map((x) => c.keyOf([x]));
  c.set(a, '1');
  c.set(b, '2');
  // Touch `a`, so `b` is now the oldest.
  assert.equal(c.get(a), '1');
  c.set(d, '3');
  assert.equal(c.get(b), undefined);
  assert.equal(c.get(a), '1');
  assert.equal(c.get(d), '3');
  assert.equal(c.stats().size, 2);
});
