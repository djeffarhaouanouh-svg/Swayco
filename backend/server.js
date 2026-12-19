'use strict';

// LiveKit token API + optional Flutter web UI (folder ./web from Docker build).

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const express = require('express');
const multer = require('multer');
const cors = require('cors');
const dotenv = require('dotenv');
const { AccessToken } = require('livekit-server-sdk');
const { notifyUser, scheduleNotify } = require('./notify');
const { transcribeVoiceMessage, transcribeVoiceIntro, startVoiceTranscriber, voiceStatus } = require('./voice_transcribe');
const { onlineNotif } = require('./nationalities');
const { track, ingestEvents, countryFromReq } = require('./analytics');
const {
  authUserId: stripeAuthUserId,
  createCheckoutSession,
  createPortalSession,
  verifyWebhook,
  handleEvent: handleStripeEvent,
} = require('./stripe');
const revenueCat = require('./revenuecat');
const egress = require('./egress');
const {
  resolveCaller,
  roomBindsToUid,
  flagOn,
  clampNotifyText,
  notifyAllowed,
  createSenderLimiter,
} = require('./auth_gate');
// Portillon vers DeepSeek : file d'attente + reprise sur 429 (voir le fichier).
const { gatedFetch } = require('./upstream_gate');
// Règles de /translation/fix indépendantes du modèle (« OK » seul, consigne française).
const { isBareOk, FR_HINT, phraseLogUid } = require('./fix_rules');
// Réponses de /translation/text déjà produites, gardées en mémoire (voir le
// fichier) : une même demande, au prompt identique, n'est payée qu'une fois.
const { createTranslateCache } = require('./translate_cache');
const _textTranslateCache = createTranslateCache();

/** Plafond de notifications par compte vérifié (voir auth_gate.js). */
const _notifySenderLimit = createSenderLimiter({ windowMs: 60000, max: 30 });

dotenv.config();

/**
 * Passage à l'authentification obligatoire, route par route (voir
 * backend/auth_gate.js et docs/SECURITY.md).
 *
 * À `0` (défaut) : un appel sans jeton est traité et journalisé, pour ne casser
 * aucune version déjà installée. À `1` : il est refusé en 401. Poser ces
 * drapeaux une fois le parc à jour — le journal `[auth-gate]` dit quand.
 *
 * Un jeton présent mais invalide est refusé quel que soit le drapeau.
 */
const CALL_TOKEN_REQUIRE_AUTH = flagOn(process.env.CALL_TOKEN_REQUIRE_AUTH);
const NOTIFY_REQUIRE_AUTH = flagOn(process.env.NOTIFY_REQUIRE_AUTH);
const TRANSLATION_REQUIRE_AUTH = flagOn(process.env.TRANSLATION_REQUIRE_AUTH);

const LIVEKIT_URL = process.env.LIVEKIT_URL?.trim();
const LIVEKIT_API_KEY = process.env.LIVEKIT_API_KEY?.trim();
const LIVEKIT_API_SECRET = process.env.LIVEKIT_API_SECRET?.trim();
const OPENAI_API_KEY = process.env.OPENAI_API_KEY?.trim();
/**
 * TEST (web-only, revert with the VAD/Whisper experiment): the non-streaming
 * STT model behind POST /translation/whisper. The OpenAI API does not serve the
 * `small` checkpoint — `whisper-1` (large-v2) is the only Whisper it hosts, and
 * it is what this test measures. Override with WHISPER_MODEL if that changes.
 */
const WHISPER_MODEL = process.env.WHISPER_MODEL?.trim() || 'whisper-1';
/** Set to `1` to enable source-language transcription (slightly more latency / cost). */
const OPENAI_TRANSLATION_TRANSCRIBE = process.env.OPENAI_TRANSLATION_TRANSCRIBE?.trim() === '1';
/** Set to `0` to disable input noise reduction (tiny CPU win; noisier mics). */
const OPENAI_TRANSLATION_NOISE_REDUCTION = process.env.OPENAI_TRANSLATION_NOISE_REDUCTION?.trim() !== '0';
/**
 * OpenAI server VAD threshold (0..1). Lower = more sensitive (whispers,
 * quiet speech). OpenAI's default is ~0.5. Unset → we omit the
 * turn_detection block entirely so OpenAI uses its own defaults
 * (current behavior). Set to e.g. 0.2 to make whispers trigger.
 */
const OPENAI_TRANSLATION_VAD_THRESHOLD = (() => {
  const raw = process.env.OPENAI_TRANSLATION_VAD_THRESHOLD;
  if (raw === undefined || raw.trim() === '') return null;
  const n = Number(raw);
  if (!Number.isFinite(n) || n < 0 || n > 1) return null;
  return n;
})();
/** Padding (ms) of audio before detected speech that is forwarded for translation. */
const OPENAI_TRANSLATION_VAD_PREFIX_MS = (() => {
  const n = Number(process.env.OPENAI_TRANSLATION_VAD_PREFIX_MS);
  return Number.isFinite(n) && n >= 0 ? n : 300;
})();
/** Silence (ms) after speech before OpenAI commits the utterance. */
const OPENAI_TRANSLATION_VAD_SILENCE_MS = (() => {
  const n = Number(process.env.OPENAI_TRANSLATION_VAD_SILENCE_MS);
  return Number.isFinite(n) && n >= 0 ? n : 400;
})();
/**
 * Set to `1` to forward the client-provided `inputLanguage` to OpenAI under
 * `audio.input.language`. Avoids the multi-minute warm-up where OpenAI has
 * to auto-detect the source language. Off by default in case the field
 * name is not accepted by the translation endpoint — flip on, test, flip
 * off if it breaks (no code revert needed).
 */
const OPENAI_TRANSLATION_PASS_INPUT_LANGUAGE =
  process.env.OPENAI_TRANSLATION_PASS_INPUT_LANGUAGE?.trim() === '1';
const PORT = Number(process.env.PORT || 8787);

/**
 * HMAC key for signing guest-invite links. A dedicated secret is best, but
 * we fall back to LIVEKIT_API_SECRET so the feature works with zero extra
 * config on existing deployments. Empty → guest invites are disabled.
 */
const INVITE_SIGNING_SECRET = (
  process.env.INVITE_SIGNING_SECRET || LIVEKIT_API_SECRET || ''
).trim();
/** Guest-call rooms carry this prefix — used to gate signature verification. */
const GUEST_ROOM_PREFIX = 'guest-';
/** How long an invite link stays valid after creation. */
const INVITE_TTL_MS = 24 * 60 * 60 * 1000;

// ── "X Japonaises en ligne" pull-notification broadcast ──────────────────────
// Shared secret that gates the manual trigger (POST /api/notify-online-broadcast
// with header `x-broadcast-secret`). Falls back to INVITE_SIGNING_SECRET so it
// works with zero extra config; empty → manual endpoint disabled.
const BROADCAST_SECRET = (
  process.env.BROADCAST_SECRET || INVITE_SIGNING_SECRET || ''
).trim();
// Minimum opposite-sex users online in a country before we bother notifying —
// "1 en ligne" reads as desperate, so default to 3.
const BROADCAST_MIN_COUNT = Number(process.env.BROADCAST_MIN_COUNT || 3);
// Presence window in seconds (matches the SQL default).
const BROADCAST_WINDOW_SECONDS = Number(process.env.BROADCAST_WINDOW_SECONDS || 300);
// Per-market auto-broadcast. France and Japan are ~8h apart, so a single
// server-clock schedule can't hit both at their own peak — each market fires at
// its OWN local peak hours (DST-correct via Intl) and only nudges recipients in
// that market's language. Hours are a CSV in the market's local time; empty
// disables that market's auto-fire (the manual endpoint still works for it).
function parseHours(raw, fallback) {
  return String(raw ?? fallback)
    .split(',')
    .map((h) => Number(h.trim()))
    .filter((h) => Number.isInteger(h) && h >= 0 && h <= 23);
}
const BROADCAST_MARKETS = [
  { lang: 'fr', tz: 'Europe/Paris', hours: parseHours(process.env.BROADCAST_HOURS_FR, '19,21') },
  { lang: 'ja', tz: 'Asia/Tokyo', hours: parseHours(process.env.BROADCAST_HOURS_JA, '20,22') },
];
// Current { hour, day } in a given IANA timezone — drives both the hour match
// and a once-per-local-hour fire guard. Returns null on a bad zone.
function localParts(tz) {
  try {
    const parts = new Intl.DateTimeFormat('en-CA', {
      timeZone: tz,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      hour12: false,
    }).formatToParts(new Date());
    const o = {};
    for (const p of parts) o[p.type] = p.value;
    return { hour: Number(o.hour) % 24, day: `${o.year}-${o.month}-${o.day}` };
  } catch (e) {
    return null;
  }
}

/** Supabase service-role client — backs the guest-invite short-code store.
 *  Same env pair already used by notify.js / analytics.js. */
const SUPABASE_URL = process.env.SUPABASE_URL?.trim();
const SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY?.trim();
let _supabase;
function supabase() {
  if (_supabase !== undefined) return _supabase;
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
    _supabase = null;
    return null;
  }
  const { createClient } = require('@supabase/supabase-js');
  _supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
    auth: { persistSession: false },
  });
  return _supabase;
}

/** Resolves the caller's verified Supabase email from `Authorization: Bearer
 *  <JWT>` — same pattern as stripe.js's authUserId, but the email (not the
 *  id) is what /livekit/egress/* gates on. */
async function egressCallerEmail(req) {
  const auth = req.headers.authorization;
  const m = typeof auth === 'string' ? /^Bearer\s+(.+)$/i.exec(auth.trim()) : null;
  const token = m ? m[1] : '';
  if (!token) return null;
  const sb = supabase();
  if (!sb) return null;
  try {
    const { data, error } = await sb.auth.getUser(token);
    if (error || !data?.user) return null;
    return data.user.email || null;
  } catch (_) {
    return null;
  }
}

/** Short, URL-safe invite code (9 base62 chars). */
function newInviteCode() {
  const alphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  const bytes = crypto.randomBytes(9);
  let s = '';
  for (let i = 0; i < 9; i += 1) s += alphabet[bytes[i] % 62];
  return s;
}

const OPENAI_TRANSLATION_CLIENT_SECRETS =
  'https://api.openai.com/v1/realtime/translations/client_secrets';
const OPENAI_TRANSLATION_CALLS = 'https://api.openai.com/v1/realtime/translations/calls';

// ─── Text translation provider (POST /translation/text) ───────────────────
// Any OpenAI-compatible chat/completions endpoint.
//
// This is the one setting that decides whether the bill grows with success: the
// model is the ONLY cloud cost of a call, since speech recognition and speech
// synthesis both run on the device. Measured at 1000 one-hour calls/day, the
// same route spans 351 $/month to 5945 $/month depending on this block alone.
//
// The chosen engine takes over AS SOON AS ITS KEY EXISTS, and not before: until
// then the incumbent keeps serving. Pointing at a new host without its key would
// mean 401 on every sentence — no translation at all in every live call — so the
// key is what arms the switch, and it is the only variable that has to be set.
// Each part stays overridable on its own for a one-variable rollback.
// The host is public knowledge and worth stating — it is in the EU, which is the
// point of picking it. WHICH model runs there is not: that one stays out of the
// source and comes from TRANSLATE_MODEL. So the switch needs BOTH its key and its
// name; a key alone can never arm a half-configured route.
// ─── The one engine, for BOTH routes ──────────────────────────────────────
// DeepSeek. /translation/fix (the call) already ran on it; /translation/text
// (chat, and the profile texts) ran on whatever the TRANSLATE_* switch pointed
// at, and that turned out to be exactly the failure this file warned about
// three paragraphs up: the switch was armed at a host whose token is not
// authorised, so every chat message came back 401 and the client — which
// answers a non-2xx by returning the input untouched — showed it untranslated,
// silently, for as long as it lasted.
//
// Two vendors for one job bought nothing but that: a second thing to keep
// alive, and a second way to fail quietly. Same engine now on both routes, so
// a route that answers proves the other one will too. The prompts stay apart —
// they do different work, and that is where the difference belongs.
const DEEPSEEK_KEY = process.env.FIX_KEY?.trim();
const DEEPSEEK_BASE = (process.env.FIX_BASE?.trim() || 'https://api.deepseek.com')
  .replace(/\/$/, '');
const DEEPSEEK_MODEL = process.env.FIX_MODEL?.trim() || 'deepseek-v4-flash';

// The DeepSeek key WINS over the TRANSLATE_* variables, and that inversion is
// deliberate. Those variables are still set in production, pointing at the host
// that answers 401 — leaving them the last word would ship this fix and change
// nothing at all, which is the worst of both. They are read only when there is
// no DeepSeek key to prefer, so a deployment carrying just OPENAI_API_KEY still
// translates.
//
// Rolling back therefore means clearing FIX_KEY, not adding a variable. Say so
// out loud rather than leave someone editing TRANSLATE_MODEL and watching
// nothing happen.
const _translateOverride = !DEEPSEEK_KEY;
const TRANSLATE_KEY = DEEPSEEK_KEY ||
  (_translateOverride ? process.env.TRANSLATE_KEY?.trim() : '') || OPENAI_API_KEY;
const TRANSLATE_BASE = (
  DEEPSEEK_KEY
    ? DEEPSEEK_BASE
    : (process.env.TRANSLATE_BASE?.trim() || 'https://api.openai.com/v1')
).replace(/\/$/, '');
const TRANSLATE_MODEL = DEEPSEEK_KEY
  ? DEEPSEEK_MODEL
  : (process.env.TRANSLATE_MODEL?.trim() || 'gpt-4.1');
// `cache_control` is an OpenAI extension; other gateways reject the array form.
const TRANSLATE_IS_OPENAI = TRANSLATE_BASE.includes('api.openai.com');
const TRANSLATE_IS_DEEPSEEK = TRANSLATE_BASE.includes('deepseek');
// DeepSeek v4 reasons by default and BILLS the hidden thinking — see fixCall(),
// which learned it the expensive way: 131 output tokens instead of 16, twice
// as slow, and once an empty answer because the reasoning ate the ceiling.
// A translation has nothing to think about, so it is disabled here too.
//
// `reasoning_effort` is the OpenAI-side spelling of the same idea and is a 400
// on an engine that does not know the field, so the two are mutually exclusive.
// It is spent only when explicitly asked for, and only off DeepSeek.
const TRANSLATE_EFFORT = TRANSLATE_IS_DEEPSEEK
  ? ''
  : process.env.TRANSLATE_REASONING_EFFORT?.trim() || '';

/**
 * Resolve a gender hedge the model produced anyway: "venu(e)", "tout(e) seul(e)",
 * "nouveau/nouvelle". The prompt forbids these, and the big models obey — but a
 * small one slips ~1 time in 20 (measured), and this is not cosmetic: the
 * translation is SPOKEN, so the TTS reads "parenthèse e" and "slash" out loud.
 *
 * We know the genders, so resolve it deterministically here rather than pay 25×
 * for a model that never hedges. A clause about "je" is the speaker's, one about
 * "tu" is the addressee's; when it is ambiguous or the gender is unknown we
 * leave the text untouched rather than guess wrong.
 */
function resolveGenderHedges(text, authorGender, peerGender) {
  if (!text || (!text.includes('(') && !text.includes('/'))) return text;
  const addressee = /\b(tu|te|toi)\b|\bt['’]/i.test(text);
  const speaker = /\b(je|me|moi)\b|\bj['’]/i.test(text);
  let g = '';
  if (addressee && !speaker) g = peerGender;
  else if (speaker && !addressee) g = authorGender;
  else g = authorGender || peerGender;
  // Unknown gender: fall back to masculine rather than leaving the hedge in. Not
  // a preference — measured, every model already answers "Je suis crevé" / "Tu es
  // nouveau ?" when told nothing, so this changes no output. What it changes is
  // that the net now resolves EVERY hedge, instead of letting a "content(e)"
  // through to be read aloud, parenthesis and all, on the one profile that never
  // filled its gender in.
  if (g !== 'm' && g !== 'f') g = 'm';
  let out = text.replace(/(\p{L}+)\((\p{L}{1,3})\)/gu, (_, w, suf) => (g === 'f' ? w + suf : w));
  // Slashed pairs, but never inside a URL — the prompt promises those verbatim.
  if (!/https?:|www\.|\/\//i.test(out)) {
    out = out.replace(/(\p{L}{3,})\/(\p{L}{3,})/gu, (_, a, b) => (g === 'f' ? b : a));
  }
  return out;
}

// ─── Grok (xAI) — TEST translation pipeline (STT → translate → TTS) ──────
// Throwaway test path: VAD on the app captures one utterance, posts the audio
// here, and we run it fully through Grok. OpenAI realtime paths are untouched.
// xAI is OpenAI-compatible for /chat/completions and exposes /v1/stt + /v1/tts.
const GROK_API_KEY = process.env.GROK_API_KEY?.trim();
const GROK_BASE = (process.env.GROK_BASE?.trim() || 'https://api.x.ai/v1').replace(/\/$/, '');
// Valid chat model ids (June 2026): grok-4.3, grok-4.20-*. `grok-3-mini`
// no longer exists → a bad default here 404s the translate step (502 to app).
const GROK_TRANSLATE_MODEL = (process.env.GROK_TRANSLATE_MODEL?.trim() || 'grok-4.20-0309-non-reasoning');
/** TTS model id — optional; only sent if set (the /v1/tts endpoint accepts
 *  text/voice_id/language without a model on most accounts). */
const GROK_TTS_MODEL = process.env.GROK_TTS_MODEL?.trim() || '';

// Public names of the utterance pipeline. The client only knows the `voice`
// spelling; the `grok` ones are answered for app builds already in the stores.
const VOICE_HTTP_PATHS = ['/translation/voice', '/translation/grok'];
const VOICE_STT_WS_PATHS = ['/translation/voice/stt', '/translation/grok/stt'];
/** One of: ara, eve, leo, rex, sal. */
const GROK_TTS_VOICE = (process.env.GROK_TTS_VOICE?.trim() || 'eve');
/** Realtime STT WebSocket base — derived from GROK_BASE (https→wss) unless
 *  overridden. e.g. https://api.x.ai/v1 → wss://api.x.ai/v1 (endpoint: /stt). */
const GROK_WS_BASE =
  (process.env.GROK_WS_BASE?.trim() || GROK_BASE.replace(/^http/i, 'ws'));

/** Hard cap on the multipart audio body. 60s of AAC ≈ ~1MB; we leave
 *  generous headroom for richer codecs / longer clips while still
 *  refusing pathological uploads. */
const VOICE_UPLOAD_MAX_BYTES = 8 * 1024 * 1024;

const voiceUpload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: VOICE_UPLOAD_MAX_BYTES, files: 1 },
});

const webPath = path.join(__dirname, 'web');
const webIndex = path.join(webPath, 'index.html');
const hasWebUi = fs.existsSync(webIndex);

// Static legal site (Terms / Privacy / Help) lives alongside the
// Flutter web bundle. The Flutter app's Settings buttons link to
// /terms, /privacy, /help — those routes must serve the HTML from
// this folder, NOT fall through to the Flutter SPA fallback.
const legalPath = path.join(__dirname, 'legal-site');
const hasLegalSite = fs.existsSync(path.join(legalPath, 'terms.html'));
// Landing page (download page for ads / the web) — served at /bienvenue.
const landingPath = path.join(__dirname, 'landing');
const hasLanding = fs.existsSync(path.join(landingPath, 'index.html'));


function assertEnv() {
  const missing = [];
  if (!LIVEKIT_URL) missing.push('LIVEKIT_URL');
  if (!LIVEKIT_API_KEY) missing.push('LIVEKIT_API_KEY');
  if (!LIVEKIT_API_SECRET) missing.push('LIVEKIT_API_SECRET');
  if (missing.length) {
    throw new Error(`Missing env: ${missing.join(', ')}`);
  }
}

function assertOpenAI() {
  if (!OPENAI_API_KEY) {
    throw new Error('Missing OPENAI_API_KEY');
  }
}

function primaryLanguageTag(bcp47) {
  const s = typeof bcp47 === 'string' ? bcp47.trim().toLowerCase() : '';
  if (!s) return '';
  const i = s.indexOf('-');
  return i === -1 ? s : s.slice(0, i);
}

function isReasonableLanguageTag(tag) {
  return typeof tag === 'string' && /^[a-z]{2,3}(-[a-z0-9]{1,8})?$/.test(tag);
}

const ROOM_RE = /^[a-zA-Z0-9_-]{3,64}$/;
const IDENTITY_RE = /^[a-zA-Z0-9_.:-]{1,128}$/;

function sanitizeRoomName(name) {
  if (typeof name !== 'string' || !ROOM_RE.test(name)) {
    return null;
  }
  return name;
}

function sanitizeIdentity(id) {
  if (typeof id !== 'string' || !IDENTITY_RE.test(id)) {
    return null;
  }
  return id;
}

/** HMAC-sign a `<room>.<expiryMs>` tuple → URL-safe base64 string. */
function signInvite(room, expStr) {
  return crypto
    .createHmac('sha256', INVITE_SIGNING_SECRET)
    .update(`${room}.${expStr}`)
    .digest('base64url');
}

/**
 * Verify a guest-invite signature in constant time and reject expired links.
 * `exp` / `sig` come straight from the request — treat both as untrusted.
 */
function verifyInvite(room, exp, sig) {
  if (!INVITE_SIGNING_SECRET) return false;
  if (typeof sig !== 'string' || !sig) return false;
  const expStr = String(exp);
  const expNum = Number(expStr);
  if (!Number.isFinite(expNum) || expNum < Date.now()) return false;
  const expected = signInvite(room, expStr);
  const a = Buffer.from(sig);
  const b = Buffer.from(expected);
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

// ── Rate limiting ─────────────────────────────────────────────────────────
// Lightweight in-memory limiter (no external deps). Per-process, so it's a
// first line of defense against request floods / cost-abuse, not a distributed
// quota. For multi-instance deployments, move the bucket store to Redis later.
const _rlBuckets = new Map(); // key -> { count, resetAt }

function _clientKey(req) {
  const xff = req.headers['x-forwarded-for'];
  return (
    (typeof xff === 'string' && xff.split(',')[0].trim()) ||
    req.socket?.remoteAddress ||
    'unknown'
  );
}

function rateLimit({ name = 'rl', windowMs = 60000, max = 120 }) {
  return (req, res, next) => {
    const now = Date.now();
    const key = `${name}:${_clientKey(req)}`;
    let b = _rlBuckets.get(key);
    if (!b || now >= b.resetAt) {
      b = { count: 0, resetAt: now + windowMs };
      _rlBuckets.set(key, b);
    }
    b.count += 1;
    if (b.count > max) {
      const retry = Math.max(1, Math.ceil((b.resetAt - now) / 1000));
      res.set('Retry-After', String(retry));
      return res.status(429).json({ error: 'rate_limited', retryAfter: retry });
    }
    return next();
  };
}

// Drop expired buckets every minute so the Map can't grow unbounded.
setInterval(() => {
  const now = Date.now();
  for (const [k, b] of _rlBuckets) {
    if (now >= b.resetAt) _rlBuckets.delete(k);
  }
}, 60000).unref();

// Heavy / cost-bearing endpoints (OpenAI / Grok) — tight per-IP caps.
const _limTight = rateLimit({ name: 'ai', windowMs: 60000, max: 30 });
const _limText = rateLimit({ name: 'text', windowMs: 60000, max: 90 });
// La page de discussion : ouvrir un long fil redemande des centaines de
// traductions courtes (apps jusqu'au build 256). À 90/min elles étaient
// refusées, et le nouveau message avec elles.
const _limChat = rateLimit({ name: 'chat', windowMs: 60000, max: 400 });
// Cheaper endpoints (invites, push) — looser caps.
const _limLite = rateLimit({ name: 'lite', windowMs: 60000, max: 120 });
// LiveKit token minting: zero OpenAI/Grok cost, and shared-IP
// households (two testers/devices on the same wifi) legitimately burst this
// on retries/reconnects — give it its own high ceiling instead of sharing
// the "lite" bucket with invite/notify traffic.
const _limToken = rateLimit({ name: 'token', windowMs: 60000, max: 600 });

const app = express();
// CORS large, volontairement laissé tel quel. Restreindre les origines ne
// protège que les navigateurs (une app native ne fait aucun CORS), et ce n'est
// pas la cible de Swayco. Décision du propriétaire, 2026-11-29. Les vraies
// protections de ces routes sont l'authentification ci-dessous, qui elle
// s'applique à tous les clients.
app.use(cors());

// Global flood guard. Skips the Stripe webhook, which legitimately bursts from
// a handful of Stripe IPs and must never be rate-limited (dropped = billing
// desync).
const _limGlobal = rateLimit({ name: 'global', windowMs: 60000, max: 600 });
app.use((req, res, next) => {
  if (req.path === '/api/stripe/webhook') return next();
  if (req.path === '/api/revenuecat/webhook') return next();
  return _limGlobal(req, res, next);
});

/**
 * Identité de l'appelant sur les routes de traduction.
 *
 * Chacune dépense une clé de fournisseur payante (DeepSeek, OpenAI, Grok).
 * Sans contrôle, elles servaient de passerelle de traduction et de synthèse
 * vocale gratuite, facturée au propriétaire. Les rate-limits existants sont
 * par IP : ils bornent le débit, pas l'accès.
 *
 * La liste est explicite, et non un préfixe `/translation`, à cause de
 * `/translation/realtime/calls` : celle-là porte le secret éphémère d'OpenAI
 * dans son en-tête `Authorization`, pas un JWT Supabase. La passer à ce
 * contrôle la casserait.
 */
const TRANSLATION_GATED_PATHS = new Set([
  '/translation/text',
  '/translation/suggest',
  '/translation/fix',
  '/translation/tts',
  '/translation/realtime/session',
]);
app.use(async (req, res, next) => {
  if (req.method !== 'POST' || !TRANSLATION_GATED_PATHS.has(req.path)) {
    return next();
  }
  const caller = await resolveCaller(req, {
    sb: supabase(),
    required: TRANSLATION_REQUIRE_AUTH,
    route: `POST ${req.path}`,
  });
  if (!caller.allowed) {
    return res.status(401).json({ error: caller.reason });
  }
  // Disponible pour les routes en aval (quotas, journalisation) sans les
  // obliger à revérifier le jeton.
  req.callerUid = caller.uid;
  return next();
});

// Raw SDP body (not JSON) — must run before express.json().
app.post(
  '/translation/realtime/calls',
  _limTight,
  express.text({ limit: '1mb', type: '*/*' }),
  async (req, res) => {
    const auth = req.headers.authorization;
    const m = typeof auth === 'string' ? /^Bearer\s+(.+)$/i.exec(auth.trim()) : null;
    const clientSecret = m ? m[1] : '';
    const sdpOffer = typeof req.body === 'string' ? req.body : '';
    if (!clientSecret || !sdpOffer.trim()) {
      return res.status(400).json({ error: 'missing_client_secret_or_sdp' });
    }
    try {
      const r = await fetch(OPENAI_TRANSLATION_CALLS, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${clientSecret}`,
          'Content-Type': 'application/sdp',
        },
        body: sdpOffer,
      });
      const answer = await r.text();
      return res.status(r.status).type('application/sdp').send(answer);
    } catch (e) {
      // eslint-disable-next-line no-console
      console.error('translation calls proxy', e);
      return res.status(502).json({ error: 'openai_unreachable' });
    }
  },
);

// Stripe webhook — needs the raw body buffer to verify the signature.
// MUST run before `express.json` below, otherwise the body gets parsed
// to a JS object and the HMAC over the original bytes fails.
app.post(
  '/api/stripe/webhook',
  express.raw({ type: 'application/json' }),
  async (req, res) => {
    const sig = req.headers['stripe-signature'];
    let event;
    try {
      event = verifyWebhook(req.body, sig);
    } catch (e) {
      // eslint-disable-next-line no-console
      console.error('[stripe webhook] signature failed:', e.message);
      return res.status(400).send(`Webhook Error: ${e.message}`);
    }
    try {
      await handleStripeEvent(event);
      return res.json({ received: true });
    } catch (e) {
      // eslint-disable-next-line no-console
      console.error('[stripe webhook] handler failed:', e);
      // Return 500 so Stripe retries.
      return res.status(500).json({ error: 'handler_failed' });
    }
  },
);

// RevenueCat webhook — credits Boost purchases (see revenuecat.js).
app.post(
  '/api/revenuecat/webhook',
  express.json({ limit: '256kb' }),
  async (req, res) => {
    if (!revenueCat.isConfigured()) {
      return res.status(503).json({ error: 'revenuecat_not_configured' });
    }
    if (!revenueCat.isAuthorized(req)) {
      return res.status(401).json({ error: 'unauthorized' });
    }
    try {
      const status = await revenueCat.handleEvent(req.body);
      return res.json({ received: true, status });
    } catch (e) {
      // eslint-disable-next-line no-console
      console.error('[revenuecat webhook] handler failed:', e);
      // 500 so RevenueCat retries; grant_boost is idempotent per transaction.
      return res.status(500).json({ error: 'handler_failed' });
    }
  },
);

// Analytics ingest — the app POSTs a batch of events here. Its own JSON
// parser (larger limit than the 16kb global below) so a full 50-event
// batch always fits. Registered before the global parser so this limit
// wins for this route.
app.post(
  '/api/events',
  express.json({ limit: '64kb' }),
  async (req, res) => {
    // Auth is optional: guests (invite-link callers, no Supabase account)
    // still produce analytics. A valid Bearer token → events are
    // attributed to that user; otherwise user_id stays null.
    const uid = await stripeAuthUserId(req);
    const events = Array.isArray(req.body?.events) ? req.body.events : [];
    try {
      const out = await ingestEvents(uid, events, countryFromReq(req));
      return res.json(out);
    } catch (e) {
      // eslint-disable-next-line no-console
      console.error('/api/events error', e);
      return res.status(500).json({ error: 'ingest_failed' });
    }
  },
);

app.use(express.json({ limit: '16kb' }));

app.get('/health', (_req, res) => {
  res.json({ ok: true, webUi: hasWebUi, voice: voiceStatus });
});

app.get('/api', (_req, res) => {
  res.json({
    service: 'livekit-translate',
    webUi: hasWebUi,
    routes: {
      health: 'GET /health',
      livekitToken: 'POST /livekit/token',
      translationSession: 'POST /translation/realtime/session',
      translationCalls: 'POST /translation/realtime/calls (SDP relay, Authorization: Bearer ephemeral)',
      translationVoice: 'POST /translation/voice (multipart audio → STT/translate/TTS)',
      egressAllowed: 'GET /livekit/egress/allowed (Authorization: Bearer <Supabase JWT>)',
      egressStart: 'POST /livekit/egress/start (dev-only, Authorization: Bearer <Supabase JWT>)',
      egressStop: 'POST /livekit/egress/stop (dev-only, Authorization: Bearer <Supabase JWT>)',
    },
  });
});

/**
 * POST /livekit/token
 * Body: { roomName, identity, displayName?, sourceLang?, targetLang? }
 * Participant metadata (for a future OpenAI Realtime bridge):
 * - sourceLang: this participant's spoken language (BCP-47). Translate the remote participant's speech into this language for this participant to hear.
 * - targetLang: the remote participant's spoken language (BCP-47). Translate this participant's speech into this language for the remote participant to hear.
 */
app.post('/livekit/token', _limToken, async (req, res) => {
  try {
    assertEnv();
  } catch (e) {
    return res.status(500).json({ error: 'server_misconfigured' });
  }

  const { roomName, identity, displayName, sourceLang, targetLang } = req.body || {};
  const room = sanitizeRoomName(roomName);
  const id = sanitizeIdentity(identity);
  if (!room || !id) {
    return res.status(400).json({ error: 'invalid_room_or_identity' });
  }

  // Guest-call rooms are joinable without a Supabase account, so they must
  // carry a valid, unexpired HMAC signature minted by POST /invite/create.
  // Regular `call-*` / `live-*` rooms are unaffected.
  if (room.startsWith(GUEST_ROOM_PREFIX)) {
    const { inviteSig, inviteExp } = req.body || {};
    if (!verifyInvite(room, inviteExp, inviteSig)) {
      return res.status(403).json({ error: 'invalid_or_expired_invite' });
    }
  } else {
    // Un salon `call-*` est nommé d'après les deux `profiles.id` (voir
    // CallLauncher.roomNameFor), donc son nom est devinable par quiconque a vu
    // les deux profils dans Discover. Sans ce contrôle, un tiers obtenait un
    // jeton `canSubscribe` sur l'appel d'autrui et écoutait la conversation.
    const caller = await resolveCaller(req, {
      sb: supabase(),
      required: CALL_TOKEN_REQUIRE_AUTH,
      route: 'POST /livekit/token',
    });
    if (!caller.allowed) {
      return res.status(401).json({ error: caller.reason });
    }
    // L'appelant doit être l'une des deux personnes nommées dans le salon.
    // Vérifié dès qu'une identité est connue — y compris en mode tolérant, où
    // un client à jour est donc déjà protégé.
    if (caller.uid && !roomBindsToUid(room, caller.uid)) {
      console.warn('[auth-gate] POST /livekit/token: salon étranger à l\'appelant, refusé');
      return res.status(403).json({ error: 'room_not_yours' });
    }
  }

  const name =
    typeof displayName === 'string' && displayName.length > 0 && displayName.length <= 64
      ? displayName.slice(0, 64)
      : undefined;

  const at = new AccessToken(LIVEKIT_API_KEY, LIVEKIT_API_SECRET, {
    identity: id,
    name,
    metadata: JSON.stringify({
      sourceLang: typeof sourceLang === 'string' ? sourceLang.slice(0, 16) : '',
      targetLang: typeof targetLang === 'string' ? targetLang.slice(0, 16) : '',
    }),
  });

  at.addGrant({
    roomJoin: true,
    room,
    canPublish: true,
    canSubscribe: true,
  });

  const token = await at.toJwt();

  return res.json({
    url: LIVEKIT_URL,
    token,
    roomName: room,
  });
});

/**
 * POST /invite/create
 * Auth: Authorization: Bearer <Supabase JWT> (the host must be signed in).
 * Mints a one-off guest-call room + a signed, time-limited invite. The host
 * shares the link; whoever opens it can join that room with no account.
 * Returns: { roomName, exp, sig, ttlMs }
 */
app.post('/invite/create', _limLite, async (req, res) => {
  const uid = await stripeAuthUserId(req);
  if (!uid) return res.status(401).json({ error: 'unauthenticated' });
  if (!INVITE_SIGNING_SECRET) {
    return res.status(500).json({ error: 'invite_signing_unconfigured' });
  }
  // 'guest-' + 24 hex chars = 30 chars — well inside the 3-64 room limit.
  const room = GUEST_ROOM_PREFIX + crypto.randomBytes(12).toString('hex');
  const exp = Date.now() + INVITE_TTL_MS;
  const sig = signInvite(room, String(exp));

  // Persist a short code → invite mapping so the shared link can be a
  // tiny `…/i/<code>` rather than carrying the room + 43-char signature
  // inline. Best-effort: if Supabase isn't configured the client falls
  // back to the long inline link.
  let code = null;
  const sb = supabase();
  if (sb) {
    try {
      code = newInviteCode();
      const { error } = await sb
        .from('guest_invites')
        .insert({ code, room, exp, sig });
      if (error) {
        console.error('[invite] store failed:', error.message);
        code = null;
      }
      // Opportunistic cleanup of expired rows — keeps the table tiny.
      sb.from('guest_invites')
        .delete()
        .lt('exp', Date.now())
        .then(() => {}, () => {});
    } catch (e) {
      console.error('[invite] store exception:', e);
      code = null;
    }
  }
  return res.json({ roomName: room, exp, sig, ttlMs: INVITE_TTL_MS, code });
});

/**
 * GET /livekit/egress/allowed
 * Auth: Authorization: Bearer <Supabase JWT>. Lets the call screen decide
 * whether to show the REC button WITHOUT a compile-time value — the
 * allow-list (EGRESS_ADMIN_EMAIL / EGRESS_ADMIN_EMAILS) lives in Railway, so
 * granting someone access is a Railway edit, not a new app build.
 * Returns: { allowed }
 */
app.get('/livekit/egress/allowed', _limLite, async (req, res) => {
  const email = await egressCallerEmail(req);
  return res.json({ allowed: Boolean(email) && egress.isEgressAdmin(email) });
});

/**
 * POST /livekit/egress/start
 * Auth: Authorization: Bearer <Supabase JWT> — must resolve to an
 * allow-listed account (EGRESS_ADMIN_EMAIL / EGRESS_ADMIN_EMAILS). Records
 * both call participants' video + audio into one file, uploaded straight to
 * Supabase Storage. Dev-only: used to capture footage for ads, never
 * exposed to regular users.
 * Body: { roomName }
 * Returns: { egressId }
 */
app.post('/livekit/egress/start', _limLite, async (req, res) => {
  const email = await egressCallerEmail(req);
  if (!email) return res.status(401).json({ error: 'unauthenticated' });
  if (!egress.isEgressAdmin(email)) {
    return res.status(403).json({ error: 'forbidden' });
  }
  const room = sanitizeRoomName((req.body || {}).roomName);
  if (!room) return res.status(400).json({ error: 'invalid_room' });
  try {
    const { egressId } = await egress.startEgress(room);
    return res.json({ egressId });
  } catch (e) {
    if (e.message === 'egress_unconfigured') {
      return res.status(500).json({ error: 'egress_unconfigured' });
    }
    console.error('[egress] start failed:', e);
    return res.status(500).json({ error: 'egress_start_failed' });
  }
});

/**
 * POST /livekit/egress/stop
 * Auth: same as /livekit/egress/start.
 * Body: { egressId }
 */
app.post('/livekit/egress/stop', _limLite, async (req, res) => {
  const email = await egressCallerEmail(req);
  if (!email) return res.status(401).json({ error: 'unauthenticated' });
  if (!egress.isEgressAdmin(email)) {
    return res.status(403).json({ error: 'forbidden' });
  }
  const egressId = (req.body || {}).egressId;
  if (typeof egressId !== 'string' || !egressId) {
    return res.status(400).json({ error: 'invalid_egress_id' });
  }
  try {
    await egress.stopEgress(egressId);
    return res.json({ ok: true });
  } catch (e) {
    console.error('[egress] stop failed:', e);
    return res.status(500).json({ error: 'egress_stop_failed' });
  }
});

/**
 * GET /livekit/egress/debug
 * Auth: X-Egress-Debug-Key header matching EGRESS_DEBUG_KEY — separate from
 * the Supabase-JWT gate on the other /livekit/egress routes, so this can be
 * queried from outside the app (curl) while diagnosing a recording that
 * "starts fine" client-side but never produces a file: start/stop only
 * confirm LiveKit ACCEPTED the job, never that the S3 upload worked.
 * Temporary — remove once the S3 config is confirmed working.
 */
app.get('/livekit/egress/debug', _limLite, async (req, res) => {
  const key = process.env.EGRESS_DEBUG_KEY;
  if (!key || req.headers['x-egress-debug-key'] !== key) {
    return res.status(404).end();
  }
  const testEmail = typeof req.query.email === 'string' ? req.query.email : null;
  try {
    const config = egress.debugConfig();
    // LiveKit's listEgress() doesn't reliably report file_results even for
    // uploads we've visually confirmed landed — so check the bucket itself
    // (service-role storage client, bypasses RLS) instead of trusting that
    // field.
    let bucketFiles = null;
    const sb = supabase();
    if (sb && config.s3Bucket) {
      const { data, error } = await sb.storage
        .from(config.s3Bucket)
        .list('recordings', { limit: 20, sortBy: { column: 'created_at', order: 'desc' } });
      bucketFiles = error
        ? { error: error.message }
        : data.map((f) => ({ name: f.name, size: f.metadata?.size ?? null, created_at: f.created_at }));
    }
    return res.json({
      config,
      // Same check /livekit/egress/allowed does, without needing a live
      // Supabase session token — pass ?email=... to simulate a given account.
      wouldAllow: testEmail ? egress.isEgressAdmin(testEmail) : null,
      jobs: await egress.listRecentEgress(),
      bucketFiles,
    });
  } catch (e) {
    return res.status(500).json({ error: e.message, config: egress.debugConfig() });
  }
});

/**
 * GET /invite/resolve?code=<code>
 * Public — resolves a short invite code back to { roomName, sig, exp } so
 * a `…/i/<code>` link can be opened with no account. 404 unknown,
 * 410 expired.
 */
app.get('/invite/resolve', async (req, res) => {
  const code = String(req.query.code || '').trim();
  if (!code) return res.status(400).json({ error: 'missing_code' });
  const sb = supabase();
  if (!sb) return res.status(500).json({ error: 'store_unconfigured' });
  try {
    const { data, error } = await sb
      .from('guest_invites')
      .select('room, exp, sig')
      .eq('code', code)
      .maybeSingle();
    if (error || !data) return res.status(404).json({ error: 'not_found' });
    if (Number(data.exp) < Date.now()) {
      return res.status(410).json({ error: 'expired' });
    }
    return res.json({
      roomName: data.room,
      sig: data.sig,
      exp: String(data.exp),
    });
  } catch (e) {
    console.error('[invite] resolve exception:', e);
    return res.status(500).json({ error: 'resolve_failed' });
  }
});

/**
 * POST /translation/realtime/session
 * Body: { outputLanguage: "fr", inputLanguage?: "en" }  (BCP-47; primary subtag is used)
 * Proxies OpenAI Realtime Translation client_secrets (short-lived key for WebRTC).
 */
app.post('/translation/realtime/session', _limTight, async (req, res) => {
  try {
    assertOpenAI();
  } catch (e) {
    return res.status(500).json({ error: 'openai_misconfigured' });
  }

  const raw = req.body?.outputLanguage;
  const tag = primaryLanguageTag(raw);
  if (!tag || !isReasonableLanguageTag(tag)) {
    return res.status(400).json({ error: 'invalid_output_language' });
  }

  // Optional client-provided source language — forwarded only if the env
  // gate is on. Validated independently so a malformed value cannot poison
  // the request.
  const inputTagCandidate = primaryLanguageTag(req.body?.inputLanguage);
  const inputTag =
    isReasonableLanguageTag(inputTagCandidate) ? inputTagCandidate : null;

  try {
    const audioInput = {};
    if (OPENAI_TRANSLATION_TRANSCRIBE) {
      audioInput.transcription = { model: 'gpt-realtime-whisper' };
    }
    if (OPENAI_TRANSLATION_NOISE_REDUCTION) {
      audioInput.noise_reduction = { type: 'near_field' };
    }
    if (OPENAI_TRANSLATION_VAD_THRESHOLD !== null) {
      audioInput.turn_detection = {
        type: 'server_vad',
        threshold: OPENAI_TRANSLATION_VAD_THRESHOLD,
        prefix_padding_ms: OPENAI_TRANSLATION_VAD_PREFIX_MS,
        silence_duration_ms: OPENAI_TRANSLATION_VAD_SILENCE_MS,
      };
    }
    if (OPENAI_TRANSLATION_PASS_INPUT_LANGUAGE && inputTag) {
      audioInput.language = inputTag;
    }

    const sessionPayload = {
      model: 'gpt-realtime-translate',
      audio: {
        ...(Object.keys(audioInput).length > 0 ? { input: audioInput } : {}),
        output: { language: tag },
      },
    };
    const r = await fetch(OPENAI_TRANSLATION_CLIENT_SECRETS, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${OPENAI_API_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        session: sessionPayload,
      }),
    });
    const text = await r.text();
    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch (_) {
      // eslint-disable-next-line no-console
      console.error('[xlate-session] non-JSON response', r.status, text.slice(0, 300));
      return res.status(502).json({ error: 'openai_bad_response', body: text.slice(0, 200) });
    }
    if (r.status >= 400) {
      // Surface the full OpenAI error body in server logs so we can see
      // exactly why the key was rejected (revoked, quota, model mismatch…).
      // eslint-disable-next-line no-console
      console.error('[xlate-session] OpenAI error', r.status, JSON.stringify(parsed).slice(0, 600));
      track({
        event: 'translation_session_failed',
        lang_to: tag,
        lang_from: inputTag || undefined,
        props: { status: r.status },
      });
    } else {
      // One translation session minted = the unit OpenAI Realtime bills
      // on. The dashboard turns the count + matching call durations into
      // the per-minute cost figure.
      track({
        event: 'translation_session',
        lang_to: tag,
        lang_from: inputTag || undefined,
        props: { model: 'gpt-realtime-translate' },
      });
    }
    return res.status(r.status).json(parsed);
  } catch (e) {
    // eslint-disable-next-line no-console
    console.error('translation session', e);
    return res.status(502).json({ error: 'openai_unreachable' });
  }
});

/**
 * POST /translation/text
 * Body: {
 *   text: "...",                       // message to translate (required)
 *   from?: "fr",                       // BCP-47 source primary subtag (optional)
 *   to: "en",                          // BCP-47 target primary subtag (required)
 *   history?: [                        // last N messages in the thread, oldest→newest
 *     { author: "me"|"peer", text: "...", lang?: "fr" }
 *   ],
 *   context?: {
 *     authorName?: string,             // sender display name
 *     authorGender?: "m"|"f"|"x",
 *     authorLang?: string,             // sender's native language
 *     peerName?: string,               // reader display name
 *     peerGender?: "m"|"f"|"x",
 *     peerLang?: string,               // reader's native language
 *     relationship?: string            // "couple"|"friends"|"dating"|"business"|...
 *   }
 * }
 * Returns: { translated: "..." }
 *
 * Context-aware message translation. Uses gpt-4.1 (full model) with the last
 * messages of the thread + speaker profiles so pronouns, in-jokes, gender
 * agreement, register (tu/vous) and ongoing references resolve correctly.
 * The system prompt is wrapped with `cache_control` so OpenAI caches it
 * across requests in the same 5-min window (~-50% on input tokens).
 */
app.post('/translation/text', _limChat, async (req, res) => {
  // La clé de CETTE route, pas celle d'OpenAI. Le garde-fou exigeait
  // OPENAI_API_KEY alors que la route tourne sur DeepSeek : il aurait refusé
  // un déploiement parfaitement configuré, et laissé passer celui qui n'a pas
  // la clé dont il se sert vraiment.
  if (!TRANSLATE_KEY) {
    return res.status(500).json({ error: 'translate_misconfigured' });
  }
  const rawText = typeof req.body?.text === 'string' ? req.body.text : '';
  const text = rawText.trim().slice(0, 4000);
  const from = primaryLanguageTag(req.body?.from);
  const to = primaryLanguageTag(req.body?.to);
  if (!text || !isReasonableLanguageTag(to)) {
    return res.status(400).json({ error: 'invalid_input' });
  }
  if (from && from === to) {
    return res.json({ translated: text });
  }
  // Set by the call path: this is a raw on-device STT transcript, not something
  // anyone typed. It both arms the repair rule and drops the chat-only rules —
  // see the prompt below.
  const isSpeech = req.body?.speech === true;

  // Sanitise the supplied history. Cap at last 10 messages, 400 chars each,
  // so a hostile or buggy client can't blow up the prompt size.
  const historyIn = Array.isArray(req.body?.history) ? req.body.history : [];
  const history = historyIn
    .slice(-10)
    .map((h) => {
      const author = h?.author === 'peer' ? 'peer' : 'me';
      const t = typeof h?.text === 'string' ? h.text.trim().slice(0, 400) : '';
      return t ? { author, text: t } : null;
    })
    .filter(Boolean);

  const ctx = (req.body?.context && typeof req.body.context === 'object')
    ? req.body.context
    : {};
  const safeStr = (v, max = 60) =>
    typeof v === 'string' ? v.trim().slice(0, max) : '';
  const safeGender = (v) =>
    v === 'm' || v === 'f' || v === 'x' ? v : '';
  const authorName = safeStr(ctx.authorName);
  const authorGender = safeGender(ctx.authorGender);
  const authorLang = primaryLanguageTag(ctx.authorLang);
  const peerName = safeStr(ctx.peerName);
  const peerGender = safeGender(ctx.peerGender);
  const peerLang = primaryLanguageTag(ctx.peerLang);
  const relationship = safeStr(ctx.relationship, 30);

  // Cacheable system prompt — kept generic and identity-free so OpenAI's
  // prompt cache hits across all users of the app. The per-conversation
  // context goes in the user turn so we don't bust the cache.
  const sys =
    `You are a professional chat-message translator. Translate the LAST ` +
    `message of the supplied conversation into the target language only. ` +
    `The conversation history is provided as context — do NOT retranslate it.\n\n` +
    `Rules:\n` +
    `- Resolve pronouns and elliptical references using the history.\n` +
    `- Match the register (formal / casual / flirty / slang) that a native ` +
    `speaker of the target language would naturally use given the relationship.\n` +
    `- When the relationship is not specified, DEFAULT to an informal, friendly ` +
    `register — tutoiement: "tu" in French, "du" in German, informal "you", etc. ` +
    `This is a casual social app where people meet and chat, never a formal one. ` +
    `Keep ONE register for the whole conversation so it never flips between ` +
    `"tu" and "vous" from one message to the next.\n` +
    `- Say it the way a native speaker actually would, not word-for-word. Drop ` +
    `literal politeness nouns ("優しい方" → "tu es gentille", not "tu es une ` +
    `personne gentille"; Korean 님, etc.) and reorder to sound natural.\n` +
    `- For gendered languages, use the correct grammatical gender for the ` +
    `speaker and the addressee.\n` +
    `- NEVER hedge with a parenthetical or slashed alternative: "content(e)", ` +
    `"nouveau/nouvelle", "allé(e) seul(e)" are forbidden. This text is read ` +
    `ALOUD by a speech voice, which pronounces the parenthesis and the slash. ` +
    `Pick the single most likely form and commit to it.\n` +
    `- When the context marks the input as speech recognition, treat it as a ` +
    `possibly-misheard transcript: expect phonetic errors and missing ` +
    `punctuation. Translate what the speaker MEANT. A word that makes no sense ` +
    `where it stands is far more likely a recognition error than a real ` +
    `utterance, so repair it from the surrounding context instead of ` +
    `translating the mis-hearing literally.\n` +
    // Chat only. Speech has no emoji, no @mention, no URL and no punctuation to
    // preserve — nobody pronounces an at-sign — so these two lines are ~31
    // tokens billed on every single spoken sentence for nothing. The system
    // prompt is ~80% of a call's input tokens, and gateways without a prompt
    // cache re-charge every one of them per sentence.
    (isSpeech
      ? ''
      : `- Preserve emojis, proper nouns, @mentions, #hashtags and URLs verbatim.\n` +
        `- Keep punctuation, capitalisation and message length close to the original.\n`) +
    `- If a phrase was already translated earlier in the conversation, ` +
    `reuse the same wording for consistency.\n` +
    `- If the last message is already in the target language, return it unchanged.\n` +
    `- Reply with the translated text ONLY — no quotes, no notes, no language tags, ` +
    `no markdown fences.`;

  const contextLines = [];
  if (from) contextLines.push(`Source language: ${from}`);
  contextLines.push(`Target language: ${to}`);
  // Set by the call path: the text is a raw on-device STT transcript, not
  // something the user typed. Arms the repair rule in the system prompt — chat
  // messages must NOT claim this, they are typed and mean exactly what they say.
  if (req.body?.speech === true) {
    contextLines.push(
      'Input: speech recognition (raw transcript — expect phonetic errors and no punctuation)',
    );
  }
  if (authorName || authorGender || authorLang) {
    contextLines.push(
      `Sender${authorName ? ` (${authorName})` : ''}: ` +
        [authorGender && `gender=${authorGender}`, authorLang && `native=${authorLang}`]
          .filter(Boolean)
          .join(', '),
    );
  }
  if (peerName || peerGender || peerLang) {
    contextLines.push(
      `Reader${peerName ? ` (${peerName})` : ''}: ` +
        [peerGender && `gender=${peerGender}`, peerLang && `native=${peerLang}`]
          .filter(Boolean)
          .join(', '),
    );
  }
  if (relationship) contextLines.push(`Relationship: ${relationship}`);

  const historyBlock = history.length
    ? '\n\n[Conversation history, oldest→newest]\n' +
      history
        .map((h) => `${h.author === 'me' ? 'Sender' : 'Reader'}: ${h.text}`)
        .join('\n')
    : '';

  const userMsg =
    `[Context]\n${contextLines.join('\n')}` +
    historyBlock +
    `\n\n[Last message to translate — translate THIS one only]\n${text}`;

  // Exactly this prompt already answered? Serve it: no upstream call, no wait.
  // The key covers the model, the rules and the whole user turn (languages,
  // genders, history, text), so a hit is the answer this request would get.
  const cacheKey = _textTranslateCache.keyOf([TRANSLATE_MODEL, sys, userMsg]);
  const cachedTranslation = _textTranslateCache.get(cacheKey);
  if (cachedTranslation !== undefined) {
    track({
      event: 'text_translation',
      lang_from: from || undefined,
      lang_to: to,
      props: {
        model: TRANSLATE_MODEL,
        chars: text.length,
        history_msgs: history.length,
        cache_hit: true,
      },
    });
    return res.json({ translated: cachedTranslation });
  }

  try {
    const r = await gatedFetch(`${TRANSLATE_BASE}/chat/completions`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${TRANSLATE_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        // Set by TRANSLATE_MODEL — see the provider block near the top. Measured
        // on the same 20 real sentences with this exact prompt: the large
        // engines never hedge and read 明日は早いから寝るね correctly, while the
        // small ones hedge about 1 time in 20 ("T'es venu(e) tout(e) seul(e)")
        // and can invert that sentence's meaning. Hence resolveGenderHedges()
        // below, and hence a variable rather than a hard-coded name: the trade
        // between the two is a business call, remade without touching this file.
        model: TRANSLATE_MODEL,
        ...(TRANSLATE_EFFORT ? { reasoning_effort: TRANSLATE_EFFORT } : {}),
        // Voir le bloc du haut : la réflexion cachée de DeepSeek est facturée
        // et n'a rien à apporter à une traduction. OpenAI refuse le champ.
        ...(TRANSLATE_IS_DEEPSEEK ? { thinking: { type: 'disabled' } } : {}),
        messages: [
          {
            role: 'system',
            // cache_control is an OpenAI extension: the array form is rejected
            // elsewhere, and other gateways cache automatically anyway.
            content: TRANSLATE_IS_OPENAI
              ? [{ type: 'text', text: sys, cache_control: { type: 'ephemeral' } }]
              : sys,
          },
          { role: 'user', content: userMsg },
        ],
        temperature: 0.2,
      }),
    });
    const body = await r.text();
    let parsed;
    try {
      parsed = JSON.parse(body);
    } catch (_) {
      return res
        .status(502)
        .json({ error: 'openai_bad_response', body: body.slice(0, 200) });
    }
    if (!r.ok) {
      return res.status(r.status).json({ error: 'openai_error', detail: parsed });
    }
    let translated = parsed?.choices?.[0]?.message?.content ?? '';
    if (typeof translated !== 'string') translated = '';
    translated = translated.trim();
    // Defensive: strip a leading/trailing pair of straight or smart quotes
    // some models still add despite the explicit instruction.
    translated = translated.replace(/^["“”'‘’]+|["“”'‘’]+$/g, '').trim();
    // Last line against "venu(e) tout(e) seul(e)" reaching a speech voice.
    translated = resolveGenderHedges(translated, authorGender, peerGender);

    track({
      event: 'text_translation',
      lang_from: from || undefined,
      lang_to: to,
      props: {
        // Le modèle qui a RÉELLEMENT répondu. C'était 'gpt-4.1' en dur, donc
        // l'analytique a annoncé gpt-4.1 pendant toute la durée où la route
        // pointait ailleurs — et pendant tout le temps où elle ne répondait
        // plus du tout.
        model: TRANSLATE_MODEL,
        chars: text.length,
        history_msgs: history.length,
        has_context: Boolean(authorGender || peerGender || relationship),
        prompt_tokens: parsed?.usage?.prompt_tokens ?? null,
        cached_tokens:
          parsed?.usage?.prompt_tokens_details?.cached_tokens ?? null,
        completion_tokens: parsed?.usage?.completion_tokens ?? null,
      },
    });
    // The engine answered nothing: hand the original text back as before (an
    // older app shows it), but SAY it is not a translation. Without the flag
    // the app cannot tell "nothing came back" from "this text translates to
    // itself" (an emoji, "ok", a name) — and it has to, because the second is
    // a real answer that must not be asked again.
    if (!translated) {
      return res.json({ translated: text, fallback: true });
    }
    // Only a real answer is remembered (an empty one is a failure).
    _textTranslateCache.set(cacheKey, translated);
    return res.json({ translated });
  } catch (e) {
    console.error('translation text', e);
    return res.status(502).json({ error: 'openai_unreachable' });
  }
});

/**
 * POST /translation/suggest — smart replies for the chat composer.
 * Body: { lang: "fr", history: [{ author: "me"|"peer", text }], name?: string }
 * Returns: { suggestions: ["Carrément ! 🙌", "Quelle heure ?", "😂"] }
 *
 * Three short replies the user could send to the LAST peer message (or, with an
 * empty history, three ice-breakers), written in `lang` (the language the user
 * writes in — the translation toggle handles the rest). Best effort: any failure returns an empty list, never an error the UI
 * has to explain.
 */
app.post('/translation/suggest', _limText, async (req, res) => {
  if (!TRANSLATE_KEY) return res.json({ suggestions: [] });
  const lang = primaryLanguageTag(req.body?.lang);
  if (!isReasonableLanguageTag(lang)) {
    return res.status(400).json({ error: 'invalid_input' });
  }
  const historyIn = Array.isArray(req.body?.history) ? req.body.history : [];
  const history = historyIn
    .slice(-8)
    .map((h) => {
      const author = h?.author === 'me' ? 'me' : 'peer';
      const t = typeof h?.text === 'string' ? h.text.trim().slice(0, 300) : '';
      return t ? { author, text: t } : null;
    })
    .filter(Boolean);
  // Two modes: an empty thread gets ice-breakers; otherwise it is only worth
  // suggesting when the person on the other side spoke last.
  const opener = history.length === 0;
  if (!opener && history[history.length - 1].author !== 'peer') {
    return res.json({ suggestions: [] });
  }
  const name =
    typeof req.body?.name === 'string' ? req.body.name.trim().slice(0, 40) : '';
  const sys = opener
    ? `You write conversation openers for a casual chat app where people ` +
      `meet and talk. The user is about to send the very first message to `+
      `someone. Propose exactly 3 different short messages to break the ice.\n\n` +
      `Rules:\n` +
      `- Write them in the language with code "${lang}".\n` +
      `- Informal, friendly register (tutoiement). Natural, like a real text.\n` +
      `- Each at most 6 words: a greeting, a light question and a compliment `+
      `or a fun hook make a good mix. Never creepy or pushy.\n` +
      `- Never hedge with a parenthesis or slash ("content(e)").\n` +
      `- Reply with a JSON array of 3 strings and NOTHING else.`
    : `You write quick-reply suggestions for a casual chat app where people ` +
    `meet and talk. Given a conversation, propose exactly 3 different short ` +
    `replies the user could send to the LAST message from the other person.\n\n` +
    `Rules:\n` +
    `- Write them in the language with code "${lang}".\n` +
    `- Informal, friendly register (tutoiement). Natural, like a real text.\n` +
    `- Each reply is at most 6 words. A question, a reaction and a short ` +
    `answer make a good mix; one may be a single emoji.\n` +
    `- Never hedge with a parenthesis or slash ("content(e)").\n` +
    `- Reply with a JSON array of 3 strings and NOTHING else.`;
  const userMsg = opener
    ? `Start a conversation with ${name || 'someone you just matched with'}.`
    : (name ? `The other person is ${name}.\n` : '') +
      '[Conversation, oldest→newest]\n' +
      history
        .map((h) => `${h.author === 'me' ? 'Me' : 'Them'}: ${h.text}`)
        .join('\n');
  try {
    const r = await gatedFetch(`${TRANSLATE_BASE}/chat/completions`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${TRANSLATE_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        model: TRANSLATE_MODEL,
        ...(TRANSLATE_EFFORT ? { reasoning_effort: TRANSLATE_EFFORT } : {}),
        ...(TRANSLATE_IS_DEEPSEEK ? { thinking: { type: 'disabled' } } : {}),
        messages: [
          { role: 'system', content: sys },
          { role: 'user', content: userMsg },
        ],
        temperature: 0.7,
        max_tokens: 120,
      }),
      // Best effort: never hold the request open on a slow provider.
      signal: AbortSignal.timeout(10000),
    });
    if (!r.ok) return res.json({ suggestions: [] });
    const parsed = await r.json().catch(() => null);
    let raw = parsed?.choices?.[0]?.message?.content ?? '';
    if (typeof raw !== 'string') raw = '';
    // Some models wrap the array in a fence: take the first [...] block.
    const m = raw.match(/\[[\s\S]*\]/);
    let list = [];
    try {
      list = JSON.parse(m ? m[0] : raw);
    } catch (_) {
      list = [];
    }
    const suggestions = (Array.isArray(list) ? list : [])
      .filter((s) => typeof s === 'string')
      .map((s) => s.trim().slice(0, 60))
      .filter(Boolean)
      .slice(0, 3);
    return res.json({ suggestions });
  } catch (e) {
    console.error('translation suggest', e);
    return res.json({ suggestions: [] });
  }
});


/**
 * Translate one transcript through Grok (/v1/chat/completions, OpenAI-compatible).
 * Returns { translated } on success, or { error, status, detail? } on failure.
 * When `from` is known and equals `to`, the transcript is returned unchanged.
 * Shared by the POST /translation/grok route and the realtime STT WebSocket.
 */
async function grokTranslateText({ transcript, from, to }) {
  if (from && from === to) return { translated: transcript };
  try {
    const sys =
      `You are a translation engine. Translate the user's text into ${to}` +
      `${from ? ` (it is in ${from})` : ''}. ` +
      `Use an informal, friendly register — tutoiement: "tu" in French, "du" in ` +
      `German, informal "you", etc. This is a casual social app where people ` +
      `meet and chat, never a formal one; do NOT use "vous" / formal forms. ` +
      `Say it the way a native speaker actually would, not word-for-word — drop ` +
      `literal politeness nouns and reorder to sound natural in the target language. ` +
      `Reply with the translation ONLY — no quotes, no notes, no language tags.`;
    const r = await fetch(`${GROK_BASE}/chat/completions`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${GROK_API_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        model: GROK_TRANSLATE_MODEL,
        messages: [
          { role: 'system', content: sys },
          { role: 'user', content: transcript },
        ],
        temperature: 0.2,
      }),
    });
    const body = await r.text();
    if (!r.ok) {
      console.error('grok translate error', r.status, body.slice(0, 300));
      return { error: 'grok_translate_error', status: 502, detail: body.slice(0, 300) };
    }
    const parsed = JSON.parse(body);
    let out = parsed?.choices?.[0]?.message?.content ?? '';
    if (typeof out !== 'string') out = '';
    out = out.trim().replace(/^[“”’"']+|[“”’"']+$/g, "").trim();
    // Strip Grok confidence markers that leak into translation output (e.g. \confidence{80}).
    out = out.replace(/\\confidence\{[^}]*\}/gi, '').trim();
    return { translated: out || transcript };
  } catch (e) {
    console.error('grok translate throw', e);
    return { error: 'grok_translate_unreachable', status: 502 };
  }
}

/**
 * Synthesize speech through Grok (/v1/tts → mp3). Returns { audio: Buffer } on
 * success, or { error, status, detail? } on failure. Shared by the POST route
 * and the realtime STT WebSocket.
 */
async function grokSynthesizeSpeech({ text, voice, lang }) {
  try {
    const ttsBody = { text, voice_id: voice, language: lang };
    if (GROK_TTS_MODEL) ttsBody.model = GROK_TTS_MODEL;
    const r = await fetch(`${GROK_BASE}/tts`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${GROK_API_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(ttsBody),
    });
    if (!r.ok) {
      const errText = await r.text();
      console.error('grok tts error', r.status, errText.slice(0, 300));
      return { error: 'grok_tts_error', status: 502, detail: errText.slice(0, 300) };
    }
    const audio = Buffer.from(await r.arrayBuffer());
    if (audio.length === 0) return { error: 'grok_tts_empty', status: 502 };
    return { audio };
  } catch (e) {
    console.error('grok tts throw', e);
    return { error: 'grok_tts_unreachable', status: 502 };
  }
}

// ─── Transcript repair for weak-STT languages (POST /translation/fix) ─────
//
// The on-device translator (Hy-MT2 1.25-bit) needs a CLEAN sentence. It is fine
// where Whisper is strong (fr, en, es, ja, de, it, pt, nl, ru, pl, zh, ko), but
// on lower-resource languages Whisper drops diacritics and glues words, and the
// 1.8B has no capacity to repair that: measured, it either invents a fluent
// wrong sentence or echoes the input untranslated.
//
// So the phone sends the raw transcript here first. Two modes:
//   `to` absent  → repair only; the phone then translates on-device (free).
//   `to` present → repair AND translate; for the ~66 languages Whisper knows
//                  but Hy-MT2 does not speak at all, where the phone can do
//                  nothing useful with the text.
//
// ONE engine, and only this one. Measured over 4 languages (lv, et, el, sw) on
// realistic Whisper noise, deepseek-v4-flash matched the big incumbent exactly
// (16/16 both) at 1/16th the price, so paying for a second vendor by default
// bought nothing.
//
// It used to escalate to that incumbent whenever flash declined, on the theory
// that the case was rare. It was not: on a real call it fired on 3 of 10
// phrases and cost ~2.2 s each — a chain of THREE sequential requests, because
// the code could not tell "the model refused" from "the stream dropped" and
// re-asked the same question before escalating. Production could not reproduce
// a single decline on the same sentences minutes later, so what actually fired
// it was an upstream wobble, not the text.
//
// Nothing replaces it. When the repair prompt declines, the phrase is dropped
// and the call stays quiet — that is the point of the UNCLEAR sentinel, and
// coaxing an answer out of unreadable audio only buys an invented sentence
// spoken in someone's voice.
// Déclarés en haut du fichier (bloc « The one engine »), parce que la route de
// texte s'en sert aussi maintenant et qu'un `const` ne remonte pas.
const FIX_KEY = DEEPSEEK_KEY;
const FIX_BASE = DEEPSEEK_BASE;
const FIX_MODEL = DEEPSEEK_MODEL;

/** The sentinel a model returns rather than inventing. Never spoken aloud. */
const FIX_UNCLEAR = 'UNCLEAR';

// Test switch. When '1', the WEB clip route additionally runs the repair prompt
// over its Whisper transcript and logs whether a WORD changed — the same
// repair-vs-translate measurement the native path prints to its debug overlay,
// but on the web, so it can be gathered with no device build. Off by default:
// it costs one extra cheap call per segment and changes nothing the peer hears.
const CLIP_REPAIR_PROBE = process.env.CLIP_REPAIR_PROBE?.trim() === '1';

// The prompt must name the language in ENGLISH, not pass the tag through.
// Measured: with "a transcription in lt" the repair degraded badly — Vietnamese
// invented a word ("Cho thứ bảy", Saturday) and Lithuanian guessed instead of
// declining; with "in Lithuanian" both behave. The language is the single
// biggest hint the model has. Intl covers all 99 of Whisper's languages, so no
// hand-maintained table can fall out of date.
const _fixLangNames = new Intl.DisplayNames(['en'], { type: 'language' });
function fixLanguageName(tag) {
  if (!tag) return '';
  try {
    return _fixLangNames.of(tag) || tag;
  } catch {
    return tag;
  }
}

// Per-language rules, appended to the repair prompt. Each one earned its place
// on a measured failure: without them Polish scored 8/10, Italian 8/10, German
// 9/10, Czech 8/10 on the same sentences. Keyed by primary tag, so a regional
// variant (pt-BR, zh-Hant) still gets its rule.
const FIX_HINTS = {
  // French liaison hides where one word ends and the next begins, so the
  // recogniser cuts between the sounds and lands on REAL words that happen to
  // fit nowhere: "ton loyer" -> "ton roi", "du judo" -> "du jeu doit",
  // "du Doliprane" -> "du doli prenne". Measured against production without
  // this rule, three of those five recover on context alone and "roi" does not
  // — the sentence stays grammatical, so nothing contradicts it. Same shape as
  // the Japanese rule below: name the failure mode and the sound stays fixed
  // while the letters move.
  //
  // What it cannot do: recover a cut that produces a coherent sentence.
  // "Champ de Mars" heard as "en mars" is gone — "on se retrouve en mars devant
  // la tour" is perfectly ordinary French, and no rule reaches it.
  // Short on purpose, and measured: the long version below it earned nothing.
  // Cached prompt tokens stop at 128 no matter how long the prompt runs, so
  // every token past that is billed at the full rate on EVERY call — a longer
  // rule is simply a more expensive one. Cut from ~55 tokens to ~20, the repairs
  // are identical (5/5, "roi" -> "loyer" included) and the refusals are
  // identical, for ~33 fewer billed tokens per call: ~$4.4k -> ~$3.1k per
  // million hour-long calls. Do not grow it back without re-measuring both.
  // Texte dans fix_rules.js : liaison + « le français parlé n'est pas faux »
  // (OK, ouais, « je sais pas » restent tels quels), 2026-12-06.
  fr: FR_HINT,
  de: '\nGerman: umlauts change the word (nutzen/nützen, schon/schön).',
  it: '\nItalian: a final accented vowel marks the passato remoto (lasciò, tornò); '
    + 'without it the verb becomes present tense.',
  nl: "\nDutch: één = the number one, een = the article 'a'.",
  pl: '\nPolish: the endings ę/ą carry the person of the verb — never change them. '
    + 'Leave quoted foreign names as they are.',
  cs: '\nCzech: keep diminutives. Never expand an abbreviation or a currency.',
  tr: '\nTurkish: respect vowel harmony and ı/i. When two words were glued, split '
    + 'them back into the ORIGINAL verb.',
  ko: '\nKorean: 띄어쓰기 (spacing) is wrong constantly — re-space it. Check 받침 '
    + 'and the particles.',
  ja: '\nJapanese: wrong KANJI for the right sound (同音異義語). A word that does not '
    + 'fit is a conversion error — swap it for the homophone that does, same reading.',
};

const _cjk = /[぀-ヿ㐀-䶿一-鿿가-힯]/;

/**
 * Does this utterance need the repair step, or is plain translation enough?
 *
 * Measured over 12 languages x {short,long} x {clean,damaged}: plain translation
 * matches the repair prompt everywhere EXCEPT two pockets.
 *
 *  - Japanese, at any length. When the recogniser picks a wrong kanji that is
 *    itself a real word, nothing in the sentence contradicts it: 橋 (bridge) for
 *    箸 (chopsticks) survived a full sentence about the meal going cold and came
 *    out "can you pass me that bridge". Context does not rescue it; only the
 *    explicit instruction to look for a homophone does.
 *  - Short utterances in any language. With no surrounding words to disambiguate,
 *    "boi a aserlo aora" became "Bois-le à soir" and "er is maar een manier"
 *    became "c'est une façon de parler" — not approximations, plain nonsense.
 *
 * Everywhere else the translator repairs implicitly and, unasked, produces
 * markedly more natural speech: told to repair first it stays glued to the
 * source ("Regarde" for Guarda, where plain translation says "Écoute").
 *
 * The threshold is deliberately generous. Erring towards repair costs a fraction
 * of a cent; erring the other way ships "Bois-le à soir" to a speech voice.
 */
function fixNeedsRepair(fromTag, text) {
  if (fromTag === 'ja') return true;
  const short = _cjk.test(text)
    ? text.length < 50
    : text.trim().split(/\s+/).length < 30;
  return short;
}

/**
 * Repair AND translate, in ONE call, forced through JSON.
 *
 * The JSON is not cosmetic. Asked to "repair, then translate" in prose the model
 * silently skips the repair and translates the mis-hearing — 0/6 on Japanese
 * homophones. Made to EMIT the repaired sentence in a "fixed" field it cannot
 * skip the step, and the same six pass 6/6. That field is billed output we throw
 * away; it is the price of the repair actually happening.
 */
function fixRepairPrompt({ text, fromName, toName, hint, gender, hedge, doubt }) {
  return (
    `Raw speech recognition, ${fromName}. Sounds right, letters often wrong.\n`
    + `Repair it (accents, word boundaries, and any word that does not fit -> the `
    + `HOMOPHONE that does)${hint}, then translate the repaired sentence into `
    + `natural spoken ${toName}.${gender}${hedge}\n`
    + `Return ONLY this JSON: `
    + `{"fixed":"<repaired ${fromName}>","out":"<${toName}>"}\n`
    // The decline must live INSIDE the JSON. Asked for the sentinel as a bare
    // string next to a JSON schema, the model never reaches for it: measured on
    // unreadable input, 0/9 declines against 9/9 for the old prose prompt, and
    // instead it invents fluently ("xqzptl vbnmwq zzzrt" -> "Ferraille,
    // civilisation, effronté") or apologises IN the target language, which a
    // speech voice then reads aloud as if the caller had said it. The cause is
    // the JSON itself: forcing the model to fill both fields is exactly what
    // makes the repair happen, and it removes the option of saying nothing.
    // Give the refusal a shape the format allows and it comes back: 3/3.
    + `If you cannot read it with confidence, do not guess — return exactly `
    + `{"fixed":"${FIX_UNCLEAR}","out":"${FIX_UNCLEAR}"}\n\n${text}${doubt}`
  );
}

/**
 * The recogniser's own doubt, appended AFTER the transcript.
 *
 * A speech recogniser does not pick a sentence, it ranks several and hands over
 * the top one. Those runners-up are the difference between repairing a frozen
 * string and knowing where the audio was ambiguous: given "j'ai rendez-vous chez
 * le cardiologie" with "cardiologue" ranked just below, the model has the
 * evidence to choose; given the winner alone it can only guess from context.
 *
 * Three rules earn their place:
 *  - It goes LAST, after the text. The instruction block above is identical on
 *    every call and is what the provider caches; anything variable inserted into
 *    it would move the prefix and multiply the input bill.
 *  - The alternatives are labelled as MISHEARINGS of one utterance, not as
 *    choices. Offered as a menu, a model picks the fluent one over the true one.
 *  - It is emitted only when the recogniser actually reported something. Silence
 *    here means "no information" (the ONNX engines produce none, and Apple
 *    scores no words on some on-device assets) — never "it was certain", which
 *    would be a false signal to trust the transcript.
 */
function fixDoubtBlock(alternatives, lowConfidence) {
  const parts = [];
  if (alternatives.length) {
    parts.push(
      `\n\nThe recogniser also heard this same audio as, in order of its own `
      + `confidence:\n`
      + alternatives.map((a) => `- ${a}`).join('\n')
      + `\nThese are rival MISHEARINGS of one utterance, not options to choose `
      + `from freely: use them only as evidence of which sounds were ambiguous.`,
    );
  }
  if (lowConfidence.length) {
    parts.push(
      `\n\nIt was least sure of: ${lowConfidence.join(', ')}. `
      + `Those words are the likeliest to be wrong.`,
    );
  }
  return parts.join('');
}

/** Translate only — for the long, non-Japanese majority. Half the tokens. */
function fixTranslatePrompt({ text, toName, gender, hedge }) {
  return (
    `Translate into natural spoken ${toName}, the way a person really talks on a `
    + `call.${gender}${hedge} Never explain. Return ONLY the translation.\n\n${text}`
  );
}

/** Repair only, same language — the phone translates it itself afterwards. */
function fixRepairOnlyPrompt({ text, fromName, hint, doubt }) {
  return (
    `Raw speech recognition, ${fromName}. Sounds right, letters often wrong.\n`
    + `Repair it (accents, word boundaries, and any word that does not fit -> the `
    + `HOMOPHONE that does)${hint}. Same language, same meaning, nothing added.\n`
    + `If you are not sure, output exactly ${FIX_UNCLEAR}. Return ONLY the text.`
    + `\n\n${text}${doubt}`
  );
}

/**
 * "speaker: woman. listener: man." — telegraphic on purpose. Measured against
 * the sentence form ("The speaker is a woman."): same accuracy, one token less.
 * Worth its place: it is what makes 疲れた come out "fatiguée" rather than
 * "fatigué", and it fixes the ADDRESSEE too ("tu as l'air fatiguée") on source
 * languages that carry no gender at all.
 */
function fixGenderPhrase(authorGender, peerGender) {
  const parts = [];
  if (authorGender === 'm') parts.push('speaker: man.');
  if (authorGender === 'f') parts.push('speaker: woman.');
  if (peerGender === 'm') parts.push('listener: man.');
  if (peerGender === 'f') parts.push('listener: woman.');
  return parts.length ? ` ${parts.join(' ')}` : '';
}

/**
 * Pull the translation out of the repair route's JSON.
 *
 * Returns '' when nothing usable came back, which the caller turns into
 * `unclear` — the utterance is dropped rather than spoken. That is the right
 * failure: this text goes straight to a speech voice, and the raw JSON braces or
 * a stray "fixed" field would be read ALOUD.
 */
function fixUnwrapJson(raw) {
  const pick = (s) => (typeof s === 'string' && s.trim() ? s.trim() : '');
  const salvage = (key) => {
    // Truncated by max_tokens, or an unescaped quote inside the sentence: the
    // value is still there and readable even when the object never closed.
    const s = raw.match(new RegExp(`"${key}"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"`));
    return s
      ? s[1].replace(/\\(["\\/])/g, '$1').replace(/\\n/g, ' ').trim()
      : '';
  };
  const m = raw.match(/\{[\s\S]*\}/);
  if (m) {
    try {
      const j = JSON.parse(m[0]);
      const out = pick(j?.out);
      if (out) return { out, fixed: pick(j?.fixed) };
    } catch (_) { /* fall through to the salvage below */ }
    return { out: salvage('out'), fixed: salvage('fixed') };
  }
  // No JSON at all. Some models answer the bare sentence; accept it, but only if
  // it is a single line — anything else is commentary we must not speak.
  const t = raw.trim();
  return { out: t && !t.includes('\n') ? t : '', fixed: '' };
}

/** One OpenAI-compatible chat call. Returns the trimmed content, or null. */
async function fixCall({ base, key, model, prompt, noThink }) {
  const body = {
    model,
    messages: [{ role: 'user', content: prompt }],
    temperature: 0,
    // The repair route emits the repaired sentence AND the translation, so it
    // needs roughly twice the room of a bare translation. Only tokens actually
    // produced are billed, so a generous ceiling costs nothing and a tight one
    // truncates the JSON mid-sentence on the longest utterances.
    max_tokens: 800,
  };
  // DeepSeek v4 reasons by default and BILLS the hidden thinking: measured, the
  // same repair cost 131 output tokens instead of 16, ran 2x slower, and on one
  // sentence the reasoning ate the whole max_tokens and returned EMPTY. OpenAI
  // rejects the field, so it is sent only to the cheap host.
  if (noThink) body.thinking = { type: 'disabled' };
  const r = await gatedFetch(`${base}/chat/completions`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  const raw = await r.text();
  if (!r.ok) {
    console.error('fix error', model, r.status, raw.slice(0, 200));
    return null;
  }
  let out = JSON.parse(raw)?.choices?.[0]?.message?.content;
  if (typeof out !== 'string') return null;
  return out.trim().replace(/^[“”’"']+|[“”’"']+$/g, '').trim();
}

// A complete sentence to flush: CJK terminators (。！？…) need no trailing space;
// Latin ones (.!?) do, so a decimal or "Mr." is not split mid-number.
const _fixSentenceEnd = /([.!?][)"'”’]?\s)|([。！？…]+["'”’)\]】」』]?)/;

/**
 * Stream a DeepSeek reply and hand back one whole SENTENCE at a time.
 *
 * The only thing that shortens a LONG turn's latency: the peer starts hearing
 * sentence 1 while sentence 2 is still being written, instead of waiting for the
 * whole paragraph. Handles both response shapes:
 *   - `json:false` — the `translate` route returns plain text; flush its
 *     sentences directly.
 *   - `json:true`  — the `repair` route returns {"fixed":…,"out":…}; the value
 *     of "out" is pulled out of the JSON as it streams and its sentences flushed.
 *     ("fixed" is written first — it is what forces the repair to happen — so the
 *     first French sentence only starts once the repaired source is out, but the
 *     rest still streams.)
 * Returns the full raw content; sentences arrive via [onSentence].
 */
async function fixStreamSentences({
  base, key, model, prompt, noThink, json, onSentence, onUsage,
}) {
  const body = {
    model, messages: [{ role: 'user', content: prompt }],
    temperature: 0, max_tokens: 800, stream: true,
    // A stream reports no token counts unless asked: the provider then appends
    // one final chunk carrying `usage` and no choices. We want it for
    // `prompt_cache_hit_tokens` — the instruction block is byte-identical on
    // every call and sits before the variable text, so it SHOULD be served from
    // cache at 1/50th the input price. That is the difference between a ceiling
    // of ~$12.5k and ~$5k per million hour-long calls, and it had been assumed
    // rather than observed. Costs one extra SSE chunk.
    stream_options: { include_usage: true },
  };
  if (noThink) body.thinking = { type: 'disabled' };
  const r = await gatedFetch(`${base}/chat/completions`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  if (!r.ok || !r.body) {
    console.error('fix stream error', model, r.status);
    return '';
  }
  const reader = r.body.getReader();
  const decoder = new TextDecoder();
  let sse = '';       // raw SSE line buffer
  let full = '';      // every content delta, returned for logging/fallback
  let flushed = 0;    // chars of the TARGET text already emitted as sentences

  // Emit every complete sentence in `str`; with `tail`, emit the leftover too.
  // Returns how many chars were consumed, so the caller can advance its cursor.
  const flushFrom = (str, tail) => {
    let rest = str, consumed = 0, m;
    while ((m = rest.match(_fixSentenceEnd))) {
      const end = m.index + m[0].length;
      const s = rest.slice(0, end).trim();
      if (s) onSentence(s);
      consumed += end;
      rest = rest.slice(end);
    }
    if (tail) {
      const t = rest.trim();
      if (t) onSentence(t);
      consumed += rest.length;
    }
    return consumed;
  };

  // The (possibly partial) value of the "out" JSON field within `full`.
  const outValue = () => {
    const m = full.match(/"out"\s*:\s*"/);
    if (!m) return null;
    let i = m.index + m[0].length, val = '', closed = false;
    while (i < full.length) {
      const c = full[i];
      if (c === '\\') {
        const n = full[i + 1];
        if (n === undefined) break; // escape split across chunks — wait for more
        val += (n === 'n' || n === 't') ? ' ' : n;
        i += 2;
        continue;
      }
      if (c === '"') { closed = true; break; }
      val += c; i += 1;
    }
    return { val, closed };
  };

  const pump = (final) => {
    if (json) {
      const o = outValue();
      if (o) flushed += flushFrom(o.val.slice(flushed), o.closed || final);
    } else {
      flushed += flushFrom(full.slice(flushed), final);
    }
  };

  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    sse += decoder.decode(value, { stream: true });
    let nl;
    while ((nl = sse.indexOf('\n')) >= 0) {
      const line = sse.slice(0, nl).trim();
      sse = sse.slice(nl + 1);
      if (!line.startsWith('data:')) continue;
      const data = line.slice(5).trim();
      if (data === '[DONE]') continue;
      let chunk;
      try { chunk = JSON.parse(data); } catch { continue; }
      // The usage chunk arrives last and carries no choices — read it before
      // the delta check below drops it.
      if (chunk?.usage && onUsage) onUsage(chunk.usage);
      const delta = chunk?.choices?.[0]?.delta?.content;
      if (typeof delta !== 'string' || !delta) continue;
      full += delta;
      pump(false);
    }
  }
  pump(true);
  return full.trim();
}

/**
 * Measure, without changing anything, whether the recogniser actually erred.
 *
 * Runs the EXACT repair prompt the native path uses (JSON-forced, so the model
 * cannot silently skip the repair) over a Whisper transcript, then compares the
 * repaired source against the original — words only, spacing and punctuation
 * stripped, for the reason spelled out on TranscriptFix.repaired: Korean spacing
 * is wrong almost always and means nothing, a swapped homophone is the signal.
 *
 * Logs one line per segment and returns the verdict; never throws, never affects
 * the translation the caller returns. whisper-1 here is large-v2, STRONGER than
 * the ~244 MB model on the phone, so this is a LOWER bound on the device error
 * rate — if even this transcribes cleanly, expect a little more noise on-device.
 */
async function repairProbe({ transcript, from, to }) {
  try {
    const fromName = fixLanguageName(from);
    const toName = fixLanguageName(to) || 'English';
    if (!fromName) return null;
    const prompt = fixRepairPrompt({
      text: transcript,
      fromName,
      toName,
      hint: FIX_HINTS[from] || '',
      gender: '',
      hedge: '',
    });
    const raw = await fixCall({
      base: FIX_BASE, key: FIX_KEY, model: FIX_MODEL, prompt, noThink: true,
    });
    if (!raw) return null;
    const { fixed } = fixUnwrapJson(raw);
    if (!fixed || fixed.toUpperCase().startsWith(FIX_UNCLEAR)) {
      console.log(`[repair-probe] unclear   ${from} "${transcript.slice(0, 60)}"`);
      return null;
    }
    const strip = (s) => s.replace(/[\s.,!?;:、。！？「」『』]/gu, '');
    const changed = strip(fixed) !== strip(transcript);
    console.log(
      `[repair-probe] ${changed ? 'MOT-CHANGE' : 'sans-effet'} ${from} `
      + `"${transcript.slice(0, 60)}"${changed ? ` -> "${fixed.slice(0, 60)}"` : ''}`,
    );
    return { fixed, repaired: changed };
  } catch (e) {
    console.error('[repair-probe] failed', e?.message || e);
    return null;
  }
}

// ── Journal des phrases d'appel ─────────────────────────────────────────────
// Pour juger la précision d'une traduction quand les deux personnes ne parlent
// pas la même langue : on garde, phrase par phrase, ce que le micro a compris,
// la phrase réparée et la traduction. Depuis le 2026-12-19 : pour toute personne
// que l'app a PRÉVENUE (`log: true`) et qui ne l'a pas coupé ; sinon seulement
// les comptes de test de `call_debug_users` (migration 0076). La règle est dans
// fix_rules.js (phraseLogUid). Promis dans la politique de confidentialité :
// 7 jours, et effacé avec le compte ([purgeCallLog], toutes les heures).
const CALL_LOG_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
let _callDebugUsers = { at: 0, ids: new Set() };
async function callDebugUserIds(sb) {
  if (Date.now() - _callDebugUsers.at < 60_000) return _callDebugUsers.ids;
  let ids = new Set();
  try {
    const { data, error } = await sb.from('call_debug_users').select('user_id').limit(200);
    if (!error) ids = new Set((data || []).map((r) => r.user_id));
  } catch { /* table absente : rien n'est journalisé */ }
  _callDebugUsers = { at: Date.now(), ids };
  return ids;
}
function logCallPhrase(row) {
  const { log, callerUid, bodyUid } = row.who || {};
  if (log === false) return;
  const sb = supabase();
  if (!sb) return;
  Promise.resolve().then(async () => {
    const debugIds = await callDebugUserIds(sb);
    const uid = phraseLogUid({ log, callerUid, bodyUid, debugIds });
    if (!CALL_LOG_UUID.test(uid)) return;
    await sb.from('call_phrase_log').insert({
      user_id: uid,
      from_lang: row.from || null,
      to_lang: row.to || null,
      heard: String(row.heard || '').slice(0, 1000),
      repaired: String(row.repaired || '').slice(0, 1000),
      translated: String(row.translated || '').slice(0, 2000),
      route: row.route || null,
      engine: row.engine || null,
      unclear: !!row.unclear,
    });
  }).catch(() => {});
}

/**
 * Efface les phrases de plus de 7 jours et celles des comptes supprimés.
 *
 * Sur une minuterie, et non plus au passage d'une nouvelle phrase : sans appel,
 * rien ne s'effaçait. La table n'a pas de clé vers `profiles`, d'où le second
 * tri ; une lecture ratée n'efface rien.
 */
async function purgeCallLog() {
  const sb = supabase();
  if (!sb) return;
  const { error: oldErr } = await sb.from('call_phrase_log').delete()
    .lt('created_at', new Date(Date.now() - 7 * 86400_000).toISOString());
  if (oldErr) throw oldErr;
  const uids = new Set();
  for (let from = 0; ; from += 1000) {
    const { data, error } = await sb.from('call_phrase_log').select('user_id')
      .order('id').range(from, from + 999);
    if (error) throw error;
    for (const r of data) uids.add(r.user_id);
    if (data.length < 1000) break;
  }
  const ids = [...uids];
  for (let i = 0; i < ids.length; i += 100) {
    const part = ids.slice(i, i + 100);
    const { data, error } = await sb.from('profiles').select('id').in('id', part);
    if (error) throw error;
    const alive = new Set(data.map((p) => p.id));
    const gone = part.filter((id) => !alive.has(id));
    if (gone.length) {
      const { error: e } = await sb.from('call_phrase_log').delete().in('user_id', gone);
      if (e) throw e;
    }
  }
}
if (supabase()) {
  const runPurge = () => purgeCallLog()
    .catch((e) => console.error('[call-log] purge', e?.message || e));
  setTimeout(runPurge, 30_000).unref?.();
  setInterval(runPurge, 3600_000).unref?.();
}

/**
 * POST /translation/fix  (application/json)
 * Body: { text, from, to?, context?: { authorGender, peerGender }, uid? }
 *   →  { text, engine, unclear }
 *
 * `unclear: true` means no model could read the transcript with confidence. The
 * caller must DROP the utterance — speaking a plausible invention is worse than
 * silence, because it is fluent and nobody can tell it is wrong.
 */
app.post('/translation/fix', _limText, async (req, res) => {
  const rawText = typeof req.body?.text === 'string' ? req.body.text : '';
  const text = rawText.trim().slice(0, 1000);
  const from = primaryLanguageTag(req.body?.from);
  const to = primaryLanguageTag(req.body?.to);
  if (!text || !isReasonableLanguageTag(from)) {
    return res.status(400).json({ error: 'invalid_input' });
  }
  if (!FIX_KEY && !OPENAI_API_KEY) {
    return res.status(500).json({ error: 'fix_misconfigured' });
  }

  // « OK » seul : valable dans toutes les langues, jamais réparé ni refusé.
  // Avant, le modèle le jugeait incompréhensible (« OK » n'est pas un mot
  // français) et la phrase était supprimée : rien n'était traduit ni prononcé.
  if (isBareOk(text)) {
    const out = 'OK';
    if (req.body?.stream === true) {
      res.set({ 'Content-Type': 'application/x-ndjson; charset=utf-8', 'Cache-Control': 'no-cache' });
      res.write(`${JSON.stringify({ out })}\n`);
      res.write(`${JSON.stringify({
        done: true, engine: 'rule', route: 'ok-shortcut', fixed: text, unclear: false,
        hit: 0, miss: 0, outTok: 0,
      })}\n`);
      return res.end();
    }
    return res.json({ text: out, fixed: text, engine: 'rule', route: 'ok-shortcut', unclear: false });
  }

  const ctx = (req.body?.context && typeof req.body.context === 'object')
    ? req.body.context : {};
  const g = (v) => (v === 'm' || v === 'f' ? v : '');
  const authorGender = g(ctx.authorGender);
  const peerGender = g(ctx.peerGender);

  // Journal des phrases : qui, et avec quelle permission (voir plus haut).
  const logWho = {
    log: req.body?.log,
    callerUid: req.callerUid || '',
    bodyUid: typeof req.body?.uid === 'string' ? req.body.uid.trim() : '',
  };

  const fromName = fixLanguageName(from);
  const toName = to && to !== from ? fixLanguageName(to) : '';
  const hint = FIX_HINTS[from] || '';
  const gender = fixGenderPhrase(authorGender, peerGender);
  // The hedge ban costs ~12 tokens on EVERY utterance, and naming the genders
  // already prevents hedging — across the gendered test cases, not one hedge came
  // back. So it is spent only when we genuinely do not know who is speaking, which
  // is the only case where the model has a reason to write "ravi(e)" and the
  // speech voice a reason to pronounce the parenthesis.
  const hedge = (authorGender || peerGender)
    ? ''
    : ' Never write a gender hedge like "ravi(e)" — pick one form.';

  // The recogniser's runners-up and its shakiest words, when the caller's engine
  // reports them (the OS recognisers do; the bundled ONNX one cannot). Capped
  // hard: this is untrusted text from a phone, it lands inside a prompt, and an
  // unbounded list would both blow up the bill and let a long "alternative" push
  // the real instructions out of the model's attention.
  const strList = (v, max, len) => (Array.isArray(v) ? v : [])
    .filter((s) => typeof s === 'string')
    .map((s) => s.trim().slice(0, len))
    .filter(Boolean)
    .slice(0, max);
  const alternatives = strList(req.body?.alternatives, 3, 300)
    // A rival identical to the transcript teaches nothing and still gets billed.
    .filter((a) => a !== text);
  const lowConfidence = strList(req.body?.lowConfidence, 6, 40);
  const doubt = fixDoubtBlock(alternatives, lowConfidence);

  // No target language: repair only, the caller translates it itself.
  const repair = !toName || fixNeedsRepair(from, text);
  const route = !toName ? 'repair-only' : (repair ? 'repair' : 'translate');
  const prompt = !toName
    ? fixRepairOnlyPrompt({ text, fromName, hint, doubt })
    : repair
      ? fixRepairPrompt({ text, fromName, toName, hint, gender, hedge, doubt })
      // The translate route gets no doubt block on purpose: it is the route for
      // long, clean utterances that were judged NOT to need repair, and it is
      // not asked to second-guess the transcript at all.
      : fixTranslatePrompt({ text, toName, gender, hedge });

  // Unwrap FIRST, judge after. The repair route answers in JSON, so a decline
  // arrives as {"out":"UNCLEAR"} — a string that does not START with UNCLEAR.
  // Testing the raw body would call that a success: the escalation never fires
  // and the literal word "UNCLEAR" is handed to a speech voice, which says it
  // out loud. Observed, not hypothetical.
  const usable = (raw) => {
    if (!raw) return { out: '', fixed: '' };
    const r = route === 'repair'
      ? fixUnwrapJson(raw)
      : { out: raw.trim(), fixed: '' };
    return r.out.toUpperCase().startsWith(FIX_UNCLEAR)
      ? { out: '', fixed: '' }
      : r;
  };

  // A decline is FINAL. There is no second prompt that coaxes an answer out of
  // unreadable audio — there is only a model inventing a sentence, and that
  // sentence gets SPOKEN to the other person as if it had been said. Measured:
  // asked to plainly translate the noise "brzzt kfml aaaa zzz", the model
  // returned a fluent Japanese sentence about everything being hopeless. Silence
  // is the correct output for nothing.

  // Streaming (call path only). When the client asks, respond as NDJSON: one
  // {"out":...} line per SENTENCE, then a final {"done":true,...}. Only the
  // `translate` route actually streams — it is where a long turn produces
  // several sentences; repair/repair-only send their single result as one line
  // so the client treats every route the same. The JSON response below is
  // untouched and is the fallback whenever `stream` is absent.
  if (req.body?.stream === true && FIX_KEY) {
    res.set({
      'Content-Type': 'application/x-ndjson; charset=utf-8',
      'Cache-Control': 'no-cache',
    });
    const send = (o) => res.write(`${JSON.stringify(o)}\n`);
    // `repair` answers in JSON ({"fixed","out"}); `translate` in plain text.
    const isJson = route === 'repair';
    try {
      let any = false;
      let usage = null;
      const outSentences = [];
      const full = await fixStreamSentences({
        base: FIX_BASE, key: FIX_KEY, model: FIX_MODEL, prompt, noThink: true,
        json: isJson,
        onUsage: (u) => { usage = u; },
        onSentence: (s) => {
          const t = s.trim();
          if (!t || t.toUpperCase().startsWith(FIX_UNCLEAR)) return;
          any = true;
          outSentences.push(t);
          send({ out: t });
        },
      });
      let engine = FIX_MODEL;
      let fixed = any && isJson ? (fixUnwrapJson(full).fixed || '') : '';
      // The stream produced nothing usable — for one of two reasons that need
      // opposite answers, and which this used to conflate into one retry:
      //
      //  * the model READ the text and declined (an explicit UNCLEAR came
      //    back). Asking the same model the same question again buys a second
      //    identical refusal, and on a live call it costs ~1.3 s before the
      //    escalation has even started. Skip straight to the big model.
      //  * nothing came back at all — a dropped stream, an upstream 5xx. Here
      //    the retry is worth it: it usually succeeds and saves an escalation
      //    that costs ~30x more.
      //
      // Measured on a real call, three of ten phrases went through the old
      // chain (stream -> same model -> gpt-4.1) and each paid ~2.2 s over a
      // normal turn. Production could not reproduce it minutes later on the
      // same sentences, so what fires this is an upstream wobble, not the text.
      const declined =
        full.trim() !== '' && full.toUpperCase().includes(FIX_UNCLEAR);
      if (!any) {
        let rr = { out: '', fixed: '' };
        if (!declined) {
          rr = usable(await fixCall({
            base: FIX_BASE, key: FIX_KEY, model: FIX_MODEL, prompt,
            noThink: true,
          }));
        }
        if (rr.out) { send({ out: rr.out }); outSentences.push(rr.out); any = true; fixed = rr.fixed; }
      }
      logCallPhrase({
        who: logWho, from, to, heard: text, repaired: fixed,
        translated: outSentences.join(' '), route, engine, unclear: !any,
      });
      // Token counts ride along so the on-screen panel can show the cache hit
      // rate live, instead of it being estimated. `hit` is the slice of the
      // prompt served from cache at 1/50th the price; on a warm cache it should
      // be nearly the whole instruction block, and a `hit` that stays at 0 call
      // after call means the prefix is not stable and the real bill is ~2.5x
      // what it should be.
      send({
        done: true, engine, route, fixed, unclear: !any,
        hit: usage?.prompt_cache_hit_tokens ?? 0,
        miss: usage?.prompt_cache_miss_tokens ?? 0,
        outTok: usage?.completion_tokens ?? 0,
      });
    } catch (e) {
      console.error('fix stream failed', e?.message || e);
      send({ done: true, unclear: true });
    }
    return res.end();
  }

  try {
    let engine = '';
    let r = { out: '', fixed: '' };
    if (FIX_KEY) {
      engine = FIX_MODEL;
      r = usable(await fixCall({
        base: FIX_BASE, key: FIX_KEY, model: FIX_MODEL, prompt, noThink: true,
      }));
    }
    if (!r.out) {
      logCallPhrase({ who: logWho, from, to, heard: text, route, engine, unclear: true });
      return res.json({ text: '', engine, route, unclear: true });
    }
    logCallPhrase({
      who: logWho, from, to, heard: text, repaired: r.fixed,
      translated: r.out, route, engine, unclear: false,
    });
    // `fixed` is the repaired SOURCE sentence. It is never spoken — it is
    // returned so the caller can log it next to the raw transcript and see
    // whether the repair changed anything at all. That comparison is the only
    // way to know how often the recogniser really errs on live audio, which is
    // what decides whether this route needs the repair prompt or just a
    // translation. Absent on the translate route, which never produces one.
    return res.json({ text: r.out, fixed: r.fixed, engine, route, unclear: false });
  } catch (e) {
    console.error('fix failed', e?.message || e);
    return res.status(502).json({ error: 'fix_failed' });
  }
});

/**
 * POST /translation/tts  (application/json)
 * Body: { text, lang?, voice? }  →  audio/mpeg (Grok TTS).
 *
 * Used by the app's fetchSpeech() to speak an incoming translated caption in a
 * REAL (Grok) voice instead of the device's built-in TTS. Without this route
 * the app gets a 404 and falls back to flutter_tts (the robotic device voice).
 * The app sends OpenAI-style voice names (e.g. "alloy"); anything not a valid
 * Grok voice is mapped to the default.
 */
app.post('/translation/tts', _limText, async (req, res) => {
  if (!GROK_API_KEY) {
    return res.status(500).json({ error: 'grok_not_configured' });
  }
  const text = typeof req.body?.text === 'string' ? req.body.text.trim() : '';
  if (!text) {
    return res.status(400).json({ error: 'text_missing' });
  }
  const lang = primaryLanguageTag(req.body?.lang);
  const v = typeof req.body?.voice === 'string' ? req.body.voice.trim().toLowerCase() : '';
  const voice = ['ara', 'eve', 'leo', 'rex', 'sal'].includes(v) ? v : GROK_TTS_VOICE;
  const sp = await grokSynthesizeSpeech({ text, voice, lang });
  if (sp.error) {
    return res
      .status(sp.status)
      .json({ error: sp.error, ...(sp.detail ? { detail: sp.detail } : {}) });
  }
  return res.status(200).type('audio/mpeg').send(sp.audio);
});

/**
 * POST /translation/voice  (multipart/form-data)
 *
 * Fields:
 *   audio   — one captured utterance (webm / m4a / mp3 / wav / ogg)
 *   from?   — BCP-47 source primary subtag (the spoken language)
 *   to      — BCP-47 target primary subtag (what to speak back)
 *   voice?  — voice id (ara|eve|leo|rex|sal)
 *
 * Returns: audio/mpeg (the translated speech).
 * On STT producing empty text, returns 204 (nothing to speak).
 *
 * Runs one utterance through the cloud STT → translate → TTS chain. The
 * transcript and the translation are echoed back in the `X-Sway-Transcript` /
 * `X-Sway-Translation` response headers so the on-screen debug panel can show
 * them.
 *
 * `/translation/grok` is the legacy path: app builds already in the stores call
 * it and read the `X-Grok-*` headers. Both are answered by this one handler,
 * and both header sets are sent, until those builds age out.
 */
app.post(VOICE_HTTP_PATHS, _limTight, voiceUpload.single('audio'), async (req, res) => {
  if (!GROK_API_KEY) {
    return res.status(500).json({ error: 'grok_not_configured' });
  }
  const file = req.file;
  if (!file || !file.buffer || file.buffer.length === 0) {
    return res.status(400).json({ error: 'audio_missing' });
  }
  const from = primaryLanguageTag(req.body?.from);
  const to = primaryLanguageTag(req.body?.to);
  if (!isReasonableLanguageTag(to)) {
    return res.status(400).json({ error: 'invalid_target' });
  }
  const voice = (() => {
    const v = typeof req.body?.voice === 'string' ? req.body.voice.trim().toLowerCase() : '';
    return ['ara', 'eve', 'leo', 'rex', 'sal'].includes(v) ? v : GROK_TTS_VOICE;
  })();

  const mime = (file.mimetype || '').toLowerCase();
  const ext = (() => {
    if (mime.includes('webm')) return 'webm';
    if (mime.includes('ogg')) return 'ogg';
    if (mime.includes('mpeg') || mime.includes('mp3')) return 'mp3';
    if (mime.includes('wav')) return 'wav';
    if (mime.includes('mp4') || mime.includes('m4a') || mime.includes('aac')) return 'm4a';
    return 'webm';
  })();

  // 1) STT — Grok /v1/stt (multipart). Node 18+ global FormData / Blob.
  // Per the official docs the endpoint takes ONLY `file` (language is
  // auto-detected, no model id) — sending extra fields gets the request
  // rejected, so we keep it to the single file part.
  let transcript = '';
  try {
    const form = new FormData();
    form.append('file', new Blob([file.buffer], { type: file.mimetype || 'audio/webm' }), `utt.${ext}`);
    const r = await fetch(`${GROK_BASE}/stt`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${GROK_API_KEY}` },
      body: form,
    });
    const body = await r.text();
    if (!r.ok) {
      console.error('grok stt error', r.status, body.slice(0, 300));
      return res.status(502).json({ error: 'grok_stt_error', detail: body.slice(0, 300) });
    }
    let parsed;
    try {
      parsed = JSON.parse(body);
    } catch (_) {
      console.error('grok stt parse', body.slice(0, 200));
      return res.status(502).json({ error: 'grok_stt_bad_response' });
    }
    transcript = typeof parsed.text === 'string' ? parsed.text.trim() : '';
  } catch (e) {
    console.error('grok stt throw', e);
    return res.status(502).json({ error: 'grok_stt_unreachable' });
  }

  if (!transcript) {
    // Nothing was said (silence / noise) — no audio to return.
    return res.status(204).end();
  }

  // 2) Translate — Grok /v1/chat/completions (OpenAI-compatible).
  const tr = await grokTranslateText({ transcript, from, to });
  if (tr.error) {
    return res
      .status(tr.status)
      .json({ error: tr.error, ...(tr.detail ? { detail: tr.detail } : {}) });
  }
  const translated = tr.translated;

  // 3) TTS — Grok /v1/tts → mp3 bytes.
  {
    const sp = await grokSynthesizeSpeech({ text: translated, voice, lang: to });
    if (sp.error) {
      return res
        .status(sp.status)
        .json({ error: sp.error, ...(sp.detail ? { detail: sp.detail } : {}) });
    }
    const audio = sp.audio;
    track({
      event: 'grok_test_translation',
      lang_from: from || undefined,
      lang_to: to,
      props: { chars: transcript.length, voice },
    });
    // Encode the texts so non-ASCII (accents, CJK) survives HTTP header rules.
    // `X-Grok-*` duplicates `X-Sway-*` for app builds already in the stores.
    const encTranscript = encodeURIComponent(transcript);
    const encTranslation = encodeURIComponent(translated);
    res.set('X-Sway-Transcript', encTranscript);
    res.set('X-Sway-Translation', encTranslation);
    res.set('X-Grok-Transcript', encTranscript);
    res.set('X-Grok-Translation', encTranslation);
    res.set(
      'Access-Control-Expose-Headers',
      'X-Sway-Transcript, X-Sway-Translation, X-Grok-Transcript, X-Grok-Translation',
    );
    return res.status(200).type('audio/mpeg').send(audio);
  }
});

/* ─── TEST — non-streaming STT (Silero VAD + Whisper) ──────────────────────
 *
 * TEMPORARY, WEB-ONLY EXPERIMENT — revert together with the rest of the test.
 *
 * The browser runs Silero VAD on the live mic, clips one utterance at the
 * 300 ms silence mark, and POSTs it here as a 16 kHz mono WAV. We transcribe
 * the WHOLE clip in one shot (no streaming, no partials), translate it, and
 * return text only — the peer speaks it with its device TTS, exactly as the
 * streaming path already does with `local_tts=true`.
 *
 * Fields: `audio` (WAV bytes), `from` / `to` (BCP-47).
 * Returns: { orig, trans, lang, ms: { stt, translate, total } }
 *          204 when the recogniser heard nothing worth saying.
 */
// `/translation/whisper` is the legacy spelling: builds already installed call
// it. Both are answered by this one handler until those builds age out.
const CLIP_STT_PATHS = ['/translation/clip', '/translation/whisper'];

app.post(CLIP_STT_PATHS, _limTight, voiceUpload.single('audio'), async (req, res) => {
  if (!OPENAI_API_KEY) {
    return res.status(500).json({ error: 'openai_not_configured' });
  }
  const file = req.file;
  if (!file || !file.buffer || file.buffer.length === 0) {
    return res.status(400).json({ error: 'audio_missing' });
  }
  const from = primaryLanguageTag(req.body?.from);
  const to = primaryLanguageTag(req.body?.to);
  if (!isReasonableLanguageTag(to)) {
    return res.status(400).json({ error: 'invalid_target' });
  }

  const t0 = Date.now();
  let transcript = '';
  try {
    const form = new FormData();
    form.append('file', new Blob([file.buffer], { type: 'audio/wav' }), 'utt.wav');
    form.append('model', WHISPER_MODEL);
    // Naming the language skips Whisper's detection pass — faster, and it stops
    // a short clip being mistaken for another language.
    if (isReasonableLanguageTag(from)) form.append('language', from);
    form.append('response_format', 'json');
    const r = await fetch('https://api.openai.com/v1/audio/transcriptions', {
      method: 'POST',
      headers: { Authorization: `Bearer ${OPENAI_API_KEY}` },
      body: form,
    });
    const body = await r.text();
    if (!r.ok) {
      console.error('whisper stt error', r.status, body.slice(0, 300));
      return res.status(502).json({ error: 'whisper_stt_error', detail: body.slice(0, 300) });
    }
    transcript = (JSON.parse(body).text || '').trim();
  } catch (e) {
    console.error('whisper stt throw', e);
    return res.status(502).json({ error: 'whisper_stt_unreachable' });
  }
  const tStt = Date.now();

  // Fed silence or a cough, Whisper hallucinates a stock phrase ("Sous-titrage
  // Société Radio-Canada", "Thank you."). The VAD filters most of it; drop
  // whatever still carries no letters.
  if (!transcript || !/\p{L}/u.test(transcript)) {
    return res.status(204).end();
  }

  // The repair probe runs ALONGSIDE Grok, not before it, so the measurement adds
  // no latency to what the peer hears. Only armed when CLIP_REPAIR_PROBE=1 and a
  // repair key is configured; otherwise it is a resolved null.
  const [tr, probe] = await Promise.all([
    grokTranslateText({ transcript, from, to }),
    (CLIP_REPAIR_PROBE && FIX_KEY)
      ? repairProbe({ transcript, from, to })
      : Promise.resolve(null),
  ]);
  if (tr.error) {
    return res
      .status(tr.status)
      .json({ error: tr.error, ...(tr.detail ? { detail: tr.detail } : {}) });
  }
  const tEnd = Date.now();

  console.log(
    `[whisper-test] "${transcript.slice(0, 60)}" → "${tr.translated.slice(0, 60)}" ` +
      `stt=${tStt - t0}ms tr=${tEnd - tStt}ms bytes=${file.buffer.length}`,
  );

  return res.json({
    orig: transcript,
    trans: tr.translated,
    lang: to,
    ms: { stt: tStt - t0, translate: tEnd - tStt, total: tEnd - t0 },
    // Additive, ignored by the current web client; present so the measurement
    // is visible in a network trace too, not only in the server logs.
    ...(probe ? { fixed: probe.fixed, repaired: probe.repaired } : {}),
  });
});

// Transcription d'un vocal du chat. Body: { messageId, language? }. Le JWT donne
// l'expéditeur : on ne transcrit que ses propres vocaux. Voir voice_transcribe.js.
app.post('/messages/voice/transcribe', _limTight, async (req, res) => {
  const uid = await stripeAuthUserId(req);
  if (!uid) return res.status(401).json({ error: 'unauthenticated' });
  try {
    const out = await transcribeVoiceMessage({
      sb: supabase(),
      uid,
      messageId: req.body?.messageId,
      hintLang: req.body?.language,
      supabaseUrl: SUPABASE_URL,
      openaiKey: OPENAI_API_KEY,
      model: WHISPER_MODEL,
      grokKey: GROK_API_KEY,
      grokBase: GROK_BASE,
      provider: process.env.VOICE_STT_PROVIDER?.trim(),
    });
    return res.status(out.status).json(out.body);
  } catch (e) {
    console.error('/messages/voice/transcribe error', e);
    return res.status(500).json({ error: 'transcribe_failed' });
  }
});

// Transcription de MA présentation vocale (profil). Le JWT dit qui ; l'adresse
// du fichier est lue en base. Voir voice_transcribe.js.
app.post('/profile/voice-intro/transcribe', _limTight, async (req, res) => {
  const uid = await stripeAuthUserId(req);
  if (!uid) return res.status(401).json({ error: 'unauthenticated' });
  try {
    const out = await transcribeVoiceIntro({
      sb: supabase(),
      uid,
      supabaseUrl: SUPABASE_URL,
      openaiKey: OPENAI_API_KEY,
      model: WHISPER_MODEL,
      grokKey: GROK_API_KEY,
      grokBase: GROK_BASE,
      provider: process.env.VOICE_STT_PROVIDER?.trim(),
    });
    return res.status(out.status).json(out.body);
  } catch (e) {
    console.error('/profile/voice-intro/transcribe error', e);
    return res.status(500).json({ error: 'transcribe_failed' });
  }
});

// Stripe Checkout — body: { tier: 'plus' | 'pro' | 'ultra' }. Authorization
// must carry the caller's Supabase JWT; the user_id is read from
// the verified token, never from the request body.
app.post('/api/stripe/checkout', async (req, res) => {
  const uid = await stripeAuthUserId(req);
  if (!uid) return res.status(401).json({ error: 'unauthenticated' });
  const tier = req.body?.tier;
  if (tier !== 'plus' && tier !== 'ultra_plus') {
    return res.status(400).json({ error: 'invalid_tier' });
  }
  try {
    const url = await createCheckoutSession(uid, tier);
    return res.json({ url });
  } catch (e) {
    // eslint-disable-next-line no-console
    console.error('[stripe checkout] error:', e?.message || e);
    return res.status(500).json({ error: e?.message || 'checkout_failed' });
  }
});

// Stripe Customer Portal — same auth as checkout.
app.post('/api/stripe/portal', async (req, res) => {
  const uid = await stripeAuthUserId(req);
  if (!uid) return res.status(401).json({ error: 'unauthenticated' });
  try {
    const url = await createPortalSession(uid);
    return res.json({ url });
  } catch (e) {
    // eslint-disable-next-line no-console
    console.error('[stripe portal] error:', e?.message || e);
    return res.status(500).json({ error: e?.message || 'portal_failed' });
  }
});

// Fan-out push notification dispatcher. Body: { recipientUid, title,
// body, type, data }. See backend/notify.js for env-var requirements.
// Optional { delaySeconds, pendingFriendshipId }: hold the push, and drop it if
// that friendship (a like) was withdrawn or answered meanwhile.
app.post('/api/notify', _limLite, async (req, res) => {
  // Une notification s'affiche sous le nom et l'icône de Swayco : sans
  // identité de l'appelant, n'importe qui pouvait adresser n'importe quel
  // compte avec un titre et un corps libres (hameçonnage très crédible).
  // La console admin notifie au nom de l'équipe et n'a pas de JWT : elle
  // présente le même secret partagé que /api/notify-official.
  const caller = await resolveCaller(req, {
    sb: supabase(),
    required: NOTIFY_REQUIRE_AUTH,
    secret: BROADCAST_SECRET,
    route: 'POST /api/notify',
  });
  if (!caller.allowed) {
    return res.status(401).json({ error: caller.reason });
  }
  const {
    recipientUid, title, body, type, data, image, delaySeconds, pendingFriendshipId,
  } = req.body || {};
  if (!recipientUid || !title) {
    return res.status(400).json({ error: 'missing_recipient_or_title' });
  }
  // Plafond par compte, en plus du plafond par IP : un expéditeur qui change
  // d'adresse ne doit pas pouvoir arroser le parc.
  if (caller.uid) {
    const quota = _notifySenderLimit(caller.uid);
    if (!quota.allowed) {
      console.warn(`[auth-gate] POST /api/notify: plafond expéditeur atteint (${caller.uid})`);
      return res.status(429).json({ error: 'rate_limited', retryAfter: quota.retryAfter });
    }
  }
  // Le blocage doit tenir aussi sur l'API, pas seulement dans l'écran qui
  // masque le bouton.
  const perm = await notifyAllowed({
    sb: supabase(),
    senderUid: caller.uid,
    recipientUid,
  });
  if (!perm.allowed) {
    console.warn(`[auth-gate] POST /api/notify: refusé (${perm.reason})`);
    return res.status(403).json({ error: perm.reason });
  }
  try {
    const payload = {
      title: clampNotifyText(title, 120),
      body: clampNotifyText(body, 400),
      type,
      // L'expéditeur vérifié écrase toute valeur fournie par le client : une
      // notification devient attribuable, et un client ne peut pas se faire
      // passer pour quelqu'un d'autre dans la charge utile.
      data: caller.uid ? { ...(data || {}), senderUid: caller.uid } : data,
      image,
    };
    if (delaySeconds && scheduleNotify(
      recipientUid, payload, { delaySeconds, friendshipId: pendingFriendshipId },
    )) {
      return res.json({ ok: 0, failed: 0, results: [{ held: Number(delaySeconds) }] });
    }
    const out = await notifyUser(recipientUid, payload);
    return res.json(out);
  } catch (e) {
    console.error('/api/notify error', e);
    return res.status(500).json({ error: 'notify_failed' });
  }
});

// Annonce de l'équipe Swayco (compte officiel) : une notification à TOUS ceux qui
// ont un appareil enregistré. Appelée par admin/scripts/post_official.mjs après
// l'insertion du message. Header `x-broadcast-secret` = BROADCAST_SECRET.
// Body : { title, body, dryRun }.
app.post('/api/notify-official', async (req, res) => {
  if (!BROADCAST_SECRET || req.get('x-broadcast-secret') !== BROADCAST_SECRET) {
    return res.status(401).json({ error: 'unauthorized' });
  }
  const { title, body, dryRun } = req.body || {};
  if (!body && !title) return res.status(400).json({ error: 'missing_text' });
  const sb = supabase();
  if (!sb) return res.status(500).json({ error: 'supabase_not_configured' });
  try {
    const { data: targets, error } = await sb
      .from('notification_targets')
      .select('user_id');
    if (error) return res.status(500).json({ error: error.message });
    const uids = [...new Set((targets || []).map((t) => t.user_id))];
    if (dryRun === true || dryRun === 'true') {
      return res.json({ ok: true, dryRun: true, recipients: uids.length });
    }
    const payload = {
      title: 'Swayco',
      body: String(title ? `${title} — ${body || ''}` : body).slice(0, 200),
      type: 'official',
      data: { conversationId: 'official' },
    };
    let sent = 0;
    for (let i = 0; i < uids.length; i += 25) {
      await Promise.all(
        uids.slice(i, i + 25).map(async (uid) => {
          try {
            await notifyUser(uid, payload);
            sent += 1;
          } catch (e) {
            console.error('[notify-official] failed', uid, e?.message || e);
          }
        }),
      );
    }
    return res.json({ ok: true, recipients: uids.length, sent });
  } catch (e) {
    console.error('/api/notify-official error', e);
    return res.status(500).json({ error: 'notify_official_failed' });
  }
});

// ── "X Japonaises en ligne" broadcast engine ─────────────────────────────────
// For each push-registered user who is NOT currently in the app, find the
// country with the most opposite-sex users online right now and nudge them with
// it. Recipient gender unknown/'x'/NULL is treated as a man (→ advertise women).
async function runOnlineBroadcast({
  minCount,
  windowSeconds,
  dryRun,
  recipientLang,
} = {}) {
  const sb = supabase();
  if (!sb) return { ok: false, error: 'supabase_not_configured' };
  recipientLang = recipientLang
    ? String(recipientLang).toLowerCase().split(/[-_]/)[0]
    : null;
  minCount = Number.isFinite(minCount) ? minCount : BROADCAST_MIN_COUNT;
  windowSeconds = Number.isFinite(windowSeconds)
    ? windowSeconds
    : BROADCAST_WINDOW_SECONDS;

  // 1. Who's online, by country + gender.
  const { data: counts, error: cErr } = await sb.rpc(
    'online_counts_by_country_gender',
    { p_window_seconds: windowSeconds },
  );
  if (cErr) return { ok: false, error: cErr.message };

  // For each target gender, keep the country with the most online users of it.
  const bestByGender = { m: null, f: null };
  for (const row of counts || []) {
    const g = row.gender;
    if (g !== 'm' && g !== 'f') continue;
    if (row.n < minCount) continue;
    if (!bestByGender[g] || row.n > bestByGender[g].n) {
      bestByGender[g] = { country: row.country, n: row.n };
    }
  }
  if (!bestByGender.m && !bestByGender.f) {
    return { ok: true, sent: 0, skipped: 0, reason: 'nobody_online_above_min' };
  }

  // 2. Recipients = everyone with a registered push target.
  const { data: targets, error: tErr } = await sb
    .from('notification_targets')
    .select('user_id');
  if (tErr) return { ok: false, error: tErr.message };
  const recipientIds = [...new Set((targets || []).map((t) => t.user_id))];
  if (recipientIds.length === 0) {
    return { ok: true, sent: 0, skipped: 0, reason: 'no_push_targets' };
  }

  // Their gender + language + presence (chunked to keep the IN() list sane).
  const profiles = [];
  for (let i = 0; i < recipientIds.length; i += 500) {
    const slice = recipientIds.slice(i, i + 500);
    let q = sb
      .from('profiles')
      .select('id, gender, language, last_seen')
      .in('id', slice);
    // Market-targeted run: only this language's users (matches 'fr', 'fr-FR'…).
    if (recipientLang) q = q.ilike('language', `${recipientLang}%`);
    // eslint-disable-next-line no-await-in-loop
    const { data, error } = await q;
    if (error) return { ok: false, error: error.message };
    if (data) profiles.push(...data);
  }

  const onlineCutoffMs = Date.now() - windowSeconds * 1000;
  let skipped = 0;
  const sends = [];
  for (const p of profiles) {
    // Already in the app → they can see who's online themselves. Skip.
    const seen = p.last_seen ? Date.parse(p.last_seen) : 0;
    if (seen && seen > onlineCutoffMs) {
      skipped += 1;
      continue;
    }
    // 'f' → advertise men; anything else (m / x / null) → advertise women.
    const targetGender = p.gender === 'f' ? 'm' : 'f';
    const best = bestByGender[targetGender];
    if (!best) {
      skipped += 1;
      continue;
    }
    const lang = (p.language || 'en').toLowerCase().split(/[-_]/)[0];
    const payload = onlineNotif(lang, best.country, targetGender, best.n);
    if (!payload) {
      skipped += 1;
      continue;
    }
    sends.push({ uid: p.id, payload });
  }

  if (dryRun) {
    return {
      ok: true,
      dryRun: true,
      wouldSend: sends.length,
      skipped,
      bestByGender,
      sample: sends.slice(0, 5).map((s) => s.payload.title),
    };
  }

  // Fan out with a small concurrency cap so we don't stampede push/DB.
  let sent = 0;
  const POOL = 16;
  for (let i = 0; i < sends.length; i += POOL) {
    const batch = sends.slice(i, i + POOL);
    // eslint-disable-next-line no-await-in-loop
    await Promise.all(
      batch.map(async (s) => {
        try {
          await notifyUser(s.uid, s.payload);
          sent += 1;
        } catch (e) {
          console.error('[broadcast] notify failed', s.uid, e?.message || e);
        }
      }),
    );
  }
  return { ok: true, sent, skipped, bestByGender };
}

// Manual trigger. Header `x-broadcast-secret` must equal BROADCAST_SECRET.
// Body (all optional): { minCount, windowSeconds, dryRun }.
app.post('/api/notify-online-broadcast', async (req, res) => {
  if (!BROADCAST_SECRET || req.get('x-broadcast-secret') !== BROADCAST_SECRET) {
    return res.status(401).json({ error: 'unauthorized' });
  }
  const { minCount, windowSeconds, dryRun, recipientLang } = req.body || {};
  try {
    const out = await runOnlineBroadcast({
      minCount: minCount != null ? Number(minCount) : undefined,
      windowSeconds: windowSeconds != null ? Number(windowSeconds) : undefined,
      dryRun: dryRun === true || dryRun === 'true',
      recipientLang: recipientLang || undefined,
    });
    return res.json(out);
  } catch (e) {
    console.error('/api/notify-online-broadcast error', e);
    return res.status(500).json({ error: 'broadcast_failed' });
  }
});

// NOTE (Railway): this service only redeploys when a WATCHED path changes, and a
// commit that touches only landing/ is skipped ("No deployment needed"). Add
// landing/** to the service's Watch Paths, or touch this file, to ship a
// landing-only change.
// (Touched again for the language-menu + flags release.)
// (And again for the App Store link.)
// (And again for the language tab.)
// (And once more: the stylesheet URL is now versioned by content.)
// (And for the /bienvenue/get/ download page.)
// (And when /bienvenue/ became the single download page.)
// (And for the help line of the download page.)
// (And for the lead sentence of the download page.)
// Landing page: /bienvenue (index.html + its assets). express.static adds the
// trailing slash itself (/bienvenue -> /bienvenue/), which the page's relative
// asset URLs need. Registered BEFORE the Flutter SPA fallback, like the legal
// pages; the web app itself stays at the root.
if (hasLanding) {
  app.use(
    '/bienvenue',
    express.static(landingPath, {
      maxAge: '1h',
      setHeaders(res, filePath) {
        if (filePath.endsWith('.html')) res.setHeader('Cache-Control', 'no-cache');
      },
    }),
  );
}

// Legal site — Terms, Privacy, Help. Must be registered BEFORE the
// Flutter SPA fallback so /terms etc. serve the HTML files rather
// than falling through to the Flutter index.html.
if (hasLegalSite) {
  // CSS + future assets under /legal-assets/* (absolute path that
  // can't collide with anything Flutter ships).
  app.use('/legal-assets', express.static(legalPath));
  // Clean URLs matching what the Flutter Settings screen links to.
  const legalRoutes = {
    '/legal': 'index.html',
    '/terms': 'terms.html',
    '/privacy': 'privacy.html',
    '/help': 'help.html',
    // App Store Connect requires a "Support URL" in app metadata.
    // /support serves the same FAQ page as /help so the URL we hand
    // to Apple (https://www.swayco.fr/support) is self-explanatory.
    '/support': 'help.html',
    '/child-safety': 'child-safety.html',
    // Google Play Data safety form requires a public account-deletion URL.
    '/delete-account': 'delete-account.html',
  };
  for (const [route, file] of Object.entries(legalRoutes)) {
    app.get(route, (_req, res) =>
      res.sendFile(path.join(legalPath, file)),
    );
  }
}

// One-click unsubscribe from re-engagement emails. Every email footer links
// here with the user id + their secret token (RGPD requirement). Registered
// BEFORE the Flutter SPA fallback so it isn't swallowed by index.html.
function unsubPage(ok) {
  const msg = ok
    ? 'Vous êtes désabonné des e-mails Swayco. / You have been unsubscribed from Swayco emails.'
    : 'Lien invalide ou expiré. / Invalid or expired link.';
  return (
    '<!doctype html><html><head><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width,initial-scale=1"></head>' +
    '<body style="font-family:-apple-system,Segoe UI,Roboto,sans-serif;background:#0e0e0e;' +
    'color:#fff;display:flex;min-height:100vh;align-items:center;justify-content:center;' +
    'text-align:center;padding:24px;margin:0;"><div>' +
    '<div style="font-size:22px;font-weight:800;margin-bottom:16px;">swayco' +
    '<span style="color:#00BCD4;">.ai</span></div>' +
    `<p style="color:#bbb;max-width:360px;">${msg}</p></div></body></html>`
  );
}
app.get('/email/unsubscribe', async (req, res) => {
  const u = String(req.query.u || '');
  const t = String(req.query.t || '');
  const sb = supabase();
  if (!sb || !u || !t) {
    return res.status(400).type('html').send(unsubPage(false));
  }
  try {
    const { data: prof } = await sb
      .from('profiles')
      .select('email_unsub_token')
      .eq('id', u)
      .maybeSingle();
    if (!prof || String(prof.email_unsub_token) !== t) {
      return res.status(403).type('html').send(unsubPage(false));
    }
    await sb
      .from('profiles')
      .update({ email_notifications: false })
      .eq('id', u);
    return res.type('html').send(unsubPage(true));
  } catch (e) {
    console.error('/email/unsubscribe error', e);
    return res.status(500).type('html').send(unsubPage(false));
  }
});

if (hasWebUi) {
  // The app shell (main.dart.js, the bootstrap, the service worker…) keeps the
  // same URL from one deploy to the next. Behind Cloudflare it was served with
  // `max-age=14400`, and a normal reload only revalidates the page itself, so a
  // new deploy stayed invisible for up to 4 hours. `no-cache` = "keep a copy, but
  // ask (ETag) before using it": a 304 when nothing changed, the new file when
  // it did. Fonts, canvaskit and assets keep their long cache.
  const APP_SHELL = new Set([
    '/index.html',
    '/main.dart.js',
    '/flutter.js',
    '/flutter_bootstrap.js',
    '/flutter_service_worker.js',
    '/version.json',
    '/manifest.json',
  ]);
  app.use(
    express.static(webPath, {
      setHeaders(res, filePath) {
        const name = `/${require('path').basename(filePath)}`;
        if (APP_SHELL.has(name)) res.setHeader('Cache-Control', 'no-cache');
      },
    }),
  );
  app.use((req, res, next) => {
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      return next();
    }
    const p = req.path || '';
    if (
      p.startsWith('/livekit') ||
      p === '/health' ||
      p.startsWith('/translation') ||
      p.startsWith('/api') ||
      p.startsWith('/legal-assets') ||
      p === '/bienvenue' ||
      p.startsWith('/bienvenue/') ||
      p === '/legal' ||
      p === '/terms' ||
      p === '/privacy' ||
      p === '/help' ||
      p === '/support' ||
      p === '/child-safety' ||
      p === '/delete-account'
    ) {
      return next();
    }
    return res.sendFile(webIndex, (err) => (err ? next(err) : undefined));
  });
} else {
  app.get('/', (_req, res) => {
    res.type('application/json').send(
      JSON.stringify(
        {
          service: 'livekit-translate-token-api',
          hint: 'Build with Docker to bundle Flutter web in ./web',
          routes: {
            health: 'GET /health',
            livekitToken: 'POST /livekit/token',
            translationSession: 'POST /translation/realtime/session',
            translationCalls: 'POST /translation/realtime/calls',
          },
        },
        null,
        2,
      ),
    );
  });
}

// ─── Cloud realtime STT — WebSocket proxy ──────────────────────────────────
// The app streams its OWN microphone PCM16 (16 kHz, 100 ms frames) to us; we
// relay it to the upstream realtime STT WebSocket (the API key stays
// server-side, as the provider requires), and on each utterance-final
// transcript we translate + TTS and push the result back. The app then forwards
// that translation to the peer over the LiveKit data channel. STT runs on the
// LOCAL outgoing mic, never the remote track — that is what makes this
// native-direct (no PCM tap on a remote WebRTC stream). Shares the translate /
// synthesize helpers with the POST path.
// Endpoint: wss://<host>/translation/voice/stt?from=fr&to=ja&voice=eve
const { WebSocketServer, WebSocket: WsClient } = require('ws');

const GROK_STT_SAMPLE_RATES = [8000, 16000, 22050, 24000, 44100, 48000];

function attachGrokSttWs(server) {
  // `noServer` + manual upgrade routing: a `ws` server bound with `path`
  // destroys every upgrade that misses its path, so two of them on one HTTP
  // server would fight. One server, both paths, legacy builds keep working.
  const wss = new WebSocketServer({ noServer: true });
  server.on('upgrade', (req, socket, head) => {
    const path = (req.url || '').split('?')[0];
    if (!VOICE_STT_WS_PATHS.includes(path)) {
      socket.destroy();
      return;
    }
    wss.handleUpgrade(req, socket, head, (ws) => wss.emit('connection', ws, req));
  });

  wss.on('connection', (client, req) => {
    const sendCtl = (obj) => {
      if (client.readyState === WsClient.OPEN) client.send(JSON.stringify(obj));
    };
    if (!GROK_API_KEY) {
      sendCtl({ type: 'error', error: 'grok_not_configured' });
      client.close();
      return;
    }

    const url = new URL(req.url, 'http://localhost');
    const from = primaryLanguageTag(url.searchParams.get('from') || '');
    const to = primaryLanguageTag(url.searchParams.get('to') || '');
    // local_tts=true → native client synthesises locally; skip cloud TTS. The
    // `kokoro` spelling is what app builds already in the stores send.
    const localTtsMode =
      url.searchParams.get('local_tts') === 'true' ||
      url.searchParams.get('kokoro') === 'true';
    const voice = (() => {
      const v = (url.searchParams.get('voice') || '').trim().toLowerCase();
      return ['ara', 'eve', 'leo', 'rex', 'sal'].includes(v) ? v : GROK_TTS_VOICE;
    })();
    const sampleRate = (() => {
      const n = Number(url.searchParams.get('sample_rate'));
      return GROK_STT_SAMPLE_RATES.includes(n) ? n : 16000;
    })();
    if (!isReasonableLanguageTag(to)) {
      sendCtl({ type: 'error', error: 'invalid_target' });
      client.close();
      return;
    }

    // Upstream xAI realtime STT socket — with auto-reconnect.
    // xAI closes the upstream after its own session/utterance limits; we reopen
    // it transparently without dropping the client connection or losing state.
    const params = new URLSearchParams({
      sample_rate: String(sampleRate),
      encoding: 'pcm', // xAI: pcm | mulaw | alaw (pcm = signed 16-bit LE)
      endpointing: '500',
    });
    if (from) params.set('language', from);

    let upstreamOpen = false;
    let closing = false;
    const pending = []; // PCM frames buffered while upstream is (re)connecting
    let currentUpstream = null;

    let lastFinalText = '';
    let pendingText = '';   // accumulated is_final text, waiting for transcript.done
    let pendingTimer = null;

    function openUpstream() {
      if (closing) return;
      const up = new WsClient(`${GROK_WS_BASE}/stt?${params.toString()}`, {
        headers: { Authorization: `Bearer ${GROK_API_KEY}` },
      });
      currentUpstream = up;
      up.on('open', () => {
        upstreamOpen = true;
        console.log('grok stt upstream OPEN');
        for (const buf of pending) up.send(buf);
        pending.length = 0;
      });
      up.on('message', handleUpstreamMessage);
      up.on('error', (e) => {
        console.error('grok stt ws upstream error', e?.message || e);
      });
      up.on('close', () => {
        upstreamOpen = false;
        if (!closing) {
          // Client VAD controls session lifecycle (audio.done on silence);
          // this reconnect covers network drops and xAI internal limits.
          console.log('grok stt upstream closed by xAI — reconnecting in 100ms');
          setTimeout(openUpstream, 100);
        }
      });
    }
    openUpstream();

    // Translate a complete utterance. Deduplicates against the last sent text.
    const translateUtterance = async (text) => {
      const transcript = (text || '').trim();
      if (!transcript || transcript === lastFinalText) return;
      lastFinalText = transcript;
      console.log('grok stt → translate', JSON.stringify(transcript.slice(0, 80)));

      // Segment finalised → translate, then TTS only when client needs it.
      const tr = await grokTranslateText({ transcript, from, to });
      if (tr.error) return sendCtl({ type: 'error', error: tr.error });

      if (localTtsMode) {
        track({
          event: 'grok_stt_translation',
          lang_from: from || undefined,
          lang_to: to,
          props: { chars: transcript.length, tts: 'local' },
        });
        sendCtl({
          type: 'translation',
          orig: transcript,
          trans: tr.translated,
          lang: to,
          audio: '',
        });
      } else {
        const sp = await grokSynthesizeSpeech({ text: tr.translated, voice, lang: to });
        if (sp.error) return sendCtl({ type: 'error', error: sp.error });
        track({
          event: 'grok_stt_translation',
          lang_from: from || undefined,
          lang_to: to,
          props: { chars: transcript.length, voice, tts: 'grok' },
        });
        sendCtl({
          type: 'translation',
          orig: transcript,
          trans: tr.translated,
          lang: to,
          audio: sp.audio.toString('base64'),
        });
      }
    };

    // Named handler so openUpstream() can re-attach it on each new socket.
    async function handleUpstreamMessage(data) {
      let evt;
      try {
        evt = JSON.parse(data.toString());
      } catch (_) {
        return;
      }

      // Stream partials for live captions (no translation yet).
      if (evt.type === 'transcript.partial' && !evt.is_final) {
        if (typeof evt.text === 'string') sendCtl({ type: 'partial', text: evt.text });
        if (evt.speech_final === true) {
          console.log('grok stt SPEECH_FINAL (non-final partial) text=',
            (typeof evt.text === 'string' ? evt.text : '').slice(0, 80));
        }
        return;
      }

      // is_final: a ~3 s locked segment — safety fallback only.
      // Client VAD sends audio.done on silence so transcript.done is the
      // normal path; this timer fires only if the client never sends audio.done.
      if (evt.type === 'transcript.partial' && evt.is_final === true) {
        if (evt.speech_final === true) {
          console.log('grok stt SPEECH_FINAL (on is_final) text=',
            (typeof evt.text === 'string' ? evt.text : '').slice(0, 80));
        }
        const text = (typeof evt.text === 'string' ? evt.text : '').trim();
        if (!text) return;
        pendingText = text;
        clearTimeout(pendingTimer);
        pendingTimer = setTimeout(() => {
          const t = pendingText;
          pendingText = '';
          pendingTimer = null;
          translateUtterance(t);
        }, 4000);
        return;
      }

      // transcript.done: utterance complete (sent by xAI after audio.done or silence).
      if (evt.type === 'transcript.done') {
        if (evt.speech_final === true) {
          console.log('grok stt SPEECH_FINAL (on transcript.done) text=',
            (typeof evt.text === 'string' ? evt.text : '').slice(0, 80));
        }
        clearTimeout(pendingTimer);
        pendingTimer = null;
        pendingText = '';
        const text = (typeof evt.text === 'string' ? evt.text : '').trim();
        translateUtterance(text);
      }
    }

    // App → us. Binary frames are raw PCM; text frames are control messages.
    client.on('message', (data, isBinary) => {
      if (isBinary) {
        if (upstreamOpen && currentUpstream?.readyState === WsClient.OPEN) {
          currentUpstream.send(data);
        } else {
          pending.push(data);
        }
        return;
      }
      let msg;
      try {
        msg = JSON.parse(data.toString());
      } catch (_) {
        return;
      }
      if (msg.type === 'audio.done' && currentUpstream?.readyState === WsClient.OPEN) {
        currentUpstream.send(JSON.stringify({ type: 'audio.done' }));
      }
    });

    client.on('close', () => {
      closing = true;
      clearTimeout(pendingTimer);
      pendingTimer = null;
      try {
        if (currentUpstream?.readyState === WsClient.OPEN) {
          currentUpstream.send(JSON.stringify({ type: 'audio.done' }));
        }
        currentUpstream?.close();
      } catch (_) {}
    });
    client.on('error', () => {
      clearTimeout(pendingTimer);
      pendingTimer = null;
      try {
        upstream.close();
      } catch (_) {}
    });
  });

  return wss;
}

const server = app.listen(PORT, '0.0.0.0', () => {
  // eslint-disable-next-line no-console
  console.log(
    `Listening on http://0.0.0.0:${PORT} (web UI: ${hasWebUi ? 'yes' : 'no'})`,
  );
});
attachGrokSttWs(server);

// Un créneau (langue + jour + heure locale) ne part qu'UNE fois, même si le
// serveur redémarre dans l'heure. `lastSlot` (ci-dessous) vit en mémoire : chaque
// déploiement le remettait à zéro, et la diffusion repartait au premier tick —
// deux « 6 Colombiennes en ligne » à une demi-heure d'écart le 2026-12-17, après
// des déploiements. Le créneau est donc aussi écrit dans analytics_events
// (event 'broadcast_slot'), et relu avant d'envoyer.
async function broadcastSlotAlreadyFired(lang, slot) {
  const sb = supabase();
  if (!sb) return false;
  try {
    const since = new Date(Date.now() - 3 * 3600e3).toISOString();
    const { data, error } = await sb
      .from('analytics_events')
      .select('id')
      .eq('event', 'broadcast_slot')
      .eq('props->>slot', `${lang}:${slot}`)
      .gte('created_at', since)
      .limit(1);
    // Impossible de savoir : on garde l'ancien comportement (envoyer) plutôt
    // que de faire taire la diffusion pour de bon.
    if (error) return false;
    return (data || []).length > 0;
  } catch (_) {
    return false;
  }
}

async function markBroadcastSlot(lang, slot) {
  const sb = supabase();
  if (!sb) return;
  try {
    await sb
      .from('analytics_events')
      .insert({ event: 'broadcast_slot', props: { slot: `${lang}:${slot}` } });
  } catch (_) {
    /* au pire, le créneau n'est pas retenu : même comportement qu'avant */
  }
}

// In-process per-market scheduler for the "X en ligne" broadcast. Zero-dep:
// every minute, for each market, it checks the market's LOCAL hour (DST-correct)
// and fires once per matching local hour, nudging only that market's language.
// A market with no hours configured is skipped; the manual endpoint still works.
const activeMarkets = BROADCAST_MARKETS.filter((m) => m.hours.length > 0);
if (activeMarkets.length > 0) {
  const lastSlot = {}; // lang → last fired "day-hour"
  const timer = setInterval(() => {
    for (const m of activeMarkets) {
      const p = localParts(m.tz);
      if (!p || !m.hours.includes(p.hour)) continue;
      const slot = `${p.day}-${p.hour}`;
      if (lastSlot[m.lang] === slot) continue; // already fired this local hour
      lastSlot[m.lang] = slot;
      (async () => {
        // Déjà parti dans cette heure (avant un redémarrage) : on ne renvoie pas.
        if (await broadcastSlotAlreadyFired(m.lang, slot)) {
          console.log(`[broadcast] auto ${m.lang} skipped: slot ${slot} already fired`);
          return;
        }
        // Marqué AVANT l'envoi : si le serveur redémarre pendant la diffusion,
        // la suivante ne repart pas.
        await markBroadcastSlot(m.lang, slot);
        const out = await runOnlineBroadcast({ recipientLang: m.lang });
        console.log(`[broadcast] auto ${m.lang}`, JSON.stringify(out));
      })().catch((e) =>
        console.error(`[broadcast] auto ${m.lang} error`, e?.message || e));
    }
  }, 60 * 1000);
  timer.unref?.();
  // eslint-disable-next-line no-console
  console.log(
    `[broadcast] scheduler on: ${activeMarkets
      .map((m) => `${m.lang}@${m.tz}[${m.hours.join(',')}]`)
      .join(' ')}`,
  );
}

// Reminder copy, localised into each RECIPIENT's language (so a Japanese user
// never gets a French reminder). Falls back en → fr for unlisted languages.
const SCHED_REMINDER_I18N = {
  fr: { title: '📞 Rappel d\'appel', body: (n) => `Ton appel avec ${n} commence bientôt`, none: 'Ton appel planifié commence bientôt' },
  en: { title: '📞 Call reminder', body: (n) => `Your call with ${n} starts soon`, none: 'Your scheduled call starts soon' },
  es: { title: '📞 Recordatorio de llamada', body: (n) => `Tu llamada con ${n} empieza pronto`, none: 'Tu llamada programada empieza pronto' },
  de: { title: '📞 Anruf-Erinnerung', body: (n) => `Dein Anruf mit ${n} beginnt bald`, none: 'Dein geplanter Anruf beginnt bald' },
  it: { title: '📞 Promemoria chiamata', body: (n) => `La tua chiamata con ${n} sta per iniziare`, none: 'La tua chiamata pianificata sta per iniziare' },
  pt: { title: '📞 Lembrete de chamada', body: (n) => `A tua chamada com ${n} começa em breve`, none: 'A tua chamada agendada começa em breve' },
  nl: { title: '📞 Herinnering oproep', body: (n) => `Je gesprek met ${n} begint binnenkort`, none: 'Je geplande gesprek begint binnenkort' },
  ar: { title: '📞 تذكير بمكالمة', body: (n) => `مكالمتك مع ${n} ستبدأ قريبًا`, none: 'مكالمتك المجدولة ستبدأ قريبًا' },
  ru: { title: '📞 Напоминание о звонке', body: (n) => `Твой звонок с ${n} скоро начнётся`, none: 'Твой запланированный звонок скоро начнётся' },
  zh: { title: '📞 通话提醒', body: (n) => `你和 ${n} 的通话即将开始`, none: '你预约的通话即将开始' },
  ja: { title: '📞 通話リマインダー', body: (n) => `${n} との通話がまもなく始まります`, none: '予約した通話がまもなく始まります' },
  ko: { title: '📞 통화 알림', body: (n) => `${n} 님과의 통화가 곧 시작돼요`, none: '예약한 통화가 곧 시작돼요' },
};
function schedReminderPayload(lang, peerName, callId, peerId) {
  const code = String(lang || '').toLowerCase().split(/[-_]/)[0];
  const m = SCHED_REMINDER_I18N[code] || SCHED_REMINDER_I18N.en;
  return {
    title: m.title,
    body: peerName ? m.body(peerName) : m.none,
    type: 'call_reminder',
    data: {
      scheduledCallId: String(callId),
      ...(peerId ? { peerId: String(peerId) } : {}),
    },
  };
}

// ── Scheduled-call reminders ─────────────────────────────────────────────────
// Every minute, find planned calls (table `scheduled_calls`, migration 0042)
// whose start is within SCHEDULED_CALL_LEAD_MS and that haven't been reminded
// yet, push BOTH parties, and stamp `reminder_sent_at` so each fires exactly
// once. Rows whose start is long past are marked without notifying (stale).
const SCHEDULED_CALL_LEAD_MS = Number(
  process.env.SCHEDULED_CALL_LEAD_MS || 5 * 60 * 1000,
);
async function runScheduledCallReminders() {
  const sb = supabase();
  if (!sb) return { ok: false, error: 'supabase_not_configured' };
  const now = Date.now();
  const dueBefore = new Date(now + SCHEDULED_CALL_LEAD_MS).toISOString();
  const staleBefore = now - 2 * 60 * 60 * 1000; // 2h grace window
  const { data: rows, error } = await sb
    .from('scheduled_calls')
    .select('id, caller, callee, scheduled_at')
    .is('reminder_sent_at', null)
    .lte('scheduled_at', dueBefore)
    .order('scheduled_at', { ascending: true })
    .limit(100);
  if (error) {
    console.error('[sched] query error', error.message || error);
    return { ok: false, error: 'query_failed' };
  }
  let sent = 0;
  for (const r of rows || []) {
    const startMs = Date.parse(r.scheduled_at);
    // Stamp FIRST so a transient push failure can't make a row re-fire forever.
    await sb
      .from('scheduled_calls')
      .update({ reminder_sent_at: new Date().toISOString() })
      .eq('id', r.id);
    if (Number.isFinite(startMs) && startMs < staleBefore) continue; // stale
    // Each party's name (for the body) and language (to localise) — best-effort.
    const { data: people } = await sb
      .from('profiles')
      .select('id, display_name, language')
      .in('id', [r.caller, r.callee]);
    const personOf = (id) => (people || []).find((x) => x.id === id) || {};
    const nameOf = (id) => {
      const p = personOf(id);
      return typeof p.display_name === 'string' ? p.display_name.trim() : '';
    };
    const langOf = (id) => {
      const p = personOf(id);
      return typeof p.language === 'string' ? p.language : '';
    };
    try {
      await notifyUser(
        r.caller,
        schedReminderPayload(langOf(r.caller), nameOf(r.callee), r.id, r.callee),
      );
      await notifyUser(
        r.callee,
        schedReminderPayload(langOf(r.callee), nameOf(r.caller), r.id, r.caller),
      );
      sent += 1;
    } catch (e) {
      console.error('[sched] notify error', e?.message || e);
    }
  }
  return { ok: true, scanned: (rows || []).length, sent };
}

if (supabase()) {
  const schedTimer = setInterval(() => {
    runScheduledCallReminders()
      .then((out) => {
        if (out && out.sent) console.log('[sched] reminders', JSON.stringify(out));
      })
      .catch((e) => console.error('[sched] error', e?.message || e));
  }, 60 * 1000);
  schedTimer.unref?.();
  // eslint-disable-next-line no-console
  console.log(`[sched] reminder scheduler on (lead ${SCHEDULED_CALL_LEAD_MS}ms)`);
}

// Notifications d'engagement planifiees : demandes en attente 24 h, dire bonjour,
// message non lu, fin de Boost, recap du dimanche (backend/engagement.js ;
// journal = table notif_log, migration 0066).
require('./engagement').start({ supabase, notifyUser });

// L'hôtesse d'accueil : une minute après l'inscription, chaque nouvel utilisateur
// devient ami avec l'hôtesse (backend/hostess.js ; HOSTESS_ENABLED=0 pour couper).
require('./hostess').start({ supabase, notifyUser });

// Comptes IA (profiles.is_ai) : file d'actions, repondeur (2 reponses/jour par
// conversation) et mode autonome (backend/ai_agents.js ; table ai_actions,
// migration 0068). Inerte tant que AI_AGENTS_ENABLED n'est pas « 1 ».
require('./ai_agents').start({ supabase, notifyUser });

// Toujours quelques comptes IA en ligne, par pays et par genre (la bulle « En
// ligne » de Discover et son filtre ne doivent jamais tomber sur « personne ») :
// backend/ai_presence.js ; AI_PRESENCE_OFF=1 pour couper.
require('./ai_presence').start({ supabase });

// Rattrapage ponctuel des IA (1 message par personne). Protege par la cle
// service-role en Bearer ; dryRun par defaut.
app.post('/internal/ai-catchup', async (req, res) => {
  try {
    const m = /^Bearer\s+(.+)$/i.exec(String(req.headers.authorization || '').trim());
    if (!SUPABASE_SERVICE_ROLE_KEY || !m || m[1] !== SUPABASE_SERVICE_ROLE_KEY) return res.status(401).json({ error: 'unauthorized' });
    const sb = supabase();
    if (!sb) return res.status(503).json({ error: 'no_db' });
    const out = await require('./ai_agents').catchUp(
      { sb, notifyUser },
      { dryRun: req.body?.dryRun !== false, round: req.body?.round === 2 ? 2 : 1, immediate: req.body?.immediate === true });
    res.json(out);
  } catch (e) {
    res.status(500).json({ error: e?.message || String(e) });
  }
});

// Pro dont l'echeance est depassee (webhook perdu, achat test) : retour a free.
revenueCat.startExpirySweep(supabase);

// Chaque vocal du chat est transcrit par le serveur (OpenAI), sans dependre de
// l'app de l'expediteur : voir backend/voice_transcribe.js.
// Fournisseur : Grok d'abord, OpenAI en secours (VOICE_STT_PROVIDER=openai
// inverse l'ordre).
startVoiceTranscriber({
  supabase,
  supabaseUrl: SUPABASE_URL,
  openaiKey: OPENAI_API_KEY,
  model: WHISPER_MODEL,
  grokKey: GROK_API_KEY,
  grokBase: GROK_BASE,
  provider: process.env.VOICE_STT_PROVIDER?.trim(),
});
