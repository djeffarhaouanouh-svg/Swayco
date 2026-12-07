'use strict';

// Run with: node --test backend/upstream_gate.test.js

const test = require('node:test');
const assert = require('node:assert/strict');

const { gatedFetch, _state } = require('./upstream_gate');

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

test('a burst never runs more than MAX requests at once, and none fails', async () => {
  let inFlight = 0;
  let peak = 0;
  const fakeFetch = async () => {
    inFlight++;
    peak = Math.max(peak, inFlight);
    await sleep(20);
    inFlight--;
    return { status: 200 };
  };
  const results = await Promise.all(
    Array.from({ length: 30 }, () => gatedFetch('u', {}, fakeFetch)),
  );
  assert.equal(results.filter((r) => r.status === 200).length, 30);
  assert.ok(peak <= _state().max, `peak ${peak} > max ${_state().max}`);
  assert.equal(_state().active, 0);
  assert.equal(_state().waiting, 0);
});

test('when requests queue up, the newest one is served first', async () => {
  const order = [];
  const fakeFetch = async (url) => {
    await sleep(10);
    order.push(url);
    return { status: 200 };
  };
  const n = _state().max + 5;
  await Promise.all(Array.from({ length: n }, (_, i) => gatedFetch(i, {}, fakeFetch)));
  const queued = order.filter((i) => i >= _state().max);
  assert.equal(queued[0], n - 1);
});

test('a 429 is retried and the caller gets the later success', async () => {
  let calls = 0;
  const fakeFetch = async () => {
    calls++;
    return { status: calls < 3 ? 429 : 200 };
  };
  const res = await gatedFetch('u', {}, fakeFetch);
  assert.equal(res.status, 200);
  assert.equal(calls, 3);
});

test('a 429 that never clears is returned after the retries, slot released', async () => {
  let calls = 0;
  const fakeFetch = async () => {
    calls++;
    return { status: 429 };
  };
  const res = await gatedFetch('u', {}, fakeFetch);
  assert.equal(res.status, 429);
  assert.equal(calls, 4); // 1 essai + 3 reprises
  assert.equal(_state().active, 0);
});

test('a throwing fetch still frees its slot', async () => {
  await assert.rejects(
    gatedFetch('u', {}, async () => {
      throw new Error('network');
    }),
  );
  assert.equal(_state().active, 0);
});
