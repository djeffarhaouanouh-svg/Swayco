'use strict';

const test = require('node:test');
const assert = require('node:assert');
const { choosePresence, cellOf } = require('./ai_presence');

// Un tirage reproductible.
function seeded(seed) {
  let s = seed >>> 0;
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0;
    return s / 2 ** 32;
  };
}

function lot() {
  const out = [];
  const add = (country, gender, n, tag) => {
    for (let i = 0; i < n; i++) out.push({ id: `${tag}${i}`, country, gender });
  };
  add('Brésil', 'f', 60, 'bf');
  add('Brésil', 'm', 20, 'bm');
  add('Japon', 'f', 40, 'jf'); // aucune IA homme au Japon
  add('France', 'f', 2, 'ff'); // moins que le minimum
  add('France', 'm', 30, 'fm');
  return out;
}

const cellCount = (roster, ids, key) =>
  roster.filter((a) => ids.has(a.id) && cellOf(a) === key).length;

test('personne en ligne au départ : chaque case en a, et assez en tout', () => {
  const roster = lot();
  const keep = choosePresence({
    roster,
    online: new Set(),
    minPerCell: 3,
    target: 30,
    rng: seeded(1),
  });
  assert.ok(keep.size >= 30);
  assert.ok(cellCount(roster, keep, 'brésil|f') >= 3);
  assert.ok(cellCount(roster, keep, 'brésil|m') >= 3);
  assert.ok(cellCount(roster, keep, 'japon|f') >= 3);
  assert.ok(cellCount(roster, keep, 'france|m') >= 3);
  // Une case qui n'a que 2 comptes : on les prend tous, sans en inventer.
  assert.strictEqual(cellCount(roster, keep, 'france|f'), 2);
  // Pas de case fantôme : le Japon n'a aucun homme.
  assert.strictEqual(cellCount(roster, keep, 'japon|m'), 0);
});

test('ceux qui sont en ligne y restent, à peu de chose près', () => {
  const roster = lot();
  const online = new Set(roster.slice(0, 40).map((a) => a.id));
  // Personne ne s'en va quand le tirage est haut.
  const stay = choosePresence({
    roster,
    online,
    minPerCell: 3,
    target: 10,
    leaveProbability: 0.06,
    rng: () => 0.99,
  });
  for (const id of online) assert.ok(stay.has(id), id);
});

test('quand tout le monde s\'en va, les cases sont quand même remplies', () => {
  const roster = lot();
  const online = new Set(roster.map((a) => a.id));
  const keep = choosePresence({
    roster,
    online,
    minPerCell: 3,
    target: 20,
    leaveProbability: 1, // tout le monde part
    rng: seeded(7),
  });
  assert.ok(cellCount(roster, keep, 'brésil|f') >= 3);
  assert.ok(cellCount(roster, keep, 'japon|f') >= 3);
  assert.ok(keep.size >= 20);
});

test('il en part de temps en temps : le groupe se renouvelle', () => {
  const roster = lot();
  let online = new Set();
  let changed = 0;
  const rng = seeded(11);
  for (let minute = 0; minute < 120; minute++) {
    const next = choosePresence({
      roster,
      online,
      minPerCell: 3,
      target: 30,
      leaveProbability: 0.06,
      rng,
    });
    for (const id of next) if (!online.has(id)) changed += 1;
    online = next;
  }
  // En deux heures, bien plus que les 30 du départ ont défilé.
  assert.ok(changed > 60, `seulement ${changed} arrivées en 2 h`);
});

test('jamais un compte hors de la liste, jamais plus que la liste', () => {
  const roster = lot().slice(0, 5);
  const keep = choosePresence({
    roster,
    online: new Set(['inconnu', roster[0].id]),
    minPerCell: 3,
    target: 100,
    rng: seeded(3),
  });
  const ids = new Set(roster.map((a) => a.id));
  for (const id of keep) assert.ok(ids.has(id));
  assert.ok(keep.size <= roster.length);
});

test('liste vide : rien', () => {
  assert.strictEqual(
    choosePresence({ roster: [], online: new Set(), rng: seeded(1) }).size,
    0,
  );
});
