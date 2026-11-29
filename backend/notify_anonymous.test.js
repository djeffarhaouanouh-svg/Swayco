const test = require('node:test');
const assert = require('node:assert');
const { anonymousBody, anonymousLike } = require('./notify')._test;

test('la nationalité et le drapeau', () => {
  assert.strictEqual(anonymousBody('like', 'fr', 'France', 'f'), 'Une Française vous a liké 🇫🇷');
  assert.strictEqual(anonymousBody('message', 'fr', 'France', 'f'), 'Une Française t’a écrit un message 🇫🇷');
  assert.strictEqual(anonymousBody('like', 'fr', 'Brésil', 'm'), 'Un Brésilien vous a liké 🇧🇷');
  assert.strictEqual(anonymousBody('message', 'en', 'Italie', 'f'), 'An Italian woman sent you a message 🇮🇹');
});

test('pays, genre ou langue inconnus : quelqu’un', () => {
  assert.strictEqual(anonymousBody('like', 'fr', '', 'f'), 'Quelqu’un vous a liké');
  assert.strictEqual(anonymousBody('like', 'fr', 'France', 'x'), 'Quelqu’un vous a liké 🇫🇷');
  assert.strictEqual(anonymousBody('message', 'es', 'France', 'f'), 'Alguien te ha escrito un mensaje 🇫🇷');
  assert.strictEqual(anonymousBody('like', 'xx', '', ''), 'Someone liked you');
});

const sb = {
  from: () => ({
    select: (cols) => ({
      eq: () => ({
        maybeSingle: async () => ({
          data: cols === 'language' ? { language: 'fr' } : { country: 'France', gender: 'f' },
        }),
      }),
    }),
  }),
};

test('un like perd le nom et la photo, une demande d’ami les garde', async () => {
  const like = await anonymousLike(sb, 'me', {
    type: 'friend_request', title: 'Cecile', body: 'vous a liké',
    image: 'https://x/p.jpg', data: { requesterId: 'a' },
  });
  assert.strictEqual(like.body, 'Une Française vous a liké 🇫🇷');
  assert.strictEqual(like.title, 'Nouveau like ❤️');
  assert.strictEqual(like.image, '');
  const friend = { type: 'friend_request', title: 'Cecile', body: 'x', data: { requesterId: 'a', kind: 'friend' } };
  assert.strictEqual(await anonymousLike(sb, 'me', friend), friend);
});
