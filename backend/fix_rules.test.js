'use strict';

// Run with: node --test backend/fix_rules.test.js

const test = require('node:test');
const assert = require('node:assert/strict');

const { isBareOk, FR_HINT } = require('./fix_rules');

test('a lone OK, in any common spelling, is recognised', () => {
  for (const s of ['OK', 'ok', 'Ok', 'oK', 'Okay', 'okay', 'okey', 'oké', 'okk', 'okkk', 'o.k.', 'O.K', 'ok!', 'OK.', ' ok ', 'ok ?', 'Ok…', 'okaay']) {
    assert.equal(isBareOk(s), true, JSON.stringify(s));
  }
});

test('anything with more than the OK goes to the model', () => {
  for (const s of ['Ok top', 'ok ok', 'Ok ça va alors', 'bon ok', 'Okay pas de souci', 'oklahoma', 'okinawa', 'ça va', '', '   ', 'o', 'k', 'ouais']) {
    assert.equal(isBareOk(s), false, JSON.stringify(s));
  }
  assert.equal(isBareOk(undefined), false);
  assert.equal(isBareOk(null), false);
});

test('the French hint keeps the liaison rule and adds the do-not-correct rule', () => {
  assert.match(FR_HINT, /ton loyer/);
  assert.match(FR_HINT, /je sais pas/);
  assert.match(FR_HINT, /OK\/okay/);
});
