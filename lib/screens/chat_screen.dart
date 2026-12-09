import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../widgets/tap_pad.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:google_fonts/google_fonts.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show RealtimeChannel, Supabase;

import '../services/ad_service.dart';
import '../services/analytics.dart';
import '../services/app_settings.dart';
import '../services/app_strings.dart';
import '../services/block_api.dart';
import '../services/activity_signal.dart';
import '../services/call_launcher.dart';
import '../services/chat_api.dart';
import '../services/chat_list_cache.dart';
import '../services/chat_unread.dart';
import '../services/debug_overlay.dart';
import '../services/device_id.dart';
import '../services/last_interaction.dart';
import '../services/muted_calls.dart';
import '../widgets/online_bubbles.dart';
import '../services/revenue_cat.dart';
import '../widgets/message_unlock.dart';
import '../services/rewarded_video.dart';
import '../services/message_lock.dart';
import '../services/message_reactions.dart';
import '../services/friendship_api.dart';
import '../services/guest_invite_api.dart';
import '../services/nav_tab.dart';
import '../services/notif_enable_flow.dart';
import '../services/special_request.dart';
import '../services/notification_client.dart';
import '../services/profile_api.dart';
import '../services/presence_service.dart';
import '../services/supabase_service.dart';
import '../services/thread_cache.dart';
import '../services/token_api.dart';
import '../services/voice_wave.dart';
import '../services/wave_api.dart';
import '../services/web_poll.dart';
import '../theme/swayco_theme.dart';
import '../swayco/realtime_translation_port.dart';
import '../widgets/appear.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/nav_auto_hide.dart';
import '../widgets/profile_avatar.dart';
import '../widgets/report_dialog.dart';
import '../widgets/spoken_language_gate.dart';
import '../widgets/swayco_dialog.dart';
import 'call_screen.dart';
import 'chat_thread_screen.dart';
import 'profile_screen.dart';
import '../services/friendly_error.dart';
import '../widgets/load_failed_view.dart';
import '../services/group_api.dart';
import '../services/official_api.dart';
import '../widgets/chat_list_extras.dart';
import 'group_screens.dart';
import 'official_thread_screen.dart';

/// La police des chiffres et des titres de section : une chasse fixe, pour que
/// les heures d'une ligne à l'autre tombent sur la même colonne et que les
/// libellés se lisent comme des étiquettes, pas comme du texte.
const String _kMono = 'monospace';

/// WhatsApp-style chat home: lists every accepted friend (union of followers
/// + following). Tapping a row opens the direct-message thread; the trailing
/// video icon launches a call directly with that friend.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    this.translation = const NoOpRealtimeTranslation(),
  });

  final RealtimeTranslationPort translation;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  String _myId = '';
  List<RemoteProfile> _friends = const [];

  /// Les personnes dont la conversation est sous cadenas (voir [MessageLock]).
  Set<String> _lockedIds = const {};
  /// Peer ids with an accepted friendship — drives "Supprimer le match".
  Set<String> _matchedIds = const {};
  Map<String, ChatMessage> _latestByConv = const {};

  /// Par conversation, la réaction à un de mes messages arrivée APRÈS le dernier
  /// message : c'est elle que la ligne annonce.
  Map<String, MessageReaction> _reactionByConv = const {};

  /// La dernière activité avec chaque ami (message, appel ou match) : classe les
  /// lignes, mêlées aux groupes et à Swayco.
  Map<String, DateTime> _activityById = const {};

  /// Demandes de message special deja traitees (acceptees ou refusees).
  Set<String> _specialHandled = const {};
  // Raw inbound messages (not yet known-seen at _reload() time) — the read
  // pointer itself is NOT cached here. [_isUnread]/[_unreadCountFor] read
  // it live from [ChatUnread.threadSeenAt] (never the global floor — that
  // would clear a row just for landing on this tab) so a thread opened
  // from ANY path (this list, a push notification, …) clears its row
  // immediately, without needing that path to remember to trigger a reload.
  List<({String conversationId, DateTime createdAt})> _inbound = const [];

  /// Mes groupes (handoff messages_groupes_quiz, A), leurs membres, leur
  /// dernier message et les messages reçus (pour la pastille de non-lus).
  List<ChatGroup> _groups = const [];
  Map<String, RemoteProfile> _groupProfiles = const {};
  Map<String, ChatMessage> _groupLatest = const {};
  List<({String conversationId, DateTime createdAt})> _groupInbound = const [];

  /// Le compte officiel Swayco (B) : ses messages et ce que j'en ai vu.
  List<OfficialPost> _official = const [];
  DateTime? _officialSeen;

  /// La date qui range la ligne « Swayco » dans la liste (comme une conversation).
  DateTime _officialTime = DateTime.now();
  bool _loading = true;
  String? _error;
  /// UI lock while a guest-invite link is being minted (prevents double-tap).
  bool _creatingInvite = false;

  // Recherche — la loupe du header s'étire en champ (220 ms) ; les résultats
  // prennent la place de la liste tant qu'elle est ouverte. (Venue de
  // Découvrir, qui n'a plus de loupe depuis le handoff 3c.)
  bool _searchExpanded = false;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _searchDebounce;
  bool _searching = false;
  List<RemoteProfile> _searchResults = const [];
  /// Mes liens d'amitié, lus à l'ouverture de la recherche : ils disent pour
  /// chaque résultat « Ami », « Envoyée » ou « Ajouter ».
  List<Friendship> _myFriendships = const [];
  /// Bumps on every [_reload] so an older in-flight fetch cannot overwrite
  /// a newer one and yank a row (Alice flashing in, then out).
  int _reloadSeq = 0;
  Timer? _pollTimer;

  /// Le rafraîchi de PRÉSENCE, lui, tourne aussi sur mobile : `last_seen` n'a
  /// pas de canal Realtime, donc sans ce battement la pastille verte reste
  /// celle du chargement initial — quelqu'un qui se connecte après coup
  /// n'apparaissait jamais en ligne.
  Timer? _presenceTimer;
  RealtimeChannel? _friendshipChannel;
  /// True when OS notifications are off (never asked or refused). Drives the
  /// recovery banner at the top of the conversation list — the moment where a
  /// missed-message notification matters most. Dismissible per session.
  bool _notifBlocked = false;
  bool _notifBannerDismissed = false;

  /// Ce qu'il me reste de signes 👋 vers chaque personne, tel que le serveur
  /// le compte. Une personne absente de la carte n'a rien reçu ces 24 h :
  /// tout lui est ouvert. Rechargé à chaque [_reload] pour que les boutons
  /// déjà à sec partent grisés au lieu de se découvrir sous le doigt.
  Map<String, WaveQuota> _waveQuota = const {};

  /// Les signes qu'on m'a faits et que je n'ai pas encore vus, par personne.
  /// La ligne les affiche à la place du dernier message.
  Map<String, DateTime> _wavesToMe = const {};

  /// Envoi en cours — le bouton de CETTE ligne tourne au lieu de réagir deux
  /// fois à un doigt nerveux.
  final Set<String> _waving = <String>{};

  Future<void> _checkNotifStatus() async {
    final blocked = (await NotificationClient.notifStatus()) != 'enabled';
    if (!mounted || blocked == _notifBlocked) return;
    setState(() => _notifBlocked = blocked);
  }

  Future<void> _onEnableNotifs() async {
    await NotifEnableFlow.run(context);
    await _checkNotifStatus();
  }

  @override
  void initState() {
    super.initState();
    Analytics.track('screen_view', props: {'screen': 'chat'});
    WidgetsBinding.instance.addObserver(this);
    // Rebuild when the local "hide my online status" toggle flips
    // so the green dots on every row vanish (or come back)
    // immediately, without waiting for the 7 s poll.
    AppSettings.hideOnlineLocal.addListener(_onHideOnlineChanged);
    NavTab.index.addListener(_onNavTabChanged);
    ActivitySignal.setWatching(NavTab.index.value == NavTab.chat);
    // A thread can be marked read from OUTSIDE this list's own _openThread
    // (a push-notification tap pushes ChatThreadScreen straight from
    // RootShell) — repaint the rows whenever ChatUnread's read pointer
    // moves, instead of relying on every possible entry point remembering
    // to trigger a reload on its way back.
    ChatUnread.revision.addListener(_onUnreadRevisionChanged);
    // Un message arrive pendant que la liste est affichée : on la recharge tout
    // de suite (pastille, aperçu, heure), sans attendre un changement d'onglet.
    ChatUnread.newInbound.addListener(_onNewInbound);
    _reload();
    unawaited(_loadCachedPreview());
    _watchFriendships();
    _checkNotifStatus();
    // Web build doesn't always get realtime push reliably — poll the list
    // silently so new messages / new friends appear without pull-to-refresh.
    _pollTimer = WebPoll.every(
      const Duration(seconds: 7),
      () => _reload(silent: true),
    );
    // Sur le web, le rechargement complet ci-dessus s'en charge déjà.
    if (!kIsWeb) {
      _presenceTimer = AppPoll.every(
        // Plus court : une personne qui se connecte doit apparaître vite dans la
        // rangée « Friends ».
        const Duration(seconds: 15),
        _refreshPresence,
      );
    }
    // NOTE: we deliberately do NOT call ChatUnread.markAllSeen() here.
    // Visiting the list is not reading a thread — the nav badge must keep
    // showing the same unread total as the row pastilles.
  }

  /// Peint un instantané de la dernière liste vue, pendant que [_reload]
  /// (déjà lancé juste avant, dans [initState]) fait le vrai travail en
  /// parallèle. Purement cosmétique : si [_reload] répond en premier (le cas
  /// normal sur un réseau correct), le garde `_friends.isEmpty` ci-dessous
  /// évite d'écraser des données déjà réelles par du périmé.
  ///
  /// Signalé le 2026-11-30 : « j'aimerais que ça soit chargé en arrière-plan,
  /// donc quand j'arrive c'est déjà là » — la vraie requête partait déjà dès
  /// le lancement de l'app (ce n'était pas le bug), mais rien ne s'affichait
  /// avant qu'elle réponde. Ceci comble ce court instant par du réel-mais-
  /// peut-être-périmé plutôt qu'un écran vide.
  Future<void> _loadCachedPreview() async {
    final uid = await DeviceId.getOrCreate();
    if (!mounted || uid.isEmpty || _friends.isNotEmpty) return;
    final cached = await ChatListCache.load(uid);
    if (cached == null || !mounted || _friends.isNotEmpty) return;
    setState(() {
      // Sans mon id, [_conversationIdFor] cherchait `dm--<autre>` : aucune
      // ligne ne trouvait son dernier message, et toute la liste affichait
      // « vous ne vous êtes pas encore parlé » le temps du vrai chargement
      // (signalé par Iasmim, 2026-12-06).
      _myId = uid;
      _friends = cached.friends;
      _latestByConv = cached.latestByConv;
      _loading = false;
    });
  }

  /// A new match must land in this list right away, not on the next resume.
  Future<void> _watchFriendships() async {
    if (!isSupabaseReady) return;
    final id = await DeviceId.getOrCreate();
    if (!mounted || id.isEmpty) return;
    _friendshipChannel = FriendshipApi.subscribeMine(
      userId: id,
      onChange: () => _reload(silent: true),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppSettings.hideOnlineLocal.removeListener(_onHideOnlineChanged);
    NavTab.index.removeListener(_onNavTabChanged);
    ActivitySignal.setWatching(false);
    ChatUnread.revision.removeListener(_onUnreadRevisionChanged);
    ChatUnread.newInbound.removeListener(_onNewInbound);
    _pollTimer?.cancel();
    _presenceTimer?.cancel();
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    final ch = _friendshipChannel;
    if (ch != null) {
      unawaited(Supabase.instance.client.removeChannel(ch));
    }
    super.dispose();
  }

  // ── Recherche ─────────────────────────────────────────────────────────────

  void _openSearch() {
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _searchFocus.requestFocus());
    if (_myId.isNotEmpty) {
      FriendshipApi.fetchMine(_myId).then((mine) {
        if (mounted) setState(() => _myFriendships = mine);
      }).catchError((_) {});
    }
  }

  void _closeSearch() {
    _searchDebounce?.cancel();
    _searchFocus.unfocus();
    setState(() {
      _searchExpanded = false;
      _searchCtrl.clear();
      _searchResults = const [];
      _searching = false;
    });
  }

  void _onSearchChanged(String v) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce =
        Timer(const Duration(milliseconds: 250), () => _runSearch(v));
  }

  Future<void> _runSearch(String value) async {
    final q = value.trim();
    if (q.isEmpty) {
      if (mounted) {
        setState(() {
          _searchResults = const [];
          _searching = false;
        });
      }
      return;
    }
    if (!isSupabaseReady || _myId.isEmpty) return;
    setState(() => _searching = true);
    try {
      final r = await ProfileApi.searchProfiles(query: q, myDeviceId: _myId);
      // Une frappe plus récente a pu partir entre-temps : on n'affiche que
      // la réponse à ce qui est ÉCRIT maintenant.
      if (mounted && _searchCtrl.text.trim() == q) {
        setState(() => _searchResults = r);
      }
    } catch (_) {
      if (mounted) setState(() => _searchResults = const []);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _openSearchResult(RemoteProfile peer) async {
    _searchFocus.unfocus();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => ProfileScreen(userId: peer.id)),
    );
  }

  Future<void> _addFromSearch(RemoteProfile peer) async {
    HapticFeedback.lightImpact();
    final res = await FriendshipApi.like(
        meId: _myId, peerId: peer.id, kind: 'friend');
    Analytics.track(
      'friend_request_sent',
      props: {'source': 'search', 'kind': res.matched ? 'match' : 'like'},
    );
    final f = res.friendship;
    if (!mounted || f == null) return;
    if (!res.matched) unawaited(NotifEnableFlow.askAfterFirstLike(context));
    setState(() => _myFriendships = [..._myFriendships, f]);
    if (res.matched) unawaited(_reload());
  }

  void _onHideOnlineChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onUnreadRevisionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onNewInbound() {
    if (!mounted) return;
    _reload(silent: true);
  }

  void _onNavTabChanged() {
    if (!mounted) return;
    // Le signal d'activité n'est écouté que page Messages sous les yeux.
    ActivitySignal.setWatching(NavTab.index.value == NavTab.chat);
    if (NavTab.index.value == NavTab.chat) {
      // This screen lives in an IndexedStack, so it is built once at launch.
      // Without this, a match made while the user was on Discover only shows
      // up after an app resume (the poll below is web-only).
      _reload(silent: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reload();
      // Re-check after the user may have toggled notifications in Settings.
      _checkNotifStatus();
    }
  }

  Future<void> _reload({bool silent = false}) async {
    if (!mounted) return;
    final seq = ++_reloadSeq;
    // After the first paint, keep the current rows on screen. Swapping in
    // the skeleton made the 4th conversation (already opened) vanish, then
    // FadeSlideIn replayed it as if it were new.
    if (!silent && _friends.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final id = await DeviceId.getOrCreate();
      if (!isSupabaseReady) {
        if (!mounted || seq != _reloadSeq) return;
        setState(() {
          _myId = id;
          _friends = const [];
          _activityById = const {};
          _matchedIds = const {};
          _reactionByConv = const {};
          _loading = false;
        });
        return;
      }
      // Le cadenas, les demandes spéciales, les groupes et le compte officiel
      // partent ICI, avec le reste. Ils étaient lus après la vague ci-dessous,
      // l'un derrière l'autre (jusqu'à cinq allers-retours de plus bout à
      // bout) alors qu'aucun n'a besoin de son résultat : la vraie liste —
      // pastilles, cadenas, groupes — arrivait d'autant plus tard. Chacun
      // rattrape ses propres échecs, comme avant.
      final lockF = _loadLock(id);
      final specialF = SpecialRequest.handled(id);
      final sideF = _loadGroupsAndOfficial(id);
      // Fire every independent request in parallel — previously each
      // await sat in front of the next, so the list staggered in over
      // 6-7× the latency of one request. Future.wait collapses them
      // into a single round-trip from the user's point of view.
      final results = await Future.wait([
        FriendshipApi.fetchMatchesNewestFirst(id),
        // Latest message per conversation involving me — used for the
        // "WhatsApp-style" last-message preview and the sort order.
        ChatApi.fetchLatestPerConversation(id),
        // Conversations the user deleted from their list (local
        // "delete for me"). A row stays hidden until a message newer
        // than the clear timestamp arrives.
        ChatUnread.clearedConversations(),
        // Either side of a block hides the row in both directions. Les ids
        // seulement : le profil entier de chaque personne bloquée était lu
        // (un aller-retour de plus) pour n'en garder que l'id.
        BlockApi.fetchMyBlockedIds(id),
        BlockApi.fetchMyBlockerIds(),
        // Recent inbound messages — counted per conversation for the badge.
        ChatApi.fetchInboundForUnread(id),
        // Les appels ne laissent pas de message : sans ce registre, appeler
        // quelqu'un ne remonte pas sa ligne.
        LastInteraction.load(),
        // Les réactions à mes messages : elles remontent la ligne.
        MessageReactions.fetchLatestOnMine(id),
      ]);
      final matchRows =
          results[0] as List<({RemoteProfile profile, DateTime? matchedAt})>;
      final matches = [for (final m in matchRows) m.profile];
      final matchedAtById = {
        for (final m in matchRows)
          if (m.matchedAt != null) m.profile.id: m.matchedAt!,
      };
      final window =
          results[1] as ({Map<String, ChatMessage> latest, bool complete});
      final latest = window.latest;
      final cleared = results[2] as Map<String, DateTime>;
      final blockedByMe = results[3] as Set<String>;
      final blockedMe = results[4] as Set<String>;
      final inbound =
          results[5] as List<({String conversationId, DateTime createdAt})>;
      final touched = results[6] as Map<String, DateTime>;
      final reacted = results[7] as Map<String, MessageReaction>;

      final byId = <String, RemoteProfile>{};
      for (final p in matches) {
        byId[p.id] = p;
      }
      // Keep conversations alive after a match ends: the messages outlive the
      // friendship row, so any peer we have a thread with — even a now-
      // stranger — still earns a row here. Pull the profiles matches missed.
      final convPeerIds = <String>{};
      for (final msg in latest.values) {
        final peer = msg.senderId == id ? msg.recipientId : msg.senderId;
        if (peer.isEmpty || peer == id || byId.containsKey(peer)) continue;
        convPeerIds.add(peer);
      }
      if (convPeerIds.isNotEmpty) {
        for (final p in await ProfileApi.fetchByIds(convPeerIds.toList())) {
          byId[p.id] = p;
        }
      }
      final hiddenPeers = {...blockedByMe, ...blockedMe};
      byId.removeWhere((k, _) => hiddenPeers.contains(k));

      String convIdFor(String otherId) {
        final ids = [id, otherId]..sort();
        return 'dm-${ids[0]}-${ids[1]}';
      }

      // Gros compte : les fils dont le dernier message est plus vieux que les
      // 1000 plus récents n'y sont pas. Sans ce rattrapage, la liste disait
      // « vous ne vous êtes pas encore parlé » à des gens à qui on a écrit.
      if (!window.complete) {
        latest.addAll(await ChatApi.fetchLatestFor([
          for (final peer in byId.keys)
            if (!latest.containsKey(convIdFor(peer))) convIdFor(peer),
        ]));
      }

      bool isVisible(RemoteProfile p) {
        final clearedAt = cleared[convIdFor(p.id)];
        if (clearedAt == null) return true;
        // A match made AFTER the row was cleared is a fresh relationship
        // (typically unmatch → re-match): the conversation comes back even
        // though nobody has written yet.
        final matchedAt = matchedAtById[p.id];
        if (matchedAt != null && matchedAt.isAfter(clearedAt)) return true;
        // Otherwise it re-surfaces once a newer message lands.
        final lm = latest[convIdFor(p.id)];
        return lm != null && lm.createdAt.isAfter(clearedAt);
      }

      final visible = byId.values.where(isVisible).toSet();
      // A racy second fetch can miss a peer the list already showed (limit
      // window, fetchByIds hiccup). Keep the row the user already saw unless
      // they blocked it or deleted it.
      for (final p in _friends) {
        if (hiddenPeers.contains(p.id)) continue;
        if (visible.any((v) => v.id == p.id)) continue;
        if (isVisible(p)) visible.add(p);
      }
      // Tout le monde a sa ligne : un match sans message compris. Les rangées
      // muettes descendent sous les conversations, du match le plus récent au
      // plus ancien.
      // La date qui classe une ligne : le dernier message, ou le dernier appel
      // si celui-ci est plus récent. Appeler quelqu'un le fait donc remonter en
      // tête, comme lui écrire.
      // La date du MATCH compte aussi : un nouvel ami apparaît en haut, même
      // sans message, puis descend naturellement si personne n'écrit.
      final reactions = <String, MessageReaction>{};
      for (final convId in reacted.keys) {
        final shown = reactionForRow(
          reacted[convId],
          lastMessageAt: latest[convId]?.createdAt,
          clearedAt: cleared[convId],
        );
        if (shown != null) reactions[convId] = shown;
      }

      DateTime? lastTouch(String peerId) {
        DateTime? best;
        for (final t in [
          latest[convIdFor(peerId)]?.createdAt,
          reactions[convIdFor(peerId)]?.createdAt,
          touched[peerId],
          matchedAtById[peerId],
        ]) {
          if (t != null && (best == null || t.isAfter(best))) best = t;
        }
        return best;
      }

      final friends = visible.toList()
        ..sort((a, b) {
          final la = lastTouch(a.id);
          final lb = lastTouch(b.id);
          if (la == null && lb == null) {
            final ma = matchedAtById[a.id];
            final mb = matchedAtById[b.id];
            if (ma != null && mb != null) return mb.compareTo(ma);
            if (ma != null) return -1;
            if (mb != null) return 1;
            return a.displayName
                .toLowerCase()
                .compareTo(b.displayName.toLowerCase());
          }
          if (la == null) return 1; // peers without messages sink to the bottom
          if (lb == null) return -1;
          return lb.compareTo(la); // most recent first
        });
      // Le cadenas : elles m'ont écrit, on n'est pas amis, je n'ai rien écrit.
      var lockedIds = <String>{};
      try {
        // Lu plus haut, en même temps que la liste ([_loadLock]).
        final read = await lockF;
        final friendIds = read?.friendIds;
        if (read != null && friendIds != null) {
          final lock = read.lock;
          final matched = {...friendIds, for (final p in matches) p.id};
          final candidates = <String, String>{
            for (final p in friends)
              if (!matched.contains(p.id) &&
                  !lock.unlocked.contains(p.id) &&
                  latest[convIdFor(p.id)]?.senderId == p.id)
                convIdFor(p.id): p.id,
          };
          final wrote = await ChatApi.conversationsWrittenBy(
              id, candidates.keys.toList());
          lockedIds = {
            for (final e in candidates.entries)
              if (!wrote.contains(e.key)) e.value,
          };
          if (lockedIds.isNotEmpty) unawaited(RewardedVideo.preload());
        }
      } catch (e) {
        debugPrint('chat list: lock failed: $e');
      }
      final specialHandled = await specialF;
      // Groupes et compte officiel : lus plus haut, en même temps que la liste
      // ([_loadGroupsAndOfficial]).
      final side = await sideF;
      final groups = side.groups;
      final groupLatest = side.latest;
      final groupInbound = side.inbound;
      final groupProfiles = side.profiles;
      final official = side.official;
      final officialSeen = side.seen;
      // Jamais ouverte : en tête, comme une conversation qui vient d'arriver.
      final officialTime = officialSeen == null
          ? DateTime.now()
          : await OfficialApi.rowTime(official);
      if (!mounted || seq != _reloadSeq) return;
      setState(() {
        _officialTime = officialTime;
        _groups = groups;
        _groupLatest = groupLatest;
        _groupInbound = groupInbound;
        _groupProfiles = groupProfiles;
        _official = official;
        _officialSeen = officialSeen;
        ChatUnread.setOfficialUnread(OfficialApi.unread(official, officialSeen));
        // Un groupe créé, rejoint, quitté ou mis en silence : le flux des
        // groupes suit.
        unawaited(ChatUnread.watchGroups(
          {for (final g in groups) g.conversationId: g.name},
          muted: {
            for (final g in groups)
              if (g.memberOf(id)?.muted ?? false) g.conversationId,
          },
        ));
        _specialHandled = specialHandled;
        _myId = id;
        _friends = friends;
        _lockedIds = lockedIds;
        _activityById = {
          for (final p in friends)
            if (lastTouch(p.id) != null) p.id: lastTouch(p.id)!,
        };
        _matchedIds = {for (final p in matches) p.id};
        _latestByConv = latest;
        _reactionByConv = reactions;
        _inbound = inbound;
        _loading = false;
        // Une lecture réussie efface l'échec d'avant (il ne l'était jamais :
        // la page restait sur son erreur alors que les relectures suivantes
        // réussissaient).
        _error = null;
      });
      // Instantané pour le prochain lancement à froid (voir [_loadCachedPreview]
      // dans initState) : purement visuel, jamais la source de vérité — ce
      // _reload() reste inchangé, il tourne et remplace ce cache à chaque fois.
      unawaited(ChatListCache.save(id, friends, latest));
      unawaited(_prewarmThreads(id, friends, lockedIds, latest));
      // Les signes 👋 arrivent APRÈS la liste, exprès : ce sont deux requêtes
      // de plus, et une liste qui attend après elles s'afficherait plus tard
      // pour tout le monde, y compris ceux à qui personne n'a fait signe.
      unawaited(_reloadWaves());
    } catch (e) {
      if (!mounted || seq != _reloadSeq) return;
      debugPrint('chat list: reload failed: $e');
      setState(() {
        // L'échec d'une relecture en ARRIÈRE-PLAN ne remplace pas ce qui est
        // affiché (la liste, ou « pas encore d'amis ») par un écran d'erreur :
        // seul un chargement demandé qui ne ramène rien le montre.
        if (!silent && _friends.isEmpty && _groups.isEmpty) {
          _error = friendlyError(e);
        }
        _loading = false;
      });
    }
  }

  /// Le cadenas des messages : ce que j'ai le droit de lire, et mes amis (lus
  /// avec une lecture qui sait dire l'échec — une liste d'amis ratée se lirait
  /// « aucun ami », et tout se verrouillerait). Null si la lecture échoue : on
  /// ne verrouille alors rien.
  Future<({MessageLock lock, Set<String>? friendIds})?> _loadLock(
    String id,
  ) async {
    try {
      final lock = await MessageLock.load(id);
      final friendIds =
          lock.opensAll ? null : await FriendshipApi.fetchMatchIds(id);
      return (lock: lock, friendIds: friendIds);
    } catch (e) {
      debugPrint('chat list: lock failed: $e');
      return null;
    }
  }

  /// Groupes et compte officiel, isolés du reste : une table pas encore migrée
  /// ne doit jamais vider la liste des amis. Les lectures qui ne dépendent pas
  /// de la liste des groupes partent en même temps qu'elle.
  Future<
      ({
        List<ChatGroup> groups,
        Map<String, ChatMessage> latest,
        List<({String conversationId, DateTime createdAt})> inbound,
        Map<String, RemoteProfile> profiles,
        List<OfficialPost> official,
        DateTime? seen,
      })> _loadGroupsAndOfficial(String id) async {
    var groups = const <ChatGroup>[];
    var latest = const <String, ChatMessage>{};
    var inbound = const <({String conversationId, DateTime createdAt})>[];
    var profiles = const <String, RemoteProfile>{};
    var official = const <OfficialPost>[];
    DateTime? seen;
    final groupsF = GroupApi.fetchMine(id);
    try {
      final extras = await Future.wait<Object?>([
        groupsF,
        groupsF.then(GroupApi.fetchLatest),
        groupsF.then((g) => GroupApi.fetchInbound(id, g)),
        groupsF.then((g) => ProfileApi.fetchByIds({
              for (final group in g)
                for (final m in group.members) m.userId,
            }.toList())),
        OfficialApi.fetch(),
        OfficialApi.seenAt(),
      ]);
      groups = extras[0] as List<ChatGroup>;
      latest = extras[1] as Map<String, ChatMessage>;
      inbound =
          extras[2] as List<({String conversationId, DateTime createdAt})>;
      profiles = {
        for (final p in extras[3] as List<RemoteProfile>) p.id: p,
      };
      official = extras[4] as List<OfficialPost>;
      seen = extras[5] as DateTime?;
    } catch (e) {
      debugPrint('chat list: groups/official load failed: $e');
      // Une lecture annexe a échoué : les groupes eux-mêmes, s'ils ont été lus,
      // restent dans la liste (comme avant).
      try {
        groups = await groupsF;
      } catch (_) {}
    }
    // Lecture locale, sans réseau : sans elle un échec ci-dessus ferait
    // repasser le guide pour « jamais ouvert ».
    seen ??= await OfficialApi.seenAt();
    return (
      groups: groups,
      latest: latest,
      inbound: inbound,
      profiles: profiles,
      official: official,
      seen: seen,
    );
  }

  /// Recharge UNIQUEMENT les profils affichés, pour que leur présence soit à
  /// jour. Bien plus léger que [_reload] (une requête au lieu de sept) et
  /// suffisant : seuls `last_seen` et le drapeau «masquer mon statut» bougent
  /// entre deux ouvertures de la page.
  Future<void> _refreshPresence() async {
    if (!mounted || !isSupabaseReady) return;
    // Cet écran vit dans un IndexedStack : il est construit dès le lancement,
    // même si l'utilisateur est sur Discover. Inutile d'interroger le réseau
    // pour des pastilles que personne ne regarde.
    if (NavTab.index.value != NavTab.chat) return;
    final ids = [for (final p in _friends) p.id];
    if (ids.isEmpty) return;
    try {
      final fresh = await ProfileApi.fetchByIds(ids);
      if (!mounted || fresh.isEmpty) return;
      final byId = {for (final p in fresh) p.id: p};
      // Ce que la LECTURE voit réellement, prénom par prénom : l'âge du
      // dernier signe de vie, et le verdict de la règle. C'est la seule chose
      // qui manquait pour trancher — on savait que l'écriture partait (la
      // fonction serveur compte bien les profils frais), sans jamais voir ce
      // qui arrivait de l'autre côté.
      DebugOverlay.log(
        'presence: ${[
          for (final p in fresh)
            '${p.displayName.isEmpty ? p.id.substring(0, 4) : p.displayName}'
                '=${p.lastSeen == null ? "jamais" : "${DateTime.now().difference(p.lastSeen!).inSeconds}s"}'
                '${p.hideOnlineStatus ? "/masqué" : ""}'
                '${isPeerOnline(p) ? "/EN LIGNE" : ""}',
        ].join(' ')}'
        '${AppSettings.hideOnlineLocal.value ? "  [je me masque → tout éteint]" : ""}',
      );
      setState(() {
        _friends = [for (final p in _friends) byId[p.id] ?? p];
      });
    } catch (e) {
      // La présence est un confort : un échec réseau ne doit rien casser.
      DebugOverlay.log('presence: lecture échouée $e');
    }
  }

  /// Conversations with at least one unread inbound message — the number in
  /// the "Messages" badge.
  int get _unreadConversations =>
      _friends.where(_isUnread).length;

  String _conversationIdFor(String otherId) {
    final ids = [_myId, otherId]..sort();
    return 'dm-${ids[0]}-${ids[1]}';
  }

  /// Combien de fils sont préparés d'avance : ceux du haut de la liste, les
  /// plus susceptibles d'être ouverts.
  static const int _kPrewarm = 4;

  /// Les fils déjà préparés pendant cette session (une seule fois chacun).
  static final Set<String> _prewarmed = {};

  /// Prépare les [_kPrewarm] conversations les plus récentes : la fin de
  /// chacune (30 messages, quelques Ko) est lue et gardée dans [ThreadCache],
  /// pour qu'un premier toucher ouvre un fil déjà rempli au lieu d'un fil vide.
  ///
  /// Volontairement retenu :
  ///  * seulement quand la page Messages est sous les yeux (cet écran vit dans
  ///    un IndexedStack : il charge au lancement même si l'on est sur Discover) ;
  ///  * seulement les fils que rien ne garde déjà, une fois par session ;
  ///  * jamais un fil sous cadenas — son contenu n'a pas à être sur l'appareil
  ///    avant d'être ouvert.
  /// Purement un confort : tout échec est silencieux, et le fil relit de toute
  /// façon ses messages en s'ouvrant.
  Future<void> _prewarmThreads(
    String myId,
    List<RemoteProfile> friends,
    Set<String> lockedIds,
    Map<String, ChatMessage> latest,
  ) async {
    if (myId.isEmpty || !isSupabaseReady) return;
    if (NavTab.index.value != NavTab.chat) return;
    var seen = 0;
    for (final p in friends) {
      if (seen >= _kPrewarm) break;
      if (lockedIds.contains(p.id)) continue;
      final ids = [myId, p.id]..sort();
      final conv = 'dm-${ids[0]}-${ids[1]}';
      // Personne n'a encore écrit : rien à préparer.
      if (latest[conv] == null) continue;
      seen++;
      if (!_prewarmed.add(conv)) continue;
      try {
        if (await ThreadCache.load(myId, conv) != null) continue;
        final rows = await ChatApi.fetchMessages(conv, limit: 30);
        // Le fil a pu être ouvert entre-temps : sa propre lecture fait foi.
        if (rows.isNotEmpty && ThreadCache.peek(myId, conv) == null) {
          await ThreadCache.save(myId, conv, rows);
        }
      } catch (_) {
        // Sera relu à l'ouverture du fil, comme avant.
        _prewarmed.remove(conv);
      }
    }
  }

  /// Les deux moitiés du 👋 : ce qu'il me reste à donner, et ce qu'on m'a
  /// donné. Silencieux — un plafond qu'on n'a pas pu lire laisse simplement
  /// les boutons actifs, et le serveur tranchera au moment du clic.
  Future<void> _reloadWaves() async {
    if (!isSupabaseReady) return;
    final quota = await WaveApi.quotas();
    final inbound = await WaveApi.unseenInbound();
    if (!mounted) return;
    setState(() {
      _waveQuota = quota;
      _wavesToMe = inbound;
    });
  }

  /// Faire signe à [peer]. Le plafond est compté par le serveur ; ici on ne
  /// fait qu'afficher ce qu'il répond et éteindre le bouton quand il n'y a
  /// plus de signe à donner.
  Future<void> _wave(RemoteProfile peer) async {
    if (_waving.contains(peer.id)) return;
    setState(() => _waving.add(peer.id));
    final me = await ProfileApi.fetchById(_myId);
    final res = await WaveApi.send(
      peerId: peer.id,
      peerLang: peer.language,
      myName: me?.displayName ?? '',
    );
    if (!mounted) return;
    final name = peer.displayName.isNotEmpty
        ? peer.displayName
        : AppStrings.t('call_locked_peer_fallback');
    setState(() {
      _waving.remove(peer.id);
      // Ce que le serveur vient de dire fait autorité sur ce qu'on croyait.
      _waveQuota = {
        ..._waveQuota,
        peer.id: WaveQuota(
          remainingStreak: res.remainingStreak,
          remainingDaily: res.remainingDaily,
        ),
      };
    });
    final key = res.messageKey;
    if (res.ok) {
      _showTopToast(AppStrings.t('wave_sent', args: {'name': name}));
      Analytics.track('wave_sent', props: {'source': 'messages'});
    } else if (key != null) {
      _showTopToast(AppStrings.t(key, args: {'name': name}));
    }
  }

  // ── Groupes, compte officiel, invitation ──────────────────────────────────

  /// Le « + » jaune : « Nouveau groupe », puis on ouvre le groupe créé.
  Future<void> _openNewGroup() async {
    HapticFeedback.lightImpact();
    final gid = await showNewGroupSheet(context, friends: [
      for (final p in _friends)
        if (!_isLocked(p)) p,
    ]);
    if (gid == null || gid.isEmpty || !mounted) return;
    if (!mounted) return;
    // On relit le groupe qu'on vient de créer (la liste, elle, n'est pas encore
    // à jour) : sans lui, la page s'ouvrait comme un chat à une personne.
    final fresh = await GroupApi.fetchOne(_myId, gid);
    if (!mounted) return;
    await _openGroup(gid, group: fresh);
    unawaited(_reload(silent: true));
  }

  Future<void> _openGroup(String groupId, {ChatGroup? group}) async {
    ChatGroup? g = group;
    for (final x in _groups) {
      if (g == null && x.id == groupId) g = x;
    }
    g ??= await GroupApi.fetchOne(_myId, groupId);
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      chatThreadRoute(
        // La même page qu'un chat (GIF, photos, vocaux, traduction…), en mode
        // groupe : ni appel, ni ville, ni quiz.
        builder: (_) => ChatThreadScreen(
          conversationId: '$kGroupConvPrefix$groupId',
          title: g?.name ?? '',
          peerDeviceId: '',
          group: g,
          translation: widget.translation,
        ),
      ),
    );
    if (mounted) _reload(silent: true);
    _showLeftBanner();
  }

  /// 3c — après avoir quitté un groupe : la pastille « Tu as quitté {nom} »
  /// en bas de la liste, qui s'efface seule au bout de ~3 s.
  void _showLeftBanner() {
    final name = GroupApi.justLeftName;
    GroupApi.justLeftName = '';
    if (name.isEmpty || !mounted) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => Positioned(
        left: 16,
        right: 16,
        bottom: 40 + MediaQuery.paddingOf(ctx).bottom,
        child: Material(
          color: Colors.transparent,
          child: Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1C),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded,
                    size: 22, color: Color(0xFFF4FF1F)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    AppStrings.t('group_left_toast', args: {'name': name}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    overlay.insert(entry);
    Timer(const Duration(seconds: 3), () {
      if (entry.mounted) entry.remove();
    });
  }

  Future<void> _openOfficial() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => OfficialThreadScreen(initial: _official),
      ),
    );
    if (!mounted) return;
    setState(() => _officialSeen = DateTime.now());
  }

  /// « Invite tes amis » : la feuille de partage du téléphone, avec le lien.
  Future<void> _shareInvite() async {
    Analytics.track('invite_friends_share', props: {'source': 'messages'});
    final box = context.findRenderObject() as RenderBox?;
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: AppStrings.t(
            'invite_friends_share_text',
            args: {'link': 'https://www.swayco.fr'},
          ),
          sharePositionOrigin: box != null
              ? box.localToGlobal(Offset.zero) & box.size
              : null,
        ),
      );
    } catch (_) {}
  }

  /// La date qui classe un groupe : son dernier message, sinon sa création.
  DateTime _groupTime(ChatGroup g) =>
      _groupLatest[g.conversationId]?.createdAt ?? g.createdAt;

  int _groupUnread(ChatGroup g) {
    final seen = ChatUnread.threadSeenAt(g.conversationId);
    var n = 0;
    for (final m in _groupInbound) {
      if (m.conversationId != g.conversationId) continue;
      if (seen == null || m.createdAt.isAfter(seen)) n++;
    }
    return n;
  }

  /// Les rangées de conversations : amis, groupes et la ligne « Swayco » mêlés,
  /// du plus récent au plus ancien. Un ami sans aucune date reste en bas.
  List<({RemoteProfile? peer, ChatGroup? group, bool official})> _listEntries() {
    final dms = _friends.where((p) => !_isSpecialPending(p)).toList();
    // Groupes et Swayco : classés par leur date, comme les conversations.
    final extras = <({ChatGroup? group, bool official, DateTime t})>[
      for (final g in _groups) (group: g, official: false, t: _groupTime(g)),
      (group: null, official: true, t: _officialTime),
    ]..sort((a, b) => b.t.compareTo(a.t));
    final out = <({RemoteProfile? peer, ChatGroup? group, bool official})>[];
    var gi = 0;
    for (final p in dms) {
      final t = _activityById[p.id];
      while (gi < extras.length && (t == null || extras[gi].t.isAfter(t))) {
        out.add((peer: null, group: extras[gi].group, official: extras[gi].official));
        gi++;
      }
      out.add((peer: p, group: null, official: false));
    }
    while (gi < extras.length) {
      out.add((peer: null, group: extras[gi].group, official: extras[gi].official));
      gi++;
    }
    return out;
  }
  Future<void> _openThread(RemoteProfile peer) async {
    final convId = _conversationIdFor(peer.id);
    final title = peer.displayName.isNotEmpty
        ? peer.displayName
        : (peer.handle.isNotEmpty ? '@${peer.handle}' : 'Ami');
    // La photo de l'en-tête, préparée à sa taille pendant que la page glisse :
    // elle est là quand l'en-tête apparaît, au lieu d'arriver après lui.
    ProfileAvatar.precache(
      context,
      url: peer.avatarUrl.trim().isNotEmpty
          ? peer.avatarUrl
          : peer.fallbackPhotoUrl,
      size: 44,
      popular: peer.isPro || peer.isPlus,
    );
    await Navigator.of(context).push<void>(
      chatThreadRoute(
        builder: (_) => ChatThreadScreen(
          conversationId: convId,
          title: title,
          peerDeviceId: peer.id,
          // Le profil que la ligne affiche déjà : l'en-tête s'ouvre avec.
          peer: peer,
          translation: widget.translation,
        ),
      ),
    );
    // Ouvrir le fil, c'est avoir vu le signe — et ça rouvre du même coup le
    // compteur d'affilée de la personne qui l'a fait.
    if (_wavesToMe.containsKey(peer.id)) {
      unawaited(WaveApi.markSeen(peer.id));
      if (mounted) {
        setState(() => _wavesToMe = {..._wavesToMe}..remove(peer.id));
      }
    }
    _reload(silent: true);
  }

  /// Appel depuis le menu d'une bulle (même chemin que le bouton du fil).
  void _callPeer(RemoteProfile peer) {
    CallLauncher.startCall(
      context,
      peerDeviceId: peer.id,
      translation: widget.translation,
      startWithCamera: true,
      onWriteInstead: () => unawaited(_openThread(peer)),
    );
  }

  /// « Bloquer ou signaler » : le choix, puis les écrans existants.
  Future<void> _blockOrReport(RemoteProfile peer) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: SC.menu,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.block, color: Color(0xFFE53935)),
              title: Text(AppStrings.t('block'),
                  style: TextStyle(color: SC.textPrimary)),
              onTap: () => Navigator.of(ctx).pop('block'),
            ),
            ListTile(
              leading: Icon(Icons.flag_outlined, color: SC.textPrimary),
              title: Text(AppStrings.t('report'),
                  style: TextStyle(color: SC.textPrimary)),
              onTap: () => Navigator.of(ctx).pop('report'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || pick == null) return;
    if (pick == 'block') await _blockPeer(peer);
    if (pick == 'report') await _reportPeer(peer);
  }

  void _viewProfile(RemoteProfile peer) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProfileScreen(userId: peer.id),
      ),
    );
  }

  /// Delete a conversation from the chat list — local "delete for me".
  /// The peer's copy is untouched; the row reappears here if they send a
  /// new message later.
  Future<void> _deleteConversation(RemoteProfile peer) async {
    final ok = await showSwaycoConfirm(
      context: context,
      title: AppStrings.t('delete_conversation'),
      body: AppStrings.t('delete_conversation_body'),
      confirmLabel: AppStrings.t('delete'),
    );
    if (ok != true) return;
    await ChatUnread.markConversationCleared(_conversationIdFor(peer.id));
    await _reload();
  }

  Future<void> _reportPeer(RemoteProfile peer) async {
    if (_myId.isEmpty) return;
    await showReportDialog(
      context,
      reporterId: _myId,
      reportedId: peer.id,
      peerName: peer.displayName.isEmpty
          ? AppStrings.t('incoming_someone')
          : peer.displayName,
    );
  }

  /// Drop the accepted match (not a block) and hide the conversation locally.
  Future<void> _unmatchPeer(RemoteProfile peer) async {
    final name = peer.displayName.isEmpty
        ? AppStrings.t('incoming_someone')
        : peer.displayName;
    final ok = await showSwaycoConfirm(
      context: context,
      title: AppStrings.t('unmatch_q', args: {'name': name}),
      body: AppStrings.t('unmatch_body', args: {'name': name}),
      confirmLabel: AppStrings.t('unmatch'),
    );
    if (ok != true || _myId.isEmpty) return;
    try {
      await FriendshipApi.unmatchWith(meId: _myId, peerId: peer.id);
      await ChatUnread.markConversationCleared(_conversationIdFor(peer.id));
      if (!mounted) return;
      _showTopToast('$name · ${AppStrings.t('unmatch')}');
      await _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyError(e)),
      ));
    }
  }

  Future<void> _blockPeer(RemoteProfile peer) async {
    final ok = await showSwaycoConfirm(
      context: context,
      title: AppStrings.t('block_peer_q', args: {'name': peer.displayName}),
      body: AppStrings.t('block_peer_body'),
      confirmLabel: AppStrings.t('block'),
    );
    if (ok != true || _myId.isEmpty) return;
    try {
      await BlockApi.block(blockerId: _myId, blockedId: peer.id);
      if (!mounted) return;
      // Cyan top toast as a compact confirmation (reuse the block label).
      _showTopToast('${peer.displayName} · ${AppStrings.t('block')}');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyError(e)),
      ));
    }
  }

  /// Cyan pill notification at the TOP of the screen that auto-dismisses —
  /// used for the block confirmation instead of the default white bottom
  /// snackbar.
  void _showTopToast(String message) {
    final overlay = Overlay.of(context);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _TopToast(
        message: message,
        onDismissed: () {
          if (entry.mounted) entry.remove();
        },
      ),
    );
    overlay.insert(entry);
  }

  /// La barre du bas se range pendant que la liste défile, et revient 0,9 s
  /// après l'arrêt (NavAutoHide enveloppe tout l'écran : les notifications de
  /// défilement de la liste y remontent).
  @override
  Widget build(BuildContext context) =>
      NavAutoHide(tab: NavTab.chat, child: _buildScaffold(context));

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      // Classic flat black, matching the conversation thread — no blue mesh.
      backgroundColor: SC.tabBg,
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            // Fixed "Messages" band at the top; the conversation list scrolls
            // underneath it (the band stays pinned, it doesn't scroll away).
            child: Column(
              children: [
                _titleBar,
                // Le liseré qui ferme le header : pleine largeur, bord à bord.
                Divider(
                  height: 1,
                  thickness: 1,
                  color: SC.stroke.withValues(alpha: 0.10),
                ),
                Expanded(
                  // Loupe ouverte mais rien de tapé : la liste reste là.
                  // Les résultats ne la remplacent qu'à la première lettre.
                  child: _searchExpanded && _searchCtrl.text.trim().isNotEmpty
                      ? _buildSearchResults()
                      : _buildBody(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Amis joignables tout de suite — le compteur de la pastille verte.

  /// The band pinned at the top of the page — the swaycø wordmark on the left,
  /// and on the right the count of friends who are online right now. Le seul
  /// chiffre de la page qui ne parle pas du passé : tout le reste dit ce qui
  /// s'est dit, celui-là dit qui est là.
  Widget get _titleBar => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 16, 8),
        child: SizedBox(
          height: 40,
          child: _searchExpanded ? _searchField : _titleRow,
        ),
      );

  /// La loupe ouverte : même pastille, étirée sur toute la bande (220 ms).
  Widget get _searchField => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        builder: (context, t, child) => Align(
          alignment: Alignment.centerRight,
          child: FractionallySizedBox(
            widthFactor: 0.12 + 0.88 * t,
            child: child,
          ),
        ),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: SC.fill.withValues(alpha: 0.10), boxShadow: SC.lift,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: SC.stroke.withValues(alpha: 0.18)),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, color: SC.textPrimary, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  onChanged: _onSearchChanged,
                  textInputAction: TextInputAction.search,
                  cursorColor: SC.accentFg,
                  style: TextStyle(color: SC.textPrimary, fontSize: 15),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: AppStrings.t('search_friend_hint'),
                    hintStyle:
                        TextStyle(color: SC.fgA(0.54), fontSize: 15),
                    // La pastille dessine déjà la surface : sans ça le thème
                    // peint son fond et son anneau cyan DANS la pastille.
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              PadTap(
                behavior: HitTestBehavior.opaque,
                onTap: _closeSearch,
                child: Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(
                    Icons.close_rounded,
                    color: SC.fgA(0.7),
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
        ),
      );

  Widget get _titleRow => Row(
          children: [
            // Le titre de la page, plus le logo (maquette Messages). Expanded
            // (et plus de Spacer) : il prend TOUTE la place libre, ce qui
            // pousse la pastille et la loupe au bord droit. Un Flexible +
            // un Spacer se partageaient cette place et la loupe finissait
            // au milieu.
            Expanded(
              child: Text(
                AppStrings.t('messages_title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                // Même police que le titre de Likes (Bricolage Grotesque,
                // 30 / 800) : les deux onglets se répondent.
                style: SCText.h1,
              ),
            ),
            // Plus de pastille « N en ligne » ici : les amis en ligne se voient à
            // leur bulle (anneau jaune, en tête de la rangée).
            const SizedBox(width: 6),
            // Le « + » jaune : nouveau groupe (à droite de la loupe).
            // La loupe — venue de Découvrir. Elle s'étire en champ au tap.
            Semantics(
              button: true,
              label: AppStrings.t('search_friend_hint'),
              child: PadTap(
                behavior: HitTestBehavior.opaque,
                onTap: _openSearch,
                // Cerclée : un rond du même gris que la pastille « en ligne »,
                // avec un liseré, pour qu'on la voie comme un bouton.
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: SC.menu,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: SC.stroke.withValues(alpha: 0.18),
                      width: 1.2,
                    ),
                  ),
                  child: Icon(
                    Icons.search_rounded,
                    color: SC.textPrimary,
                    size: 22,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            NewGroupButton(onTap: _openNewGroup),
          ],
        );

  /// Mint a guest-invite link, open the share sheet, then drop the host into
  /// the call's waiting room. Whoever opens the link joins with no account;
  /// the host (the caller) is the one billed for the call. Restored from
  /// 5c13f6c for the "Appelle n'importe qui" banner.
  ///
  /// Actuellement sans appelant : la bannière qui l'ouvrait n'est plus
  /// affichée. Gardé volontairement — c'est une fonctionnalité en sommeil, pas
  /// du code mort : le flux d'invitation d'invité (`/invite/create`, les salons
  /// `guest-*` et leur signature HMAC) est complet et toujours en service côté
  /// backend. Rebrancher la bannière suffit à la réactiver.
  // ignore: unused_element
  Future<void> _shareCallInvite() async {
    if (_creatingInvite) return;
    setState(() => _creatingInvite = true);
    Analytics.track('call_invite_link', props: {'source': 'messages_banner'});
    try {
      // The host needs a name + spoken language for the call's translation
      // route — resolved exactly like a direct peer call.
      final me = await CallLauncher.resolveMyIdentity();
      if (me.name.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.t('invite_call_need_profile'))),
        );
        return;
      }
      if (!mounted) return;
      // Pas d'invitation tant qu'aucune langue n'est choisie : « Quelle
      // langue vas-tu parler ? », comme avant un appel.
      final spokenLang =
          await chooseCallLanguage(context, account: me.sourceLang);
      if (spokenLang == null) return;
      final invite = await GuestInviteApi.create();
      if (invite == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.t('invite_call_failed'))),
        );
        return;
      }
      final shareText = AppStrings.t(
        'invite_call_share_text',
        args: {'link': invite.link},
      );
      if (mounted) {
        final box = context.findRenderObject() as RenderBox?;
        try {
          await SharePlus.instance.share(
            ShareParams(
              text: shareText,
              subject: AppStrings.t('invite_to_call'),
              sharePositionOrigin: box != null
                  ? box.localToGlobal(Offset.zero) & box.size
                  : null,
            ),
          );
        } catch (_) {
          // Sheet dismissed — still enter the waiting room; the host can
          // re-share the link from there.
        }
      }
      // [spokenLang] was resolved before minting the token: it carries it into
      // the LiveKit metadata the peer translates FROM.
      if (!mounted) return;
      final token = await fetchLiveKitToken(
        roomName: invite.roomName,
        identity: 'u${DateTime.now().millisecondsSinceEpoch}'
            '${math.Random().nextInt(999999)}',
        displayName: me.name,
        sourceLang: spokenLang,
        inviteSig: invite.sig,
        inviteExp: invite.exp,
      );
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CallScreen(
            wsUrl: token.url,
            jwt: token.token,
            roomName: token.roomName,
            displayName: me.name,
            mySourceLang: spokenLang,
            translation: widget.translation,
            inviteShareText: shareText,
            isCaller: true,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.t('invite_call_failed'))),
      );
    } finally {
      if (mounted) setState(() => _creatingInvite = false);
    }
  }

  /// Les profils trouvés pour ce qui est tapé, chacun avec son état (ami /
  /// demande envoyée / à ajouter). Appelée seulement quand le champ n'est pas
  /// vide — sinon c'est la liste des conversations qui s'affiche.
  Widget _buildSearchResults() {
    final q = _searchCtrl.text.trim();
    final navBody =
        GlassNavBar.totalReservedHeight + MediaQuery.paddingOf(context).bottom;
    if (_searching && _searchResults.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: 32),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              color: SC.fg,
              strokeWidth: 2,
            ),
          ),
        ),
      );
    }
    if (_searchResults.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        child: Text(
          AppStrings.t('search_no_result', args: {'q': q}),
          style: TextStyle(color: SC.textMuted, fontSize: 14),
        ),
      );
    }
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(top: 8, bottom: navBody + 12),
      itemCount: _searchResults.length,
      itemBuilder: (_, i) {
        final peer = _searchResults[i];
        return _SearchResultRow(
          profile: peer,
          status: FriendshipApi.statusWith(_myId, peer.id, _myFriendships).$1,
          onTap: () => _openSearchResult(peer),
          onAdd: () => _addFromSearch(peer),
        );
      },
    );
  }

  Widget _buildBody() {
    if (_loading) {
      // Skeleton list while data lands — keeps the layout in place
      // instead of swapping a centred spinner for a populated list
      // (the old behaviour made rows pop in one by one as each
      // request resolved).
      return const _ChatListSkeleton();
    }
    if (_error != null) {
      // Le même écran d'échec que Discover et les profils, avec de quoi
      // réessayer (il n'y avait qu'un texte, sans aucun bouton).
      return LoadFailedView(
        onRetry: _reload,
        titleKey: 'fail_messages_title',
      );
    }
    if (_friends.isEmpty && _groups.isEmpty) {
      return const _NoFriendsEmpty();
    }
    // LAYER STRUCTURE: the mesh fond (built in build()) sits at the back; the
    // panel is the middle layer. It lives INSIDE the page scroll view so the
    // WHOLE panel moves when you scroll. A min-height = the available zone
    // makes it fill and rest flush on the nav at rest, so the nav's concave
    // notches hug its rounded bottom corners (Discover-style); once the rows
    // overflow that height the panel grows and the whole thing scrolls.
    final navBody =
        GlassNavBar.totalReservedHeight + MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        final fill = constraints.maxHeight - 12 - navBody;
        return RefreshIndicator(
          color: SC.accentFg,
          backgroundColor: SC.menu,
          onRefresh: _reload,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(top: 12, bottom: navBody),
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: fill > 0 ? fill : 0),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_notifBlocked && !_notifBannerDismissed)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                          child: _NotifBanner(
                            onEnable: _onEnableNotifs,
                            onDismiss: () =>
                                setState(() => _notifBannerDismissed = true),
                          ),
                        ),
                      // (Le carrousel « Appelle n'importe qui » + pub est remplacé par la
                      // rangée « Friends » ci-dessous.)
                      // « Friends » : les amis en ligne, en bulles (appui long = menu).
                      OnlineBubblesRow(
                        // Pas de visage en bulle pour une conversation
                        // sous cadenas.
                        friends: [
                          for (final p in _friends)
                            if (!_isLocked(p)) p,
                        ],
                        lastTalk: {
                          for (final p in _friends)
                            if (_latestByConv[_conversationIdFor(p.id)] != null)
                              p.id: _latestByConv[_conversationIdFor(p.id)]!.createdAt,
                        },
                        myId: _myId,
                        onMessage: _openThread,
                        onCall: _callPeer,
                        onProfile: _viewProfile,
                        onToggleMute: (p) => MutedCalls.setMuted(
                          p.id,
                          !MutedCalls.ids.value.contains(p.id),
                        ),
                        onBlockReport: _blockOrReport,
                      ),
                      // Messages speciaux recus : section a part, en tete.
                      if (_friends.any(_isSpecialPending)) ...[
                        _SectionHeader(
                          label: AppStrings.t('special_section'),
                          count: _friends.where(_isSpecialPending).length,
                        ),
                        for (final p in _friends.where(_isSpecialPending))
                          _SpecialChatRow(
                            key: ValueKey('special-${p.id}'),
                            profile: p,
                            lastMessage:
                                _latestByConv[_conversationIdFor(p.id)]!,
                            unread: _isUnread(p),
                            onTap: () => _openThread(p),
                            onViewProfile: () => _viewProfile(p),
                          ),
                      ],
                      if (_friends.any((p) => !_isSpecialPending(p)) ||
                          _groups.isNotEmpty)
                        _SectionHeader(
                          label: AppStrings.t('messages_section'),
                          count: _unreadConversations +
                              _groups.where((g) => _groupUnread(g) > 0).length,
                        ),
                      // Conversation rows (amis et groupes, du plus récent au
                      // plus ancien).
                      for (final (i, entry) in _listEntries().indexed)
                        if (entry.official)
                          OfficialChatRow(
                            key: const ValueKey('official'),
                            time: _officialTime,
                            welcome: _officialSeen == null || _official.isEmpty,
                            last: _official.isEmpty ? null : _official.last,
                            unreadCount:
                                OfficialApi.unread(_official, _officialSeen),
                            onTap: _openOfficial,
                          )
                        else if (entry.group != null)
                          _RowEntrance(
                            key: ValueKey('grp-${entry.group!.id}'),
                            delay: Duration(milliseconds: i * 55),
                            child: GroupChatRow(
                              name: entry.group!.name,
                              photoUrl: entry.group!.photoUrl,
                              memberCount: entry.group!.members.length,
                              members: [
                                for (final m in entry.group!.members)
                                  if (_groupProfiles[m.userId] != null)
                                    _groupProfiles[m.userId]!,
                              ],
                              lastMessage:
                                  _groupLatest[entry.group!.conversationId],
                              lastAuthor: () {
                                final last =
                                    _groupLatest[entry.group!.conversationId];
                                if (last == null) return '';
                                if (last.senderId == _myId) {
                                  return AppStrings.t('group_you');
                                }
                                final p = _groupProfiles[last.senderId];
                                final n = (p?.displayName ?? last.senderName)
                                    .trim();
                                return n.isEmpty ? '' : n.split(' ').first;
                              }(),
                              unreadCount: _groupUnread(entry.group!),
                              onTap: () => _openGroup(entry.group!.id),
                            ),
                          )
                        else
                        for (final p in [entry.peer!])
                        _RowEntrance(
                          key: ValueKey(p.id),
                          delay: Duration(milliseconds: i * 55),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _FriendChatRow(
                                profile: p,
                                lastMessage:
                                    _latestByConv[_conversationIdFor(p.id)],
                                isMine: _latestByConv[_conversationIdFor(p.id)]
                                        ?.senderId ==
                                    _myId,
                                unread: _isUnread(p),
                                unreadCount: _unreadCountFor(p),
                                reaction: _reactionByConv[
                                    _conversationIdFor(p.id)],
                                locked: _isLocked(p),
                                onTap: () => _isLocked(p)
                                    ? _unlock(p)
                                    : _openThread(p),
                                onViewProfile: () => _isLocked(p)
                                    ? _unlock(p)
                                    : _viewProfile(p),
                                isMatched: _matchedIds.contains(p.id),
                                onUnmatch: () => _unmatchPeer(p),
                                onBlock: () => _blockPeer(p),
                                onReport: () => _reportPeer(p),
                                onDeleteConversation: () =>
                                    _deleteConversation(p),
                                onWave: () => _wave(p),
                                // Rien de connu sur cette personne = rien
                                // d'envoyé ces 24 h : le bouton est ouvert.
                                canWave: _waveQuota[p.id]?.canWave ?? true,
                                waving: _waving.contains(p.id),
                                wavedMeAt: _wavesToMe[p.id],
                              ),
                            ],
                          ),
                        ),
                      // « Invite tes amis sur Swayco » : sous la dernière
                      // conversation (A7).
                      InviteFriendsCard(onShare: _shareInvite),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  bool _isLocked(RemoteProfile p) =>
      !RevenueCat.proActive.value && _lockedIds.contains(p.id);

  /// La feuille Pro / vidéo ; la conversation s'ouvre dès qu'elle est libre.
  Future<void> _unlock(RemoteProfile p) => showMessageUnlockSheet(
        context,
        myId: _myId,
        peerId: p.id,
        senders: [
          for (final f in _friends)
            if (f.id == p.id) f,
          for (final f in _friends)
            if (f.id != p.id && _lockedIds.contains(f.id)) f,
        ],
        onUnlocked: () {
          if (!mounted) return;
          setState(() => _lockedIds = {..._lockedIds}..remove(p.id));
          unawaited(_openThread(p));
        },
      );

  /// Message special recu, pas encore accepte ni refuse, hors match : la
  /// conversation va dans la section « Message special ».
  bool _isSpecialPending(RemoteProfile p) {
    // Sous cadenas : une ligne floutée comme les autres.
    if (_isLocked(p)) return false;
    final last = _latestByConv[_conversationIdFor(p.id)];
    return last != null &&
        last.isSpecial &&
        last.senderId != _myId &&
        !_matchedIds.contains(p.id) &&
        !_specialHandled.contains(p.id);
  }

  /// True when the peer's last message is newer than the last time I
  /// opened the thread (or I've never opened it). Drives the cyan dot.
  /// La ligne bleue ne suit QUE le point de lecture du fil — jamais le
  /// plancher global.
  ///
  /// Les deux marques ne répondent pas à la même question. Le « 1 » de la
  /// barre de nav dit « il y a du nouveau quelque part » : venir sur Messages
  /// y répond, il s'éteint. La ligne bleue dit « c'est CETTE conversation » :
  /// venir sur Messages n'y répond pas, il faut ouvrir le fil. Les avoir
  /// alignées sur le plancher éteignait la ligne dès l'arrivée sur la liste,
  /// et on ne savait plus où était le message.
  bool _isUnread(RemoteProfile p) {
    final convId = _conversationIdFor(p.id);
    final last = _latestByConv[convId];
    final seen = ChatUnread.threadSeenAt(convId);
    final reaction = _reactionByConv[convId];
    if (reaction != null &&
        (seen == null || reaction.createdAt.isAfter(seen))) {
      return true;
    }
    return last != null &&
        last.senderId != _myId &&
        (seen == null || last.createdAt.isAfter(seen));
  }

  /// Number of unread inbound messages in [p]'s conversation (0 = none).
  /// Computed live against [ChatUnread.threadSeenAt] rather than a snapshot
  /// taken at the last [_reload] — the read pointer can move from outside
  /// this list (a push notification opens the thread directly), and this
  /// must reflect that the moment it happens, not at the next reload.
  int _unreadCountFor(RemoteProfile p) {
    final convId = _conversationIdFor(p.id);
    final seen = ChatUnread.threadSeenAt(convId);
    var n = 0;
    for (final m in _inbound) {
      if (m.conversationId != convId) continue;
      if (seen == null || m.createdAt.isAfter(seen)) n++;
    }
    return n;
  }
}

/// Ligne d'un message special recu : bord de 1,5 px au degrade de marque,
/// lueur bleue, avatar cerne avec etincelle, puce SPECIAL, aperçu du message.
class _SpecialChatRow extends StatelessWidget {
  const _SpecialChatRow({
    super.key,
    required this.profile,
    required this.lastMessage,
    required this.unread,
    required this.onTap,
    required this.onViewProfile,
  });

  final RemoteProfile profile;
  final ChatMessage lastMessage;
  final bool unread;
  final VoidCallback onTap;
  final VoidCallback onViewProfile;

  String _time(DateTime dt) {
    final now = DateTime.now();
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final fill = light ? Colors.white : const Color(0xFF10172F);
    final ring = light ? const Color(0xFF1F5EFF) : SC.accent;
    final textColor = light ? SC.textPrimary : Colors.white;
    final name = profile.displayName.isNotEmpty
        ? profile.displayName
        : (profile.handle.isNotEmpty
            ? '@${profile.handle}'
            : AppStrings.t('chat_no_name'));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            gradient: SC.brandGradient,
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(
                color: Color(0xB32B7FFF),
                blurRadius: 34,
                spreadRadius: -14,
                offset: Offset(0, 14),
              ),
            ],
          ),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(22.5),
            ),
            child: Row(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onViewProfile,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: ring, width: 2),
                        ),
                        child: ProfileAvatar(
                          displayName: profile.displayName,
                          avatarUrl: profile.avatarUrl,
                          fallbackUrl: profile.fallbackPhotoUrl,
                          size: 50,
                          popular: profile.isPro || profile.isPlus,
                          // Le drapeau du pays, à la place de la pastille.
                          flagIso: profileFlagIso(
                            country: profile.country,
                            language: profile.language,
                          ),
                        ),
                      ),
                      Positioned(
                        right: -4,
                        top: -4,
                        child: Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: SC.accent,
                            shape: BoxShape.circle,
                            border: Border.all(color: fill, width: 2),
                          ),
                          child: const Text(
                            '✦',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1,
                              color: SC.onAccent,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: textColor,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: SC.accent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              AppStrings.t('special_chip'),
                              style: GoogleFonts.ibmPlexMono(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1,
                                color: SC.onAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        lastMessage.isDeleted
                            ? AppStrings.t('chat_preview_deleted_peer')
                            : lastMessage.body,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textColor,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          fontStyle: lastMessage.isDeleted
                              ? FontStyle.italic
                              : FontStyle.normal,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _time(lastMessage.createdAt),
                      style: GoogleFonts.ibmPlexMono(
                        fontSize: 11,
                        fontWeight: light ? FontWeight.w700 : FontWeight.w400,
                        color: ring,
                      ),
                    ),
                    if (unread) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: ring,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FriendChatRow extends StatelessWidget {
  const _FriendChatRow({
    required this.profile,
    required this.lastMessage,
    required this.isMine,
    required this.unread,
    required this.unreadCount,
    this.reaction,
    required this.onTap,
    required this.onViewProfile,
    required this.isMatched,
    required this.onUnmatch,
    required this.onBlock,
    required this.onReport,
    required this.onDeleteConversation,
    required this.onWave,
    required this.canWave,
    required this.waving,
    this.wavedMeAt,
    this.locked = false,
  });

  /// Sous cadenas : photo, prénom et message floutés, cadenas jaune à droite.
  final bool locked;
  final RemoteProfile profile;
  final ChatMessage? lastMessage;
  final bool isMine;
  /// True when the last message is from the peer and hasn't been read
  /// yet — drives the green dot + bold name styling on the row.
  final bool unread;

  /// Number of unread messages in this conversation (0 = none). Drives the
  /// cyan count badge; falls back to a dot when [unread] but the count
  /// window missed it.
  final int unreadCount;

  /// Sa réaction à un de mes messages, plus récente que le dernier message.
  final MessageReaction? reaction;
  final VoidCallback onTap;
  final VoidCallback onViewProfile;
  /// Accepted friendship — show "Retirer des amis" above Block.
  final bool isMatched;
  final VoidCallback onUnmatch;
  final VoidCallback onBlock;
  final VoidCallback onReport;
  /// Removes this conversation from the chat list (local "delete for me").
  final VoidCallback onDeleteConversation;
  /// Fait signe à cette personne (le 👋 en bout de ligne).
  final VoidCallback onWave;

  /// Faux quand le plafond vers elle est atteint — le rond s'éteint.
  final bool canWave;

  /// Envoi en cours vers elle.
  final bool waving;

  /// Quand ELLE m'a fait signe sans que je l'aie encore vu. La ligne le dit
  /// à la place du dernier message : un signe qu'on ne voit pas n'a servi à
  /// rien, et la notification a très bien pu ne jamais arriver.
  final DateTime? wavedMeAt;

  /// True when the peer was active in the last 2 minutes, has not
  /// hidden their own online status, AND the local user has not
  /// opted out of presence (reciprocal rule — if I'm hiding I don't
  /// see anyone else's dot either).
  bool get _peerOnline => isPeerOnline(profile);

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final isSameDay = dt.year == now.year && dt.month == now.month && dt.day == now.day;
    if (isSameDay) {
      final h = dt.hour.toString().padLeft(2, '0');
      final m = dt.minute.toString().padLeft(2, '0');
      return '$h:$m';
    }
    final yesterday = now.subtract(const Duration(days: 1));
    final wasYesterday =
        dt.year == yesterday.year && dt.month == yesterday.month && dt.day == yesterday.day;
    if (wasYesterday) return 'hier';
    final daysAgo = now.difference(dt).inDays;
    if (daysAgo < 7) {
      const weekdays = [
        'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche',
      ];
      return weekdays[(dt.weekday - 1).clamp(0, 6)];
    }
    final d = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    return '$d/$mo';
  }

  /// Long-press menu: mute / unmatch / block / report / delete conversation.
  void _showRowActions(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: SC.menu,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<Set<String>>(
              valueListenable: MutedCalls.ids,
              builder: (_, muted, _) {
                final isMuted = muted.contains(profile.id);
                return ListTile(
                  leading: Icon(
                    isMuted
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_off_outlined,
                    color: SC.textPrimary,
                  ),
                  title: Text(
                    AppStrings.t(
                      isMuted ? 'calls_unmute' : 'calls_mute',
                    ),
                    style: TextStyle(color: SC.textPrimary),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    MutedCalls.setMuted(profile.id, !isMuted);
                  },
                );
              },
            ),
            if (isMatched)
              ListTile(
                leading: Icon(
                  Icons.heart_broken_outlined,
                  color: SC.textPrimary,
                ),
                title: Text(
                  AppStrings.t('unmatch'),
                  style: TextStyle(color: SC.textPrimary),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onUnmatch();
                },
              ),
            ListTile(
              leading: const Icon(Icons.block, color: Color(0xFFE53935)),
              title: Text(
                AppStrings.t('block'),
                style: TextStyle(color: SC.textPrimary),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                onBlock();
              },
            ),
            ListTile(
              leading: Icon(Icons.flag_outlined, color: SC.textPrimary),
              title: Text(
                AppStrings.t('report'),
                style: TextStyle(color: SC.textPrimary),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                onReport();
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: SC.textPrimary),
              title: Text(
                AppStrings.t('delete_conversation'),
                style: TextStyle(color: SC.textPrimary),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                onDeleteConversation();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = profile.displayName.isNotEmpty
        ? profile.displayName
        : (profile.handle.isNotEmpty
            ? '@${profile.handle}'
            : AppStrings.t('chat_no_name'));

    final subtitleColor = unread ? SC.textSecondary : SC.textMuted;
    final subtitleParts = <InlineSpan>[];
    // Point levé + date : ce qui a quitté la colonne de droite se retrouve
    // ici, en bout d'aperçu. À PART du flux tronquable — un message long
    // ne doit jamais manger la date, seulement le texte qui la précède.
    String? dateSuffix;
    if (wavedMeAt != null) {
      // Un signe non vu passe DEVANT le dernier message : c'est le plus
      // récent, et c'est le seul des deux qui attend quelque chose de moi.
      subtitleParts.add(TextSpan(
        text: '👋 ${AppStrings.t('wave_received')}',
        style: TextStyle(
          color: SC.accentFg,
          fontWeight: FontWeight.w600,
        ),
      ));
    } else if (reaction != null && !locked) {
      subtitleParts.add(TextSpan(
        text: AppStrings.t('chat_row_reacted', args: {
          'name': name.split(' ').first,
          'emoji': reaction!.emoji,
        }),
      ));
      dateSuffix = ' · ${_formatTime(reaction!.createdAt)}';
    } else if (lastMessage != null &&
        (lastMessage!.body.isNotEmpty ||
            lastMessage!.isImage ||
            lastMessage!.isVoice ||
            // Un message supprimé a un corps vide : sans cette ligne il
            // tomberait dans « jamais un mot échangé ».
            lastMessage!.isDeleted)) {
      if (isMine && !lastMessage!.isDeleted) {
        subtitleParts.add(TextSpan(
          text: 'Vous : ',
          style: TextStyle(
            color: SC.textMuted,
            fontWeight: FontWeight.w500,
          ),
        ));
      }
      if (lastMessage!.isDeleted) {
        // « Tu as supprimé un message » / « Message supprimé » : en italique,
        // atténué ; l'heure reste.
        subtitleParts.add(TextSpan(
          text: AppStrings.t(isMine
              ? 'chat_preview_deleted_mine'
              : 'chat_preview_deleted_peer'),
          style: const TextStyle(fontStyle: FontStyle.italic),
        ));
      } else if (lastMessage!.isVoice) {
        // Un vocal : l'icône micro et sa durée (« 0:27 »), sans emoji.
        subtitleParts.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(Icons.mic_rounded, size: 14, color: subtitleColor),
          ),
        ));
        subtitleParts.add(TextSpan(
          text: lastMessage!.audioDurationMs > 0
              ? voiceClock(Duration(milliseconds: lastMessage!.audioDurationMs))
              : AppStrings.t('voice_message'),
        ));
      } else {
        subtitleParts.add(TextSpan(
          text: lastMessage!.isQuiz
              ? AppStrings.t('quiz_preview')
              : lastMessage!.isVideo
              ? AppStrings.t('push_video')
              : isGifUrl(lastMessage!.imageUrl)
              ? kGifLabel
              : lastMessage!.isImage
                  ? AppStrings.t('push_photo')
                  : lastMessage!.body,
        ));
      }
      // Sous cadenas, l'heure passe à droite, au-dessus du cadenas.
      if (!locked) {
        dateSuffix = ' · ${_formatTime(lastMessage!.createdAt)}';
      }
    } else {
      // Jamais un mot échangé : on le dit, au lieu d'inviter à toucher — la
      // ligne entière est déjà la touche.
      subtitleParts.add(TextSpan(text: AppStrings.t('chat_tap_to_chat')));
    }

    Widget veiled(Widget child) => locked
        ? ExcludeSemantics(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(
                  sigmaX: 6, sigmaY: 6, tileMode: TileMode.decal),
              child: child,
            ),
          )
        : child;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        // Le menu nomme la personne : sous cadenas, il propose d'ouvrir.
        onLongPress: locked ? onTap : () => _showRowActions(context),
        child: Container(
        // Non lu : un voile cyan qui s'éteint vers la droite. Il remplace le
        // aplat uniforme — la ligne se signale du coin de l'œil, sans devenir
        // un bloc de couleur qui écrase le texte posé dessus.
        decoration: unread
            ? BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    SC.accent.withValues(alpha: 0.10),
                    SC.accent.withValues(alpha: 0),
                  ],
                ),
              )
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            // Avatar — tap goes straight to the peer's profile. The light-
            // green presence dot rides the TOP-right corner when online: the
            // bottom-right one belongs to the seal.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onViewProfile,
              child: veiled(Stack(
                // La pastille déborde de 3 px en bas à droite.
                clipBehavior: Clip.none,
                children: [
                  ProfileAvatar(
                    displayName: profile.displayName,
                    avatarUrl: profile.avatarUrl,
                    fallbackUrl: profile.fallbackPhotoUrl,
                    size: 52,
                    popular: profile.isPro || profile.isPlus,
                    flagIso: profileFlagIso(
                      country: profile.country,
                      language: profile.language,
                    ),
                  ),
                  if (_peerOnline)
                    Positioned(
                      right: 1,
                      top: 1,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: SC.online,
                          shape: BoxShape.circle,
                          border: Border.all(color: SC.bg, width: 2.5),
                        ),
                      ),
                    ),
                ],
              )),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: veiled(Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Le prénom seul sur sa ligne : l'heure est partie à droite,
                  // avec le compte, là où l'œil va chercher l'état de la
                  // conversation. Le drapeau qui suit est celui du PAYS
                  // (repli langue) — jamais la langue seule.
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 16.5,
                            height: 1.2,
                            fontWeight:
                                unread ? FontWeight.w600 : FontWeight.w500,
                            color: unread ? SC.textPrimary : SC.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      // Tronquable : c'est le texte du message qui cède la
                      // place, jamais la date.
                      Flexible(
                        child: RichText(
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          softWrap: false,
                          text: TextSpan(
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.3,
                              color: subtitleColor,
                            ),
                            children: subtitleParts,
                          ),
                        ),
                      ),
                      if (dateSuffix != null)
                        Text(
                          dateSuffix,
                          maxLines: 1,
                          softWrap: false,
                          // Un cran plus discrète que le texte du message —
                          // même couleur de base, alpha réduit.
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.3,
                            color: subtitleColor.withValues(
                              alpha: subtitleColor.a * 0.7,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              )),
            ),
            const SizedBox(width: 12),
            // La colonne de droite : l'heure, puis le compte non-lu OU la
            // touche d'appel. Jamais les deux — une conversation qui attend
            // une réponse ne propose pas d'appeler à la place, et une
            // conversation à jour n'a pas de chiffre à montrer.
            //
            // La date/l'heure est partie : le point levé en fin d'aperçu la
            // remplace, et la colonne revient tout entière au 👋.
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (locked) ...[
                  if (lastMessage != null)
                    Text(
                      _formatTime(lastMessage!.createdAt),
                      style: TextStyle(color: SC.textMuted, fontSize: 12),
                    ),
                  const SizedBox(height: 6),
                  Container(
                    width: 28,
                    height: 28,
                    decoration: const BoxDecoration(
                      color: SC.accent,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.lock_rounded,
                        size: 15, color: SC.onAccent),
                  ),
                ] else if (unreadCount > 0)
                  _UnreadBadge(count: unreadCount)
                else if (unread)
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: SC.accent,
                      shape: BoxShape.circle,
                    ),
                  )
                else
                  // Fil à jour : la place revient au 👋. C'est le geste de la
                  // page — faire signe sans rien avoir à écrire.
                  _RowWaveButton(
                    onWave: onWave,
                    enabled: canWave,
                    busy: waving,
                  ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }

}

/// Filled cyan pill showing the unread-message count on a chat row (caps at
/// 99+). High-contrast — the primary "new messages" signal on the list.
class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: SC.accent,
        borderRadius: BorderRadius.circular(999),
      ),
      alignment: Alignment.center,
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          color: SC.bgDeep,
          fontSize: 12,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
  }
}

/// Snapchat-style recovery banner: when notifications are off, nudge the user
/// to turn them on right where missed messages hurt. Benefit-framed copy, a
/// one-tap "enable" that runs the priming → OS-prompt / Settings flow, and a
/// dismiss for the session.
/// Une ligne de résultat de recherche : avatar + prénom + drapeau, @handle,
/// et à droite l'état du lien (ou « Ajouter »).
class _SearchResultRow extends StatelessWidget {
  const _SearchResultRow({
    required this.profile,
    required this.status,
    required this.onTap,
    required this.onAdd,
  });

  final RemoteProfile profile;
  final FriendshipStatus status;
  final VoidCallback onTap;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            ProfileAvatar(
              displayName: profile.displayName,
              avatarUrl: profile.avatarUrl,
              fallbackUrl: profile.fallbackPhotoUrl,
              size: 46,
              popular: profile.isPro || profile.isPlus,
              flagIso: profileFlagIso(
                country: profile.country,
                language: profile.language,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          profile.displayName.isEmpty
                              ? '—'
                              : profile.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: SC.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (profile.handle.isNotEmpty)
                    Text(
                      '@${profile.handle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(color: SC.textMuted, fontSize: 13),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _statusBadge(),
          ],
        ),
      ),
    );
  }

  Widget _statusBadge() {
    switch (status) {
      case FriendshipStatus.accepted:
        return _StatusPill(
          label: AppStrings.t('friendship_friend'),
          color: const Color(0xFF3DCA72),
        );
      case FriendshipStatus.pendingOutgoing:
        return _StatusPill(
          label: AppStrings.t('friendship_sent'),
          color: Colors.amber,
        );
      case FriendshipStatus.pendingIncoming:
        return _StatusPill(
          label: AppStrings.t('friendship_pending_in'),
          color: Colors.amber,
        );
      case FriendshipStatus.rejected:
      case FriendshipStatus.none:
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onAdd,
          child: _StatusPill(
            label: AppStrings.t('add_friend_short'),
            color: SC.accent,
          ),
        );
    }
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Haut de la page Messages : le panneau d'aide cyan, qui alterne avec une
/// bannière pub (320×50) quand une pub est chargée. Défile tout seul (aide
/// 5 s, pub 8 s), se met en pause tant qu'on le touche, se balaie aussi à la
/// main. Montré aussi aux Premium. Pas de pub chargée ou écran trop étroit :
/// l'aide seule.
class _TopCarousel extends StatefulWidget {
  const _TopCarousel({required this.helper});

  final Widget helper;

  @override
  State<_TopCarousel> createState() => _TopCarouselState();
}

class _TopCarouselState extends State<_TopCarousel> {
  /// Hauteur fixe des deux pages : l'aide sur deux lignes y tient, la
  /// bannière 50 aussi avec son libellé « Publicité ».
  static const double _height = 92;
  static const _helpFor = Duration(seconds: 5);
  static const _adFor = Duration(seconds: 8);

  /// Boucle sans fin, toujours dans le même sens : pages paires = l'aide,
  /// impaires = la pub. On part loin de 0 pour qu'un balayage à la main vers
  /// l'arrière ait aussi de la place.
  static const _startPage = 10000;

  final _page = PageController(initialPage: _startPage);
  BannerAd? _banner;
  bool _adLoaded = false;
  bool _touching = false;
  int _index = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final unit = AdService.bannerAdUnitId;
    // Premium compris : ce carrousel s'affiche pour tout le monde.
    if (unit == null) return;
    _banner = BannerAd(
      adUnitId: unit,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          if (!mounted) return;
          setState(() => _adLoaded = true);
          _schedule();
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('Messages banner failed to load: $error');
          ad.dispose();
          _banner = null;
        },
      ),
    )..load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _page.dispose();
    _banner?.dispose();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_adLoaded || _touching) return;
    _timer = Timer(_index == 0 ? _helpFor : _adFor, () {
      if (!mounted || !_page.hasClients) return;
      _page.nextPage(
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    // Pas de place réservée là où aucune pub ne peut venir (web…).
    if (_banner == null && !_adLoaded) {
      return AdService.bannerAdUnitId != null
          ? SizedBox(height: _height, child: widget.helper)
          : widget.helper;
    }
    final banner = _banner;
    return LayoutBuilder(
      builder: (context, box) {
        if (!_adLoaded || banner == null || box.maxWidth < 330) {
          return SizedBox(height: _height, child: widget.helper);
        }
        return SizedBox(
          height: _height,
          child: Listener(
            onPointerDown: (_) {
              _touching = true;
              _timer?.cancel();
            },
            onPointerUp: (_) {
              _touching = false;
              _schedule();
            },
            onPointerCancel: (_) {
              _touching = false;
              _schedule();
            },
            // Une page = toute la largeur : deux pages pub ne sont jamais
            // montées en même temps, donc la même bannière peut resservir.
            child: PageView.builder(
              controller: _page,
              onPageChanged: (i) {
                _index = i % 2;
                _schedule();
              },
              itemBuilder: (_, i) =>
                  i.isEven ? widget.helper : _AdSlide(banner: banner),
            ),
          ),
        );
      },
    );
  }
}

/// La page pub du carrousel : même gabarit que le panneau d'aide (rayon 18),
/// fond sombre, libellé « Publicité » bien visible, bannière centrée.
class _AdSlide extends StatelessWidget {
  const _AdSlide({required this.banner});

  final BannerAd banner;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1D),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF2A2A2E)),
      ),
      child: Stack(
        children: [
          Center(
            child: SizedBox(
              width: banner.size.width.toDouble(),
              height: banner.size.height.toDouble(),
              child: AdWidget(ad: banner),
            ),
          ),
          Positioned(
            top: 6,
            left: 12,
            child: Text(
              AppStrings.t('ad_label'),
              style: TextStyle(
                color: SC.textMuted,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// « Appelle n'importe qui, chacun dans sa langue » — la bannière cyan de la
/// maquette Messages. Information seule : rien n'y est cliquable.
class _CallAnyoneBanner extends StatefulWidget {
  const _CallAnyoneBanner({required this.onTap, required this.busy});

  final VoidCallback onTap;

  /// Lien en cours de création : le rond tourne, la carte ne répond plus.
  final bool busy;

  @override
  State<_CallAnyoneBanner> createState() => _CallAnyoneBannerState();
}

class _CallAnyoneBannerState extends State<_CallAnyoneBanner> {
  @override
  Widget build(BuildContext context) {
    const ink = Colors.white;
    // Le panneau n'est qu'une information : seul le rond d'appel est cliquable.
    return Container(
            padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
            decoration: BoxDecoration(
              gradient: SC.brandGradient,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        AppStrings.t('call_anyone_title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: ink,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          height: 1.2,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        AppStrings.t('call_anyone_sub'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink.withValues(alpha: 0.85),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 46,
                  height: 46,
                  decoration: const BoxDecoration(
                    color: SC.accent,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.call_rounded,
                    color: SC.onAccent,
                    size: 22,
                  ),
                ),
              ],
            ),
    );
  }
}

class _NotifBanner extends StatelessWidget {
  const _NotifBanner({required this.onEnable, required this.onDismiss});

  final VoidCallback onEnable;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: SC.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: SC.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.notifications_off_rounded,
              color: SC.accentFg, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              AppStrings.t('notif_banner_text'),
              style: TextStyle(
                color: SC.textPrimary,
                fontSize: 13,
                height: 1.3,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onEnable,
            style: TextButton.styleFrom(
              foregroundColor: SC.accentFg,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              AppStrings.t('notif_banner_cta'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.close_rounded,
                color: SC.fgA(0.54), size: 18),
          ),
        ],
      ),
    );
  }
}

/// Cyan top-toast that slides down + fades in, holds, then slides up + fades
/// out before removing its own overlay entry via [onDismissed].
class _TopToast extends StatefulWidget {
  const _TopToast({required this.message, required this.onDismissed});

  final String message;
  final VoidCallback onDismissed;

  @override
  State<_TopToast> createState() => _TopToastState();
}

class _TopToastState extends State<_TopToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  late final Animation<double> _t =
      CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    await _c.forward();
    await Future<void>.delayed(const Duration(milliseconds: 1700));
    if (!mounted) return;
    await _c.reverse();
    widget.onDismissed();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 10,
      left: 16,
      right: 16,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _t,
          builder: (context, child) => Opacity(
            opacity: _t.value.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, (1 - _t.value) * -14),
              child: child,
            ),
          ),
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                decoration: BoxDecoration(
                  color: SC.accent,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black45,
                      blurRadius: 14,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: Text(
                  widget.message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: SC.onAccent,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Le 👋 au bout de chaque ligne : « je suis là, viens si tu veux ».
///
/// Il a remplacé le raccourci d'appel, et ce n'est pas la même promesse. Un
/// appel sonne, interrompt, et se rate — ce bouton-là ne fait qu'un ping :
/// la personne reçoit une notification et vient quand elle veut. C'est le
/// geste de Houseparty, celui qui coûte assez peu pour qu'on ose, et qu'on
/// plafonne (voir `send_wave`, migration 0057) pour qu'il reste un signe et
/// pas du bruit.
///
/// Verre dépoli, pas de cyan plein : le même [BackdropFilter] que le dock
/// d'appel et le bouton « Message » du profil. Le cyan plein posait un point
/// vif sur CHAQUE ligne — vingt conversations, vingt pastilles qui crient. Le
/// verre laisse la ligne au prénom, et c'est le geste, pas le bouton, qui se
/// voit. Quand il n'y a plus de signe à donner, le verre s'assombrit et
/// l'emoji s'efface à demi — un bouton qui disparaît laisse croire à un bug,
/// un bouton éteint se comprend.
class _RowWaveButton extends StatefulWidget {
  const _RowWaveButton({
    required this.onWave,
    required this.enabled,
    required this.busy,
  });

  final VoidCallback onWave;

  /// Faux quand le plafond est atteint vers cette personne.
  final bool enabled;

  /// Envoi en cours : on n'accepte pas un deuxième doigt.
  final bool busy;

  @override
  State<_RowWaveButton> createState() => _RowWaveButtonState();
}

class _RowWaveButtonState extends State<_RowWaveButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 760),
  );

  /// Elle sort un peu du rond, tient un instant, puis revient sans rebondir.
  /// Pic à 1,55 : assez pour qu'on voie le geste partir, sans effet ressort.
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: 1.55)
          .chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 24,
    ),
    TweenSequenceItem(tween: ConstantTween<double>(1.55), weight: 24),
    TweenSequenceItem(
      tween: Tween(begin: 1.55, end: 1.0)
          .chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 52,
    ),
  ]).animate(_c);

  /// Le vrai bond : `_scale` grossit symétriquement autour du centre, donc
  /// SEUL ce décalage vers le haut fait que l'emoji "monte" au lieu de
  /// juste gonfler sur place. Mêmes poids/courbes que `_scale` — elle monte
  /// pendant qu'elle grossit, tient en l'air, retombe en même temps qu'elle
  /// rapetisse.
  late final Animation<double> _lift = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: -10.0)
          .chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 24,
    ),
    TweenSequenceItem(tween: ConstantTween<double>(-10.0), weight: 24),
    TweenSequenceItem(
      tween: Tween(begin: -10.0, end: 0.0)
          .chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 52,
    ),
  ]).animate(_c);

  /// Et elle salue : trois allers-retours d'une demi-amplitude, amortis
  /// (le `1 - t`) — un salut, pas une vibration.
  late final Animation<double> _wobble = _c.drive(
    TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0), weight: 14),
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 86),
    ]),
  );

  /// Le verre s'allume au passage — un souffle de cyan dans le dépoli, le
  /// temps du salut. C'est ce qui rattache le geste À CETTE ligne quand
  /// l'emoji, lui, a débordé du rond.
  late final Animation<double> _flash = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 15),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 85),
  ]).animate(CurvedAnimation(parent: _c, curve: Curves.easeOut));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _tap() {
    // Même à sec le bouton répond : sans retour au doigt on croit que le tap
    // n'a pas pris. C'est le message qui dit pourquoi, pas l'inertie.
    if (widget.enabled && !widget.busy) {
      HapticFeedback.mediumImpact();
      _c.forward(from: 0);
    }
    widget.onWave();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.enabled && !widget.busy;
    return PadTap(
      behavior: HitTestBehavior.opaque,
      onTap: _tap,
      // L'emoji dépasse largement du rond pendant le salut. La pile ne clippe
      // pas (`Clip.none` est le défaut d'un Stack) et le SizedBox garde la
      // ligne à 38 px : le débordement est purement peint, il ne pousse rien.
      child: SizedBox(
        width: 38,
        height: 38,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _wobble.value;
            // 3 oscillations amorties, amplitude modérée.
            final angle =
                t == 0 ? 0.0 : 0.5 * (1 - t) * math.sin(t * math.pi * 6);
            return Stack(
              alignment: Alignment.center,
              children: [
                // Le verre reste à sa taille : c'est le socle, il ne bouge
                // pas. Seul ce qu'il y a dessus s'agite.
                ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color.lerp(
                          live ? SC.glassStrong : SC.glass,
                          SC.accent.withValues(alpha: 0.55),
                          _flash.value,
                        ),
                        border: Border.all(
                          color: Color.lerp(
                            live ? SC.glassBorder : SC.glass,
                            SC.accent,
                            _flash.value,
                          )!,
                        ),
                      ),
                    ),
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, _lift.value),
                  child: Transform.scale(
                    scale: _scale.value,
                    child: Transform.rotate(
                      angle: angle,
                      child: Opacity(
                        opacity: live ? 1 : 0.45,
                        child: const Text(
                          '👋',
                          style: TextStyle(fontSize: 18, height: 1.15),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Le titre d'une section : une étiquette en petites capitales à chasse fixe,
/// et son compte. La pastille pleine a disparu — deux badges cyan (celui de la
/// section, celui de la ligne) se disputaient l'œil pour dire la même chose.
///
/// Le compte suit le titre — « MESSAGES · 3 non lus », c'est un reste à
/// traiter, et le titre reste lisible quand il tombe à zéro.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, required this.count});

  final String label;
  final int count;

  static const TextStyle _label = TextStyle(
    fontFamily: _kMono,
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.1,
  );

  @override
  Widget build(BuildContext context) {
    final title = label.toUpperCase();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            title,
            style: _label.copyWith(
              color: SC.fg.withValues(alpha: 0.45),
            ),
          ),
          if (count > 0) ...[
            const SizedBox(width: 8),
            // Comme les badges de la barre de navigation, en clair comme en
            // sombre : une bulle jaune avec le texte sombre, relevée par un fond
            // sombre doux derrière.
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: SC.accent,
                borderRadius: BorderRadius.circular(999),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x73000000),
                    blurRadius: 7,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: Text(
                AppStrings.t('chat_unread_count', args: {'n': '$count'}),
                style: _label.copyWith(
                  color: SC.onAccent,
                  letterSpacing: 0,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChatListSkeleton extends StatefulWidget {
  const _ChatListSkeleton();

  @override
  State<_ChatListSkeleton> createState() => _ChatListSkeletonState();
}

class _ChatListSkeletonState extends State<_ChatListSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Same panel (fills + hugs the nav at rest) as the loaded list, with
    // shimmering placeholder rows so the layout doesn't shift when data lands.
    final navBody = GlassNavBar.height + MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        final fill = constraints.maxHeight - 12 - navBody;
        return ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: 12, bottom: navBody),
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: fill > 0 ? fill : 0),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: AnimatedBuilder(
                  animation: _ctrl,
                  builder: (_, _) {
                    final t = Curves.easeInOut.transform(_ctrl.value);
                    // 0.10 → 0.18 alpha so the shimmer breathes gently.
                    final shimmer =
                        SC.fgA(0.10 + 0.08 * t);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < 5; i++)
                          _SkeletonRow(shimmer: shimmer),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow({required this.shimmer});

  final Color shimmer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Row(
        children: [
          // Avatar placeholder — same 46 px circle the real row uses.
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: shimmer,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 120,
                  height: 14,
                  decoration: BoxDecoration(
                    color: shimmer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: 180,
                  height: 10,
                  decoration: BoxDecoration(
                    color: shimmer,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Timestamp bar.
          Container(
            width: 28,
            height: 10,
            decoration: BoxDecoration(
              color: shimmer,
              borderRadius: BorderRadius.circular(5),
            ),
          ),
          const SizedBox(width: 8),
          // Phone-button placeholder.
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: shimmer,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoFriendsEmpty extends StatelessWidget {
  const _NoFriendsEmpty();

  @override
  Widget build(BuildContext context) {
    // Remonté vers le haut (et non au centre exact) : sous la barre du bas, le
    // centre de la zone paraît trop bas.
    return Align(
      alignment: const Alignment(0, -0.55),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: SC.menu,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.people_outline,
                color: SC.textMuted,
                size: 34,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              AppStrings.t('chat_no_friends_title'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: SC.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              AppStrings.t('chat_no_friends_body'),
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: SC.textMuted,
                  fontSize: 13,
                  height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

/// L'entrée d'une ligne de la liste Messages (fondu + montée, en cascade).
///
/// Identique sur le web et sur téléphone (l'animation en ligne est remise).
class _RowEntrance extends StatelessWidget {
  const _RowEntrance({super.key, this.delay = Duration.zero, required this.child});

  final Duration delay;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      FadeSlideIn(delay: delay, child: child);
}