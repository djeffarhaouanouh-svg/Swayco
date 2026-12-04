'use strict';

// Push-notification dispatcher. Fans out a single logical event to
// every Web Push subscription and FCM token registered for the
// recipient in `public.notification_targets`.
//
// Configuration (all optional — features lazy-load):
//   * Web Push:  VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT
//                ("mailto:you@example.com")
//   * FCM:       FIREBASE_SERVICE_ACCOUNT_JSON (the entire JSON pasted in
//                a single-line env var, OR FIREBASE_SERVICE_ACCOUNT_FILE
//                pointing to a JSON path on disk)
//   * Supabase:  SUPABASE_URL + SUPABASE_SERVICE_ROLE_KEY (required for
//                fan-out queries — we need to read every target row,
//                which RLS would otherwise gate on auth.uid())
//
// Without those env vars set, the relevant transport is a no-op:
//  - VAPID missing → web push targets skipped
//  - Firebase missing → fcm tokens skipped
//  - Supabase missing → endpoint returns 503

const { sendVoipPush, apnsConfigured } = require('./apns_voip');
const { maybeEmailNotification } = require('./email');

const SUPABASE_URL = process.env.SUPABASE_URL?.trim();
const SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY?.trim();
const VAPID_PUBLIC_KEY = process.env.VAPID_PUBLIC_KEY?.trim();
const VAPID_PRIVATE_KEY = process.env.VAPID_PRIVATE_KEY?.trim();
const VAPID_SUBJECT = process.env.VAPID_SUBJECT?.trim() || 'mailto:admin@example.com';

let _supabase = null;
function supabase() {
  if (_supabase) return _supabase;
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) return null;
  const { createClient } = require('@supabase/supabase-js');
  _supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  return _supabase;
}

let _webPushReady = false;
function webPush() {
  const wp = require('web-push');
  if (_webPushReady) return wp;
  if (!VAPID_PUBLIC_KEY || !VAPID_PRIVATE_KEY) return null;
  wp.setVapidDetails(VAPID_SUBJECT, VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY);
  _webPushReady = true;
  return wp;
}

let _firebase = null;
function firebaseMessaging() {
  if (_firebase) return _firebase;
  let serviceAccount;
  const inline = process.env.FIREBASE_SERVICE_ACCOUNT_JSON?.trim();
  const filePath = process.env.FIREBASE_SERVICE_ACCOUNT_FILE?.trim();
  if (inline) {
    try {
      serviceAccount = JSON.parse(inline);
    } catch (e) {
      console.error('[notify] FIREBASE_SERVICE_ACCOUNT_JSON parse failed', e);
      return null;
    }
  } else if (filePath) {
    try {
      const fs = require('fs');
      serviceAccount = JSON.parse(fs.readFileSync(filePath, 'utf8'));
    } catch (e) {
      console.error('[notify] FIREBASE_SERVICE_ACCOUNT_FILE read failed', e);
      return null;
    }
  } else {
    return null;
  }
  const admin = require('firebase-admin');
  try {
    if (!admin.apps.length) {
      admin.initializeApp({ credential: admin.credential.cert(serviceAccount) });
    }
    _firebase = admin.messaging();
    return _firebase;
  } catch (e) {
    console.error('[notify] firebase-admin init failed', e);
    return null;
  }
}

/**
 * Fan-out push to every transport registered for `recipientUid`.
 * Returns a per-target outcome array so callers can log /
 * troubleshoot. Never throws — caller errors are surfaced in the array.
 *
 * `payload` shape:
 *   {
 *     title: 'Lenny',
 *     body:  '👋 Coucou !',
 *     type:  'message' | 'friend_request' | 'incoming_call' | 'like',
 *     data:  { conversationId?, callerId?, …optional extras }
 *   }
 */
/**
 * Remove, from a callee's target list, every device that is ALSO registered to
 * the caller — those are the caller's own phones and ringing them makes the
 * caller's device show an incoming call from itself. Only meaningful for
 * `incoming_call`; every other notification type passes straight through.
 */
async function withoutCallerDevices(sb, targets, payload) {
  const callerId = payload.type === 'incoming_call'
    ? String((payload.data || {}).callerId || '')
    : '';
  if (!callerId) return targets;

  const { data: mine, error } = await sb
    .from('notification_targets')
    .select('fcm_token, endpoint')
    .eq('user_id', callerId);
  // On a lookup failure, ring as before rather than silently dropping a call.
  if (error || !mine || mine.length === 0) return targets;

  const callerTokens = new Set(mine.map((t) => t.fcm_token).filter(Boolean));
  const callerEndpoints = new Set(mine.map((t) => t.endpoint).filter(Boolean));
  return targets.filter(
    (t) => !(t.fcm_token && callerTokens.has(t.fcm_token))
        && !(t.endpoint && callerEndpoints.has(t.endpoint)),
  );
}

function isHttpsImage(url) {
  if (typeof url !== 'string') return '';
  const u = url.trim();
  if (!/^https:\/\//i.test(u) || u.length > 2000) return '';
  return u;
}

function actorIdFromPayload(payload) {
  const d = payload.data || {};
  return String(
    d.senderId || d.callerId || d.requesterId || d.peerId || d.inviterId || '',
  );
}

/**
 * Instagram / Snap style: the tray shows the ACTOR's face, not the app logo.
 * `payload.image` wins when the client already has it. We look the rest up
 * from profiles, likes included: everyone sees who liked them.
 */
async function resolveActorImage(sb, payload) {
  const explicit = isHttpsImage(payload.image);
  if (explicit) return explicit;
  if (payload.type === 'call_cancel' || payload.locked) return '';
  const id = actorIdFromPayload(payload);
  if (!id) return '';
  const { data } = await sb
    .from('profiles')
    .select('avatar_url, discover_photo_url, photos')
    .eq('id', id)
    .maybeSingle();
  if (!data) return '';
  const photos = Array.isArray(data.photos) ? data.photos : [];
  return (
    isHttpsImage(data.avatar_url) ||
    isHttpsImage(data.discover_photo_url) ||
    isHttpsImage(photos[0]) ||
    ''
  );
}

// Pays (tel que stocke dans `profiles.country`, en francais) -> code ISO2.
// Meme liste que `_kIso2` de lib/services/locations.dart.
const COUNTRY_ISO2 = {
  'France': 'fr', 'Belgique': 'be', 'Suisse': 'ch', 'Canada': 'ca',
  'États-Unis': 'us', 'Royaume-Uni': 'gb', 'Espagne': 'es', 'Portugal': 'pt',
  'Italie': 'it', 'Allemagne': 'de', 'Pays-Bas': 'nl', 'Mexique': 'mx',
  'Argentine': 'ar', 'Colombie': 'co', 'Brésil': 'br', 'Maroc': 'ma',
  'Algérie': 'dz', 'Tunisie': 'tn', 'Sénégal': 'sn', "Côte d'Ivoire": 'ci',
  'Angola': 'ao',
  'Égypte': 'eg', 'Arabie Saoudite': 'sa', 'Émirats arabes unis': 'ae',
  'Turquie': 'tr', 'Russie': 'ru', 'Chine': 'cn', 'Japon': 'jp',
  'Corée du Sud': 'kr', 'Inde': 'in', 'Australie': 'au', 'Luxembourg': 'lu',
  'Islande': 'is', 'Norvège': 'no', 'Suède': 'se', 'Danemark': 'dk',
  'Finlande': 'fi', 'Irlande': 'ie', 'Pologne': 'pl', 'Ukraine': 'ua',
  'Grèce': 'gr', 'Philippines': 'ph',
};

function flagEmoji(iso2) {
  if (!/^[a-z]{2}$/i.test(iso2 || '')) return '';
  return String.fromCodePoint(
    ...iso2.toUpperCase().split('').map((c) => 127397 + c.charCodeAt(0)),
  );
}

/**
 * Drapeau (emoji) du pays de celui qui fait l'action, ou ''.
 *
 * Seulement AVANT la rencontre : la presentation (demande, signe, message
 * special, message d'un inconnu) porte le drapeau, pour dire d'ou vient la
 * personne. Une fois qu'ils se sont likes (amitie acceptee) ou au moment du
 * match, on n'en met plus : ils se connaissent.
 */
async function resolveActorFlag(sb, payload, recipientUid) {
  const id = actorIdFromPayload(payload);
  if (!id) return '';
  if (payload.type === 'match') return '';
  try {
    const isUuid = (s) => /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(String(s));
    if (recipientUid && isUuid(id) && isUuid(recipientUid)) {
      const { data: rows } = await sb
        .from('friendships')
        .select('id')
        .eq('status', 'accepted')
        .or(
          `and(requester.eq.${id},addressee.eq.${recipientUid}),` +
            `and(requester.eq.${recipientUid},addressee.eq.${id})`,
        )
        .limit(1);
      if (rows && rows.length > 0) return '';
    }
    const { data } = await sb
      .from('profiles')
      .select('country')
      .eq('id', id)
      .maybeSingle();
    return flagEmoji(COUNTRY_ISO2[String((data && data.country) || '').trim()]);
  } catch (_) {
    return '';
  }
}

/**
 * Le drapeau remplace les emojis decoratifs des notifications : « Léa t'a
 * ajouté 🇧🇷 ». Sur un message le corps est le texte de la personne, donc le
 * drapeau va a cote de son nom (titre) ; idem pour une demande d'ami NON
 * floutee (« Isabela 🇧🇷 / veut être ami ») ; partout ailleurs, en fin de phrase.
 * Les appels (CallKit / sonnerie) restent tels quels.
 */
function withActorFlag(payload, flag) {
  if (!flag || payload.locked) return payload;
  const t = payload.type;
  if (t === 'incoming_call' || t === 'call_cancel') return payload;
  const d = payload.data || {};
  const isPlainMessage =
    t === 'message' && d.kind !== 'reaction' && String(d.special || '') !== 'true';
  // Une demande envoyée sans photo (ancienne app : titre générique « Nouveau
  // cœur ») garde le drapeau en fin de phrase.
  const namedRequest = t === 'friend_request' && !!isHttpsImage(payload.image);
  if (isPlainMessage || namedRequest) {
    return { ...payload, title: `${payload.title} ${flag}` };
  }
  return { ...payload, body: `${payload.body || ''} ${flag}`.trim() };
}

// Notifications qui ne disent pas qui : un like, et un message sous cadenas
// (voir MessageLock dans l'app). « Une Française vous a liké 🇫🇷 ».
const ANON_TITLE = {
  like: {
    fr: 'Nouveau like ❤️',
    en: 'New like ❤️',
    es: 'Nuevo me gusta ❤️',
    de: 'Neues Like ❤️',
    it: 'Nuovo like ❤️',
    pt: 'Novo gosto ❤️',
    nl: 'Nieuwe like ❤️',
    ar: 'إعجاب جديد ❤️',
    ru: 'Новый лайк ❤️',
    zh: '新的赞 ❤️',
    ja: '新しいいいね ❤️',
    ko: '새 좋아요 ❤️',
  },
  message: {
    fr: 'Nouveau message 💬',
    en: 'New message 💬',
    es: 'Nuevo mensaje 💬',
    de: 'Neue Nachricht 💬',
    it: 'Nuovo messaggio 💬',
    pt: 'Nova mensagem 💬',
    nl: 'Nieuw bericht 💬',
    ar: 'رسالة جديدة 💬',
    ru: 'Новое сообщение 💬',
    zh: '新消息 💬',
    ja: '新着メッセージ 💬',
    ko: '새 메시지 💬',
  },
};
// Quand la nationalité ou la langue ne permet pas de la dire.
const ANON_SOMEONE = {
  like: {
    fr: 'Quelqu’un vous a liké',
    en: 'Someone liked you',
    es: 'A alguien le gustas',
    de: 'Jemand hat dich gelikt',
    it: 'A qualcuno piaci',
    pt: 'Alguém gostou de ti',
    nl: 'Iemand vindt je leuk',
    ar: 'أعجب بك شخص ما',
    ru: 'Ты кому-то нравишься',
    zh: '有人赞了你',
    ja: '誰かがあなたをいいねしました',
    ko: '누군가 회원님을 좋아해요',
  },
  message: {
    fr: 'Quelqu’un t’a écrit un message',
    en: 'Someone sent you a message',
    es: 'Alguien te ha escrito un mensaje',
    de: 'Jemand hat dir eine Nachricht geschrieben',
    it: 'Qualcuno ti ha scritto un messaggio',
    pt: 'Alguém escreveu-te uma mensagem',
    nl: 'Iemand heeft je een bericht gestuurd',
    ar: 'شخص ما أرسل لك رسالة',
    ru: 'Тебе кто-то написал',
    zh: '有人给你发了消息',
    ja: '誰かからメッセージが届きました',
    ko: '누군가 메시지를 보냈어요',
  },
};
// Pays (libellé de `profiles.country`) -> [fr homme, fr femme, en, ja].
const DEMONYMS = {
  'France': ['Français', 'Française', 'French', 'フランス人'],
  'Belgique': ['Belge', 'Belge', 'Belgian', 'ベルギー人'],
  'Suisse': ['Suisse', 'Suisse', 'Swiss', 'スイス人'],
  'Canada': ['Canadien', 'Canadienne', 'Canadian', 'カナダ人'],
  'États-Unis': ['Américain', 'Américaine', 'American', 'アメリカ人'],
  'Royaume-Uni': ['Britannique', 'Britannique', 'British', 'イギリス人'],
  'Espagne': ['Espagnol', 'Espagnole', 'Spanish', 'スペイン人'],
  'Portugal': ['Portugais', 'Portugaise', 'Portuguese', 'ポルトガル人'],
  'Italie': ['Italien', 'Italienne', 'Italian', 'イタリア人'],
  'Allemagne': ['Allemand', 'Allemande', 'German', 'ドイツ人'],
  'Pays-Bas': ['Néerlandais', 'Néerlandaise', 'Dutch', 'オランダ人'],
  'Mexique': ['Mexicain', 'Mexicaine', 'Mexican', 'メキシコ人'],
  'Argentine': ['Argentin', 'Argentine', 'Argentine', 'アルゼンチン人'],
  'Colombie': ['Colombien', 'Colombienne', 'Colombian', 'コロンビア人'],
  'Brésil': ['Brésilien', 'Brésilienne', 'Brazilian', 'ブラジル人'],
  'Maroc': ['Marocain', 'Marocaine', 'Moroccan', 'モロッコ人'],
  'Algérie': ['Algérien', 'Algérienne', 'Algerian', 'アルジェリア人'],
  'Tunisie': ['Tunisien', 'Tunisienne', 'Tunisian', 'チュニジア人'],
  'Sénégal': ['Sénégalais', 'Sénégalaise', 'Senegalese', 'セネガル人'],
  "Côte d'Ivoire": ['Ivoirien', 'Ivoirienne', 'Ivorian', 'コートジボワール人'],
  'Angola': ['Angolais', 'Angolaise', 'Angolan', 'アンゴラ人'],
  'Égypte': ['Égyptien', 'Égyptienne', 'Egyptian', 'エジプト人'],
  'Arabie Saoudite': ['Saoudien', 'Saoudienne', 'Saudi', 'サウジアラビア人'],
  'Émirats arabes unis': ['Émirati', 'Émiratie', 'Emirati', 'アラブ首長国連邦の'],
  'Turquie': ['Turc', 'Turque', 'Turkish', 'トルコ人'],
  'Russie': ['Russe', 'Russe', 'Russian', 'ロシア人'],
  'Chine': ['Chinois', 'Chinoise', 'Chinese', '中国人'],
  'Japon': ['Japonais', 'Japonaise', 'Japanese', '日本人'],
  'Corée du Sud': ['Coréen', 'Coréenne', 'Korean', '韓国人'],
  'Inde': ['Indien', 'Indienne', 'Indian', 'インド人'],
  'Australie': ['Australien', 'Australienne', 'Australian', 'オーストラリア人'],
  'Luxembourg': ['Luxembourgeois', 'Luxembourgeoise', 'Luxembourgish', 'ルクセンブルク人'],
  'Islande': ['Islandais', 'Islandaise', 'Icelandic', 'アイスランド人'],
  'Norvège': ['Norvégien', 'Norvégienne', 'Norwegian', 'ノルウェー人'],
  'Suède': ['Suédois', 'Suédoise', 'Swedish', 'スウェーデン人'],
  'Danemark': ['Danois', 'Danoise', 'Danish', 'デンマーク人'],
  'Finlande': ['Finlandais', 'Finlandaise', 'Finnish', 'フィンランド人'],
  'Irlande': ['Irlandais', 'Irlandaise', 'Irish', 'アイルランド人'],
  'Pologne': ['Polonais', 'Polonaise', 'Polish', 'ポーランド人'],
  'Ukraine': ['Ukrainien', 'Ukrainienne', 'Ukrainian', 'ウクライナ人'],
  'Grèce': ['Grec', 'Grecque', 'Greek', 'ギリシャ人'],
  'Philippines': ['Philippin', 'Philippine', 'Filipino', 'フィリピン人'],
};

/** La phrase, dans la langue [lang], pour quelqu'un de [country] / [gender]. */
function anonymousBody(kind, lang, country, gender) {
  const d = DEMONYMS[String(country || '').trim()];
  const g = String(gender || '').trim().toLowerCase();
  const flag = flagEmoji(COUNTRY_ISO2[String(country || '').trim()]);
  let text = ANON_SOMEONE[kind][lang] || ANON_SOMEONE[kind].en;
  if (d && (g === 'f' || g === 'm')) {
    const woman = g === 'f';
    if (lang === 'fr') {
      const who = woman ? `Une ${d[1]}` : `Un ${d[0]}`;
      text = kind === 'like' ? `${who} vous a liké` : `${who} t’a écrit un message`;
    } else if (lang === 'en') {
      const noun = woman ? 'woman' : 'man';
      const article = /^[AEIOU]/.test(d[2]) ? 'An' : 'A';
      text = kind === 'like'
        ? `${article} ${d[2]} ${noun} liked you`
        : `${article} ${d[2]} ${noun} sent you a message`;
    } else if (lang === 'ja') {
      const who = d[3] + (woman ? '女性' : '男性');
      text = kind === 'like'
        ? `${who}があなたをいいねしました`
        : `${who}からメッセージが届きました`;
    }
  }
  return flag ? `${text} ${flag}` : text;
}

/** [payload] réécrit sans nom ni photo, d'après le profil de l'expéditeur. */
async function anonymise(sb, payload, kind, lang) {
  const { data } = await sb
    .from('profiles')
    .select('country, gender')
    .eq('id', actorIdFromPayload(payload))
    .maybeSingle();
  return {
    ...payload,
    title: ANON_TITLE[kind][lang] || ANON_TITLE[kind].en,
    body: anonymousBody(kind, lang, data && data.country, data && data.gender),
    image: '',
    locked: true,
  };
}

/** Un like (le cœur) : « Une Française vous a liké 🇫🇷 », sans nom ni photo.
 *  Une demande d'ami garde le sien. */
async function anonymousLike(sb, recipientUid, payload) {
  if (payload.type !== 'friend_request') return payload;
  if ((payload.data || {}).kind === 'friend') return payload;
  if (!actorIdFromPayload(payload)) return payload;
  try {
    const { data: me } = await sb
      .from('profiles')
      .select('language')
      .eq('id', recipientUid)
      .maybeSingle();
    const lang = String((me && me.language) || '').slice(0, 2).toLowerCase();
    return await anonymise(sb, payload, 'like', lang);
  } catch (_) {
    return payload;
  }
}

/**
 * Quelqu'un qui n'est pas son ami écrit à un homme sans Pro qui ne lui a jamais
 * écrit : la notification ne dit ni qui ni quoi. Au moindre doute (lecture
 * ratée), elle part telle quelle.
 */
async function lockedMessage(sb, recipientUid, payload) {
  if (payload.type !== 'message') return payload;
  const sender = actorIdFromPayload(payload);
  const isUuid = (s) => /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(String(s));
  if (!isUuid(sender) || !isUuid(recipientUid) || sender === recipientUid) return payload;
  try {
    const { data: me, error } = await sb
      .from('profiles')
      .select('gender, is_pro, subscription_tier, language')
      .eq('id', recipientUid)
      .maybeSingle();
    if (error || !me) return payload;
    if (me.gender === 'f' || me.is_pro === true) return payload;
    if (me.subscription_tier && me.subscription_tier !== 'free') return payload;
    const conv = 'dm-' + [recipientUid, sender].sort().join('-');
    if (String((payload.data || {}).conversationId || conv) !== conv) return payload;
    const wrote = await sb.from('messages').select('id')
      .eq('conversation_id', conv).eq('sender', recipientUid).limit(1);
    if (wrote.error || (wrote.data || []).length > 0) return payload;
    const friends = await sb.from('friendships').select('id')
      .eq('status', 'accepted')
      .or(`and(requester.eq.${sender},addressee.eq.${recipientUid}),` +
          `and(requester.eq.${recipientUid},addressee.eq.${sender})`)
      .limit(1);
    if (friends.error || (friends.data || []).length > 0) return payload;
    const lang = String(me.language || '').slice(0, 2).toLowerCase();
    return await anonymise(sb, payload, 'message', lang);
  } catch (_) {
    return payload;
  }
}

async function notifyUser(recipientUid, payload) {
  const out = { ok: 0, failed: 0, results: [] };
  const sb = supabase();
  if (!sb) {
    out.results.push({ error: 'supabase-not-configured' });
    return out;
  }
  if (!recipientUid || !payload || !payload.title) {
    out.results.push({ error: 'invalid-args' });
    return out;
  }

  // Call mute: if this is an incoming call and the callee has muted the
  // caller, drop the whole push — this is the only way to keep iOS CallKit
  // (which rings straight from the VoIP push) silent for that pair.
  if (payload.type === 'incoming_call') {
    const callerId = String((payload.data || {}).callerId || '');
    if (callerId) {
      const { data: prof } = await sb
        .from('profiles')
        .select('muted_call_peers')
        .eq('id', recipientUid)
        .maybeSingle();
      const muted = (prof && prof.muted_call_peers) || [];
      if (Array.isArray(muted) && muted.includes(callerId)) {
        out.results.push({ skipped: 'callee-muted-caller' });
        return out;
      }
    }
  }

  const { data: allTargets, error } = await sb
    .from('notification_targets')
    .select('*')
    .eq('user_id', recipientUid);
  if (error) {
    out.results.push({ error: error.message });
    return out;
  }
  if (!allTargets || allTargets.length === 0) {
    return out;
  }

  // A device the CALLER is signed into must never ring for the caller's own
  // call. Migration 0045 makes a token single-owner, but a device registered
  // to the callee before that shipped can still linger, and a phone can be
  // signed into both accounts across a reinstall. Drop any target of the
  // callee that is also one of the caller's own devices.
  const targets = await withoutCallerDevices(sb, allTargets, payload);
  if (targets.length === 0) {
    out.results.push({ skipped: 'all-targets-belong-to-caller' });
    return out;
  }

  const wp = webPush();
  const fcm = firebaseMessaging();
  payload = await lockedMessage(sb, recipientUid, payload);
  payload = await anonymousLike(sb, recipientUid, payload);
  const imageUrl = await resolveActorImage(sb, payload);
  const flag = await resolveActorFlag(sb, payload, recipientUid);
  const flagged = withActorFlag(payload, flag);
  const payloadOut = imageUrl ? { ...flagged, image: imageUrl } : flagged;

  await Promise.all(
    targets.map(async (t) => {
      try {
        if (payload.type === 'call_cancel' && t.platform === 'web') {
          // Nothing to stop on web: the ring there is a DOM dialog owned by a
          // tab that is, by definition, already running — the realtime cancel
          // reaches it directly.
          out.results.push({ id: t.id, skipped: 'cancel-not-web' });
          return;
        }
        if (payload.type === 'call_cancel' && t.platform === 'ios') {
          // iPhone : c'est le push VoIP (cible `ios_voip`) qui éteint CallKit.
          // Par FCM, la ligne partait avec un bloc `notification`, et iOS
          // affichait une bannière intitulée « call_cancel » (vu 2026-12-04).
          out.results.push({ id: t.id, skipped: 'cancel-ios-voip-only' });
          return;
        }
        if (t.platform === 'web') {
          if (!wp) {
            out.results.push({ id: t.id, skipped: 'vapid-missing' });
            return;
          }
          const subscription = {
            endpoint: t.endpoint,
            keys: { p256dh: t.p256dh, auth: t.auth_key },
          };
          await wp.sendNotification(
            subscription,
            JSON.stringify(payloadOut),
            { TTL: 60 },
          );
          out.ok += 1;
          out.results.push({ id: t.id, sent: 'web' });
        } else if (t.platform === 'ios' || t.platform === 'android') {
          if (!fcm) {
            out.results.push({ id: t.id, skipped: 'firebase-missing' });
            return;
          }
          // Android incoming calls go out DATA-ONLY: a `notification`
          // block would make the OS draw a plain tray banner and skip our
          // Dart background isolate, so the full-screen WhatsApp-style
          // ringer (flutter_local_notifications, fullScreenIntent) would
          // never run. Without the notification block the background
          // handler wakes and builds the call UI itself — title/body are
          // passed inside `data` instead. iOS keeps the notification block
          // (CallKit/VoIP is a separate follow-up) so it still rings.
          // Le renoncement voyage comme la sonnerie : DONNÉES SEULES, pas de
          // bloc `notification`. Deux raisons, et les deux comptent. Un bloc
          // `notification` ne réveille pas l'isolat Dart quand l'app est morte,
          // et c'est précisément là qu'il faut agir : la sonnerie Android est
          // `ongoing`, l'utilisateur ne peut pas la balayer, seul du code la
          // retire. Et il afficherait une bannière — pour un message dont le
          // seul rôle est d'en EFFACER une.
          //
          // Ce cas ne partait pas du tout vers Android : « le chemin où l'app
          // est vivante s'en charge par le temps réel », disait le commentaire.
          // Vrai, sauf que l'app morte est le seul cas où la notification
          // existe.
          const isCallAndroid =
            (payload.type === 'incoming_call' ||
              payload.type === 'call_cancel') &&
            t.platform === 'android';
          // Instagram / Snap style sur Android : quand on a la photo de
          // l'acteur, la notification part en DONNEES SEULES et c'est l'app
          // (isolat Dart, flutter_local_notifications) qui la dessine avec la
          // photo en GRANDE ICONE ronde a la place du logo. Un bloc
          // `notification` serait dessine par le systeme, avec le logo.
          // Sans photo (ex. demande d'ami floue) : bloc `notification` normal.
          const dataOnlyAndroid =
            isCallAndroid || (t.platform === 'android' && !!imageUrl);
          const data = {
            ...Object.fromEntries(
              Object.entries(payload.data || {}).map(([k, v]) => [k, String(v)]),
            ),
            // Carry the notification type so a tap can route the app
            // to the right screen (see NotificationRouter on the client).
            ...(payload.type ? { type: String(payload.type) } : {}),
            ...(dataOnlyAndroid
              ? { title: String(payloadOut.title || ''), body: String(payloadOut.body || '') }
              : {}),
            ...(imageUrl ? { imageUrl } : {}),
          };
          const msg = {
            token: t.fcm_token,
            ...(dataOnlyAndroid
              ? {}
              : {
                  notification: {
                    title: payloadOut.title,
                    body: payloadOut.body || '',
                    ...(imageUrl ? { image: imageUrl } : {}),
                  },
                }),
            data,
            android: {
              priority: 'high',
              ...(!dataOnlyAndroid && imageUrl
                ? { notification: { imageUrl } }
                : {}),
            },
            apns: {
              payload: {
                aps: {
                  sound: 'default',
                  ...(!isCallAndroid && imageUrl
                    ? { 'mutable-content': 1 }
                    : {}),
                },
              },
              headers: { 'apns-priority': '10' },
              ...(!isCallAndroid && imageUrl
                ? { fcmOptions: { imageUrl } }
                : {}),
            },
          };
          await fcm.send(msg);
          out.ok += 1;
          out.results.push({ id: t.id, sent: t.platform });
        } else if (t.platform === 'ios_voip') {
          // iOS CallKit rides a VoIP push sent straight to APNs (FCM can't
          // send VoIP). Only calls use this transport: the ring
          // ('incoming_call') and its cancel ('call_cancel', which tells the
          // native side to end the CallKit ring — see AppDelegate.swift).
          if (payload.type !== 'incoming_call' && payload.type !== 'call_cancel') {
            out.results.push({ id: t.id, skipped: 'voip-non-call' });
            return;
          }
          if (!apnsConfigured()) {
            out.results.push({ id: t.id, skipped: 'apns-not-configured' });
            return;
          }
          const d = payload.data || {};
          const res = await sendVoipPush(t.fcm_token, {
            type: String(payload.type),
            callId: String(d.callId || ''),
            roomName: String(d.roomName || ''),
            callerId: String(d.callerId || ''),
            callerName: String(payload.title || ''),
          });
          if (res.ok) {
            out.ok += 1;
            out.results.push({ id: t.id, sent: 'ios_voip' });
          } else {
            out.failed += 1;
            out.results.push({ id: t.id, error: res.reason });
            // Only purge tokens APNs says are truly GONE. We deliberately do
            // NOT purge on BadDeviceToken / BadEnvironmentKeyInToken anymore:
            // those can indicate a config issue (wrong key/topic/environment)
            // rather than a dead token, and purging them every failed call was
            // making the row vanish before it could be inspected.
            if (res.status === 410 || res.reason === 'Unregistered') {
              await sb.from('notification_targets').delete().eq('id', t.id);
            }
          }
        } else {
          out.results.push({ id: t.id, skipped: 'unknown-platform' });
        }
      } catch (e) {
        out.failed += 1;
        out.results.push({ id: t.id, error: e?.message || String(e) });
        // Gone / expired subscription → purge so we stop re-trying.
        const status = e?.statusCode || e?.code;
        if (status === 404 || status === 410 ||
            status === 'messaging/registration-token-not-registered') {
          await sb.from('notification_targets').delete().eq('id', t.id);
        }
      }
    }),
  );

  // Re-engagement email fallback — best-effort, fire-and-forget so it never
  // adds latency to (or fails) the push path. Self-gates on offline + throttle
  // + opt-out inside, and no-ops entirely when RESEND_API_KEY is unset.
  maybeEmailNotification(sb, recipientUid, payloadOut).catch(() => {});

  // Per-target outcome in the Railway logs so a missing push can be
  // diagnosed at a glance: e.g. `sent: ios_voip`, `error: BadDeviceToken`,
  // `skipped: apns-not-configured`.
  console.log(
    `[notify] uid=${recipientUid} type=${payload.type} ` +
      `ok=${out.ok} failed=${out.failed} ${JSON.stringify(out.results)}`,
  );

  return out;
}

// ── Held pushes ──────────────────────────────────────────────────────────────
// Discover's "retour" can take a like back right after the swipe, and a push
// already sent can't be recalled. So the "veut te matcher" push of a like is held
// for a few minutes and sent only if that like is still pending when the time
// comes: a like withdrawn in between never makes a notification, and neither
// does one the other side already answered in the app.
//
// The wait lives in this process: a restart inside the delay drops the push (the
// request is still in the recipient's Demandes). Held pushes are bounded, and a
// request that can't be held is simply sent at once by the caller.
const MAX_HOLD_SEC = 600;
const MAX_HELD = 5000;
const UUID_RE = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
let _held = 0;

/**
 * Holds `payload` for `delaySeconds`, then sends it unless the friendship row
 * `friendshipId` is gone or no longer `pending`. Returns false (nothing held)
 * when the delay or the id is unusable, Supabase is off, or too many pushes are
 * already waiting: the caller then sends right away, as before.
 */
function scheduleNotify(recipientUid, payload, { delaySeconds, friendshipId }, deps = {}) {
  const sb = (deps.supabase || supabase)();
  const send = deps.notifyUser || notifyUser;
  const later = deps.setTimeout || setTimeout;
  const delay = Math.min(Number(delaySeconds), MAX_HOLD_SEC);
  if (!(delay > 0) || !UUID_RE.test(String(friendshipId || '')) || !sb || _held >= MAX_HELD) {
    return false;
  }
  _held += 1;
  const timer = later(async () => {
    _held -= 1;
    try {
      const { data: row, error } = await sb
        .from('friendships')
        // `*` : la colonne `kind` peut ne pas exister encore.
        .select('*')
        .eq('id', friendshipId)
        .maybeSingle();
      // A failed lookup sends: better a push for a like just withdrawn than none.
      if (!error && (!row || row.status !== 'pending')) {
        console.log(
          `[notify] held ${payload.type} for ${recipientUid} dropped: ` +
            `like ${row ? row.status : 'withdrawn'}`,
        );
        return;
      }
      // Le like est devenu une demande d'ami entre-temps : sa notification est
      // déjà partie, celle du like ne suit pas.
      if (!error && row && row.kind === 'friend' &&
          (payload.data || {}).kind === 'like') {
        return;
      }
      await send(recipientUid, payload);
    } catch (e) {
      console.error('[notify] held push failed', e);
    }
  }, delay * 1000);
  if (timer && typeof timer.unref === 'function') timer.unref();
  return true;
}

module.exports = {
  notifyUser,
  scheduleNotify,
  _test: { heldCount: () => _held, anonymousBody, anonymousLike },
};
