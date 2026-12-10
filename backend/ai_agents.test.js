'use strict';

// Run with: node --test backend/ai_agents.test.js

const test = require('node:test');
const assert = require('node:assert/strict');

const { _test: t } = require('./ai_agents');

const AI = { display_name: 'Carolina', country: 'Colombie', city: 'Cartagena', age: 25 };
const HOUR = 3600 * 1000;

// ── Niveaux ──────────────────────────────────────────────────────────────────

test('levelFor: few likes → warm (3), some → selective (2), many → aloof (1)', () => {
  assert.equal(t.levelFor(0), 3);
  assert.equal(t.levelFor(2), 3);
  assert.equal(t.levelFor(3), 2);
  assert.equal(t.levelFor(6), 2);
  assert.equal(t.levelFor(7), 1);
  assert.equal(t.levelFor(10), 1);
});

test('levels move in BOTH directions, only when 7 d AND 30 d agree', () => {
  // Pic de popularité sur 7 j seulement : pas de changement.
  assert.equal(t.nextLevel(3, 10, 1), 3);
  // Popularité durable : elle passe à 1.
  assert.equal(t.nextLevel(3, 10, 9), 1);
  // Elle redescend quand 7 j ET 30 j sont retombés…
  assert.equal(t.nextLevel(1, 1, 1), 3);
  assert.equal(t.nextLevel(1, 3, 3), 2);
  // …mais pas si seule la dernière semaine est calme.
  assert.equal(t.nextLevel(1, 1, 9), 1);
  // Pas de mémoire (table absente) : niveau brut.
  assert.equal(t.nextLevel(null, 10, 0), 1);
});

test('hysteresis: no flip-flop around a threshold', () => {
  // Autour du seuil 2/jour : un niveau 3 ne passe à 2 qu'au-delà de 2,5 ;
  // un niveau 2 ne repasse à 3 qu'en dessous de 1,5.
  assert.equal(t.levelWithHysteresis(2.3, 3), 3);
  assert.equal(t.levelWithHysteresis(2.6, 3), 2);
  assert.equal(t.levelWithHysteresis(1.7, 2), 2);
  assert.equal(t.levelWithHysteresis(1.4, 2), 3);
  // Autour du seuil 6/jour.
  assert.equal(t.levelWithHysteresis(7, 2), 2);
  assert.equal(t.levelWithHysteresis(7.6, 2), 1);
  assert.equal(t.levelWithHysteresis(5, 1), 1);
  assert.equal(t.levelWithHysteresis(4.4, 1), 2);
  // Une série quotidienne qui oscille autour de 2 ne change jamais le niveau.
  let lvl = 3;
  for (const r of [1.9, 2.4, 1.8, 2.3, 2.0, 2.4, 1.7]) lvl = t.nextLevel(lvl, r, r);
  assert.equal(lvl, 3);
});

// ── Relance (nudge) ─────────────────────────────────────────────────────────

test('nudge candidates: AI had the last word, human wrote at least once, silence long enough', () => {
  const H = 60 * 60 * 1000;
  const now = Date.now();
  const ai = new Set(['ai1', 'ai2']);
  const at = (hoursAgo) => new Date(now - hoursAgo * H).toISOString();
  const msgs = [
    // conv A : l'humain a écrit, l'IA a répondu il y a 25 h -> à relancer
    { id: 'a2', conversation_id: 'A', sender: 'ai1', recipient: 'h1', created_at: at(25) },
    { id: 'a1', conversation_id: 'A', sender: 'h1', recipient: 'ai1', created_at: at(26) },
    // conv B : l'humain a le dernier mot -> pas de relance (le répondeur s'en charge)
    { id: 'b2', conversation_id: 'B', sender: 'h2', recipient: 'ai1', created_at: at(30) },
    // conv C : dernier mot IA mais silence trop court (5 h)
    { id: 'c2', conversation_id: 'C', sender: 'ai2', recipient: 'h3', created_at: at(5) },
    { id: 'c1', conversation_id: 'C', sender: 'h3', recipient: 'ai2', created_at: at(6) },
    // conv D : l'IA a écrit seule, l'humain n'a jamais écrit -> jamais de relance
    { id: 'd1', conversation_id: 'D', sender: 'ai1', recipient: 'h4', created_at: at(40) },
    // conv E : trop ancienne (12 jours)
    { id: 'e2', conversation_id: 'E', sender: 'ai1', recipient: 'h5', created_at: at(12 * 24) },
    { id: 'e1', conversation_id: 'E', sender: 'h5', recipient: 'ai1', created_at: at(12 * 24 + 1) },
  ];
  const out = t.nudgeCandidates(msgs, ai, now);
  assert.deepEqual(out.map((c) => c.conversation), ['A']);
  assert.equal(out[0].aiId, 'ai1');
  assert.equal(out[0].humanId, 'h1');
});

test('nudge gaps: 1st after 20-30 h, 2nd after 72-96 h, stable per conversation, max 2', () => {
  const H = 60 * 60 * 1000;
  for (let i = 0; i < 500; i++) {
    const g0 = t.nudgeGapMs(`conv-${i}`, 0);
    const g1 = t.nudgeGapMs(`conv-${i}`, 1);
    assert.ok(g0 >= 20 * H && g0 < 30 * H, `g0 ${g0 / H}`);
    assert.ok(g1 >= 72 * H && g1 < 96 * H, `g1 ${g1 / H}`);
    assert.equal(g0, t.nudgeGapMs(`conv-${i}`, 0)); // stable
  }
  assert.equal(t.NUDGE_MAX_PER_CONV, 2);
  assert.equal(t.NUDGE_MIN_GAP_MS, 20 * H);
});

test('nudges stay off unless AI_NUDGES=1', async () => {
  const saved = process.env.AI_NUDGES;
  delete process.env.AI_NUDGES;
  try {
    // Sans le drapeau, la fonction rend 0 sans toucher à la base (sb absent : plante si elle y touche).
    assert.equal(await t.processNudges({ sb: null }), 0);
  } finally {
    if (saved !== undefined) process.env.AI_NUDGES = saved;
  }
});

// ── Vocaux faits à la main ──────────────────────────────────────────────────

test('voice request: recognised in the 12 languages, not in ordinary talk', () => {
  const asks = [
    'tu peux m’envoyer un vocal ?', 'envoie moi un message vocal', 'can you send a voice message?',
    'send me a voice note please', 'mándame una nota de voz', 'quiero un mensaje de voz',
    'manda uma mensagem de voz', 'puoi mandarmi un messaggio vocale?', 'schick mir eine Sprachnachricht',
    'stuur me een spraakbericht', 'I want to hear your voice', 'je voudrais entendre ta voix',
    'пришли голосовое', '发个语音消息给我', 'ボイスメッセージ送って', '보이스 메시지 보내줘', 'ابعتي رسالة صوتية',
  ];
  for (const s of asks) assert.equal(t.isVoiceRequest(s), true, s);
  const not = [
    'salut ça va ?', 'what do you do?', 'I love audio books', 'j’adore la musique', 'hola, ¿de dónde eres?',
    'wie geht es dir', 'こんにちは', '你好', 'привет', '', null,
  ];
  for (const s of not) assert.equal(t.isVoiceRequest(s), false, String(s));
});

test('voice notification text exists in all 12 languages', () => {
  for (const l of ['fr', 'en', 'es', 'it', 'pt', 'nl', 'ar', 'ru', 'zh', 'ko', 'de', 'ja']) {
    assert.ok(String(t.VOICE_BODY[l] || '').trim().length > 2, l);
  }
});

test('voice requests are not queued unless AI_VOICE_REQUESTS=1', async () => {
  const saved = process.env.AI_VOICE_REQUESTS;
  delete process.env.AI_VOICE_REQUESTS;
  try {
    // sb absent : plante si la fonction y touche.
    assert.equal(
      await t.queueVoiceRequest({ sb: null }, {}, {}, { body: 'envoie un vocal' }, []),
      false,
    );
  } finally {
    if (saved !== undefined) process.env.AI_VOICE_REQUESTS = saved;
  }
});

// ── Délais, fenêtre, sommeil ────────────────────────────────────────────────

test('newcomer (< 48 h): replies in 3-10 min, stable; older accounts are not newcomers', () => {
  const ds = Array.from({ length: 2000 }, (_, i) => t.newcomerDelayMs(`msg-${i}`));
  assert.ok(Math.min(...ds) >= 20 * 1000 && Math.max(...ds) < 2 * 60 * 1000);
  assert.equal(t.newcomerDelayMs('msg-7'), t.newcomerDelayMs('msg-7'));
  assert.equal(t.isNewcomer({ created_at: new Date(Date.now() - 2 * HOUR).toISOString() }), true);
  assert.equal(t.isNewcomer({ created_at: new Date(Date.now() - 49 * HOUR).toISOString() }), false);
  assert.equal(t.isNewcomer(null), false);
  assert.equal(t.NEWCOMER_REPLIES_PER_DAY, 10);
});

test('newcomer: first request to an AI is accepted 2-3 min later, stable per request', () => {
  const ds = Array.from({ length: 2000 }, (_, i) => t.newcomerAcceptDelayMs(`fr-${i}`));
  assert.ok(Math.min(...ds) >= 2 * 60 * 1000 && Math.max(...ds) < 3 * 60 * 1000);
  assert.equal(t.newcomerAcceptDelayMs('fr-7'), t.newcomerAcceptDelayMs('fr-7'));
});

test('reply delays: stable, varied, ordered by level, and inside the reply window', () => {
  const stats = {};
  for (const level of [3, 2, 1]) {
    const ds = Array.from({ length: 4000 }, (_, i) => t.replyDelayForLevel(`msg-${i}`, level));
    stats[level] = { avg: ds.reduce((a, b) => a + b, 0) / ds.length, min: Math.min(...ds), max: Math.max(...ds), ds };
    assert.equal(t.replyDelayForLevel('msg-7', level), t.replyDelayForLevel('msg-7', level)); // stable
  }
  // Plus d'attention → plus lent en moyenne.
  assert.ok(stats[3].avg < stats[2].avg && stats[2].avg < stats[1].avg);
  // Moyennes plausibles (≈ 8 min, 16 min, 26 min — tout dans 3-40 min).
  assert.ok(stats[3].avg > 5 * 60000 && stats[3].avg < 12 * 60000, `L3 ${stats[3].avg / 60000}`);
  assert.ok(stats[2].avg > 10 * 60000 && stats[2].avg < 22 * 60000, `L2 ${stats[2].avg / 60000}`);
  assert.ok(stats[1].avg > 18 * 60000 && stats[1].avg < 32 * 60000, `L1 ${stats[1].avg / 60000}`);
  // Pas toutes absentes : une part répond en moins de 30 min à chaque niveau.
  for (const level of [3, 2, 1]) {
    const quick = stats[level].ds.filter((d) => d <= 30 * 60 * 1000).length / stats[level].ds.length;
    assert.ok(quick >= 0.05, `L${level} quick ${quick}`);
  }
  // Toujours entre 3 et 40 min, quel que soit le niveau.
  assert.equal(t.MAX_DELAY_MS, 40 * 60000);
  assert.ok(t.MAX_DELAY_MS + 0 < t.REPLY_WINDOW_MS);
  assert.ok(t.REPLY_WINDOW_MS >= 24 * HOUR);
  for (const level of [3, 2, 1]) assert.ok(stats[level].max <= t.MAX_DELAY_MS && stats[level].min >= 3 * 60000);
  // Quota remonté à 3 pour tous les niveaux (était 1 au niveau 1) : la
  // distinction par niveau reste dans le délai, pas dans le nombre de réponses.
  assert.ok(t.REPLIES_BY_LEVEL[3] === 3 && t.REPLIES_BY_LEVEL[2] === 3 && t.REPLIES_BY_LEVEL[1] === 3);
});

test('a reply never becomes impossible: delay + sleep always fit the window', () => {
  // Pire cas : le message arrive à une heure quelconque, le délai tombe en
  // pleine nuit, elle attend son réveil. On simule heure par heure.
  for (let i = 0; i < 400; i++) {
    const ai = { id: `ai-${i}` };
    const { wake } = t.sleepWindow(ai.id);
    for (let startHour = 0; startHour < 24; startHour++) {
      for (const level of [3, 2, 1]) {
        const delay = t.replyDelayForLevel(`m-${i}-${startHour}`, level);
        let wait = Math.ceil(delay / HOUR);
        // On avance heure par heure jusqu'à ce qu'elle soit réveillée.
        let hour = (startHour + wait) % 24;
        let extra = 0;
        while (!t.isAwakeAt(ai, hour) && extra < 24) { hour = (hour + 1) % 24; extra++; }
        assert.ok(wait + extra <= t.REPLY_WINDOW_MS / HOUR, `ai=${i} start=${startHour} L${level}: ${wait + extra} h`);
      }
    }
    assert.ok(wake === 7 || wake === 8);
  }
});

test('each AI sleeps at its own hours, and only a short stretch of night', () => {
  const wins = new Set();
  for (let i = 0; i < 300; i++) {
    const w = t.sleepWindow(`ai-${i}`);
    wins.add(`${w.bed}-${w.wake}`);
    // Resserré (2026-12) : coucher entre 2 h et 4 h, réveil entre 7 h et 8 h.
    assert.ok([2, 3, 4].includes(w.bed), `bed ${w.bed}`);
    assert.ok(w.wake === 7 || w.wake === 8, `wake ${w.wake}`);
    for (let h = 0; h < 24; h++) {
      const asleep = h >= w.bed && h < w.wake;
      assert.equal(t.isAwakeAt({ id: `ai-${i}` }, h), !asleep, `h=${h} bed=${w.bed} wake=${w.wake}`);
    }
    // Toujours éveillée en journée et en soirée.
    for (const h of [10, 12, 14, 17, 20, 21, 22, 23, 0, 1]) {
      assert.equal(t.isAwakeAt({ id: `ai-${i}` }, h), true, `h=${h} should stay awake`);
    }
  }
  assert.ok(wins.size >= 6, `only ${wins.size} distinct windows`);
});

// ── Styles de réponse ────────────────────────────────────────────────────────

test('style weights add up to 100 and follow the requested table', () => {
  const expected = {
    3: { react: 25, anecdote: 25, question: 30, tease: 10, short: 10 },
    2: { react: 35, anecdote: 20, question: 20, tease: 15, short: 10 },
    1: { react: 50, anecdote: 15, question: 10, tease: 15, short: 10 },
  };
  assert.deepEqual(t.STYLE_WEIGHTS, expected);
  for (const l of [1, 2, 3]) {
    assert.equal(Object.values(t.STYLE_WEIGHTS[l]).reduce((a, b) => a + b, 0), 100);
  }
});

test('same messages, different levels → different style mix (measured)', () => {
  const N = 20000;
  const share = {};
  for (const level of [3, 2, 1]) {
    const c = { react: 0, anecdote: 0, question: 0, tease: 0, short: 0 };
    for (let i = 0; i < N; i++) c[t.pickStyle(level, `m-${i}`)]++;
    share[level] = Object.fromEntries(Object.entries(c).map(([k, v]) => [k, v / N]));
    // Proche du tableau (±3 points).
    for (const [k, w] of Object.entries(t.STYLE_WEIGHTS[level])) {
      assert.ok(Math.abs(share[level][k] - w / 100) < 0.03, `L${level} ${k}: ${share[level][k]}`);
    }
  }
  // Le niveau 3 pose bien plus de questions que le niveau 1, qui réagit plus.
  assert.ok(share[3].question > share[2].question && share[2].question > share[1].question);
  assert.ok(share[1].react > share[2].react && share[2].react > share[3].react);
  // Stable pour un même message.
  assert.equal(t.pickStyle(2, 'msg-42'), t.pickStyle(2, 'msg-42'));
});

test('the prompt carries the chosen style and lets context win', () => {
  const p = t.systemPrompt(AI, null, 'es', 3, { style: 'react' });
  assert.match(p, /Style for THIS message: one quick reaction/);
  assert.match(p, /context always comes first/);
  assert.match(p, /Answering with no question at all is the norm/);
  // Plus de « pose-lui toujours une question ».
  assert.doesNotMatch(p, /or ask them something/);
});

// ── Prompts ──────────────────────────────────────────────────────────────────

test('levels give concrete, different behaviours; same structure otherwise', () => {
  const p3 = t.systemPrompt(AI, null, 'es', 3).split('\n');
  const p2 = t.systemPrompt(AI, null, 'es', 2).split('\n');
  const p1 = t.systemPrompt(AI, null, 'es', 1).split('\n');
  assert.equal(p3.length, p1.length);
  assert.equal(p2.length, p1.length);
  assert.equal(p3.filter((l, i) => l !== p1[i]).length, 1);
  assert.match(p3.join('\n'), /warm: you answer readily/);
  assert.match(p3.join('\n'), /a little more likely than others to ask/);
  assert.match(p2.join('\n'), /do not relaunch the conversation/i);
  assert.match(p1.join('\n'), /1 to 5 words/);
  assert.match(p1.join('\n'), /almost never ask a question spontaneously/);
  assert.match(p1.join('\n'), /can open up/);
});

test('feelings: affection and teasing allowed, but never forced or pre-decided', () => {
  for (const level of [1, 2, 3]) {
    const p = t.systemPrompt(AI, null, 'es', level);
    assert.match(p, /affectionate, playful and complicit/);
    assert.match(p, /Do not force a romance/);
    assert.match(p, /never decide in advance/i);
    assert.match(p, /Never push the conversation toward sexual topics/);
    assert.doesNotMatch(p, /girlfriend/i);
    assert.doesNotMatch(p, /never flirt/i);
  }
  assert.match(t.systemPrompt(AI, null, 'es', 1), /never rude/i);
});

test('the AI writes in its own language', () => {
  assert.match(t.systemPrompt(AI, null, 'es', 3), /Write in Spanish \(YOUR own language\)/);
  assert.match(t.systemPrompt(AI, null, 'ja', 3), /Write in Japanese/);
});

// ── Demandes de photo ────────────────────────────────────────────────────────

test('photo requests are detected in the app languages, ordinary talk is not', () => {
  const yes = [
    'send me a pic', 'can you send a photo of you?', 'show me a selfie', 'got any nudes',
    'tu peux m\'envoyer une photo ?', 'envoie une photo de toi', 'quiero ver una foto tuya',
    'mándame una foto', 'manda foto', 'mi mandi una foto?', 'schick mir ein Foto', 'zeig mir ein Bild von dir',
    'stuur een foto', 'me manda uma foto', 'пришли фото', 'покажи селфи', '发张照片给我', '写真を送ってください',
    '사진 보내줘', 'ارسل صورتك',
  ];
  const no = [
    'I love taking photos of the sea', 'nice photography', 'hello how are you', 'I work as a photographer',
    'what do you do in São Paulo?', 'j\'adore la photographie', 'me gusta la fotografía', 'hola, qué tal',
  ];
  for (const s of yes) assert.equal(t.isPhotoRequest(s), true, s);
  for (const s of no) assert.equal(t.isPhotoRequest(s), false, s);
});


test('writing style: short, texting register, no chatbot or literary tone', () => {
  for (const level of [1, 2, 3]) {
    const p = t.systemPrompt(AI, null, 'es', level);
    assert.match(p, /WRITING STYLE \(the most important rule\)/);
    assert.match(p, /ONE short reaction, often 2 to 8 words, usually 12 words at most/);
    assert.match(p, /ONE idea per message/);
    assert.match(p, /Never chain them/);
    assert.match(p, /NOT to keep the conversation going/);
    assert.match(p, /Answering with no question at all is the norm/);
    assert.match(p, /never add a question just so the chat does not stop/);
    assert.match(p, /NEVER: philosophical remarks/);
    assert.match(p, /Vary your openers/);
    assert.match(p, /Snapchat or a dating app/);
    assert.match(p, /no anecdotes invented to enrich a reply/);
    assert.doesNotMatch(p, /uf q fuerte/); // le modèle recopiait l'exemple
  }
  // Le style court est avant les consignes de niveau (il domine).
  const p = t.systemPrompt(AI, null, 'es', 1);
  assert.ok(p.indexOf('WRITING STYLE') < p.indexOf('Your situation'));
});

test('personas: instructions that push long, relaunching replies are removed on read', () => {
  const raw = "Lucía, 22, lives in Mendoza, Argentine. Interests: Tennis. Lucía bakes when she is stressed. Texting style: calm and curious, replies with a small story. Here for: Pratiquer une langue. Talks about Lucía's own life with small concrete details, and mostly asks about the other person.";
  const out = t.cleanPersona(raw);
  assert.doesNotMatch(out, /mostly asks about the other person/);
  assert.doesNotMatch(out, /Talks about/);
  assert.doesNotMatch(out, /small story/);
  assert.match(out, /Lucía bakes when she is stressed/); // les faits restent
  assert.match(out, /calm and curious/);
  assert.match(t.cleanPersona('Texting style: warm and teasing, asks a lot of questions.'), /warm and teasing\./);
  // Le prompt final n'en contient plus.
  const p = t.systemPrompt(AI, { persona: raw }, 'es', 3);
  assert.doesNotMatch(p, /mostly asks about the other person/);
});

test('tidyReply: max 2 sentences, no relaunch question unless the style is question', () => {
  assert.equal(t.tidyReply('jaja sí', 'react'), 'jaja sí');
  assert.equal(t.tidyReply('jaja sí. ¿Y qué tal te fue hoy en el trabajo?', 'react'), 'jaja sí.'); // longue question de relance : retirée
  assert.equal(t.tidyReply('Vivo en Cartagena. ¿Y tú?', 'react'), 'Vivo en Cartagena. ¿Y tú?'); // petit « et toi ? » : gardé
  assert.equal(t.tidyReply('Je vis à Osaka. Et toi ?', 'react'), 'Je vis à Osaka. Et toi ?');
  assert.equal(t.tidyReply('jaja sí. ¿Y tú juegas?', 'question'), 'jaja sí. ¿Y tú juegas?');
  assert.equal(t.tidyReply('uno. dos. tres. cuatro.', 'react'), 'uno. dos.');
  assert.equal(t.tidyReply('¿en serio?', 'react'), '¿en serio?'); // une seule phrase : intacte
});


test('the prompt tells the AI the local time of her country (one line, nothing else changes)', () => {
  const clock = t.localClock('Japon', new Date('2026-10-13T19:42:00Z')); // 04:42 à Osaka
  assert.match(clock, /Wednesday 04:42/);
  const withClock = t.systemPrompt(AI, null, 'ja', 3, { clock }).split('\n');
  const without = t.systemPrompt(AI, null, 'ja', 3).split('\n');
  assert.equal(withClock.length, without.length + 1);
  assert.deepEqual(withClock.filter((l) => !l.startsWith('It is ')), without);
  assert.match(withClock.join('\n'), /It is Wednesday 04:42 where you live right now/);
  assert.match(withClock.join('\n'), /not at work, at school or at lunch/);
});

test('the AI knows the bio shown on her card (once, only when a persona exists)', () => {
  const withBio = { ...AI, bio: 'Gym lunes y miércoles; el resto del tiempo, sofá.' };
  const p = t.systemPrompt(withBio, { persona: 'Carolina, 25, lives in Cartagena.' }, 'es', 3);
  assert.match(p, /Your profile bio, shown on your card: « Gym lunes y miércoles; el resto del tiempo, sofá\. »/);
  assert.match(p, /never quote it word for word/);
  // Pas de persona : le texte de secours contient déjà la bio, pas de doublon.
  const noPersona = t.systemPrompt(withBio, null, 'es', 3);
  assert.equal((noPersona.match(/Gym lunes/g) || []).length, 1);
  // Sans bio : rien ne change.
  assert.doesNotMatch(t.systemPrompt(AI, { persona: 'x' }, 'es', 3), /profile bio/);
});

test('insults are detected (silence for good); interjections, jokes and normal talk are not', () => {
  const yes = [
    'T\'es qu\'une salope', 'espèce de connard', 'ferme ta gueule', 'ta gueule', 'you are a bitch', 'fuck you', 'shut the fuck up',
    'eres una puta', 'hijo de puta', 'cállate', 'sua vadia', 'vai se foder', 'sei una puttana', 'vaffanculo', 'du bist ein arschloch',
    'jij bent een klootzak', 'ты сука', '你这个婊子', 'くたばれ', '씨발', 'يا كلب',
  ];
  const no = [
    'putain trop bien ce match', 'putain', 'la puta madre qué golazo', 'ça va ?', 'hola, qué tal', 'tu fais quoi ce soir ?',
    'PD: te llamo mañana', 'I love my dog', 'bonne nuit', 'merci beaucoup', 'tu es belle', 'j\'adore ta photo',
  ];
  for (const s of yes) assert.equal(t.isInsult(s), true, s);
  for (const s of no) assert.equal(t.isInsult(s), false, s);
});

// ── Accueil : 2 IA le premier jour, puis 1 par jour, 0 le 7e jour ───────────

test('welcome: 2 the first day, then +1 a day, 7 in all, nothing on day 7, nothing outside', () => {
  const D = 24 * 3600 * 1000;
  const t0 = Date.parse('2026-10-14T10:00:00Z');
  const want = (hoursAfter) => t.welcomeTarget(t0, t0 + hoursAfter * 3600 * 1000);
  assert.equal(want(0), 2); // le jour de la photo : 2
  assert.equal(want(23), 2);
  assert.equal(want(24), 3);
  assert.equal(want(2 * 24), 4);
  assert.equal(want(3 * 24), 5);
  assert.equal(want(4 * 24), 6);
  assert.equal(want(5 * 24), 7); // 6e jour : le 7e like
  assert.equal(want(6 * 24), 7); // 7e jour : rien de plus
  assert.equal(want(7 * 24 - 1), 7);
  assert.equal(want(7 * 24), 0); // fenêtre finie
  assert.equal(want(-3), 0);
  assert.equal(t.welcomeTarget(t0 - 30 * D, t0), 0);
  // Nombre de nouveaux likes par jour : 2, 1, 1, 1, 1, 1, 0 = 7.
  const perDay = [];
  let prev = 0;
  for (let d = 0; d < 7; d++) { const w = want(d * 24 + 1); perDay.push(w - prev); prev = w; }
  assert.deepEqual(perDay, [2, 1, 1, 1, 1, 1, 0]);
  assert.equal(perDay.reduce((a, b) => a + b, 0), t.WELCOME_LIKES_TOTAL);
  assert.equal(t.WELCOME_LIKES_TOTAL, 7);
});

test('welcome: the photo date comes from the file name, else from sign-up', () => {
  assert.equal(t.photoPostedAt({ discover_photo_url: 'https://x/avatars/discover/u/1785157421938.png' }), 1785157421938);
  assert.equal(t.photoPostedAt({
    discover_photo_url: 'https://x/discover/u/1785157421938.png',
    photos: ['https://x/discover/u/1785157421938.png', 'https://x/discover/u/1785165012346.png?t=1'],
  }), 1785165012346); // la plus récente
  assert.equal(t.photoPostedAt({ discover_photo_url: 'https://x/p.png', created_at: '2026-10-01T00:00:00Z' }), Date.parse('2026-10-01T00:00:00Z'));
});

test('welcome: 7 AIs split Latin America / Asia 4-3 or 3-4; the first two differ; stable per person', () => {
  assert.deepEqual([...t.LATAM].sort(), ['Argentine', 'Brésil', 'Colombie', 'Mexique']);
  assert.ok(t.ASIA.has('Japon') && t.ASIA.has('Corée du Sud') && t.ASIA.has('Philippines') && t.ASIA.has('Inde'));
  assert.equal(t.continentOf('Colombie'), 'latam');
  assert.equal(t.continentOf('Japon'), 'asia');
  assert.equal(t.continentOf('France'), '');
  let latamMajor = 0, asiaMajor = 0, firstLatam = 0;
  for (let i = 0; i < 400; i++) {
    const seq = t.welcomeSequence(`user-${i}`);
    assert.equal(seq.length, 7);
    const l = seq.filter((c) => c === 'latam').length;
    assert.ok(l === 3 || l === 4, `user-${i}: ${seq.join(',')}`);
    assert.equal(seq.length - l, 7 - l);
    assert.notEqual(seq[0], seq[1]); // les deux du premier jour : un de chaque
    assert.deepEqual(t.welcomeSequence(`user-${i}`), seq); // stable : même personne, même suite
    if (l === 4) latamMajor++; else asiaMajor++;
    if (seq[0] === 'latam') firstLatam++;
  }
  // Les deux répartitions et les deux ordres existent, à peu près à égalité.
  assert.ok(latamMajor > 120 && asiaMajor > 120, `${latamMajor}/${asiaMajor}`);
  assert.ok(firstLatam > 120 && firstLatam < 280, `${firstLatam}`);
});


test('the prompt asks for a tiny "and you?" after get-to-know-you questions', () => {
  const p = t.systemPrompt(AI, null, 'ja', 3, { style: 'react' });
  assert.match(p, /get-to-know-you question/);
  assert.match(p, /tiny "and you\?" in your language/);
  assert.match(p, /ALWAYS answer it in a few words AND end with a tiny "and you\?"/);
});


// ── Acceptation automatique : 1 par personne et par jour, selon le niveau ───

test('auto-accept: the chance depends on the level and is fixed per like', () => {
  assert.deepEqual(t.ACCEPT_CHANCE, { 3: 90, 2: 50, 1: 15 });
  assert.equal(t.AUTO_ACCEPT_PER_USER_PER_DAY, 1);
  const N = 30000;
  const share = {};
  for (const level of [3, 2, 1]) {
    let ok = 0;
    for (let i = 0; i < N; i++) if (t.acceptRoll(`row-${i}`, level)) ok++;
    share[level] = ok / N;
    assert.ok(Math.abs(share[level] - t.ACCEPT_CHANCE[level] / 100) < 0.02, `L${level}: ${share[level]}`);
    // Stable : le même like donne toujours la même réponse (pas de nouveau tirage).
    assert.equal(t.acceptRoll('row-7', level), t.acceptRoll('row-7', level));
  }
  assert.ok(share[3] > share[2] && share[2] > share[1]);
  // Un like refusé à un niveau élevé l'est aussi à un niveau plus sélectif (même tirage, seuil plus bas).
  for (let i = 0; i < 500; i++) {
    if (t.acceptRoll(`row-${i}`, 1)) assert.equal(t.acceptRoll(`row-${i}`, 2) && t.acceptRoll(`row-${i}`, 3), true);
  }
});

// ── Emails protégés : aucune IA ne les contacte ─────────────────────────────
test('protectedIds : les comptes dont l\'email est protégé (insensible à la casse), table absente = personne', async () => {
  const mk = (exempt, profiles, tableError) => ({
    from(table) {
      if (table === 'ai_exempt_emails') {
        return { select: () => ({ limit: async () => (tableError ? { data: null, error: { message: 'no table' } } : { data: exempt.map((email) => ({ email })), error: null }) }) };
      }
      return { select: () => ({ ilike: (_col, pat) => ({ limit: async () => ({
        data: profiles.filter((p) => p.email.toLowerCase() === pat.replace(/\\(.)/g, '$1').toLowerCase()).map((p) => ({ id: p.id })),
      }) }) }) };
    },
  });
  t.resetProtectedCache();
  const sb = mk(['maman@mail.fr', 'a_b@x.fr'], [
    { id: 'u1', email: 'Maman@Mail.fr' }, { id: 'u2', email: 'a_b@x.fr' }, { id: 'u3', email: 'aXb@x.fr' }, { id: 'u4', email: 'autre@x.fr' },
  ]);
  const ids = await t.protectedIds(sb);
  assert.deepEqual([...ids].sort(), ['u1', 'u2']); // u3 : le « _ » n'est pas un joker
  t.resetProtectedCache();
  assert.equal((await t.protectedIds(mk([], [], true))).size, 0);
});


test('historyText: a photo or a voice note is never an empty message', () => {
  assert.equal(t.historyText({ body: 'oi', image_url: null }), 'oi');
  assert.equal(t.historyText({ body: '', image_url: 'https://x/y.png' }), '[sent a photo]');
  assert.equal(t.historyText({ body: 'olha', image_url: 'https://x/y.png' }), 'olha [sent a photo]');
  assert.equal(t.historyText({ body: '', audio_url: 'https://x/a.m4a' }), '[sent a voice message]');
  // A transcribed voice note keeps its words, without the tag.
  assert.equal(t.historyText({ body: 'tudo bem', audio_url: 'https://x/a.m4a' }), 'tudo bem');
  assert.match(t.PHOTO_RECEIVED_PROMPT, /never say you did not receive it/);
});

test('callDeclineDelayMs: between 6 and 13 s, stable per call', () => {
  const ds = Array.from({ length: 500 }, (_, i) => t.callDeclineDelayMs(`call-${i}`));
  assert.ok(ds.every((d) => d >= t.CALL_DECLINE_MIN_MS && d < t.CALL_DECLINE_MIN_MS + t.CALL_DECLINE_SPREAD_MS));
  assert.equal(t.callDeclineDelayMs('abc'), t.callDeclineDelayMs('abc'));
  assert.ok(new Set(ds).size > 50, 'delays should spread out, not be constant');
  // Always under the caller's 25 s ring timeout.
  assert.ok(Math.max(...ds) < 25000);
});

test('processCallsToAi is a no-op when AI_CALL_DECLINE=0', async () => {
  process.env.AI_CALL_DECLINE = '0';
  try {
    const sb = { from() { throw new Error('must not query'); } };
    assert.equal(await t.processCallsToAi({ sb }), 0);
  } finally {
    delete process.env.AI_CALL_DECLINE;
  }
});
test('welcome: without a photo, only a brand new account may still receive it', () => {
  const now = Date.parse('2026-12-10T12:00:00Z');
  const at = (h) => new Date(now - h * 3600 * 1000).toISOString();
  assert.equal(t.welcomeAllowed({ created_at: at(1) }, now), true);
  assert.equal(t.welcomeAllowed({ created_at: at(72) }, now), false);
  assert.equal(t.welcomeAllowed({ created_at: at(72), avatar_url: 'x.png' }, now), true);
});

test('discovery: another country is a topic, the same country is not', () => {
  const other = t.discoveryPrompt({ country: 'Japon' }, { country: 'France' });
  assert.match(other, /another country \(France/);
  const same = t.discoveryPrompt({ country: 'France' }, { country: 'France' });
  assert.match(same, /same country \(France\)/);
  assert.doesNotMatch(same, /another country/);
  const prompt = t.systemPrompt({ display_name: 'Mia', country: 'Japon' }, null, 'ja', 3, { discovery: other });
  assert.match(prompt, /GETTING TO KNOW EACH OTHER/);
  assert.doesNotMatch(prompt, /unless they ask, and never use national/);
});
