import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import 'call_text_log.dart';

/// The signed-in user's Supabase JWT, or null for guests / when Supabase isn't
/// initialised. Attached to the translation-session request so the backend can
/// gate on the caller's remaining live-translation credits.
String? _supabaseAccessToken() {
  try {
    return Supabase.instance.client.auth.currentSession?.accessToken;
  } catch (_) {
    return null;
  }
}

/// JSON headers carrying the signed-in user's JWT when there is one.
///
/// Every `/translation/*` route spends a paid provider key (DeepSeek, OpenAI,
/// Grok). Without a caller identity the backend cannot tell a user from a
/// stranger using it as a free translation gateway, so the token travels with
/// each call. Guests and the web preview still get `null` here — the backend
/// decides whether to accept that (see `TRANSLATION_REQUIRE_AUTH`), so an
/// already-installed app keeps working until the flag is turned on.
Map<String, String> _jsonAuthHeaders({String charset = ''}) {
  final headers = <String, String>{
    'Content-Type':
        charset.isEmpty ? 'application/json' : 'application/json; $charset',
  };
  final token = _supabaseAccessToken();
  if (token != null && token.isNotEmpty) {
    headers['Authorization'] = 'Bearer $token';
  }
  return headers;
}

class TranslationApiException implements Exception {
  TranslationApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => 'TranslationApiException($statusCode): $message';
}

Uri _translationSessionUri() {
  const fromEnv = String.fromEnvironment('TOKEN_API_BASE');
  if (fromEnv.isNotEmpty) {
    final b = fromEnv.replaceAll(RegExp(r'/$'), '');
    return Uri.parse('$b/translation/realtime/session');
  }
  if (kIsWeb) {
    final o = Uri.base.removeFragment();
    return Uri(
      scheme: o.scheme,
      host: o.host,
      port: o.hasPort ? o.port : null,
      path: '/translation/realtime/session',
    );
  }
  final b = resolvedTokenApiBase().replaceAll(RegExp(r'/$'), '');
  return Uri.parse('$b/translation/realtime/session');
}

Uri _translationCallsUri() {
  const fromEnv = String.fromEnvironment('TOKEN_API_BASE');
  if (fromEnv.isNotEmpty) {
    final b = fromEnv.replaceAll(RegExp(r'/$'), '');
    return Uri.parse('$b/translation/realtime/calls');
  }
  if (kIsWeb) {
    final o = Uri.base.removeFragment();
    return Uri(
      scheme: o.scheme,
      host: o.host,
      port: o.hasPort ? o.port : null,
      path: '/translation/realtime/calls',
    );
  }
  final b = resolvedTokenApiBase().replaceAll(RegExp(r'/$'), '');
  return Uri.parse('$b/translation/realtime/calls');
}

Uri _translationTextUri() {
  const fromEnv = String.fromEnvironment('TOKEN_API_BASE');
  if (fromEnv.isNotEmpty) {
    final b = fromEnv.replaceAll(RegExp(r'/$'), '');
    return Uri.parse('$b/translation/text');
  }
  if (kIsWeb) {
    final o = Uri.base.removeFragment();
    return Uri(
      scheme: o.scheme,
      host: o.host,
      port: o.hasPort ? o.port : null,
      path: '/translation/text',
    );
  }
  final b = resolvedTokenApiBase().replaceAll(RegExp(r'/$'), '');
  return Uri.parse('$b/translation/text');
}

// `_translationTtsUri()` est partie avec `fetchSpeech()`, son unique
// utilisatrice : plus personne dans l'app ne demande une voix au serveur.

Uri _translationVoiceUri() {
  const fromEnv = String.fromEnvironment('TOKEN_API_BASE');
  if (fromEnv.isNotEmpty) {
    final b = fromEnv.replaceAll(RegExp(r'/$'), '');
    return Uri.parse('$b/translation/voice');
  }
  if (kIsWeb) {
    final o = Uri.base.removeFragment();
    return Uri(
      scheme: o.scheme,
      host: o.host,
      port: o.hasPort ? o.port : null,
      path: '/translation/voice',
    );
  }
  final b = resolvedTokenApiBase().replaceAll(RegExp(r'/$'), '');
  return Uri.parse('$b/translation/voice');
}

/// Realtime STT WebSocket URI: `ws(s)://<backend>/translation/voice/stt`
/// Sender-side route: [from] = my spoken language, [to] = the peer's language
/// (the language we translate INTO and speak to them). Mirrors the resolution
/// of [_translationVoiceUri] but swaps the scheme to ws/wss.
Uri voiceSttWsUri({
  required String from,
  required String to,
  String voice = 'eve',
  // When true the backend skips cloud TTS and sends only translated text;
  // the native app generates audio locally with the local TTS engine.
  bool localTts = false,
}) {
  final query = <String, String>{
    if (from.isNotEmpty) 'from': from,
    'to': to,
    'voice': voice,
    'sample_rate': '16000',
    if (localTts) 'local_tts': 'true',
  };
  String wsScheme(String httpScheme) => httpScheme == 'https' ? 'wss' : 'ws';
  Uri build(String scheme, String host, int? port) => Uri(
        scheme: wsScheme(scheme),
        host: host,
        port: port,
        path: '/translation/voice/stt',
        queryParameters: query,
      );

  const fromEnv = String.fromEnvironment('TOKEN_API_BASE');
  if (fromEnv.isNotEmpty) {
    final u = Uri.parse(fromEnv.replaceAll(RegExp(r'/$'), ''));
    return build(u.scheme, u.host, u.hasPort ? u.port : null);
  }
  if (kIsWeb) {
    final o = Uri.base.removeFragment();
    return build(o.scheme, o.host, o.hasPort ? o.port : null);
  }
  final u = Uri.parse(resolvedTokenApiBase().replaceAll(RegExp(r'/$'), ''));
  return build(u.scheme, u.host, u.hasPort ? u.port : null);
}

Map<String, dynamic> _decodeObjectMap(String body) {
  final decoded = jsonDecode(body);
  if (decoded is Map) {
    return Map<String, dynamic>.from(decoded);
  }
  throw FormatException('response is not a JSON object');
}

/// Extract [expires_at] from the live engine `client_secrets` response (seconds or ms since epoch).
DateTime? pickSessionExpiresAt(Map<String, dynamic> j) {
  num? n;
  final cs = j['client_secret'];
  if (cs is Map && cs['expires_at'] != null) {
    final v = cs['expires_at'];
    if (v is num) {
      n = v;
    } else if (v is String) {
      n = num.tryParse(v.trim());
    }
  }
  if (n == null && j['expires_at'] != null) {
    final v = j['expires_at'];
    if (v is num) {
      n = v;
    } else if (v is String) {
      n = num.tryParse(v.trim());
    }
  }
  if (n == null) return null;
  final v = n.toDouble();
  if (v > 1e12) {
    return DateTime.fromMillisecondsSinceEpoch(v.toInt());
  }
  return DateTime.fromMillisecondsSinceEpoch((v * 1000).toInt());
}

/// Extract ephemeral client secret from the live engine `client_secrets` JSON (shapes vary).
String? pickClientSecret(Map<String, dynamic> j) {
  final cs = j['client_secret'];
  if (cs is String && cs.isNotEmpty) return cs;
  if (cs is Map) {
    final v = cs['value'];
    if (v is String && v.isNotEmpty) return v;
  }
  final top = j['value'];
  if (top is String && top.isNotEmpty) return top;
  return null;
}

Future<Map<String, dynamic>> fetchTranslationSession({
  required String outputLanguage,
  String? inputLanguage,
}) async {
  final uri = _translationSessionUri();
  final body = <String, dynamic>{'outputLanguage': outputLanguage};
  if (inputLanguage != null && inputLanguage.trim().isNotEmpty) {
    body['inputLanguage'] = inputLanguage;
  }
  final headers = <String, String>{'Content-Type': 'application/json'};
  final token = _supabaseAccessToken();
  if (token != null && token.isNotEmpty) {
    headers['Authorization'] = 'Bearer $token';
  }
  final res = await http.post(uri, headers: headers, body: jsonEncode(body));
  if (res.statusCode < 200 || res.statusCode >= 300) {
    throw TranslationApiException(
      res.body.length > 400 ? '${res.body.substring(0, 400)}…' : res.body,
      statusCode: res.statusCode,
    );
  }
  return _decodeObjectMap(res.body);
}

Future<String> postTranslationCallsSdp({
  required String clientSecret,
  required String sdpOffer,
}) async {
  final uri = _translationCallsUri();
  final res = await http.post(
    uri,
    headers: {
      'Authorization': 'Bearer $clientSecret',
      'Content-Type': 'application/sdp',
    },
    body: sdpOffer,
  );
  if (res.statusCode < 200 || res.statusCode >= 300) {
    throw TranslationApiException(
      res.body.length > 400 ? '${res.body.substring(0, 400)}…' : res.body,
      statusCode: res.statusCode,
    );
  }
  return res.body;
}

/// One thread message used as translation context. `author` is "me" when
/// the local user wrote it (the reader of the translation), "peer" when
/// the other party did. `text` is the original (untranslated) body.
class TranslationHistoryItem {
  const TranslationHistoryItem({
    required this.author,
    required this.text,
  });
  final String author; // "me" | "peer"
  final String text;

  Map<String, dynamic> toJson() => {
        'author': author,
        'text': text,
      };
}

/// Conversation-level context that lets the translator pick the right
/// gender agreement, pronouns and register. All fields are optional —
/// the backend will fill in safe defaults for anything missing.
class TranslationContext {
  const TranslationContext({
    this.authorName,
    this.authorGender,
    this.authorLang,
    this.peerName,
    this.peerGender,
    this.peerLang,
    this.relationship,
  });
  final String? authorName;
  final String? authorGender; // "m" | "f" | "x"
  final String? authorLang;
  final String? peerName;
  final String? peerGender;
  final String? peerLang;
  final String? relationship;

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{};
    if (authorName != null && authorName!.isNotEmpty) m['authorName'] = authorName;
    if (authorGender != null && authorGender!.isNotEmpty) m['authorGender'] = authorGender;
    if (authorLang != null && authorLang!.isNotEmpty) m['authorLang'] = authorLang;
    if (peerName != null && peerName!.isNotEmpty) m['peerName'] = peerName;
    if (peerGender != null && peerGender!.isNotEmpty) m['peerGender'] = peerGender;
    if (peerLang != null && peerLang!.isNotEmpty) m['peerLang'] = peerLang;
    if (relationship != null && relationship!.isNotEmpty) m['relationship'] = relationship;
    return m;
  }
}

/// Context-aware chat-message translation via the backend
/// (`/translation/text`, which prompts the text engine with conversation history and
/// speaker profiles). Returns the translated string; falls back to the
/// original [text] on any error so the UI never goes blank.
/// Set [speech] when [text] is a raw on-device STT transcript rather than
/// something the user typed: it tells the backend to expect phonetic errors and
/// translate the intended meaning instead of the mis-hearing. Never set it for
/// a typed message — those mean exactly what they say.
Future<String> fetchTextTranslation({
  required String text,
  required String to,
  String? from,
  List<TranslationHistoryItem>? history,
  TranslationContext? context,
  bool speech = false,
}) async =>
    await tryFetchTextTranslation(
      text: text,
      to: to,
      from: from,
      history: history,
      context: context,
      speech: speech,
    ) ??
    text;

/// Comme [fetchTextTranslation], mais qui DIT quand la traduction a échoué :
/// `null` (réseau, délai dépassé, limite de débit, réponse vide du moteur), au
/// lieu de rendre le texte d'origine.
///
/// La différence compte. Un émoji, « ok », un prénom se « traduisent » en
/// eux-mêmes : le moteur a répondu, il n'y a rien à redemander. Rendu comme un
/// échec (le même texte, sans rien pour les distinguer), ce cas-là était
/// retenté deux fois à chaque ouverture du fil, pour toujours — trois appels
/// payés par message concerné, et autant de places prises au moteur devant les
/// vraies traductions.
Future<String?> tryFetchTextTranslation({
  required String text,
  required String to,
  String? from,
  List<TranslationHistoryItem>? history,
  TranslationContext? context,
  bool speech = false,
}) async {
  if (text.trim().isEmpty) return text;
  final uri = _translationTextUri();
  try {
    final body = <String, dynamic>{
      'text': text,
      if (from != null && from.isNotEmpty) 'from': from,
      'to': to,
      if (speech) 'speech': true,
    };
    if (history != null && history.isNotEmpty) {
      body['history'] = history.map((h) => h.toJson()).toList();
    }
    if (context != null) {
      final c = context.toJson();
      if (c.isNotEmpty) body['context'] = c;
    }
    // Borné : sans délai, une requête perdue gardait le message « en cours »
    // pour toute la session, sans jamais être redemandée.
    final res = await http
        .post(
          uri,
          headers: _jsonAuthHeaders(),
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return null;
    }
    final j = _decodeObjectMap(res.body);
    // Le moteur n'a rien rendu : le serveur renvoie alors le texte d'origine,
    // marqué `fallback`. Ce n'est pas une traduction.
    if (j['fallback'] == true) return null;
    final t = j['translated'];
    return t is String && t.isNotEmpty ? t : null;
  } catch (_) {
    return null;
  }
}

/// Smart replies for the composer (`/translation/suggest`): up to 3 short
/// messages [lang] the user could send to the last peer message in [history] —
/// or, with an empty [history], three ice-breakers for a first message.
/// Best effort — any failure returns an empty list.
Future<List<String>> fetchReplySuggestions({
  required String lang,
  required List<TranslationHistoryItem> history,
  String name = '',
}) async {
  if (lang.isEmpty) return const [];
  try {
    final base = _translationTextUri().toString().replaceFirst(
          RegExp(r'/translation/text$'),
          '/translation/suggest',
        );
    final res = await http
        .post(
          Uri.parse(base),
          headers: _jsonAuthHeaders(),
          body: jsonEncode({
            'lang': lang,
            'history': history.map((h) => h.toJson()).toList(),
            if (name.isNotEmpty) 'name': name,
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final j = _decodeObjectMap(res.body);
    final s = j['suggestions'];
    if (s is! List) return const [];
    return [for (final e in s) if (e is String && e.trim().isNotEmpty) e.trim()];
  } catch (_) {
    return const [];
  }
}

/// Result of `/translation/fix`. [unclear] means no model could read the
/// transcript with confidence — the caller must DROP the utterance rather than
/// speak a plausible invention, which is fluent and therefore undetectable.
class TranscriptFix {
  const TranscriptFix({
    required this.text,
    required this.unclear,
    this.engine = '',
    this.fixed = '',
    this.route = '',
    this.cacheHit = 0,
    this.cacheMiss = 0,
    this.outTokens = 0,
    String raw = '',
  }) : _raw = raw;
  final String text;
  final bool unclear;
  final String engine;

  /// The repaired SOURCE sentence, when the backend took the repair route.
  /// Never spoken — it exists so a caller can log it beside the raw transcript
  /// and see whether the repair changed anything. Empty on the translate route.
  final String fixed;

  /// Which prompt the backend used: `repair`, `translate` or `repair-only`.
  final String route;

  /// Prompt tokens served from the provider's cache, and those billed at full
  /// price. The instruction block is identical on every call and sits before
  /// the variable text, so [cacheHit] should be nearly all of the prompt — a
  /// hit rate stuck at zero means the prefix is not stable and the bill is
  /// ~2.5x what it should be. Zero when the backend reported nothing.
  final int cacheHit;
  final int cacheMiss;

  /// Tokens the model WROTE. Once the prompt is cached this is the bulk of the
  /// cost, so it is the number to watch before trying to shorten the prompt.
  final int outTokens;

  /// True when the repair changed actual WORDS, not just how they were
  /// separated.
  ///
  /// Spacing and punctuation are stripped before comparing, deliberately. They
  /// are the changes the repair makes most often and the ones that matter
  /// least: Korean 띄어쓰기 is wrong in almost every transcript, yet plain
  /// translation handled every Korean case correctly without it being fixed.
  /// Counting those would report a high repair rate that means nothing. What
  /// this flags is the case the repair prompt actually exists for — a word
  /// swapped for the homophone that belongs there.
  bool get repaired {
    if (fixed.isEmpty) return false;
    String k(String s) => s.replaceAll(RegExp(r'[\s.,!?、。！？]'), '');
    return k(fixed) != k(_raw);
  }

  /// The transcript as the recogniser wrote it, so [repaired] has something to
  /// compare against.
  final String _raw;
}

/// Repair a noisy on-device STT transcript through the backend
/// (`/translation/fix`, which runs a cheap model first and escalates to a big
/// one only when the cheap one declines).
///
/// With [to] omitted the backend repairs only, in the source language, and the
/// phone then translates on-device for free. With [to] set it repairs AND
/// translates — for the languages the on-device model does not speak at all.
///
/// The API keys live on the backend, never in the app: a key shipped in an
/// APK/IPA is extractable in minutes and anyone could bill against it.
///
/// Any transport failure returns [unclear] so the caller drops the utterance.
/// Handing the RAW garbled text to the translator instead was measured to
/// produce confident wrong sentences ~40% of the time — worse than silence,
/// because the peer cannot tell.
Future<TranscriptFix> fetchTranscriptFix({
  required String text,
  required String from,
  String? to,
  String? authorGender,
  String? peerGender,
  String? uid,
}) async {
  if (text.trim().isEmpty) {
    return const TranscriptFix(text: '', unclear: true);
  }
  try {
    final body = <String, dynamic>{'text': text, 'from': from};
    if (to != null && to.isNotEmpty) body['to'] = to;
    if (uid != null && uid.isNotEmpty) body['uid'] = uid;
    // Garder le texte 7 jours : seulement si la personne a été prévenue, jamais
    // si elle l'a coupé (voir [CallTextLog]).
    final keep = CallTextLog.flag;
    if (keep != null) body['log'] = keep;
    final ctx = <String, dynamic>{};
    if (authorGender != null && authorGender.isNotEmpty) {
      ctx['authorGender'] = authorGender;
    }
    if (peerGender != null && peerGender.isNotEmpty) {
      ctx['peerGender'] = peerGender;
    }
    if (ctx.isNotEmpty) body['context'] = ctx;

    final res = await http.post(
      _translationUri('/translation/fix'),
      // charset spelled out on purpose. Non-ASCII source languages are the whole
      // point of this route, and a transport that mangles them does not fail
      // loudly — the model receives mojibake, cannot read it, and declines.
      headers: _jsonAuthHeaders(charset: 'charset=utf-8'),
      body: jsonEncode(body),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return const TranscriptFix(text: '', unclear: true);
    }
    final j = _decodeObjectMap(res.body);
    final t = j['text'];
    final unclear = j['unclear'] == true;
    final engine = j['engine'] is String ? j['engine'] as String : '';
    final route = j['route'] is String ? j['route'] as String : '';
    final fixed = j['fixed'] is String ? j['fixed'] as String : '';
    if (unclear || t is! String || t.trim().isEmpty) {
      return TranscriptFix(
        text: '', unclear: true, engine: engine, route: route);
    }
    return TranscriptFix(
      text: t.trim(),
      unclear: false,
      engine: engine,
      route: route,
      fixed: fixed,
      raw: text,
    );
  } catch (_) {
    return const TranscriptFix(text: '', unclear: true);
  }
}

/// Streaming variant of [fetchTranscriptFix], for the CALL path only.
///
/// The backend replies as NDJSON — one `{"out":"…"}` line per SENTENCE, then a
/// final `{"done":true,…}`. [onSentence] fires for each sentence the instant it
/// lands, so a long turn reaches the peer piece by piece instead of as one late
/// block. Only the backend's `translate` route actually streams; a short repaired
/// phrase arrives as a single sentence, exactly like the non-streaming call.
///
/// Returns the final [TranscriptFix] (the joined text plus route/engine/fixed)
/// once the stream ends. Any transport failure returns `unclear`, so the caller
/// drops — the same contract as [fetchTranscriptFix]. On failure NOTHING has been
/// published if the failure came before the first sentence; a mid-stream drop
/// keeps whatever sentences already reached the peer.
Future<TranscriptFix> fetchTranscriptFixStream({
  required String text,
  required String from,
  String? to,
  String? authorGender,
  String? peerGender,
  List<String> alternatives = const [],
  List<String> lowConfidence = const [],
  String? uid,
  required void Function(String sentence) onSentence,
}) async {
  if (text.trim().isEmpty) return const TranscriptFix(text: '', unclear: true);
  final client = http.Client();
  try {
    final body = <String, dynamic>{'text': text, 'from': from, 'stream': true};
    if (to != null && to.isNotEmpty) body['to'] = to;
    if (uid != null && uid.isNotEmpty) body['uid'] = uid;
    // Garder le texte 7 jours : seulement si la personne a été prévenue, jamais
    // si elle l'a coupé (voir [CallTextLog]).
    final keep = CallTextLog.flag;
    if (keep != null) body['log'] = keep;
    // What the recogniser ranked BELOW [text], and the words it scored lowest.
    // Sent only when there is something to send: on a clean phrase the OS
    // returns one hypothesis, and an empty field every utterance would be pure
    // prompt weight. Both are hints, never instructions — the backend keeps
    // [text] as the sentence to repair.
    if (alternatives.isNotEmpty) body['alternatives'] = alternatives;
    if (lowConfidence.isNotEmpty) body['lowConfidence'] = lowConfidence;
    final ctx = <String, dynamic>{};
    if (authorGender != null && authorGender.isNotEmpty) {
      ctx['authorGender'] = authorGender;
    }
    if (peerGender != null && peerGender.isNotEmpty) {
      ctx['peerGender'] = peerGender;
    }
    if (ctx.isNotEmpty) body['context'] = ctx;

    final req = http.Request('POST', _translationUri('/translation/fix'))
      ..headers.addAll(_jsonAuthHeaders(charset: 'charset=utf-8'))
      ..body = jsonEncode(body);
    final resp = await client.send(req).timeout(const Duration(seconds: 30));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      return const TranscriptFix(text: '', unclear: true);
    }

    final sentences = <String>[];
    var route = '', engine = '', fixed = '';
    var cacheHit = 0, cacheMiss = 0, outTokens = 0;
    var unclear = false;
    var buf = '';
    // BORNÉ, et pas par confort : cette boucle tourne SUR la file de
    // reconnaissance (`_asrQueue` chaîne le décodage ET la traduction, pour
    // garder les phrases dans l'ordre). Un flux qui s'ouvre, rend une phrase,
    // puis ne se ferme jamais — connexion morte que ni l'OS ni le serveur ne
    // clôt — bloquait donc la file POUR TOUT LE RESTE DE L'APPEL : une phrase
    // traduite, puis plus une seule, sans le moindre message d'erreur.
    //
    // Le délai se compte entre deux morceaux, pas sur la durée totale : une
    // longue réponse qui arrive phrase par phrase le réarme à chaque fois.
    // Trente secondes de silence d'un flux déjà ouvert, c'est un flux mort — on
    // le ferme et on garde ce qui était arrivé.
    final stream = resp.stream.transform(utf8.decoder).timeout(
      const Duration(seconds: 30),
      onTimeout: (sink) => sink.close(),
    );
    await for (final chunk in stream) {
      buf += chunk;
      var nl = buf.indexOf('\n');
      while (nl >= 0) {
        final line = buf.substring(0, nl).trim();
        buf = buf.substring(nl + 1);
        nl = buf.indexOf('\n');
        if (line.isEmpty) continue;
        Map<String, dynamic> j;
        try {
          j = jsonDecode(line) as Map<String, dynamic>;
        } catch (_) {
          continue; // a partial line can't arrive — NDJSON is line-framed here
        }
        final out = j['out'];
        if (out is String && out.trim().isNotEmpty) {
          final s = out.trim();
          sentences.add(s);
          onSentence(s);
        }
        if (j['done'] == true) {
          if (j['route'] is String) route = j['route'] as String;
          if (j['engine'] is String) engine = j['engine'] as String;
          if (j['fixed'] is String) fixed = j['fixed'] as String;
          cacheHit = (j['hit'] as num?)?.toInt() ?? 0;
          cacheMiss = (j['miss'] as num?)?.toInt() ?? 0;
          outTokens = (j['outTok'] as num?)?.toInt() ?? 0;
          unclear = j['unclear'] == true;
        }
      }
    }

    final full = sentences.join(' ');
    if (unclear || full.isEmpty) {
      return TranscriptFix(
        text: '', unclear: true, engine: engine, route: route,
        cacheHit: cacheHit, cacheMiss: cacheMiss, outTokens: outTokens,
      );
    }
    return TranscriptFix(
      text: full,
      unclear: false,
      engine: engine,
      route: route,
      fixed: fixed,
      cacheHit: cacheHit,
      cacheMiss: cacheMiss,
      outTokens: outTokens,
      raw: text,
    );
  } catch (_) {
    return const TranscriptFix(text: '', unclear: true);
  } finally {
    client.close();
  }
}

// `fetchSpeech()` a été retiré ici.
//
// Il était le seul client de `/translation/tts`, et cette route-là est une voix
// de SERVEUR. La synthèse de l'app est celle de l'appareil : seule la
// traduction sort du téléphone. Faire dire une phrase par un service distant
// parce qu'un Android n'a pas la voix installée réglait le symptôme en
// déplaçant la chaîne audio hors de la machine, ce qui n'est pas le contrat.
//
// La sortie est restée sur l'appareil : quand le moteur en place ne connaît pas
// la langue, `call_screen._switchToAnEngineThatSpeaks` élit un autre moteur
// DÉJÀ INSTALLÉ qui la connaît. La route existe toujours côté backend, sans
// appelant.

/// Result of the cloud engine TEST pipeline: translated speech [audio] (mp3) plus the
/// recognised [transcript] and [translation] (echoed by the backend headers,
/// handy for the on-screen debug panel). Any field can be empty/null.
class SwayTranslationResult {
  const SwayTranslationResult({this.audio, this.transcript, this.translation});
  final Uint8List? audio;
  final String? transcript;
  final String? translation;
}

/// TEST — non-streaming clip STT (VAD-segmented). Web-only; revert with the
/// rest of the experiment.
///
/// One VAD-clipped utterance ([wavBytes], 16 kHz mono PCM16 WAV) → recogniser →
/// translation. Text only: the peer speaks it with its device TTS, so no audio
/// comes back. Returns null when the backend heard nothing (HTTP 204) or on any
/// error — a dropped segment must never tear the call down.
Future<ClipTranslationResult?> fetchClipTranslation({
  required Uint8List wavBytes,
  required String to,
  String? from,
}) async {
  if (wavBytes.isEmpty) return null;
  final uri = _translationUri('/translation/clip');
  try {
    final req = http.MultipartRequest('POST', uri)..fields['to'] = to;
    if (from != null && from.isNotEmpty) req.fields['from'] = from;
    final token = _supabaseAccessToken();
    if (token != null && token.isNotEmpty) {
      req.headers['Authorization'] = 'Bearer $token';
    }
    req.files.add(
      http.MultipartFile.fromBytes('audio', wavBytes, filename: 'utt.wav'),
    );
    final res = await http.Response.fromStream(await req.send());
    if (res.statusCode != 200) return null; // 204 = nothing said; 4xx/5xx = drop
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final trans = (body['trans'] ?? '').toString();
    if (trans.isEmpty) return null;
    final ms = (body['ms'] as Map?) ?? const {};
    return ClipTranslationResult(
      orig: (body['orig'] ?? '').toString(),
      trans: trans,
      lang: (body['lang'] ?? to).toString(),
      sttMs: (ms['stt'] as num?)?.toInt() ?? 0,
      translateMs: (ms['translate'] as num?)?.toInt() ?? 0,
    );
  } catch (_) {
    return null;
  }
}

class ClipTranslationResult {
  const ClipTranslationResult({
    required this.orig,
    required this.trans,
    required this.lang,
    required this.sttMs,
    required this.translateMs,
  });
  final String orig;
  final String trans;
  final String lang;
  final int sttMs;
  final int translateMs;
}

/// Same host resolution as the other `_translation*Uri()` builders above, but
/// takes the path — added for the streaming test rather than copy-pasting a sixth
/// identical function.
Uri _translationUri(String path) {
  const fromEnv = String.fromEnvironment('TOKEN_API_BASE');
  if (fromEnv.isNotEmpty) {
    return Uri.parse('${fromEnv.replaceAll(RegExp(r'/$'), '')}$path');
  }
  if (kIsWeb) {
    final o = Uri.base.removeFragment();
    return Uri(
      scheme: o.scheme,
      host: o.host,
      port: o.hasPort ? o.port : null,
      path: path,
    );
  }
  return Uri.parse('${resolvedTokenApiBase().replaceAll(RegExp(r'/$'), '')}$path');
}

/// Posts one captured utterance ([audioBytes], with [mimeType] / [filename]
/// matching the recorder's container) to `/translation/voice`, which runs it
/// fully through the cloud engine (STT → translate → TTS) and returns the spoken
/// translation as mp3 bytes. Returns null on any error or when the backend
/// found nothing to say (HTTP 204). Does NOT touch the live pipeline.
Future<SwayTranslationResult?> fetchVoiceTranslation({
  required Uint8List audioBytes,
  required String to,
  String? from,
  String voice = 'eve',
  String filename = 'utt.webm',
}) async {
  if (audioBytes.isEmpty) return null;
  final uri = _translationVoiceUri();
  try {
    final req = http.MultipartRequest('POST', uri)
      ..fields['to'] = to
      ..fields['voice'] = voice;
    if (from != null && from.isNotEmpty) req.fields['from'] = from;
    final token = _supabaseAccessToken();
    if (token != null && token.isNotEmpty) {
      req.headers['Authorization'] = 'Bearer $token';
    }
    // No explicit contentType (avoids the http_parser MediaType dep) — the
    // backend infers the codec from the filename extension, same as
    // /messages/voice.
    req.files.add(http.MultipartFile.fromBytes(
      'audio',
      audioBytes,
      filename: filename,
    ));
    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode == 204) return null; // nothing said
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw TranslationApiException(
        res.body.length > 300 ? '${res.body.substring(0, 300)}…' : res.body,
        statusCode: res.statusCode,
      );
    }
    String? decodeHeader(String key) {
      final v = res.headers[key];
      if (v == null || v.isEmpty) return null;
      try {
        return Uri.decodeComponent(v);
      } catch (_) {
        return v;
      }
    }

    // `x-grok-*` is the legacy spelling: fall back to it so a client shipped
    // ahead of the backend deploy still surfaces the debug transcript.
    String? header(String name, String legacy) =>
        decodeHeader(name) ?? decodeHeader(legacy);

    return SwayTranslationResult(
      audio: res.bodyBytes.isEmpty ? null : res.bodyBytes,
      transcript: header('x-sway-transcript', 'x-grok-transcript'),
      translation: header('x-sway-translation', 'x-grok-translation'),
    );
  } catch (e) {
    if (e is TranslationApiException) rethrow;
    return null;
  }
}
