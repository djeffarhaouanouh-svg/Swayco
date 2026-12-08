import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_strings.dart';
import 'attribution.dart';
import 'profile_api.dart';
import 'push_dispatcher.dart';
import 'review_prompt.dart';
import 'supabase_service.dart';

/// Vrai si [url] pointe un fichier VIDÉO (extension `.mp4`, `.mov`, `.m4v`,
/// `.webm`, `.3gp`), requête et ancre ignorées.
/// Ce qu'on écrit à la place d'un GIF (aperçus, bannières, notifications) : le
/// même mot dans toutes les langues.
const String kGifLabel = '🎞️ GIF';

/// Durée de cache (secondes) d'un fichier envoyé dans un fil. Son chemin porte
/// l'instant de l'envoi : il n'est jamais réécrit, donc le CDN et les
/// navigateurs peuvent le garder un an au lieu de le redemander toutes les
/// heures.
const String kImmutableCacheControl = '31536000';

/// Un GIF : hébergé chez Giphy, ou un fichier .gif.
bool isGifUrl(String url) {
  final l = url.toLowerCase();
  return l.contains('giphy.') || l.split('?').first.endsWith('.gif');
}

bool isVideoUrl(String url) {
  if (url.isEmpty) return false;
  final path = Uri.tryParse(url)?.path ?? url;
  final lower = path.toLowerCase();
  return lower.endsWith('.mp4') ||
      lower.endsWith('.mov') ||
      lower.endsWith('.m4v') ||
      lower.endsWith('.webm') ||
      lower.endsWith('.3gp');
}

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    this.recipientId = '',
    required this.senderName,
    required this.body,
    required this.createdAt,
    this.language = '',
    this.imageUrl = '',
    this.audioUrl = '',
    this.audioDurationMs = 0,
    this.discoverPhoto = '',
    this.special = false,
    this.replyToId = '',
    this.editedAt,
    this.deletedAt,
  });

  final String id;
  final String conversationId;
  final String senderId;

  /// The peer this message was addressed to (`recipient` column). Empty
  /// when the column isn't populated. Together with [senderId] this lets
  /// the chat list resolve the "other party" of a conversation without
  /// parsing the (UUID-laden, dash-ambiguous) conversation id.
  final String recipientId;
  final String senderName;

  /// Text body of the message.
  final String body;
  final DateTime createdAt;

  /// BCP-47 primary subtag describing what [body] is written in. Sent
  /// at insertion time by [ChatApi.sendMessage]. Empty when unknown.
  final String language;

  /// Public URL of an image sent in the thread. Empty for text.
  final String imageUrl;

  /// Public URL of a voice note (`audio_url`, migration 0080). Empty otherwise.
  /// [body] then holds the words spoken in it, so the chat's text translation
  /// shows what was said under the player.
  final String audioUrl;

  /// Length of the voice note in ms (`audio_duration_ms`, migration 0081);
  /// 0 when unknown (an older note, or a column not migrated yet).
  final int audioDurationMs;

  /// When this message was sent from a Discover card (intro message or emoji
  /// reaction), the URL of the photo it was about — shown as a Snapchat-style
  /// thumbnail above the message. Empty otherwise.
  final String discoverPhoto;

  /// Message special envoye depuis la bulle message de Discover (colonne
  /// `special`, migration 0065).
  final bool special;

  /// Id du message auquel celui-ci répond (`reply_to_id`, migration 0082).
  /// Vide si ce n'est pas une réponse, ou si la colonne n'existe pas encore.
  final String replyToId;

  /// Ce message est une réponse (il cite un autre message).
  bool get isReply => replyToId.isNotEmpty;

  /// Quand son auteur l'a modifié (`edited_at`, migration 0083), sinon null.
  final DateTime? editedAt;

  /// Quand son auteur l'a supprimé (`deleted_at`, migration 0083), sinon null.
  /// Le contenu est alors vide en base : il ne reste que la trace.
  final DateTime? deletedAt;

  /// Supprimé : la bulle devient une trace « message supprimé ».
  bool get isDeleted => deletedAt != null;

  /// Modifié (et pas supprimé depuis) : « ✎ modifié » sous la bulle.
  bool get isEdited => editedAt != null && !isDeleted;

  /// Copie, avec [body] / [editedAt] / [deletedAt] remplacés. [clearMedia]
  /// vide le texte, l'image, le vocal et la photo Discover (la trace d'une
  /// suppression n'a plus aucun contenu).
  ChatMessage copyWith({
    String? body,
    DateTime? editedAt,
    DateTime? deletedAt,
    bool clearMedia = false,
  }) {
    return ChatMessage(
      id: id,
      conversationId: conversationId,
      senderId: senderId,
      recipientId: recipientId,
      senderName: senderName,
      body: clearMedia ? '' : (body ?? this.body),
      createdAt: createdAt,
      language: language,
      imageUrl: clearMedia ? '' : imageUrl,
      audioUrl: clearMedia ? '' : audioUrl,
      audioDurationMs: clearMedia ? 0 : audioDurationMs,
      discoverPhoto: clearMedia ? '' : discoverPhoto,
      special: special,
      replyToId: replyToId,
      editedAt: editedAt ?? this.editedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }

  /// Un message special recu : carte speciale + demande Accepter / Refuser.
  bool get isSpecial => special;

  /// True when this message carries an image (or a video: both live in
  /// `image_url`, no schema change needed — [isVideo] tells them apart).
  bool get isImage => imageUrl.isNotEmpty;

  /// True when the media of this message is a VIDEO. Reconnu à l'extension de
  /// l'URL (`.mp4`, `.mov`…) : la vidéo est rangée dans `image_url`, comme une
  /// image, pour ne demander AUCUNE modification de la base.
  bool get isVideo => isVideoUrl(imageUrl);

  /// True when this message is a voice note.
  bool get isVoice => audioUrl.isNotEmpty;

  /// True when this message references a Discover photo (reaction / intro).
  bool get hasDiscoverPhoto => discoverPhoto.isNotEmpty;

  /// La ligne système « X a quitté le groupe » (corps `group_left`, écrite au
  /// nom de celui qui part). Ni bulle, ni traduction, ni réponse, ni push.
  bool get isGroupLeft => body == 'group_left';

  /// Une carte question du quiz (`quiz|<thème>|<n>`).
  bool get isQuizQuestion => body.startsWith('quiz|');

  /// Une ligne système du quiz : arrêté (`quiz_stop|<uid>`) ou terminé.
  bool get isQuizSystem =>
      body.startsWith('quiz_stop|') || body == 'quiz_done';

  /// Tout ce qui vient du quiz : ni traduit, ni répondable, ni modifiable.
  bool get isQuiz => isQuizQuestion || isQuizSystem;

  /// Thème de la carte question ('' si ce n'est pas une carte).
  String get quizTheme {
    if (!isQuizQuestion) return '';
    final p = body.split('|');
    return p.length > 1 ? p[1] : '';
  }

  /// Numéro de la carte question (0 si ce n'est pas une carte).
  int get quizIndex {
    if (!isQuizQuestion) return 0;
    final p = body.split('|');
    return p.length > 2 ? int.tryParse(p[2]) ?? 0 : 0;
  }

  /// Le numéro de la QUESTION tirée dans le thème (1 à 20) : 4e champ de la
  /// carte `quiz|<thème>|<position>|<question>`. Une ancienne carte n'en a pas :
  /// la position fait alors office de numéro.
  int get quizQuestionId {
    if (!isQuizQuestion) return 0;
    final p = body.split('|');
    return p.length > 3 ? int.tryParse(p[3]) ?? quizIndex : quizIndex;
  }

  /// Qui a arrêté le quiz (ligne système `quiz_stop|<uid>`), sinon ''.
  String get quizStoppedBy =>
      body.startsWith('quiz_stop|') ? body.substring('quiz_stop|'.length) : '';

  /// L'inverse exact de [ChatMessage.fromMap] : de quoi garder un message sur
  /// l'appareil (voir ThreadCache) et le relire à l'identique.
  Map<String, dynamic> toMap() => {
    'id': id,
    'conversation_id': conversationId,
    'sender': senderId,
    'recipient': recipientId,
    'sender_name': senderName,
    'body': body,
    'created_at': createdAt.toUtc().toIso8601String(),
    'language': language,
    'image_url': imageUrl,
    'audio_url': audioUrl,
    'audio_duration_ms': audioDurationMs,
    'discover_photo': discoverPhoto,
    'special': special,
    'reply_to_id': replyToId,
    if (editedAt != null) 'edited_at': editedAt!.toUtc().toIso8601String(),
    if (deletedAt != null) 'deleted_at': deletedAt!.toUtc().toIso8601String(),
  };

  factory ChatMessage.fromMap(Map<String, dynamic> m) {
    final created = m['created_at'];
    return ChatMessage(
      id: m['id']?.toString() ?? '',
      conversationId: m['conversation_id']?.toString() ?? '',
      // Read either `sender` (existing column on user's table) or
      // `sender_id` (the name my earlier migration assumed) — whichever
      // is populated.
      senderId: (m['sender'] ?? m['sender_id'])?.toString() ?? '',
      recipientId: (m['recipient'] ?? m['recipient_id'])?.toString() ?? '',
      senderName: m['sender_name']?.toString() ?? '',
      body: m['body']?.toString() ?? '',
      createdAt: created is String
          ? DateTime.tryParse(created)?.toLocal() ?? DateTime.now()
          : DateTime.now(),
      language: m['language']?.toString().trim() ?? '',
      imageUrl: m['image_url']?.toString() ?? '',
      audioUrl: m['audio_url']?.toString() ?? '',
      audioDurationMs: (m['audio_duration_ms'] as num?)?.toInt() ?? 0,
      discoverPhoto: m['discover_photo']?.toString() ?? '',
      special: m['special'] == true,
      replyToId: m['reply_to_id']?.toString() ?? '',
      editedAt: DateTime.tryParse(m['edited_at']?.toString() ?? '')?.toLocal(),
      deletedAt:
          DateTime.tryParse(m['deleted_at']?.toString() ?? '')?.toLocal(),
    );
  }
}

/// Recolle la FIN d'un fil ([tail], les derniers messages relus, du plus ancien
/// au plus récent) sur la liste déjà affichée ([current]).
///
/// Sert au sondage de secours du fil : relire 30 messages toutes les 4 s au
/// lieu des 1000 de la fenêtre entière. [window] est le nombre de messages
/// demandés.
///
///  * [tail] plus court que [window] : c'est TOUTE la conversation, on la rend.
///  * Le premier message de [tail] est dans [current] : tout ce qui le précède
///    est gardé, la suite est remplacée par [tail] — nouveaux messages, textes
///    modifiés et suppressions de la fin du fil compris.
///  * Sinon (plus de [window] nouveaux messages, ou rien d'affiché) : `null`,
///    l'appelant relit la fenêtre entière.
List<ChatMessage>? mergeMessageTail(
  List<ChatMessage> current,
  List<ChatMessage> tail, {
  required int window,
}) {
  if (tail.length < window) return List<ChatMessage>.unmodifiable(tail);
  if (current.isEmpty) return null;
  final anchor = tail.first.id;
  if (anchor.isEmpty) return null;
  final i = current.indexWhere((m) => m.id == anchor);
  if (i < 0) return null;
  return List<ChatMessage>.unmodifiable([...current.take(i), ...tail]);
}

/// Préfixe de l'identifiant d'un message affiché AVANT que le serveur l'ait
/// confirmé (la bulle posée dès l'envoi). Jamais un identifiant de la base.
const String kLocalMessagePrefix = 'local-';

/// Parmi [rows] (une lecture du serveur), le message qui est la confirmation
/// de [pending], la bulle posée à l'envoi — `null` s'il n'est pas encore là.
///
/// C'est un message de moi, au même texte, que le fil ne connaissait pas au
/// moment de l'envoi ([knownIds]) et qui n'a pas déjà confirmé une autre bulle
/// ([claimed] : deux « ok » envoyés coup sur coup ont chacun le leur). Les
/// horloges ne servent pas : celle du téléphone peut retarder de plusieurs
/// minutes sur celle du serveur.
ChatMessage? findSentMessage(
  List<ChatMessage> rows, {
  required ChatMessage pending,
  required Set<String> knownIds,
  Set<String> claimed = const {},
}) {
  for (final r in rows.reversed) {
    if (r.senderId != pending.senderId || r.body != pending.body) continue;
    if (r.id.isEmpty || r.id.startsWith(kLocalMessagePrefix)) continue;
    if (knownIds.contains(r.id) || claimed.contains(r.id)) continue;
    return r;
  }
  return null;
}

/// Deux listes de messages qui s'affichent pareil : mêmes ids dans le même
/// ordre, mêmes textes, mêmes marques de modification et de suppression.
bool sameMessages(List<ChatMessage> a, List<ChatMessage> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final x = a[i];
    final y = b[i];
    if (x.id != y.id ||
        x.body != y.body ||
        x.imageUrl != y.imageUrl ||
        x.audioUrl != y.audioUrl ||
        x.editedAt != y.editedAt ||
        x.deletedAt != y.deletedAt) {
      return false;
    }
  }
  return true;
}

/// Thin wrapper over the Supabase `messages` table. All methods assume
/// [Supabase.initialize] has succeeded — callers should gate on
/// [isSupabaseReady] before invoking.
abstract final class ChatApi {
  static SupabaseClient get _client => Supabase.instance.client;

  /// Emojis recognised as legacy "photo reaction" messages — no current UI
  /// sends these, but historical rows with these bodies are excluded from
  /// intro-message detection ([fetchMyMessagedPhotos],
  /// [fetchMyDiscoverMessagedPeers]) and the ❤️ ones still surface on the
  /// "Liked photos" page ([fetchMyHeartedItems]).
  static const photoReactionEmojis = <String>['🔥', '✨', '💯', '😍', '❤️'];

  /// Photos [meId] sent a heart (❤️) reaction on, as (photoUrl, ownerId)
  /// pairs — `recipient` is the photo owner. Feeds the "Liked photos" page so
  /// each row knows whose photo to link to.
  static Future<List<({String photoUrl, String ownerId})>> fetchMyHeartedItems(
    String meId,
  ) async {
    if (meId.isEmpty) return const [];
    final rows = await _client
        .from('messages')
        .select('discover_photo, recipient, body')
        .eq('sender', meId)
        .inFilter('body', photoReactionEmojis)
        .neq('discover_photo', '');
    final out = <({String photoUrl, String ownerId})>[];
    for (final r in rows as List) {
      final map = Map<String, dynamic>.from(r as Map);
      final body = map['body']?.toString() ?? '';
      if (!body.contains('❤')) continue;
      final photo = map['discover_photo']?.toString() ?? '';
      final owner = map['recipient']?.toString() ?? '';
      if (photo.isEmpty || owner.isEmpty) continue;
      out.add((photoUrl: photo, ownerId: owner));
    }
    return out;
  }

  /// Discover photos [meId] has already sent an intro message from. Used by
  /// Discover to enforce "one intro message per photo": once a card's photo is
  /// in this set, that card's message field collapses to its sent state. Each
  /// of a person's photos is a separate card, so they can each be messaged
  /// once. Persisted across restarts via the `discover_photo` column.
  static Future<Set<String>> fetchMyMessagedPhotos(String meId) async {
    if (meId.isEmpty) return <String>{};
    final rows = await _client
        .from('messages')
        .select('discover_photo, body')
        .eq('sender', meId)
        .neq('discover_photo', '');
    final out = <String>{};
    for (final r in rows as List) {
      final map = Map<String, dynamic>.from(r as Map);
      final photo = map['discover_photo']?.toString() ?? '';
      final body = map['body']?.toString() ?? '';
      // Reactions also stamp discover_photo now — they are NOT intro messages.
      if (photo.isEmpty || photoReactionEmojis.contains(body)) continue;
      out.add(photo);
    }
    return out;
  }

  /// Peers [meId] has already sent a Discover intro message to. The Discover
  /// feed is now one card per PERSON (their photos shown in a carousel), so
  /// the "one intro per person" rule keys on the recipient, not the photo.
  /// A non-empty `discover_photo` stamp marks a message as a Discover intro.
  static Future<Set<String>> fetchMyDiscoverMessagedPeers(String meId) async {
    if (meId.isEmpty) return <String>{};
    final rows = await _client
        .from('messages')
        .select('recipient, body')
        .eq('sender', meId)
        .neq('discover_photo', '');
    final out = <String>{};
    for (final r in rows as List) {
      final map = Map<String, dynamic>.from(r as Map);
      final rcpt = map['recipient']?.toString() ?? '';
      final body = map['body']?.toString() ?? '';
      // Reactions now also carry a discover_photo stamp — exclude them so a
      // mere reaction doesn't collapse the card's intro-message field.
      if (rcpt.isEmpty || photoReactionEmojis.contains(body)) continue;
      out.add(rcpt);
    }
    return out;
  }

  /// Count of photo reactions addressed to [meId] strictly after [since] —
  /// feeds the Demandes "new activity" badge alongside fresh likes.
  static Future<int> countPhotoReactionsSince(
    String meId,
    DateTime since,
  ) async {
    if (meId.isEmpty) return 0;
    try {
      final rows = await _client
          .from('messages')
          .select('sender')
          .eq('recipient', meId)
          .inFilter('body', photoReactionEmojis)
          .gt('created_at', since.toUtc().toIso8601String());
      var n = 0;
      for (final r in rows as List) {
        final s =
            Map<String, dynamic>.from(r as Map)['sender']?.toString() ?? '';
        if (s.isNotEmpty && s != meId) n++;
      }
      return n;
    } catch (e) {
      debugPrint('ChatApi.countPhotoReactionsSince failed: $e');
      return 0;
    }
  }

  /// Most-recent-first window of past messages for a conversation.
  static Future<List<ChatMessage>> fetchMessages(
    String conversationId, {
    int limit = _kWindow,
  }) async {
    // Les PLUS RÉCENTS, pas les plus anciens : trié croissant + limit rendait
    // les `limit` premiers messages de la conversation, donc passé ce nombre
    // chaque relecture REMPLAÇAIT la liste par du vieux et les nouveaux
    // messages disparaissaient. On prend la fin, puis on remet dans l'ordre.
    final rows = await _client
        .from('messages')
        .select()
        .eq('conversation_id', conversationId)
        .order('created_at', ascending: false)
        .limit(limit);
    final list = (rows as List)
        .map((r) => ChatMessage.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList();
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List<ChatMessage>.unmodifiable(list);
  }

  /// Y a-t-il au moins un message dans cette conversation (écrit par [from] si
  /// précisé) ? `null` : lecture ratée, on ne sait pas.
  static Future<bool?> hasMessage(
    String conversationId, {
    String from = '',
  }) async {
    if (!isSupabaseReady) return null;
    try {
      var query = _client
          .from('messages')
          .select('sender')
          .eq('conversation_id', conversationId);
      if (from.isNotEmpty) query = query.eq('sender', from);
      final rows = await query.limit(1);
      return (rows as List).isNotEmpty;
    } catch (e) {
      debugPrint('ChatApi.hasMessage failed: $e');
      return null;
    }
  }

  /// Parmi [conversationIds], celles où [senderId] a écrit au moins une fois.
  /// Une lecture ratée lève.
  static Future<Set<String>> conversationsWrittenBy(
    String senderId,
    List<String> conversationIds,
  ) async {
    if (!isSupabaseReady || conversationIds.isEmpty) return const {};
    final out = <String>{};
    for (var i = 0; i < conversationIds.length; i += 100) {
      final part = conversationIds.sublist(
          i, i + 100 > conversationIds.length ? conversationIds.length : i + 100);
      final rows = await _client
          .from('messages')
          .select('conversation_id')
          .eq('sender', senderId)
          .inFilter('conversation_id', part)
          .limit(_kWindow) as List;
      for (final r in rows) {
        out.add((r as Map)['conversation_id']?.toString() ?? '');
      }
      // Fenêtre pleine : une conversation bavarde a pu en cacher d'autres.
      if (rows.length >= _kWindow) {
        for (final id in part) {
          if (!out.contains(id) &&
              await hasMessage(id, from: senderId) != false) {
            out.add(id);
          }
        }
      }
    }
    return out;
  }

  /// Taille de la fenêtre de messages (la même pour la lecture directe et le
  /// flux temps réel, sinon la liste changerait de taille à chaque relecture).
  static const int _kWindow = 1000;

  /// Un message cité tel qu'on le relit : `null` quand il n'existe plus
  /// (supprimé). Une lecture qui ÉCHOUE (réseau) lève, pour ne pas la prendre
  /// pour un message supprimé. Sert quand la cible d'une réponse est plus
  /// ancienne que la fenêtre chargée par [fetchMessages].
  static Future<ChatMessage?> fetchMessage(String id) async {
    if (id.isEmpty) return null;
    final row = await _client
        .from('messages')
        .select()
        .eq('id', id)
        .maybeSingle();
    if (row == null) return null;
    return ChatMessage.fromMap(Map<String, dynamic>.from(row));
  }

  /// `messages.id` est un bigint : la clé d'une réponse part en nombre (un id
  /// uuid, si la table change un jour, part tel quel).
  static Object _replyValue(String id) => int.tryParse(id) ?? id;

  /// Insère [row] dans `messages`. Si une colonne de [optional] n'existe pas
  /// encore en base (migration pas appliquée : `PGRST204` ou son nom dans le
  /// message), elle est retirée et l'envoi est retenté : le message part sans
  /// ce marquage plutôt que d'échouer. Rend l'id inséré si [returnId].
  static Future<String> _insertRow(
    Map<String, dynamic> row, {
    List<String> optional = const [],
    bool returnId = false,
  }) async {
    while (true) {
      try {
        if (returnId) {
          final inserted =
              await _client.from('messages').insert(row).select('id').single();
          unawaited(ReviewPrompt.noteMessageSent());
          Attribution.checkEngaged();
          return inserted['id']?.toString() ?? '';
        }
        await _client.from('messages').insert(row);
        // Un message de la personne est parti : au 10e, la demande d'avis.
        unawaited(ReviewPrompt.noteMessageSent());
        Attribution.checkEngaged();
        return '';
      } on PostgrestException catch (e) {
        final present = [for (final c in optional) if (row.containsKey(c)) c];
        String? culprit;
        for (final c in present) {
          if (e.message.contains(c)) {
            culprit = c;
            break;
          }
        }
        if (culprit == null && e.code == 'PGRST204' && present.isNotEmpty) {
          culprit = present.first;
        }
        if (culprit == null) rethrow;
        row.remove(culprit);
      }
    }
  }

  static Future<void> sendMessage({
    required String conversationId,
    required String senderId,
    required String senderName,
    required String recipientId,
    required String body,
    required String language,
    String discoverPhoto = '',
    String recipientLang = '',
    // Discover direct message (no friendship): the push is a generic
    // "special message" teaser (under the sender's name) instead of the text.
    bool special = false,
    // Message auquel on répond (`reply_to_id`) ; vide = message ordinaire.
    String replyToId = '',
  }) async {
    // The insert FK-references my profiles row (messages_sender_fkey); make
    // sure it exists first, else a launch that skipped the profile sync
    // crashes with 23503 "key not present in table profiles".
    await ProfileApi.ensureMyProfileRow();
    final row = <String, dynamic>{
      'conversation_id': conversationId,
      'sender': senderId,
      if (recipientId.isNotEmpty) 'recipient': recipientId,
      'sender_name': senderName,
      'body': body,
      'language': language,
      // Stamp the Discover photo this intro was sent from (empty otherwise),
      // so the "one message per photo" rule survives restarts.
      if (discoverPhoto.isNotEmpty) 'discover_photo': discoverPhoto,
      if (special) 'special': true,
      if (replyToId.isNotEmpty) 'reply_to_id': _replyValue(replyToId),
    };
    // Colonne `special` (migration 0065) ou `reply_to_id` (0082) absente : on
    // envoie quand même, sans le marquage / sans la citation.
    await _insertRow(row, optional: const ['special', 'reply_to_id']);
    // Fire-and-forget push to the recipient, localised into THEIR language.
    // Best-effort; never block or fail the send on a notification hiccup.
    // [recipientLang] is passed by the chat thread (peer profile already in
    // hand) to avoid a fetch; falls back to a lookup when it's empty.
    unawaited(_notifyMessage(
      recipientId: recipientId,
      recipientLang: recipientLang,
      senderName: senderName,
      conversationId: conversationId,
      senderId: senderId,
      body: body,
      special: special,
    ));
  }

  /// Resolve the recipient's language (param or fetch) and fire the localised
  /// "new message" push. [imageBody] true → the body is a localised "📷 Photo"
  /// label instead of the message text.
  static Future<void> _notifyMessage({
    required String recipientId,
    required String recipientLang,
    required String senderName,
    required String conversationId,
    required String senderId,
    String body = '',
    bool imageBody = false,
    bool voiceBody = false,
    bool videoBody = false,
    bool gifBody = false,
    bool special = false,
  }) async {
    // Message de groupe : pas de destinataire unique, le groupe envoie ses
    // propres notifications (voir GroupApi).
    if (recipientId.isEmpty) return;
    final lang = recipientLang.isNotEmpty
        ? recipientLang
        : (await ProfileApi.fetchById(recipientId))?.language ?? '';
    await PushDispatcher.notify(
      recipientUid: recipientId,
      title: senderName.isEmpty
          ? AppStrings.tIn(lang, 'push_new_message')
          : senderName,
      body: special
          ? AppStrings.tIn(lang, 'push_special_message')
          : (voiceBody
              ? AppStrings.tIn(lang, 'voice_message')
              : (videoBody
                  ? AppStrings.tIn(lang, 'push_video')
                  : (gifBody
                      ? kGifLabel
                      : (imageBody
                          ? AppStrings.tIn(lang, 'push_photo')
                          : body)))),
      type: 'message',
      data: {
        'conversationId': conversationId,
        'senderId': senderId,
        // Le serveur met le drapeau dans le CORPS (phrase fixe), pas a cote du
        // prenom, pour un message special.
        if (special) 'special': 'true',
      },
    );
  }

  /// Upload [bytes] as a chat image and insert an image message. The file
  /// goes to the existing `avatars` bucket under `chat/<conversation>/` and
  /// its public URL is stored in `image_url`. Best-effort push notification,
  /// like [sendMessage].
  static Future<void> sendImage({
    required String conversationId,
    required String senderId,
    required String senderName,
    required String recipientId,
    required Uint8List bytes,
    String contentType = 'image/jpeg',
    String recipientLang = '',
    String replyToId = '',
  }) async {
    if (bytes.isEmpty) throw ArgumentError('image vide');
    final ext = contentType.endsWith('png') ? 'png' : 'jpg';
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final path = 'chat/$conversationId/$stamp.$ext';
    await _client.storage.from('avatars').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: contentType,
            cacheControl: kImmutableCacheControl,
          ),
        );
    final url = _client.storage.from('avatars').getPublicUrl(path);
    // Self-heal my profiles row before the FK-bound insert (see sendMessage).
    await ProfileApi.ensureMyProfileRow();
    await _insertRow(
      {
        'conversation_id': conversationId,
        'sender': senderId,
        if (recipientId.isNotEmpty) 'recipient': recipientId,
        'sender_name': senderName,
        'body': '',
        // `language` is NOT NULL with no default — an image carries no language,
        // so stamp it empty (omitting it threw a 23502 not-null violation).
        'language': '',
        'image_url': url,
        if (replyToId.isNotEmpty) 'reply_to_id': _replyValue(replyToId),
      },
      optional: const ['reply_to_id'],
    );
    unawaited(_notifyMessage(
      recipientId: recipientId,
      recipientLang: recipientLang,
      senderName: senderName,
      conversationId: conversationId,
      senderId: senderId,
      imageBody: true,
    ));
  }

  /// Plus gros fichier vidéo accepté, en octets. Les octets passent par la
  /// mémoire du téléphone : au-delà, l'envoi risque de planter l'appli.
  static const int maxVideoBytes = 200 * 1024 * 1024;

  /// Upload a chat VIDEO and insert its message. Same bucket and folder as
  /// [sendImage]; the public URL goes in `image_url` and the `.mp4` / `.mov`
  /// extension is what makes the thread draw a player instead of a picture
  /// (see [ChatMessage.isVideo]). Push body: "🎥 Vidéo", localised.
  static Future<void> sendVideo({
    required String conversationId,
    required String senderId,
    required String senderName,
    required String recipientId,
    required Uint8List bytes,
    String extension = 'mp4',
    String recipientLang = '',
    String replyToId = '',
  }) async {
    if (bytes.isEmpty) throw ArgumentError('vidéo vide');
    if (bytes.length > maxVideoBytes) throw ArgumentError('vidéo trop lourde');
    final ext = extension.toLowerCase().replaceAll('.', '');
    final isMov = ext == 'mov';
    final safeExt = isMov ? 'mov' : 'mp4';
    final contentType = isMov ? 'video/quicktime' : 'video/mp4';
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final path = 'chat/$conversationId/$stamp.$safeExt';
    await _client.storage.from('avatars').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: contentType,
            cacheControl: kImmutableCacheControl,
          ),
        );
    final url = _client.storage.from('avatars').getPublicUrl(path);
    await ProfileApi.ensureMyProfileRow();
    await _insertRow(
      {
        'conversation_id': conversationId,
        'sender': senderId,
        if (recipientId.isNotEmpty) 'recipient': recipientId,
        'sender_name': senderName,
        'body': '',
        'language': '',
        'image_url': url,
        if (replyToId.isNotEmpty) 'reply_to_id': _replyValue(replyToId),
      },
      optional: const ['reply_to_id'],
    );
    unawaited(_notifyMessage(
      recipientId: recipientId,
      recipientLang: recipientLang,
      senderName: senderName,
      conversationId: conversationId,
      senderId: senderId,
      videoBody: true,
    ));
  }

  /// Upload a voice note ([bytes], AAC in an .m4a) to the `voice-messages`
  /// bucket — in the sender's own folder, which is what the storage policy
  /// allows — and insert the message. `body` starts empty; the backend then
  /// transcribes the note ([_transcribeVoice]) and writes the words into it.
  /// Push: "Message vocal", in the recipient's language.
  static Future<void> sendVoice({
    required String conversationId,
    required String senderId,
    required String senderName,
    required String recipientId,
    required Uint8List bytes,
    required int durationMs,
    String ext = 'm4a',
    String contentType = 'audio/mp4',
    String senderLang = '',
    String recipientLang = '',
    String replyToId = '',
  }) async {
    if (bytes.isEmpty || durationMs <= 0) throw ArgumentError('vocal vide');
    final path = '$senderId/${DateTime.now().millisecondsSinceEpoch}.$ext';
    await _client.storage.from('voice-messages').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: contentType,
            cacheControl: kImmutableCacheControl,
          ),
        );
    final url = _client.storage.from('voice-messages').getPublicUrl(path);
    // Self-heal my profiles row before the FK-bound insert (see sendMessage).
    await ProfileApi.ensureMyProfileRow();
    final row = <String, dynamic>{
      'conversation_id': conversationId,
      'sender': senderId,
      if (recipientId.isNotEmpty) 'recipient': recipientId,
      'sender_name': senderName,
      'body': '',
      // `language` est NOT NULL sans défaut : rien n'est transcrit, donc vide.
      'language': '',
      'audio_url': url,
      'audio_duration_ms': durationMs,
      if (replyToId.isNotEmpty) 'reply_to_id': _replyValue(replyToId),
    };
    // Colonne de durée absente (migration 0081) ou de citation (0082) pas encore
    // appliquée : le vocal part quand même (la bulle lira la durée dans le
    // fichier ; la réponse part sans citation).
    final insertedId = await _insertRow(
      row,
      optional: const ['audio_duration_ms', 'reply_to_id'],
      returnId: true,
    );
    // Le texte arrive après coup : le backend transcrit, écrit `body`, et le
    // temps réel le pousse aux deux bulles.
    unawaited(_transcribeVoice(insertedId, senderLang));
    unawaited(_notifyMessage(
      recipientId: recipientId,
      recipientLang: recipientLang,
      senderName: senderName,
      conversationId: conversationId,
      senderId: senderId,
      voiceBody: true,
    ));
  }

  /// Demande au backend de transcrire mon vocal [messageId] (POST
  /// /messages/voice/transcribe). Best-effort, une seule relance : sans réponse,
  /// la bulle reste sans texte, le vocal s'écoute quand même.
  static Future<void> _transcribeVoice(String messageId, String lang) async {
    if (messageId.isEmpty) return;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final token = _client.auth.currentSession?.accessToken;
        if (token == null) return;
        final res = await http
            .post(
              PushDispatcher.apiUri('/messages/voice/transcribe'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $token',
              },
              body: jsonEncode({
                'messageId': messageId,
                if (lang.isNotEmpty) 'language': lang,
              }),
            )
            .timeout(const Duration(seconds: 60));
        if (res.statusCode == 200) return;
        // 4xx : la demande elle-même est refusée, la refaire n'y changerait rien.
        if (res.statusCode >= 400 && res.statusCode < 500) {
          debugPrint('voice transcribe refused: ${res.statusCode} ${res.body}');
          return;
        }
      } catch (e) {
        debugPrint('voice transcribe failed: $e');
      }
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }

  /// Envoie un GIF : le fichier reste chez Giphy, on ne stocke que son URL
  /// dans `image_url`. Le rendu et la notification sont ceux d'une image —
  /// pour le reste de l'app, un GIF EST une image.
  static Future<void> sendGif({
    required String conversationId,
    required String senderId,
    required String senderName,
    required String recipientId,
    required String gifUrl,
    String recipientLang = '',
    String replyToId = '',
  }) async {
    if (gifUrl.isEmpty) throw ArgumentError('GIF sans URL');
    // Self-heal my profiles row before the FK-bound insert (see sendMessage).
    await ProfileApi.ensureMyProfileRow();
    await _insertRow(
      {
        'conversation_id': conversationId,
        'sender': senderId,
        if (recipientId.isNotEmpty) 'recipient': recipientId,
        'sender_name': senderName,
        'body': '',
        // `language` est NOT NULL sans défaut : un GIF n'a pas de langue.
        'language': '',
        'image_url': gifUrl,
        if (replyToId.isNotEmpty) 'reply_to_id': _replyValue(replyToId),
      },
      optional: const ['reply_to_id'],
    );
    unawaited(_notifyMessage(
      recipientId: recipientId,
      recipientLang: recipientLang,
      senderName: senderName,
      conversationId: conversationId,
      senderId: senderId,
      gifBody: true,
    ));
  }

  /// Modifie le texte de MON message [messageId] et le marque `edited_at`.
  /// Si la colonne n'existe pas encore (migration 0083 pas appliquée), on lève :
  /// mieux vaut refuser que modifier sans le marquer. Un message déjà supprimé
  /// ne se modifie pas.
  static Future<void> editMessage(String messageId, String newBody) async {
    if (messageId.isEmpty || newBody.trim().isEmpty) {
      throw ArgumentError('modification vide');
    }
    try {
      await _client
          .from('messages')
          .update({
            'body': newBody,
            'edited_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', messageId)
          .isFilter('deleted_at', null);
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST204' ||
          e.message.contains('edited_at') ||
          e.message.contains('deleted_at')) {
        throw StateError('modification indisponible');
      }
      rethrow;
    }
  }

  /// Supprime MON message [messageId] : suppression DOUCE. Le contenu (texte,
  /// image, vocal, photo Discover) est réellement effacé en base ; la ligne
  /// reste, marquée `deleted_at`, pour que chacun voie la trace « message
  /// supprimé ». Si la colonne n'existe pas encore (migration 0083), on retombe
  /// sur l'ancienne suppression : la ligne disparaît pour les deux côtés.
  static Future<void> deleteMessage(String messageId) async {
    if (messageId.isEmpty) return;
    try {
      await _client.from('messages').update({
        'deleted_at': DateTime.now().toUtc().toIso8601String(),
        // Vides, pas nuls : ces colonnes sont `not null default ''` (un message
        // texte porte '' dans image_url / discover_photo), un null serait refusé.
        'body': '',
        'image_url': '',
        'audio_url': '',
        // La durée, elle, est NULLABLE et la base refuse 0 (`messages_audio_
        // duration_ms_chk` : null, ou entre 1 et 120000). Un 0 faisait échouer
        // la suppression d'un vocal avec « violates check constraint ».
        'audio_duration_ms': null,
        'discover_photo': '',
      }).eq('id', messageId);
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST204' && !e.message.contains('deleted_at')) rethrow;
      await _client.from('messages').delete().eq('id', messageId);
    }
  }

  /// Faux dès que la base répond que `latest_message_per_conversation`
  /// n'existe pas (migration 0113 non appliquée).
  static bool _latestRpcAvailable = true;

  /// Latest message per conversation that involves [meId]. Used by the
  /// chat list to render WhatsApp-style "last message" previews and to
  /// order rows by recent activity.
  ///
  /// [complete] is false when the window was full: older conversations are then
  /// missing from [latest] and must be read with [fetchLatestFor].
  static Future<({Map<String, ChatMessage> latest, bool complete})>
      fetchLatestPerConversation(
    String meId, {
    // Pulls the N most recent messages across ALL my conversations, then
    // keeps the newest per conversation. 1000 is also the most one request
    // returns.
    int limit = 1000,
  }) async {
    if (meId.isEmpty) {
      return (latest: <String, ChatMessage>{}, complete: true);
    }
    // Une seule requête, une ligne par conversation (migration 0113) : plus
    // de 500 Ko de messages à chaque ouverture, plus de rattrapage 8 par 8
    // pour les vieux fils d'un gros compte. Fonction absente (migration pas
    // encore appliquée) ou en échec : l'ancien chemin ci-dessous, inchangé.
    if (_latestRpcAvailable) {
      try {
        final rows = await _client.rpc(
          'latest_message_per_conversation',
          params: {'p_user_id': meId},
        );
        if (rows is List) {
          final out = <String, ChatMessage>{};
          for (final r in rows) {
            final msg =
                ChatMessage.fromMap(Map<String, dynamic>.from(r as Map));
            if (msg.conversationId.isEmpty) continue;
            final prev = out[msg.conversationId];
            if (prev == null || msg.createdAt.isAfter(prev.createdAt)) {
              out[msg.conversationId] = msg;
            }
          }
          return (latest: out, complete: true);
        }
      } on PostgrestException catch (e) {
        // PGRST202 : la fonction n'existe pas encore — inutile de redemander
        // à chaque ouverture pendant cette session.
        if (e.code == 'PGRST202' || e.code == '42883') {
          _latestRpcAvailable = false;
        }
        debugPrint('latest_message_per_conversation failed: $e');
      } catch (e) {
        debugPrint('latest_message_per_conversation failed: $e');
      }
    }
    final rows = await _client
        .from('messages')
        .select()
        .or('sender.eq.$meId,recipient.eq.$meId')
        .order('created_at', ascending: false)
        .limit(limit);
    final out = <String, ChatMessage>{};
    for (final r in rows as List) {
      final msg = ChatMessage.fromMap(Map<String, dynamic>.from(r as Map));
      if (msg.conversationId.isEmpty) continue;
      out.putIfAbsent(msg.conversationId, () => msg);
    }
    return (latest: out, complete: (rows as List).length < limit);
  }

  /// How many messages [senderId] has sent in a conversation, counted up to
  /// [upTo]. 0 when the read fails: never block someone on a network error.
  static Future<int> countSent(
    String conversationId,
    String senderId, {
    required int upTo,
  }) async {
    try {
      final rows = await _client
          .from('messages')
          .select('id')
          .eq('conversation_id', conversationId)
          .eq('sender', senderId)
          .limit(upTo);
      return (rows as List).length;
    } catch (e) {
      debugPrint('ChatApi.countSent failed: $e');
      return 0;
    }
  }

  /// The newest message of each of [conversationIds], one small read each (a
  /// few at a time). Conversations with no message, or whose read fails, are
  /// simply absent.
  static Future<Map<String, ChatMessage>> fetchLatestFor(
    List<String> conversationIds,
  ) async {
    final out = <String, ChatMessage>{};
    for (var i = 0; i < conversationIds.length; i += 8) {
      final chunk = conversationIds.skip(i).take(8);
      await Future.wait([
        for (final id in chunk)
          fetchMessages(id, limit: 1).then((list) {
            if (list.isNotEmpty) out[id] = list.last;
          }).catchError((Object e) {
            debugPrint('ChatApi.fetchLatestFor failed: $e');
          }),
      ]);
    }
    return out;
  }

  /// Recent inbound messages addressed to [meId] (newest first), as
  /// (conversationId, createdAt) pairs. Feeds the per-row UNREAD COUNT on
  /// the chat list: the caller keeps those newer than its last-seen time
  /// per conversation. Bounded window — a conversation with more unread
  /// than fits is capped (the badge shows e.g. "99+").
  static Future<List<({String conversationId, DateTime createdAt})>>
      fetchInboundForUnread(String meId, {int limit = 500}) async {
    if (meId.isEmpty) return const [];
    final rows = await _client
        .from('messages')
        .select('conversation_id, created_at')
        .eq('recipient', meId)
        .order('created_at', ascending: false)
        .limit(limit);
    final out = <({String conversationId, DateTime createdAt})>[];
    for (final r in rows as List) {
      final m = Map<String, dynamic>.from(r as Map);
      final cid = m['conversation_id']?.toString() ?? '';
      final ts = DateTime.tryParse(m['created_at']?.toString() ?? '');
      if (cid.isEmpty || ts == null) continue;
      out.add((conversationId: cid, createdAt: ts));
    }
    return out;
  }

  /// Live stream of all messages in a conversation, ordered chronologically
  /// ascending (oldest first, newest last) so the UI can render them
  /// top-to-bottom in chronological order. Re-emits the entire list on
  /// every insert; fine for typical chat scrollback sizes.
  static Stream<List<ChatMessage>> subscribeMessages(String conversationId) {
    return _client
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('conversation_id', conversationId)
        .order('created_at', ascending: false)
        .limit(_kWindow)
        .map((rows) {
          final list = rows
              .map((m) => ChatMessage.fromMap(Map<String, dynamic>.from(m)))
              .toList();
          // Defensive client-side sort in case the stream ignored the order
          // hint (some Supabase realtime builds default to descending).
          list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
          return List<ChatMessage>.unmodifiable(list);
        });
  }
}
