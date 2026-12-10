import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'analytics.dart';
import 'app_strings.dart';
import 'block_api.dart';
import 'chat_api.dart';
import 'chat_reads.dart';
import 'message_banner.dart';
import 'message_lock.dart';
import 'message_reactions.dart';
import 'supabase_service.dart';

/// Tracks the count of unread messages addressed to the local user, so the
/// Chat tab can show a badge. The "seen" point is one timestamp stored in
/// SharedPreferences — opening the Chat list marks everything older as seen.
abstract final class ChatUnread {
  static final ValueNotifier<int> count = ValueNotifier<int>(0);

  /// Bumped on every write to the seen state (global floor or per-
  /// conversation). [count] only notifies when the numeric badge total
  /// actually changes, which isn't a reliable "the chat list should
  /// repaint its rows" signal — a thread can be marked seen while the
  /// total unread count coincidentally stays the same. Listen to this
  /// instead when a widget needs to know "something was marked read,
  /// re-render," regardless of arrival path (list tap, push notification, …).
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Le plancher d'INSTALLATION : tout ce qui est antérieur est tenu pour lu.
  ///
  /// Posé une fois, au premier lancement, et plus jamais touché. Il se relevait
  /// à chaque passage sur l'onglet Messages, ce qui voulait dire « regarder la
  /// liste = avoir tout lu » : la ligne bleue du message non lu s'éteignait
  /// avant même qu'on ait ouvert la conversation, et on ne savait plus où était
  /// le nouveau message. VOIR n'est pas LIRE — seul l'ouverture d'un fil pose
  /// un point de lecture désormais.
  static const _seenKey = 'chat_last_seen_iso';

  /// Le point de lecture PAR conversation, relevé à l'ouverture d'un fil.
  static const _convSeenPrefix = 'chat_conv_seen_';
  static StreamSubscription<List<Map<String, dynamic>>>? _sub;
  static StreamSubscription<List<MessageReaction>>? _reactionSub;
  static StreamSubscription<Map<String, DateTime>>? _readsSub;

  /// Les points de lecture par conversation, en mémoire.
  ///
  /// Le compte se calculait sur le seul plancher global, et rien d'autre ne le
  /// bougeait que « toucher l'onglet Messages ». Lire une conversation
  /// n'éteignait donc pas le « 1 » de la barre de nav ni celui du profil : ils
  /// avaient leur propre notion de « vu », séparée de celle des fils, et les
  /// deux ne se parlaient jamais. Une seule source maintenant — ce que le
  /// badge affiche est ce que les conversations disent.
  static Map<String, DateTime> _convSeen = {};

  /// La dernière photo du flux, gardée pour pouvoir RECALCULER le compte quand
  /// un fil est lu, sans attendre que la base réémette quoi que ce soit. C'est
  /// ce qui rend l'extinction immédiate.
  static List<Map<String, dynamic>> _lastRows = const [];

  /// Point de lecture du fil, et lui seul. Le plancher `chat_last_seen_iso`
  /// a longtemps été relevé à chaque visite de l'onglet Messages, donc
  /// s'en servir ici laisserait la nav à 0 pendant que la liste affiche 17.
  static DateTime? _seenFor(String convId) => _convSeen[convId];

  /// Public, live view of [_seenFor]. The nav badge and the list rows now
  /// share the per-thread pointer: visiting Messages does not pretend
  /// every conversation was read.
  static DateTime? seenAt(String convId) => _seenFor(convId);

  /// The thread's OWN read pointer alone, never the global floor. The blue
  /// line / unread pastille answer "was THIS conversation opened," not "was
  /// Messages visited since" — merging the floor here would let landing on
  /// the tab silently clear a row nobody actually read. That distinction is
  /// the entire reason the floor and the per-conversation map are two
  /// separate fields (see the class doc above); [_isUnread] in the chat
  /// list must use this, not [seenAt].
  static DateTime? threadSeenAt(String convId) => _convSeen[convId];
  static String _meId = '';
  static String _lastSeenIso = '';

  /// Start watching the messages table for [meId]. Safe to call repeatedly;
  /// re-subscribes if the id changed.
  static Future<void> start(String meId) async {
    if (meId.isEmpty || !isSupabaseReady) return;
    if (meId == _meId && _sub != null) return;
    _meId = meId;

    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_seenKey);
    if (stored != null) {
      _lastSeenIso = stored;
    } else {
      // Premier lancement : on grave l'instant présent, une bonne fois. Sans
      // cette écriture le plancher se redéfinissait à chaque démarrage, et
      // tout ce qui était arrivé pendant que l'app était fermée passait pour
      // lu — le badge ne signalait jamais rien après un redémarrage.
      _lastSeenIso = DateTime.now().toUtc().toIso8601String();
      await prefs.setString(_seenKey, _lastSeenIso);
    }
    _convSeen = await readPerConversationSeen();

    // Où j'en suis MOI, tous appareils confondus (table `conversation_reads`,
    // déjà écrite par [ChatReads.markRead] à chaque ouverture de fil, quel
    // que soit le téléphone). Sans ça, lire un fil sur un autre appareil du
    // même compte laissait son badge/ligne bleue bloqués ici pour toujours —
    // le pointeur local ne bougeait que quand CET appareil ouvrait le fil.
    await _mergeServerReads(await ChatReads.fetchMyLastReads(userId: meId));

    _primed = false;
    _reactionsPrimed = false;
    await _sub?.cancel();
    await _reactionSub?.cancel();
    await _readsSub?.cancel();
    _readsSub = ChatReads.watchMyLastReads(userId: meId).listen(
      (rows) => unawaited(_mergeServerReads(rows)),
      onError: (e) => debugPrint('ChatUnread reads stream error: $e'),
    );
    _sub = Supabase.instance.client
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('recipient', meId)
        .listen(
          _onRows,
          onError: (e) {
            debugPrint('ChatUnread stream error: $e');
            _dbg({'step': 'unread_stream_error', 'err': '$e'.split('\n').first});
          },
        );
    _startFallback();
    // Reactions on MY messages — same in-app banner path as a new chat
    // line, so a 👍 isn't silent just because it isn't a row in `messages`.
    _reactionSub = MessageReactions.subscribeForAuthor(meId).listen(
      _onReactions,
      onError: (e) => debugPrint('ChatUnread reaction stream error: $e'),
    );
    unawaited(catchUp());
  }

  // ── Le compteur ne dépend plus du seul flux temps réel ─────────────────────
  //
  // Mesuré sur un iPhone (rapports `nav_debug`) : la barre restait à 0 alors
  // que la liste Messages affichait « 2 non lus ». `messages.stream` ne rend
  // jamais plus de 1000 lignes (`rows: 1000` dans tous les rapports), et pas
  // les plus récentes : sur un compte qui a beaucoup reçu, les messages neufs
  // n'y sont pas, et le flux écrasait le bon compte par 0 dès qu'il livrait.
  //
  // Deux sources, réunies par id : le flux (messages complets, temps réel) et
  // une lecture directe des 200 plus récents (colonnes utiles au compte
  // seulement), relue toutes les 20 s, au démarrage et au retour dans l'app.
  // Le flux prime quand les deux ont la même ligne.
  static List<Map<String, dynamic>> _streamRows = const [];
  static List<Map<String, dynamic>> _seeded = const [];

  static List<Map<String, dynamic>> _union() {
    final byId = <String, Map<String, dynamic>>{
      for (final r in _seeded) r['id']?.toString() ?? '': r,
    };
    for (final r in _streamRows) {
      byId[r['id']?.toString() ?? ''] = r;
    }
    return byId.values.toList();
  }

  static Timer? _fallbackTimer;
  static int _dbgSent = 0;

  /// Rapports bornés (10) vers `analytics_events` : des étapes et des
  /// compteurs, jamais un contenu.
  static void _dbg(Map<String, dynamic> props) {
    if (_dbgSent >= 10) return;
    _dbgSent++;
    Analytics.track('nav_debug', props: props);
  }

  static void _startFallback() {
    _fallbackTimer?.cancel();
    // La première lecture part avec [catchUp], appelé juste après [start].
    _fallbackTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      unawaited(_seedFromQuery('poll'));
    });
    // Un seul état des lieux, après que le flux a eu le temps de répondre.
    Timer(const Duration(seconds: 10), () {
      _dbg({
        'step': 'unread_state',
        'primed': _primed,
        'rows': _lastRows.length,
        'count': count.value,
        'sub': _sub != null,
      });
    });
  }

  static Future<void> _seedFromQuery(String why) async {
    final me = _meId;
    if (me.isEmpty || !isSupabaseReady) return;
    try {
      // Seulement ce que le compte lit : pas le texte des messages.
      final rows = await Supabase.instance.client
          .from('messages')
          .select('id, conversation_id, created_at, sender, recipient')
          .eq('recipient', me)
          .order('created_at', ascending: false)
          .limit(200);
      if (me != _meId) return; // on a changé de compte
      _seeded = List<Map<String, dynamic>>.from(rows);
      _lastRows = _union();
      _recount();
      if (why != 'poll') {
        _dbg({
          'step': 'unread_seeded',
          'why': why,
          'seeded': _seeded.length,
          'stream': _streamRows.length,
          'count': count.value,
        });
      }
    } catch (e) {
      _dbg({'step': 'unread_seed_failed', 'err': '$e'.split('\n').first});
    }
  }

  // ── Le tampon du pays : ce qui est arrivé pendant mon absence ─────────────

  /// Le message à annoncer par le tampon (le DERNIER seulement), posé à
  /// l'ouverture de l'app et au retour dessus. `RootShell` l'affiche. `locked` :
  /// premier message sous cadenas, le tampon ne dit ni qui ni sa tête.
  static final ValueNotifier<
      ({String conversationId, String peerId, bool locked})?> stamp =
      ValueNotifier(null);

  /// Messages déjà couverts par le tampon : le flux ne les rejoue pas en
  /// bannière.
  static final Set<String> _announced = {};
  static bool _catchingUp = false;

  static String _announcedKey() => 'msg_announced_at_$_meId';

  static Future<void> _saveAnnounced(DateTime at) async {
    final p = await SharedPreferences.getInstance();
    final old = DateTime.tryParse(p.getString(_announcedKey()) ?? '');
    if (old == null || at.isAfter(old)) {
      await p.setString(_announcedKey(), at.toUtc().toIso8601String());
    }
  }

  /// Le dernier message non lu d'une NOUVELLE personne (venue de Discover)
  /// arrivé depuis la dernière annonce, ou null. [rows] : du plus récent au
  /// plus ancien. [spokenTo] : les conversations où j'ai déjà écrit, qui n'ont
  /// jamais droit au tampon.
  @visibleForTesting
  static Map<String, dynamic>? latestToAnnounce(
    List<Map<String, dynamic>> rows, {
    required DateTime since,
    required DateTime? Function(String convId) seenAt,
    Set<String> spokenTo = const {},
  }) {
    for (final r in rows) {
      final at = DateTime.tryParse(r['created_at']?.toString() ?? '');
      if (at == null) continue;
      final convId = r['conversation_id']?.toString() ?? '';
      if (spokenTo.contains(convId)) continue;
      final seen = seenAt(convId);
      if (seen != null && !at.isAfter(seen)) continue;
      return at.isAfter(since) ? r : null;
    }
    return null;
  }

  /// À l'ouverture et au retour dans l'app.
  static Future<void> catchUp() async {
    final me = _meId;
    if (me.isEmpty || !isSupabaseReady) return;
    _catchingUp = true;
    // Le compte de la barre : démarrage et retour dans l'app.
    unawaited(_seedFromQuery('catchup'));
    try {
      // Les trois lectures partent ENSEMBLE : elles s'attendaient l'une
      // l'autre (mes lectures, puis les messages, puis les blocages — eux-mêmes
      // deux allers-retours bout à bout, plus les profils entiers des personnes
      // bloquées dont seul l'id servait), à chaque ouverture et à chaque retour
      // dans l'app. Aucune ne dépend d'une autre.
      final blockedF = BlockApi.fetchHiddenPeerIds(me);
      final (reads, rows) = await (
        ChatReads.fetchMyLastReads(userId: me),
        Supabase.instance.client
            .from('messages')
            .select()
            .eq('recipient', me)
            .order('created_at', ascending: false)
            .limit(30),
      ).wait;
      await _mergeServerReads(reads);
      if (me != _meId) return;
      _announced.addAll([for (final r in rows) r['id']?.toString() ?? '']);
      // Ni une conversation supprimée, ni une personne bloquée (dans un sens
      // comme dans l'autre).
      final cleared = await clearedConversations();
      final blocked = await blockedF;
      DateTime? seenOrCleared(String convId) {
        final a = _seenFor(convId);
        final b = cleared[convId];
        if (a == null || (b != null && b.isAfter(a))) return b;
        return a;
      }

      final candidates = [
        for (final r in rows)
          if ((r['conversation_id']?.toString() ?? '').startsWith('dm-') &&
              !blocked.contains((r['sender'] ?? r['sender_id'])?.toString()))
            r,
      ];
      final spokenTo = await ChatApi.conversationsWrittenBy(me, [
        ...{for (final r in candidates) r['conversation_id'].toString()},
      ]);
      final p = await SharedPreferences.getInstance();
      final latest = latestToAnnounce(
        candidates,
        spokenTo: spokenTo,
        since:DateTime.tryParse(p.getString(_announcedKey()) ?? '') ??
            DateTime.now().toUtc().subtract(const Duration(hours: 24)),
        seenAt: seenOrCleared,
      );
      if (latest == null) return;
      await _saveAnnounced(DateTime.parse(latest['created_at'].toString()));
      final convId = latest['conversation_id']?.toString() ?? '';
      final peer =
          (latest['sender'] ?? latest['sender_id'])?.toString() ?? '';
      if (convId.isEmpty || peer.isEmpty) return;
      final locked = await MessageLock.isLocked(me, peer);
      if (me != _meId) return;
      stamp.value = (conversationId: convId, peerId: peer, locked: locked);
    } catch (e) {
      debugPrint('ChatUnread catch-up failed: $e');
    } finally {
      _catchingUp = false;
    }
  }

  /// Une bannière n'a de sens que l'app sous les yeux ; ce qui arrive pendant
  /// l'absence revient au tampon.
  static bool get _away {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == AppLifecycleState.paused || s == AppLifecycleState.hidden;
  }

  /// False until the first emission after [start] has been processed —
  /// that first emission is the whole backlog, not new arrivals, and must
  /// not fire a banner per unread message from before the app was open.
  static bool _primed = false;

  /// Bumped each time a brand-new inbound message lands (live stream), so the
  /// Messages list can reload its rows and show the unread bubble / preview at
  /// once. Without it, native only refreshed the list on a tab switch or an
  /// app resume (the 7 s poll is web-only).
  static final ValueNotifier<int> newInbound = ValueNotifier<int>(0);

  static void _onRows(List<Map<String, dynamic>> rows) {
    final previousIds = {for (final r in _lastRows) r['id']?.toString() ?? ''};
    final skipBanners = !_primed;
    _primed = true;
    _streamRows = rows;
    _lastRows = _union();
    _recount();
    if (!skipBanners) {
      var fresh = false;
      // Une seule bannière : celle du dernier message.
      Map<String, dynamic>? latest;
      DateTime? latestAt;
      for (final r in rows) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty || previousIds.contains(id)) continue;
        fresh = true;
        if (_announced.contains(id)) continue;
        final at = DateTime.tryParse(r['created_at']?.toString() ?? '');
        if (at == null || (latestAt != null && !at.isAfter(latestAt))) continue;
        latest = r;
        latestAt = at;
      }
      if (latest != null && !_catchingUp && !_away) {
        _offerBanner(latest);
        unawaited(_saveAnnounced(latestAt!));
      }
      if (fresh) newInbound.value++;
    }
  }

  static void _offerBanner(Map<String, dynamic> row) {
    final convId = row['conversation_id']?.toString() ?? '';
    final senderId = (row['sender'] ?? row['sender_id'])?.toString() ?? '';
    if (convId.isEmpty || senderId.isEmpty) return;
    // Jamais le texte du message : seulement qui écrit.
    unawaited(_offerUnlessLocked(MessageBannerIntent(
      conversationId: convId,
      peerId: senderId,
      senderName: row['sender_name']?.toString().trim() ?? '',
      preview: AppStrings.t('banner_sent'),
    )));
  }

  static Future<void> _offerUnlessLocked(MessageBannerIntent intent) async {
    final locked = intent.conversationId.startsWith('dm-') &&
        await MessageLock.isLocked(_meId, intent.peerId);
    MessageBanner.offer(locked
        ? MessageBannerIntent(
            conversationId: intent.conversationId,
            peerId: '',
            senderName: AppStrings.t('msg_lock_push_title'),
            preview: AppStrings.t('msg_lock_push_body'),
          )
        : intent);
  }

  /// False until the first reaction snapshot is in — that emission is the
  /// backlog, not a fresh 👍, and must not toast every historical react.
  static bool _reactionsPrimed = false;
  static Set<String> _knownReactionIds = {};

  static void _onReactions(List<MessageReaction> rows) {
    final previous = _knownReactionIds;
    _knownReactionIds = {
      for (final r in rows)
        if (r.id.isNotEmpty) r.id,
    };
    final skipBanners = !_reactionsPrimed;
    _reactionsPrimed = true;
    if (skipBanners) return;
    var fresh = false;
    for (final r in rows) {
      if (r.id.isEmpty || previous.contains(r.id)) continue;
      if (r.userId.isEmpty || r.userId == _meId) continue;
      fresh = true;
      MessageBanner.offer(MessageBannerIntent(
        conversationId: r.conversationId,
        peerId: r.userId,
        senderName: r.userName.trim(),
        preview: AppStrings.t('push_reaction_body', args: {'emoji': r.emoji}),
      ));
    }
    // La liste Messages se recharge : la ligne remonte et dit qui a réagi.
    if (fresh) newInbound.value++;
  }

  /// Recompte à partir de la dernière photo connue, avec la même règle que
  /// les pastilles de ligne : un message est non lu tant que SON fil n'a
  /// pas été ouvert (plus le plancher d'installation, pour le backlog
  /// d'avant la première ouverture de l'app).
  static void _recount() {
    var n = 0;
    for (final r in _lastRows) {
      final at = DateTime.tryParse(r['created_at']?.toString() ?? '');
      if (at == null) continue;
      final seen = _seenFor(r['conversation_id']?.toString() ?? '');
      if (seen == null || at.isAfter(seen)) n++;
    }
    // Les groupes : même règle, sauf ceux mis en silence.
    for (final r in _groupRows) {
      final convId = r['conversation_id']?.toString() ?? '';
      if (_mutedGroups.contains(convId)) continue;
      final at = DateTime.tryParse(r['created_at']?.toString() ?? '');
      if (at == null) continue;
      final seen = _seenFor(convId);
      if (seen == null || at.isAfter(seen)) n++;
    }
    n += _officialUnread;
    if (count.value != n) count.value = n;
  }

  // ── Groupes ───────────────────────────────────────────────────────────────
  // Les messages d'un groupe n'ont pas de destinataire (`recipient` vide) : le
  // flux ci-dessus ne les voit jamais. Un second flux écoute les conversations
  // de MES groupes, pour la bannière « nouveau message », la pastille de la
  // barre de navigation et le rechargement de la liste.
  static StreamSubscription<List<Map<String, dynamic>>>? _groupSub;
  static Map<String, String> _groupNames = {};
  static Set<String> _mutedGroups = {};
  static List<Map<String, dynamic>> _groupRows = const [];
  static bool _groupPrimed = false;

  /// Écoute les groupes [names] (conversation → nom du groupe). [muted] : ceux
  /// que j'ai mis en silence (ni bannière ni pastille). À rappeler quand la
  /// liste des groupes change ; sans effet si rien n'a changé.
  static Future<void> watchGroups(
    Map<String, String> names, {
    Set<String> muted = const {},
  }) async {
    if (_meId.isEmpty || !isSupabaseReady) return;
    final same = _groupSub != null &&
        names.length == _groupNames.length &&
        names.keys.every(_groupNames.containsKey);
    _groupNames = Map<String, String>.of(names);
    _mutedGroups = Set<String>.of(muted);
    if (same) {
      _recount();
      return;
    }
    await _groupSub?.cancel();
    _groupSub = null;
    _groupRows = const [];
    _groupPrimed = false;
    if (names.isEmpty) {
      _recount();
      return;
    }
    _groupSub = Supabase.instance.client
        .from('messages')
        .stream(primaryKey: ['id'])
        .inFilter('conversation_id', names.keys.toList())
        .order('created_at', ascending: false)
        .limit(300)
        .listen(
          _onGroupRows,
          onError: (e) => debugPrint('ChatUnread group stream error: $e'),
        );
  }

  static void _onGroupRows(List<Map<String, dynamic>> all) {
    // Les miens ne sont jamais « non lus ».
    final rows = [
      for (final r in all)
        // Les miens, et la ligne « X a quitté le groupe » (pas une vraie
        // nouvelle : ni bandeau ni pastille), ne comptent pas.
        if ((r['sender'] ?? r['sender_id'])?.toString() != _meId &&
            r['body']?.toString() != 'group_left')
          r,
    ];
    final previous = {for (final r in _groupRows) r['id']?.toString() ?? ''};
    final skip = !_groupPrimed;
    _groupPrimed = true;
    _groupRows = rows;
    _recount();
    if (skip) return;
    var fresh = false;
    // Du plus récent au plus ancien : une seule bannière, celle du dernier.
    for (final r in rows) {
      final id = r['id']?.toString() ?? '';
      if (id.isEmpty || previous.contains(id)) continue;
      final convId = r['conversation_id']?.toString() ?? '';
      if (_mutedGroups.contains(convId)) continue;
      if (fresh) continue;
      fresh = true;
      if (_away) continue;
      final name = _groupNames[convId] ?? '';
      final sender = r['sender_name']?.toString().trim() ?? '';
      final first = sender.split(RegExp(r'\s+')).first;
      final text = AppStrings.t('push_new_message');
      MessageBanner.offer(MessageBannerIntent(
        conversationId: convId,
        peerId: (r['sender'] ?? r['sender_id'])?.toString() ?? '',
        senderName: name.isEmpty ? sender : name,
        preview: first.isEmpty ? text : '$first : $text',
        groupName: name,
      ));
    }
    // La liste Messages se recharge tout de suite (aperçu, heure, pastille).
    if (fresh) newInbound.value++;
  }

  /// Les messages non lus du compte officiel Swayco (guide d'accueil compris) :
  /// ils s'ajoutent à la pastille de la barre de navigation.
  static int _officialUnread = 0;

  static void setOfficialUnread(int n) {
    if (_officialUnread == n) return;
    _officialUnread = n;
    _recount();
  }

  /// Kept for older call sites. Must NOT raise the install floor — that
  /// used to blank the nav badge while the list still showed 17 on a row.
  static Future<void> markAllSeen() async {
    _recount();
    revision.value++;
  }

  static Future<void> stop() async {
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    _streamRows = const [];
    _seeded = const [];
    await _sub?.cancel();
    _sub = null;
    await _reactionSub?.cancel();
    _reactionSub = null;
    await _readsSub?.cancel();
    _readsSub = null;
    await _groupSub?.cancel();
    _groupSub = null;
    _groupRows = const [];
    _groupNames = {};
    _groupPrimed = false;
    _meId = '';
    _announced.clear();
    stamp.value = null;
    _knownReactionIds = {};
    _reactionsPrimed = false;
    count.value = 0;
  }

  /// Mark conversation [convId] as seen *now*. Called when its thread is
  /// opened so the per-row unread indicator on the chat list clears for
  /// that specific row.
  static Future<void> markConversationSeen(String convId) async {
    if (convId.isEmpty) return;
    final now = DateTime.now().toUtc();
    // En mémoire d'abord, et on recompte tout de suite : lire un fil doit
    // faire tomber le badge de la barre de nav et celui du profil à la
    // seconde, pas au prochain passage par la liste.
    _convSeen[convId] = now;
    _recount();
    revision.value++;
    final p = await SharedPreferences.getInstance();
    await p.setString('$_convSeenPrefix$convId', now.toIso8601String());
  }

  /// Fold [serverReads] (my own `conversation_reads` rows, any device) into
  /// the local pointer map, keeping whichever timestamp is newer per
  /// conversation. A thread read on another device can only ever push the
  /// pointer forward here — it must never un-clear a row this device already
  /// marked seen more recently (e.g. a stale row from before that device's
  /// own read caught up).
  static Future<void> _mergeServerReads(
    Map<String, DateTime> serverReads,
  ) async {
    if (serverReads.isEmpty) return;
    final changed = <String, DateTime>{};
    for (final entry in serverReads.entries) {
      final local = _convSeen[entry.key];
      if (local == null || entry.value.isAfter(local)) {
        _convSeen[entry.key] = entry.value;
        changed[entry.key] = entry.value;
      }
    }
    if (changed.isEmpty) return;
    _recount();
    revision.value++;
    final p = await SharedPreferences.getInstance();
    for (final entry in changed.entries) {
      await p.setString(
        '$_convSeenPrefix${entry.key}',
        entry.value.toIso8601String(),
      );
    }
  }

  /// Le plancher courant, pour que la LISTE juge « non lu » exactement comme
  /// le badge : une conversation jamais ouverte n'est pas non lue depuis
  /// toujours, elle l'est depuis le plancher.
  static DateTime? get seenFloor => DateTime.tryParse(_lastSeenIso);

  /// Snapshot of every per-conversation last-seen timestamp. Returned as
  /// a `{conversationId: DateTime}` map; conversations the user has never
  /// opened are simply absent from the map (callers should treat that as
  /// "everything is unread").
  static Future<Map<String, DateTime>> readPerConversationSeen() async {
    final p = await SharedPreferences.getInstance();
    final out = <String, DateTime>{};
    for (final k in p.getKeys()) {
      if (!k.startsWith(_convSeenPrefix)) continue;
      final iso = p.getString(k);
      if (iso == null) continue;
      final dt = DateTime.tryParse(iso);
      if (dt == null) continue;
      out[k.substring(_convSeenPrefix.length)] = dt;
    }
    return out;
  }

  /// Prefix for per-conversation "cleared at" timestamps — set when the
  /// user deletes a conversation from their chat list. Local-only (delete
  /// for me): the peer's copy is untouched.
  static const _convClearedPrefix = 'chat_conv_cleared_';

  /// Mark conversation [convId] as cleared *now*. The chat list hides it
  /// until a message newer than this timestamp arrives.
  static Future<void> markConversationCleared(String convId) async {
    if (convId.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(
      '$_convClearedPrefix$convId',
      DateTime.now().toUtc().toIso8601String(),
    );
  }

  /// Snapshot of every "cleared at" timestamp, `{conversationId: DateTime}`.
  static Future<Map<String, DateTime>> clearedConversations() async {
    final p = await SharedPreferences.getInstance();
    final out = <String, DateTime>{};
    for (final k in p.getKeys()) {
      if (!k.startsWith(_convClearedPrefix)) continue;
      final iso = p.getString(k);
      if (iso == null) continue;
      final dt = DateTime.tryParse(iso);
      if (dt == null) continue;
      out[k.substring(_convClearedPrefix.length)] = dt;
    }
    return out;
  }
}
