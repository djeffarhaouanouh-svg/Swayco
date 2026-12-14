import 'dart:async';

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/app_boot.dart';
import '../services/app_strings.dart';
import '../services/attribution.dart';
import '../services/call_alert.dart';
import '../services/call_launcher.dart';
import '../services/chat_unread.dart';
import '../services/device_id.dart';
import '../services/friend_request_unread.dart';
import '../services/app_navigator.dart';
import '../services/call_audio.dart';
import '../services/incoming_call_api.dart';
import '../services/ios_callkit.dart';
import '../services/local_notifications.dart';
import '../services/locations.dart';
import '../services/message_banner.dart';
import '../services/notif_enable_flow.dart';
import '../services/open_thread.dart';
import '../services/swayco_sounds.dart';
import '../widgets/message_stamp.dart';
import '../services/friends_changed.dart';
import '../services/friendship_api.dart';
import '../services/muted_calls.dart';
import '../services/nav_chrome.dart';
import '../services/nav_tab.dart';
import '../services/notification_router.dart';
import '../services/profile_api.dart';
import '../services/profile_cache.dart';
import '../services/received_activity_unread.dart';
import '../services/screen_time.dart';
import '../services/supabase_service.dart';
import '../services/token_api.dart';
import '../services/web_poll.dart';
import '../theme/swayco_theme.dart';
import '../theme/swayco_palette.dart';
import '../swayco/realtime_translation_port.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/nav_auto_hide.dart';
import '../widgets/offline_screen.dart';
import '../widgets/sway_tip_dialog.dart';
import '../widgets/swayco_popups_extra.dart';
import '../services/user_prefs.dart';
import 'call_screen.dart';
import 'chat_screen.dart';
import 'chat_thread_screen.dart';
import 'official_thread_screen.dart';
import 'discover_screen.dart';
import 'friend_requests_screen.dart';
import 'profile_screen.dart';
import 'profile_views_screen.dart';

/// Hosts the tab pages and the full-width glass bottom-nav (flush to the
/// screen bottom) with a sliding pill that animates between selected tabs.
class RootShell extends StatefulWidget {
  const RootShell({super.key, required this.translation});

  final RealtimeTranslationPort translation;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> with WidgetsBindingObserver {
  // Tab order: Chat (0), Discover (1), Profile (2). Discover is the
  // default landing tab. The selected index lives in the shared
  // [NavTab] notifier so screens pushed on top of the shell can drive it.

  RealtimeChannel? _callsChannel;
  bool _ringingDialogOpen = false;
  Timer? _callPollTimer;
  String _myCalleeId = '';

  /// Call ids that have already triggered the modal — keeps the realtime
  /// channel and the polling backup from racing into two dialogs for the
  /// same ring. Cleared lazily; bounded by call rate so it won't blow up.
  final Set<String> _handledCallIds = {};

  /// Room name of the call currently being joined or already on screen.
  /// HYPOTHESIS TEST (iOS): on iOS the join is triggered more than once for
  /// the same call (CallKit accept event + the cold-launch activeCalls()
  /// replay, and possibly a re-ring), so the device joined the SAME LiveKit
  /// room several times — each join a separate participant + STT session,
  /// which is the "someone keeps joining my calls" + repeated-translation
  /// symptom that web (single in-app join) never shows. While this is set,
  /// every further join for ANY room is dropped: one call screen at a time.
  String? _joiningRoom;

  /// Guards the coach-mark dialogs from overlapping each other.
  bool _tipBusy = false;

  /// Mes amis, surveillés pour que Discover se mette à jour quand l'AUTRE côté
  /// accepte ma demande pendant que je suis ailleurs.
  RealtimeChannel? _friendsChannel;
  Timer? _friendsPollTimer;
  Set<String> _knownFriendIds = {};
  bool _friendsPrimed = false;
  String _friendsMyId = '';

  bool _wasAway = false;

  Timer? _notifAskTimer;

  /// Quelqu'un a écrit ou demandé en ami : un moment plus tard (le temps de
  /// voir qui), on propose les notifications, une seule fois.
  void _maybeAskNotifs() {
    if (kIsWeb || (_notifAskTimer?.isActive ?? false)) return;
    if (ChatUnread.fromPeople <= 0 && FriendRequestUnread.count.value <= 0) {
      return;
    }
    _notifAskTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted ||
          !AppBoot.splashGone.value ||
          SwaycoSounds.callActive ||
          _ringingDialogOpen ||
          _joiningRoom != null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      unawaited(NotifEnableFlow.askOnFirstIncoming(context));
    });
  }

  /// Le tampon du pays d'un message reçu pendant l'absence.
  Future<void> _maybeShowStamp() async {
    final s = ChatUnread.stamp.value;
    // Le loader de démarrage d'abord : on repassera quand il sera parti.
    if (s == null || !mounted || !AppBoot.splashGone.value) return;
    ChatUnread.stamp.value = null;
    // Ouvert depuis une notification, déjà dans ce fil, ou en appel : rien.
    bool busy() =>
        !mounted ||
        NotificationRouter.tappedRecently ||
        OpenThread.conversationId.value == s.conversationId ||
        SwaycoSounds.callActive ||
        _ringingDialogOpen ||
        _joiningRoom != null;
    if (busy()) return;
    try {
      final peer = await ProfileApi.fetchById(s.peerId);
      if (peer == null || busy()) return;
      final overlay = rootNavigatorKey.currentState?.overlay;
      if (overlay == null || !mounted) return;
      final from = s.peerId;
      // Sans pays, ou « réduire les animations » : la bannière à la place.
      if (countryIso2For(peer.country).isEmpty ||
          MediaQuery.disableAnimationsOf(context)) {
        MessageBanner.offer(MessageBannerIntent(
          conversationId: s.conversationId,
          peerId: from,
          senderName: peer.displayName.trim(),
          preview: AppStrings.t('banner_sent'),
        ));
        return;
      }
      MessageStamp.show(
        overlay,
        peer: peer,
        conversationId: s.conversationId,
        onOpen: () => NotificationRouter.submit({
          'type': 'message',
          'conversationId': s.conversationId,
          'senderId': from,
        }),
      );
    } catch (e) {
      debugPrint('message stamp failed: $e');
    }
  }

  /// Une demande peut être acceptée pendant que l'app est en arrière-plan : le
  /// temps réel est alors coupé. Au retour dans l'app, on relit mes amis.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Le temps passé sur un écran ne compte que l'app au premier plan.
    if (state == AppLifecycleState.resumed) {
      ScreenTime.resume();
      // De retour : le tampon pour le dernier message reçu entre-temps.
      if (_wasAway) unawaited(ChatUnread.catchUp());
      _wasAway = false;
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      ScreenTime.pause();
      _wasAway = true;
    }
    if (state == AppLifecycleState.resumed &&
        _friendsPrimed &&
        _friendsMyId.isNotEmpty) {
      unawaited(_refreshKnownFriends(_friendsMyId));
    }
  }

  /// Drives the horizontal swipe between tabs (Snapchat-style). Kept in sync
  /// with [NavTab.index]: nav-bar taps / routing animate it, swipes update
  /// [NavTab.index] via [PageView.onPageChanged].
  late final PageController _pageController =
      PageController(initialPage: NavTab.index.value);

  /// Les 4 onglets, construits UNE SEULE FOIS pour toute la durée de l'écran.
  ///
  /// Avant, cette liste était recréée à l'intérieur des `ValueListenableBuilder`
  /// des pastilles de non-lus (plus bas dans [build]) — donc à CHAQUE fois que
  /// l'un de ces compteurs changeait, pas seulement au changement d'onglet.
  /// Or arriver sur Messages marque justement la conversation comme lue, ce
  /// qui fait changer `ChatUnread.count`, ce qui reconstruisait toute la
  /// liste des pages — l'écran qu'on venait d'ouvrir redémarrait de zéro.
  /// Bug signalé le 2026-11-30 : « la page Messages se relance dès qu'on va
  /// dessus ».
  ///
  /// Ces 4 écrans ne dépendent que de [widget.translation] (stable pour toute
  /// la durée de vie de cet État) : aucune raison qu'ils soient recréés pour
  /// un compteur de badge qui ne les concerne pas.
  late final List<Widget> _pages = [
    ChatScreen(translation: widget.translation),
    const DiscoverScreen(),
    const FriendRequestsScreen(),
    const ProfileScreen(),
  ];

  /// Select a tab: update the shared index. Unread badges clear when the
  /// matching *content* is actually read (a thread opened, Demandes seen),
  /// not merely because the tab was tapped — landing on Messages with 17
  /// waiting in a row must still show on the nav icon.
  void _selectTab(int i) {
    NavTab.select(i);
    if (i == NavTab.demandes) {
      ReceivedActivityUnread.markSeen();
      unawaited(FriendRequestUnread.markSeen());
    }
  }

  @override
  void initState() {
    super.initState();
    // Au retour dans l'app, on relit mes amis (voir didChangeAppLifecycleState).
    WidgetsBinding.instance.addObserver(this);
    _subscribeIncomingCalls();
    // Route taps on push notifications (live-call invite, message, …).
    NotificationRouter.pending.addListener(_onNotificationIntent);
    ChatUnread.stamp.addListener(_maybeShowStamp);
    ChatUnread.count.addListener(_maybeAskNotifs);
    FriendRequestUnread.count.addListener(_maybeAskNotifs);
    NavTab.index.addListener(_maybeAskNotifs);
    AppBoot.splashGone.addListener(_maybeShowStamp);
    // Show the first-visit hint when the user opens their Profile tab.
    NavTab.index.addListener(_onNavTabChanged);
    ScreenTime.setTab(_tabName(NavTab.index.value));
    // A cold launch from a notification tap may have set an intent
    // before this shell mounted — handle it once after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onNotificationIntent();
      unawaited(_maybeShowStamp());
      // (The call "connecting" logo is warmed in main() — earlier than this
      // shell mounts, and on the call paths that never mount it at all.)
    });
  }

  /// Ouvre le fil que la notification de message désigne.
  ///
  /// Ouvrir le fil est ce qui efface sa ligne bleue : c'est
  /// `ChatThreadScreen` qui pose le point de lecture, pas nous — une seule
  /// route pour « ce fil est lu », quelle que soit la façon dont on y arrive.
  ///
  /// L'identifiant de conversation voyage dans la notification, mais on le
  /// recalcule à partir des deux identifiants quand il manque : les poussées
  /// d'une version antérieure ne le portaient pas, et une notification muette
  /// vaut mieux qu'un écran vide.
  Future<void> _openThreadFromPush(Map<String, dynamic> data) async {
    final senderId = data['senderId']?.toString() ?? '';
    if (senderId.isEmpty) return;
    try {
      final myId = await DeviceId.getOrCreate();
      if (myId.isEmpty) return;
      var convId = data['conversationId']?.toString() ?? '';
      if (convId.isEmpty) {
        final ids = [myId, senderId]..sort();
        convId = 'dm-${ids[0]}-${ids[1]}';
      }
      // La personne : ce que l'app sait déjà d'elle (la liste des messages l'a
      // lue), sinon une lecture courte qui ne lève pas. Toucher une
      // notification attendait un aller-retour avant d'ouvrir le fil, et une
      // lecture ratée ne l'ouvrait pas du tout.
      final peer = ProfileCache.get(senderId) ??
          await ProfileApi.fetchById(senderId)
              .timeout(const Duration(seconds: 3))
              .then<RemoteProfile?>((p) => p, onError: (_) => null);
      // Le navigateur peut ne pas être monté sur un lancement à froid depuis
      // la notification — même attente que le chemin d'appel entrant.
      NavigatorState? nav;
      for (var i = 0; i < 40; i++) {
        nav = rootNavigatorKey.currentState;
        if (nav != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (nav == null || !mounted) return;
      // Déjà dans un fil : le nouveau le REMPLACE, sinon « retour » ramenait
      // au fil d'avant (comme l'historique d'un navigateur) au lieu de la page
      // Messages. Seuls les fils sont retirés : un appel en cours reste.
      final previous = openChatThreadRoutes();
      final opened = nav.push<void>(
        chatThreadRoute(
          builder: (_) => ChatThreadScreen(
            conversationId: convId,
            // Notification de GROUPE (`grp-…`) : la page s'ouvre en mode groupe
            // (elle relit le groupe) ; le titre est le nom du groupe, pas celui
            // de l'auteur du message.
            title: convId.startsWith('grp-') &&
                    (data['groupName']?.toString().isNotEmpty ?? false)
                ? data['groupName'].toString()
                : ((peer?.displayName.trim().isNotEmpty ?? false)
                    ? peer!.displayName.trim()
                    : AppStrings.t('profile_anonymous')),
            peerDeviceId: senderId,
            // Déjà lue : l'en-tête du fil se peint sans attendre.
            peer: peer,
            translation: widget.translation,
          ),
        ),
      );
      for (final route in previous) {
        if (route.navigator == nav && route.isActive) nav.removeRoute(route);
      }
      await opened;
    } catch (e) {
      // Au pire on reste sur la liste, qui montre la ligne bleue.
      debugPrint('open thread from push failed: $e');
    }
  }

  /// Sends the shell to the screen a tapped notification points at.
  void _onNotificationIntent() {
    final intent = NotificationRouter.pending.value;
    if (intent == null || !mounted) return;
    switch (intent.type) {
      case 'match':
        // « Vous êtes amis » : la notification ouvre la discussion.
        final peerId = intent.data['peerId']?.toString() ?? '';
        if (peerId.isNotEmpty) {
          NavTab.select(NavTab.chat);
          unawaited(_openThreadFromPush({'senderId': peerId}));
        }
      case 'wave':
      case 'call_reminder':
        // Un signe 👋 ou un rappel d'appel : la conversation avec la personne.
        final from = (intent.data['senderId'] ?? intent.data['peerId'])
                ?.toString() ??
            '';
        NavTab.select(NavTab.chat);
        if (from.isNotEmpty) {
          unawaited(_openThreadFromPush({'senderId': from}));
        }
      case 'friend_request':
        // Une demande reçue : la page des demandes (pas encore de discussion).
        _selectTab(NavTab.demandes);
      case 'message':
      case 'reaction':
        // L'onglet Messages ET le fil concerné : on a touché la notification
        // de QUELQU'UN, pas « des messages en général ». S'arrêter à la liste
        // laissait faire à la main le geste qu'on venait déjà de faire.
        // `reaction` is the same door — a 👍 is not a new line, but tapping
        // it should still land in that conversation.
        NavTab.select(NavTab.chat);
        // Opening the thread is what marks THAT conversation read. Wiping
        // the global floor here used to extinguish the nav badge for every
        // other unread chat too — a tap on Lenny's notification left the
        // bar blank while Claire still had unread lines.
        unawaited(_openThreadFromPush(intent.data));
      case 'say_hello':
      case 'unread_message':
      case 'missed_call':
        // Meme porte que « message » : l'onglet Messages ET le fil concerne
        // (les donnees portent `senderId` = l'autre personne).
        NavTab.select(NavTab.chat);
        unawaited(_openThreadFromPush(intent.data));
      case 'official':
        // Une annonce de l'équipe Swayco : l'onglet Messages, puis la
        // conversation « Swayco ».
        NavTab.select(NavTab.chat);
        unawaited(() async {
          NavigatorState? nav;
          for (var i = 0; i < 40; i++) {
            nav = rootNavigatorKey.currentState;
            if (nav != null) break;
            await Future<void>.delayed(const Duration(milliseconds: 150));
          }
          if (nav == null || !mounted) return;
          await nav.push<void>(MaterialPageRoute<void>(
            builder: (_) => const OfficialThreadScreen(),
          ));
        }());
      case 'pending_requests':
        NavTab.select(NavTab.demandes);
      case 'boost_ending':
        NavTab.select(NavTab.profile);
      case 'profile_views':
        // « Nouvelles visites » : l'onglet Profil, puis la liste des vues.
        NavTab.select(NavTab.profile);
        unawaited(() async {
          NavigatorState? nav;
          for (var i = 0; i < 40; i++) {
            nav = rootNavigatorKey.currentState;
            if (nav != null) break;
            await Future<void>.delayed(const Duration(milliseconds: 150));
          }
          if (nav == null || !mounted) return;
          await nav.push<void>(MaterialPageRoute<void>(
            builder: (_) => const ProfileViewsScreen(),
          ));
        }());
      case 'weekly_recap':
      case 'special_left':
      case 'swipes_back':
      case 'country_open':
        NavTab.select(NavTab.discover);
      case 'online_broadcast':
        // "5 Japonaises en ligne" pull notification → open Discover ON that
        // country and gender. The plain feed buried them among everyone else.
        final country = '${intent.data['country'] ?? ''}'.trim();
        if (country.isNotEmpty) {
          discoverCountryRequest.value = (
            country: country,
            gender: '${intent.data['gender'] ?? 'f'}',
          );
        }
        NavTab.select(NavTab.discover);
      // 'incoming_call' needs no routing — the ring modal is shown by
      // the realtime subscription / poll whatever tab is open.
      // 'live_call' was the broadcast notification from the deleted
      // Random-call lobby; ignored if it still lands from a stale
      // push payload.
    }
    NotificationRouter.consume();
  }

  Future<void> _startFriendsWatch(String myId) async {
    if (!isSupabaseReady || myId.isEmpty) return;
    _friendsMyId = myId;
    await _refreshKnownFriends(myId);
    _friendsChannel = FriendshipApi.subscribeMine(
      userId: myId,
      onChange: () => _refreshKnownFriends(myId),
    );
    // Le temps réel du web peut perdre des événements.
    _friendsPollTimer = WebPoll.every(
      const Duration(seconds: 12),
      () => _refreshKnownFriends(myId),
    );
  }

  Future<void> _refreshKnownFriends(String myId) async {
    if (!mounted || myId.isEmpty) return;
    try {
      // Une lecture ratée ne change rien.
      final ids = await FriendshipApi.fetchMatchIds(myId);
      if (ids == null) return;
      // Revenue après la déconnexion (ou sous un autre compte) : ignorée.
      if (!mounted ||
          (Supabase.instance.client.auth.currentUser?.id ?? '') != myId) {
        return;
      }
      final fresh = ids.difference(_knownFriendIds);
      final changed =
          fresh.isNotEmpty || ids.length != _knownFriendIds.length;
      final primed = _friendsPrimed;
      _knownFriendIds = ids;
      _friendsPrimed = true;
      if (!primed || !changed) return;
      // A new confirmed friend may complete the `engaged_user` conditions.
      if (fresh.isNotEmpty) Attribution.checkEngaged();
      friendsChanged.value++;
    } catch (e) {
      debugPrint('friends watch failed: $e');
    }
  }

  Future<void> _subscribeIncomingCalls() async {
    if (!isSupabaseReady) return;
    final myId = await DeviceId.getOrCreate();
    if (!mounted || myId.isEmpty) return;
    _myCalleeId = myId;
    unawaited(_startFriendsWatch(myId));
    // iOS only: wire CallKit so an incoming call rings full-screen via a
    // VoIP push even when the app is killed. Accept → join the room;
    // decline → tell the caller (same path as the in-app dialog).
    unawaited(IosCallKit.start(
      userId: myId,
      onAccept: _onCallKitAccept,
      onDecline: _onCallKitDecline,
    ));
    // Kick the pending-requests watcher so the Demandes nav badge stays
    // live without waiting for the user to open the tab.
    unawaited(FriendRequestUnread.start(myId));
    // Same for received likes / photo-reactions — they also badge Demandes.
    unawaited(ReceivedActivityUnread.start(myId));
    _callsChannel = IncomingCallApi.subscribe(
      calleeId: myId,
      onCall: _handleIncomingCall,
    );
    // iOS cold-launch: the VoIP push already showed CallKit, but the realtime
    // INSERT that drives _handleIncomingCall fired before we subscribed above.
    // Sweep the still-ringing rows once so their cancel-watcher is armed (and a
    // ring the caller already gave up on is dismissed via the isEnded check).
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final pending = await IncomingCallApi.fetchPending(myId);
      for (final call in pending) {
        _watchCancelForCallKit(call);
      }
    }
    // Web realtime occasionally misses INSERT events (websocket drop,
    // tab throttling). Poll every 3s as a safety net so a missed
    // notification is at most ~3s late.
    _callPollTimer = WebPoll.every(const Duration(seconds: 3), () async {
      if (!mounted || _ringingDialogOpen) return;
      final pending = await IncomingCallApi.fetchPending(_myCalleeId);
      if (!mounted) return;
      for (final call in pending) {
        if (_handledCallIds.contains(call.id)) continue;
        _handleIncomingCall(call);
        // The dialog can only handle one ring at a time. Bail out and
        // let the next poll pick up any remaining ones once it closes.
        break;
      }
    });
  }

  /// Appels croisés : la personne qui m'appelle est celle que j'appelle en ce
  /// moment. Les deux appels visent la MÊME salle (nom symétrique) : on est
  /// déjà dans l'appel avec elle. On ne sonne pas, on ne décroche pas une
  /// seconde fois, et SURTOUT on ne refuse rien — un refus fermerait l'écran
  /// d'attente de l'autre, qui est justement dans notre salle. La sonnerie
  /// CallKit déjà affichée est retirée ; l'id est marqué traité AVANT, pour
  /// que l'événement « terminé » qu'iOS renvoie ne parte pas en refus.
  bool _swallowCrossedCall(String callId, String callerId) {
    final calling = CallLauncher.outgoingPeer;
    if (calling == null || callerId.isEmpty || callerId != calling) {
      return false;
    }
    _handledCallIds.add(callId);
    _endCallKitCancelSub(callId);
    unawaited(LocalNotifications.cancelIncomingCall());
    unawaited(IosCallKit.endCall(callId));
    debugPrint('[call] crossed call from $callerId — already in our room');
    return true;
  }

  Future<void> _handleIncomingCall(IncomingCall call) async {
    if (_swallowCrossedCall(call.id, call.callerId)) return;
    // En sourdine pour ce contact : on n'affiche rien, on ne fait pas sonner,
    // et on éteint le ringer de fond s'il s'est déclenché.
    if (MutedCalls.isMuted(call.callerId)) {
      _handledCallIds.add(call.id);
      unawaited(LocalNotifications.cancelIncomingCall());
      return;
    }
    // On iOS the incoming call is owned by CallKit (native full-screen via
    // VoIP push). Running the in-app dialog in parallel races it: when the
    // user answers in CallKit, this dialog's auto-decline timer fires and
    // broadcasts a spurious "declined", which makes the caller leave and the
    // just-joined call drop. So skip the dialog entirely on iOS — but still
    // watch for the caller cancelling, so CallKit stops ringing then too.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      _watchCancelForCallKit(call);
      return;
    }
    if (!mounted || _ringingDialogOpen) return;
    if (_handledCallIds.contains(call.id)) return;
    _handledCallIds.add(call.id);
    // Ignore a stale ring. If the row is older than the caller's ring window
    // it's a missed/abandoned call (e.g. a web caller closed the tab without
    // stamping ended_at) — don't pop the answer UI for it when the callee
    // opens / foregrounds the app long after.
    if (DateTime.now().difference(call.createdAt) >
        const Duration(seconds: 45)) {
      // Mais on éteint quand même le ringer de fond. Il sortait AVANT, et
      // c'était le seul cas où plus rien ne pouvait l'effacer : une sonnerie
      // périmée est précisément celle qui a eu le temps de s'afficher pendant
      // que l'app était morte, et sur Android elle n'est pas balayable. Ouvrir
      // l'app était le dernier recours de l'utilisateur, et il tombait ici.
      unawaited(LocalNotifications.cancelIncomingCall());
      return;
    }
    // The app is now in the foreground handling the call via the in-app
    // dialog — silence the full-screen background ringer if it fired.
    unawaited(LocalNotifications.cancelIncomingCall());
    // Le nom et la photo de qui appelle : ce que l'app sait déjà, sinon une
    // lecture COURTE qui ne lève jamais.
    //
    // Cette lecture était attendue sans borne propre (10 s) avant d'afficher
    // l'appel, et une lecture ratée faisait remonter l'exception : la fenêtre
    // d'appel ne s'ouvrait alors JAMAIS — l'appel étant déjà noté comme traité
    // deux lignes plus haut, rien ne la rouvrait. Un appel se perdait donc sur
    // un simple accroc réseau. Sans réponse en 2 s, on sonne quand même, avec
    // « Quelqu'un » : mieux vaut un appel sans nom qu'un appel manqué.
    var caller = ProfileCache.get(call.callerId);
    if (caller == null && isSupabaseReady) {
      caller = await ProfileApi.fetchById(call.callerId)
          .timeout(const Duration(seconds: 2))
          .then<RemoteProfile?>((p) => p, onError: (_) => null);
    }
    if (!mounted) return;
    _ringingDialogOpen = true;
    // Un appel passe devant le tampon du pays.
    MessageStamp.dismiss();
    final callerName = caller?.displayName.isNotEmpty == true
        ? caller!.displayName
        : AppStrings.t('incoming_someone');
    // Web only: vibrate + flash the tab title until the user answers /
    // dismisses. No-op on native (handled by the OS already).
    CallAlert.start(callerName: callerName);
    // Caller-cancel: if the caller hangs up before we answer, close this
    // ring dialog immediately instead of leaving it ringing until the local
    // 30 s timeout. Mirrors the callee→caller decline broadcast.
    BuildContext? dialogCtx;
    final cancelCh = IncomingCallApi.subscribeCancel(
      callId: call.id,
      onCancelled: () {
        final c = dialogCtx;
        if (c != null && c.mounted) Navigator.of(c).pop(false);
      },
    );
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        dialogCtx = ctx;
        return SwaycoIncomingCallDialog(
          callerName: callerName,
          callerAvatarUrl: caller?.avatarUrl,
          callerAvatarColor: caller?.avatarColor,
          beforeAccept: () {
            armCallAudio();
            armSpeechSynthesis();
          },
        );
      },
    );
    dialogCtx = null;
    unawaited(Supabase.instance.client.removeChannel(cancelCh));
    CallAlert.stop();
    _ringingDialogOpen = false;
    // Either side of the answer collapses the row so the caller knows.
    await IncomingCallApi.cancel(callId: call.id);
    // Declined (tapped "Refuser" or the ring auto-dismissed): tell the
    // caller so their waiting screen closes instead of ringing forever.
    if (accepted != true) {
      await IncomingCallApi.broadcastDecline(callId: call.id);
    }
    if (!mounted) return;
    if (accepted == true) {
      await _joinCallRoom(call);
    }
  }

  Future<void> _joinCallRoom(IncomingCall call) async {
    // Drop this join if one is already in flight or a call screen is up —
    // no matter which path fired it (CallKit accept, activeCalls() replay,
    // poll, realtime, or a caller re-ring). Without this the same iOS device
    // joins the room several times over → several participants + STT
    // sessions from one phone.
    if (_joiningRoom != null) {
      debugPrint('[call] join ignored — already joining/in ${_joiningRoom!}');
      return;
    }
    _joiningRoom = call.roomName;
    MessageStamp.dismiss();
    try {
      // Resolve my name + spoken language the SAME robust way the caller does
      // (local prefs → Supabase fallback). The old raw profile fetch could
      // mint a token with an empty sourceLang, leaving the OTHER side unable
      // to translate me — half of the "translation only reaches one person".
      final me = await CallLauncher.resolveMyIdentity();
      // Compte sans langue : le dernier choix fait pour un appel. Aucun des
      // deux : on entre quand même, et l'écran d'appel la demande par-dessus
      // les caméras (l'autre n'attend pas).
      // « Ne plus me demander » coché : la langue mémorisée, sans pop-up (sinon
      // l'écran d'appel pose la question, présélectionnée sur le compte).
      final savedCall = await UserPrefs.loadCallSpokenLang();
      final myLang = savedCall.dontAsk && savedCall.lang.isNotEmpty
          ? savedCall.lang
          : (me.sourceLang.isNotEmpty ? me.sourceLang : savedCall.lang);
      // Cold-launch retry: when the app is woken from a killed/backgrounded
      // state by a CallKit accept, iOS networking often isn't ready yet, so
      // the very first POST /livekit/token stalls and hits the 12s timeout
      // ("Can't join the call: livekit/token timed out"). The endpoint itself
      // is a few-ms local JWT mint — a timeout is always the request not
      // getting out, never the server being slow — so retry a couple of times
      // while the network wakes up instead of failing the whole answer.
      LiveKitTokenResponse? token;
      Object? lastErr;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          token = await fetchLiveKitToken(
            roomName: call.roomName,
            identity: 'u${DateTime.now().millisecondsSinceEpoch}',
            displayName: me.name,
            sourceLang: myLang,
          );
          break;
        } catch (e) {
          lastErr = e;
          debugPrint('[call] token attempt ${attempt + 1} failed: $e');
          await Future<void>.delayed(const Duration(milliseconds: 1200));
        }
      }
      if (token == null) throw lastErr ?? Exception('token_unavailable');
      final tok = token;
      // Navigate via the global navigator key, not `context`: on an iOS
      // CallKit accept this runs from a native event while the app may still
      // be backgrounded — or cold-launching from a killed state, where the
      // widget tree (and the navigator) isn't built yet. Previously we dropped
      // the push when the navigator wasn't ready, which is exactly the
      // "answered but never landed on the call screen" bug — so wait up to
      // ~6s for it to appear instead of giving up.
      NavigatorState? nav;
      for (var i = 0; i < 40; i++) {
        nav = rootNavigatorKey.currentState;
        if (nav != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (nav == null) return;
      await nav.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => CallScreen(
            wsUrl: tok.url,
            jwt: tok.token,
            roomName: tok.roomName,
            displayName: me.name,
            mySourceLang: myLang,
            // Incoming call: answer first, pick the spoken language once
            // the screen is up (the caller is waiting on the line).
            translation: widget.translation,
            // For the "call ended" summary card (peer PDP + flag).
            peerId: call.callerId,
          ),
        ),
      );
    } catch (e) {
      final ctx = rootNavigatorKey.currentContext;
      if (ctx == null) return;
      // ctx is fetched fresh here (not captured across the await), so it's safe.
      // ignore: use_build_context_synchronously
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          content: Text(AppStrings.t('cant_join_call', args: {'msg': '$e'})),
        ),
      );
    } finally {
      // Released once the CallScreen is popped (the await above returns on
      // pop) or the join failed — so the next real call can open a screen.
      _joiningRoom = null;
    }
  }

  /// iOS CallKit "Accept": the user answered from the native full-screen
  /// call UI (possibly straight from a killed app). The accept event only
  /// carries the call id, so we read the row back for the room name, join
  /// it, and dismiss the CallKit entry so it doesn't linger behind our own
  /// in-call screen.
  Future<void> _onCallKitAccept(String callId) async {
    if (callId.isEmpty) return;
    // Idempotency guard: on a cold launch, IosCallKit can fire this twice
    // for the same call — once from the replayed `activeCalls()` catch-up
    // and once from the `onEvent` stream if the native accept event still
    // lands after we've subscribed (a real race, not hypothetical). Without
    // this check both fired concurrently, joining the same room from two
    // separate Room() instances at once — which is what surfaced as a
    // ConcurrentModificationError deep in the LiveKit connect path.
    if (_handledCallIds.contains(callId)) return;
    // Don't let the realtime poll re-open the in-app dialog for the same
    // call we're already answering.
    _handledCallIds.add(callId);
    _endCallKitCancelSub(callId);
    // Prefer the room straight from the CallKit payload (no DB / auth
    // dependency); fall back to the incoming_calls row only if it's missing.
    final extra = await IosCallKit.extraFor(callId);
    var roomName = (extra['roomName'] ?? '').toString();
    var callerId = (extra['callerId'] ?? '').toString();
    if (roomName.isEmpty) {
      final call = await IncomingCallApi.fetchById(callId);
      if (call != null) {
        roomName = call.roomName;
        callerId = call.callerId;
      }
    }
    if (roomName.isEmpty) {
      unawaited(IosCallKit.endCall(callId));
      return;
    }
    // Accepté dans CallKit alors que j'appelle déjà cette personne : même
    // salle, on y est déjà. Pas de seconde connexion.
    if (CallLauncher.outgoingPeer != null &&
        callerId == CallLauncher.outgoingPeer) {
      unawaited(IosCallKit.endCall(callId));
      return;
    }
    // Mark the CallKit call connected (do NOT end it yet) so iOS keeps the
    // audio session alive for LiveKit — otherwise there's no sound. Our own
    // call screen shows under CallKit's banner.
    await IosCallKit.setConnected(callId);
    await _joinCallRoom(IncomingCall(
      id: callId,
      callerId: callerId,
      calleeId: _myCalleeId,
      roomName: roomName,
      createdAt: DateTime.now(),
    ));
    // The call screen has been closed (hung up) — now tear down CallKit.
    unawaited(IosCallKit.endCall(callId));
  }

  /// iOS-only: while CallKit rings, listen for the caller giving up (they hung
  /// up before pickup → `broadcastCancel`) and dismiss the native ring. Also
  /// covers the race where the cancel landed just before we subscribed, by
  /// re-checking the row's ended state once.
  final Map<String, RealtimeChannel> _callKitCancelSubs = {};

  void _watchCancelForCallKit(IncomingCall call) {
    if (call.id.isEmpty || _callKitCancelSubs.containsKey(call.id)) return;
    // A stale ring (older than the ring window) isn't ringing anymore.
    if (DateTime.now().difference(call.createdAt) >
        const Duration(seconds: 45)) {
      return;
    }
    final ch = IncomingCallApi.subscribeCancel(
      callId: call.id,
      onCancelled: () {
        unawaited(IosCallKit.endCall(call.id));
        _endCallKitCancelSub(call.id);
      },
    );
    _callKitCancelSubs[call.id] = ch;
    // Close the subscribe-after-broadcast race: if the caller already gave up
    // in the instant before we joined the channel, end CallKit right now.
    unawaited(() async {
      if (await IncomingCallApi.isEnded(call.id)) {
        unawaited(IosCallKit.endCall(call.id));
        _endCallKitCancelSub(call.id);
      }
    }());
  }

  void _endCallKitCancelSub(String callId) {
    final ch = _callKitCancelSubs.remove(callId);
    if (ch != null) {
      unawaited(Supabase.instance.client.removeChannel(ch));
    }
  }

  /// iOS CallKit "Decline" (or the ring timing out): close the row and tell
  /// the caller so their waiting screen stops ringing.
  Future<void> _onCallKitDecline(String callId) async {
    if (callId.isEmpty) return;
    if (_handledCallIds.contains(callId)) return;
    _handledCallIds.add(callId);
    _endCallKitCancelSub(callId);
    await IncomingCallApi.broadcastDecline(callId: callId);
    await IncomingCallApi.cancel(callId: callId);
    unawaited(IosCallKit.endCall(callId));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final ch in _callKitCancelSubs.values) {
      unawaited(Supabase.instance.client.removeChannel(ch));
    }
    _callKitCancelSubs.clear();
    _callPollTimer?.cancel();
    _pageController.dispose();
    NotificationRouter.pending.removeListener(_onNotificationIntent);
    ChatUnread.stamp.removeListener(_maybeShowStamp);
    ChatUnread.count.removeListener(_maybeAskNotifs);
    FriendRequestUnread.count.removeListener(_maybeAskNotifs);
    NavTab.index.removeListener(_maybeAskNotifs);
    _notifAskTimer?.cancel();
    AppBoot.splashGone.removeListener(_maybeShowStamp);
    MessageStamp.dismiss();
    NavTab.index.removeListener(_onNavTabChanged);
    ScreenTime.pause();
    _friendsPollTimer?.cancel();
    final friendsCh = _friendsChannel;
    if (friendsCh != null) {
      unawaited(Supabase.instance.client.removeChannel(friendsCh));
    }
    final ch = _callsChannel;
    if (ch != null) {
      unawaited(Supabase.instance.client.removeChannel(ch));
    }
    super.dispose();
  }

  /// Le nom d'un onglet dans les statistiques de temps passé.
  static String _tabName(int i) => switch (i) {
        NavTab.chat => 'chat',
        NavTab.discover => 'discover',
        NavTab.demandes => 'requests',
        NavTab.profile => 'profile',
        _ => 'tab_$i',
      };

  void _onNavTabChanged() {
    // Changer d'onglet remet la barre, rangée par le défilement ou non.
    NavChrome.show();
    final i = NavTab.index.value;
    ScreenTime.setTab(_tabName(i));
    // Keep the swipeable pager in sync with programmatic tab changes
    // (nav-bar taps, notification routing, pop-to-tab). Guarded so the
    // round-trip from a swipe (onPageChanged → NavTab.select → here) doesn't
    // re-animate to the page we're already on.
    if (_pageController.hasClients && _pageController.page?.round() != i) {
      final from = _pageController.page ?? i.toDouble();
      // Onglets non voisins : on SAUTE. Une animation traverserait les pages
      // intermédiaires, et `onPageChanged` les sélectionnait : aller de
      // Discover au Profil « ouvrait » Demandes et effaçait la pastille des
      // likes sans qu'on les ait vus.
      if ((from - i).abs() > 1) {
        _pageController.jumpToPage(i);
      } else {
        _pageController.animateToPage(
          i,
          duration: const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic,
        );
      }
    }
    if (i == NavTab.profile) _maybeShowProfileTip();
  }

  /// Whether the signed-in user already uploaded a Discover photo — when
  /// they have, the "add a photo" nudges are pointless and skipped.
  Future<bool> _hasDiscoverPhoto() async {
    if (!isSupabaseReady) return false;
    try {
      final uid = await DeviceId.getOrCreate();
      final me = await ProfileApi.fetchById(uid);
      return (me?.discoverPhotoUrl ?? '').isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Photo-nudge on the Profile tab. Shows on EVERY navigation into
  /// the Profile tab — and stops showing entirely once the user has
  /// actually uploaded a Discover photo. (The legacy one-shot
  /// `isProfileTipSeen` flag is no longer read; the discover-photo
  /// presence is the source of truth.) Re-fires only on tab-change
  /// events (NavTab.index listener), so a user who stays on the
  /// profile tab does not get the dialog re-shown.
  Future<void> _maybeShowProfileTip() async {
    if (NavTab.hasAddPhotoRequest) return;
    if (_tipBusy || !mounted) return;
    if (NavTab.index.value != NavTab.profile) return;
    if (await _hasDiscoverPhoto() || !mounted) return;
    if (NavTab.index.value != NavTab.profile) return;
    _tipBusy = true;
    await _showTip(
      title: AppStrings.t('tip_profile_here_title'),
      body: AppStrings.t('tip_profile_here_body'),
      buttonLabel: AppStrings.t('tip_got_it'),
      secondaryLabel: AppStrings.t('tip_later'),
      art: SwayTipArt.addsPile,
    );
    _tipBusy = false;
  }

  Future<bool?> _showTip({
    required String title,
    required String body,
    required String buttonLabel,
    String? secondaryLabel,
    SwayTipArt art = SwayTipArt.addsPile,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0x99050608),
      builder: (_) => SwayTipDialog(
        art: art,
        title: title,
        body: body,
        buttonLabel: buttonLabel,
        secondaryLabel: secondaryLabel,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Fond blanc + halo de marque posé UNE fois pour les 4 onglets (clair) ;
    // en sombre : le même #0E0E0E qu'avant.
    return SwaycoBackground(
      child: Scaffold(
      backgroundColor: SC.tabBg,
      extendBody: true,
      body: Builder(
        builder: (context) {
          return Stack(
            children: [
              // Swipe horizontally between tabs (Snapchat-style). Each page
              // is kept alive so its state (scroll position, the Discover
              // deck, subscriptions) survives a swipe away, exactly like the
              // old IndexedStack.
              //
              // `_pages` est un champ construit UNE FOIS (voir sa doc) : ni ce
              // PageView ni les pages elles-mêmes ne dépendent plus des
              // compteurs de badges ci-dessous — c'est précisément ce qui
              // empêchait Messages de redémarrer à chaque arrivée.
              // Parallaxe de la fermeture d'un fil : la page du dessous
              // avance au tiers de la vitesse du fil qui part. Sans elle, le
              // fil glisse sur une image figée et la transition fait pauvre.
              //
              // Le PageView est passé en `child:` et n'est donc JAMAIS
              // reconstruit quand la progression change — seul le
              // FractionalTranslation l'est. C'est la même précaution que
              // pour les badges ci-dessous : reconstruire le PageView
              // redémarre l'écran actif.
              //
              // Et il reste enveloppé en toutes circonstances, même à
              // l'arrêt : retirer le FractionalTranslation changerait la
              // forme de l'arbre et ferait perdre son état au PageView.
              ValueListenableBuilder<double>(
                valueListenable: chatThreadProgress,
                child: PageView(
                  controller: _pageController,
                  onPageChanged: _selectTab,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (final p in _pages) _KeepAlivePage(child: p),
                  ],
                ),
                builder: (context, progression, child) => FractionalTranslation(
                  // Le fil entre par la droite : la page du dessous recule donc
                  // vers la GAUCHE, comme sur iOS.
                  translation: Offset(-progression * kThreadParallax, 0),
                  child: child,
                ),
              ),
              // Barre rangée par le défilement / une carte : un tap
              // n'importe où la rappelle (sans bloquer ce qu'il touche).
              Positioned.fill(
                child: ValueListenableBuilder<bool>(
                  valueListenable: NavChrome.autoHidden,
                  builder: (context, auto, _) => auto
                      ? const NavTapRestore()
                      : const SizedBox.shrink(),
                ),
              ),
              Positioned(
                left: GlassNavBar.side,
                right: GlassNavBar.side,
                bottom: MediaQuery.paddingOf(context).bottom +
                    GlassNavBar.floatBottom,
                // A page can ask for the bottom of the screen (the Discover
                // info panel does): the bar slides out below.
                //
                // Les 4 ValueListenableBuilder qui suivent (onglet + 3
                // compteurs de badges) ne portent plus QUE sur cette barre —
                // avant, ils enveloppaient tout le Stack ci-dessus, donc
                // reconstruisaient le PageView (et redémarraient l'écran
                // actif) à chaque changement de badge. Signalé le
                // 2026-11-30 : « la page Messages se relance dès qu'on va
                // dessus » — arriver sur Messages marque la conversation lue,
                // ce qui changeait `ChatUnread.count`, ce qui reconstruisait
                // tout.
                child: ValueListenableBuilder<int>(
                  valueListenable: NavTab.index,
                  builder: (context, index, _) => ValueListenableBuilder<int>(
                    valueListenable: ChatUnread.count,
                    builder: (context, unread, _) => ValueListenableBuilder<int>(
                      valueListenable: FriendRequestUnread.count,
                      builder: (context, pending, _) => ValueListenableBuilder<int>(
                        valueListenable: ReceivedActivityUnread.count,
                        builder: (context, activity, _) => ValueListenableBuilder<bool>(
                          valueListenable: NavChrome.hidden,
                          builder: (context, hidden, child) {
                            // Rangée par le défilement / le glisser d'une
                            // carte : un peu plus lent que le panneau
                            // d'infos. « Réduire les animations » :
                            // instantané.
                            final auto = NavChrome.autoHidden.value;
                            final still =
                                MediaQuery.disableAnimationsOf(context);
                            final slideMs = auto ? 420 : 260;
                            return IgnorePointer(
                              ignoring: hidden,
                              child: AnimatedSlide(
                                offset: hidden
                                    ? const Offset(0, 1.8)
                                    : Offset.zero,
                                duration: still
                                    ? Duration.zero
                                    : Duration(milliseconds: slideMs),
                                curve: Curves.easeOutCubic,
                                // Rangée par le défilement : elle se
                                // RESSERRE de 45 % en descendant (largeur et
                                // icônes à 55 %, ancrée en bas au centre) et
                                // se rouvre à 100 % en remontant. Pas pour le
                                // panneau d'infos de Discover (autoHidden
                                // faux) : elle y glisse comme avant.
                                child: AnimatedScale(
                                  scale: auto && hidden ? 0.55 : 1.0,
                                  alignment: Alignment.bottomCenter,
                                  duration: still
                                      ? Duration.zero
                                      : Duration(milliseconds: slideMs),
                                  curve: Curves.easeOutCubic,
                                  child: AnimatedOpacity(
                                    opacity: hidden ? 0 : 1,
                                    duration: still
                                        ? Duration.zero
                                        : Duration(
                                            milliseconds: auto ? 300 : 200,
                                          ),
                                    child: child,
                                  ),
                                ),
                              ),
                            );
                          },
                          // Rebuild on every pager tick so the highlight pill
                          // glides with the swipe instead of snapping at the
                          // end.
                          child: AnimatedBuilder(
                            animation: _pageController,
                            builder: (context, _) {
                              final frac = _pageController.hasClients
                                  ? (_pageController.page ?? index.toDouble())
                                  : index.toDouble();
                              return GlassNavBar(
                                selected: index,
                                selectedFraction: frac,
                                unreadChat: unread,
                                unreadRequests: pending + activity,
                                onSelect: _selectTab,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // La poignée que laisse la barre rangée par le défilement : un
              // tap (ou un glissement vers le haut) la rappelle tout de
              // suite. Absente quand c'est le panneau d'infos de Discover qui
              // l'a cachée.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: NavChrome.handleZone,
                child: ValueListenableBuilder<bool>(
                  valueListenable: NavChrome.autoHidden,
                  builder: (context, auto, _) => IgnorePointer(
                    ignoring: !auto,
                    child: AnimatedOpacity(
                      opacity: auto ? 1 : 0,
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 250),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: NavChrome.show,
                        onVerticalDragEnd: (d) {
                          if ((d.primaryVelocity ?? 0) < -150) {
                            NavChrome.show();
                          }
                        },
                        child: Align(
                          alignment: const Alignment(0, 0.45),
                          child: Container(
                            width: 44,
                            height: 5,
                            decoration: BoxDecoration(
                              color: SC.light
                                  ? SC.brandBlueDeep.withValues(alpha: 0.35)
                                  : Colors.white.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // « Pas de connexion » : plein écran, par-dessus tout, quand il
              // n'y a aucun réseau depuis plus de 2 s. Un appel est une route
              // poussée au-dessus : il n'est jamais touché.
              const Positioned.fill(child: OfflineOverlay()),
            ],
          );
        },
      ),
    ),
    );
  }
}


/// Keeps a tab page alive while it's swiped off-screen in the [PageView],
/// so its state (scroll, subscriptions, the Discover deck position) is
/// preserved — matching the old IndexedStack behaviour.
class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});
  final Widget child;
  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
