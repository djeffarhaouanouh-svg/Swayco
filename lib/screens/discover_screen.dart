import 'dart:async';

import '../services/notif_enable_flow.dart';
import 'dart:math' as math;
import 'dart:math' show Random;

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import '../widgets/load_failed_view.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/ad_service.dart';
import '../services/analytics.dart';
import '../services/app_boot.dart';
import '../services/cached_image.dart';
import '../services/app_strings.dart';
import '../services/chat_api.dart';
import 'chat_thread_screen.dart';
import '../widgets/sent_confirmation.dart';
import '../widgets/scroll_coach_overlay.dart';
import '../services/swayco_sounds.dart';
import '../services/device_id.dart';
import '../services/friendship_api.dart';
import '../services/count_format.dart';
import '../services/globe_places.dart';
import '../services/languages.dart';
import '../services/like_undo.dart';
import '../services/locations.dart';
import '../services/local_notifications.dart';
import '../services/friends_changed.dart';
import '../services/persona_categories.dart';
import '../services/nav_chrome.dart';
import '../services/nav_tab.dart';
import '../services/profile_api.dart';
import '../services/supabase_service.dart';
import '../services/user_prefs.dart';
import '../services/web_poll.dart';
import '../theme/swayco_theme.dart';
import '../theme/swayco_palette.dart';
import '../widgets/ad_info_sheet.dart';
import '../widgets/country_silhouette.dart';
import '../widgets/discover_feed.dart';
import '../widgets/discover_globe.dart';
import '../services/fact_emojis.dart';
import '../widgets/info_bento.dart' show bentoLabelStyle;
import '../widgets/profile_info_card.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/interest_chip.dart';
import '../widgets/lottie_icon_transition.dart';
import '../widgets/popup_kit.dart' show popupDisplay;
import '../widgets/swayco_wordmark.dart';
import '../widgets/translated_profile_text.dart';
import '../widgets/voice_intro_player.dart';
import 'profile_screen.dart';
import '../services/friendly_error.dart';

/// Le fond du panneau déplié : opaque, un cran au-dessus du noir de la page —
/// assez pour qu'on voie où il commence quand il recouvre la photo, assez peu
/// pour rester du noir.

/// Marge latérale de la carte (handoff 3c).
const double _kCardInset = 14.0;

/// Width / height of the Discover card on THIS device (same maths as
/// [_DiscoverScreenState.build]: screen minus logo, country row, action row
/// and nav). Lets the photo cropper frame exactly what the card will show.
double discoverCardAspect(BuildContext context) {
  final mq = MediaQuery.of(context);
  // 74 : la hauteur qu'avait la rangée de pays sous la carte à glisser.
  final top = mq.padding.top + _DiscoverHeader.height + 74;
  final bottom = GlassNavBar.totalReservedHeight +
      mq.padding.bottom +
      _kActionPadV +
      _kActionSize +
      _kActionPadV;
  final h = mq.size.height - top - bottom;
  final w = mq.size.width - 2 * _kCardInset;
  if (h <= 0 || w <= 0) return 0.66;
  return w / h;
}

/// Rayon des coins de la carte photo (handoff 3c).
const double _kCardRadius = 32.0;
/// Diamètre des boutons ✕ / message / ❤.
const double _kActionSize = 58.0;

/// Respiration au-dessus et au-dessous de la rangée ✕ / message / ❤.
const double _kActionPadV = 16.0;

/// Le push « veut te matcher » d'un like part avec ce retard : le temps de
/// laisser « retour » reprendre le like avant que l'autre soit prévenu.
const Duration _kLikePushDelay = Duration(minutes: 3);

/// Surfaces pleines du handoff : bulles pays, bouton message.
Color get _kSurface =>
    SC.light
        ? const Color(0xFFF8F9FC)
        : (SC.classic ? const Color(0xFF1A1A1D) : const Color(0xFF161D30));

// ══════════════════════════════════════════════════════════════════════════════
// DiscoverScreen
// ══════════════════════════════════════════════════════════════════════════════

/// Ouvrir le fil sur un pays, depuis la notification « 3 Colombiennes en
/// ligne » : le pays tel qu'écrit en base (`Colombie`) et le genre annoncé
/// (`f` / `m`). Sans ça, le tap menait au fil mélangé, où ces profils étaient
/// noyés parmi tous les autres — « j'en vois 0 ». Consommé (remis à null) par
/// le Discover dès qu'il est prêt.
final ValueNotifier<({String country, String gender})?>
    discoverCountryRequest = ValueNotifier(null);

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key, this.backdrop = false});

  /// Posé derrière les pop-ups d'inscription : le vrai fil, mais en décor. Rien
  /// n'est compté comme vu, ni aide, ni pub, ni suivi.
  final bool backdrop;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

/// Messages envoyables à une même personne depuis sa carte.
const int _kCardMessages = 3;

class _DiscoverScreenState extends State<DiscoverScreen> {
  List<RemoteProfile> _profiles = const [];
  bool _feedLoading = true;

  /// Le chargement des profils a ÉCHOUÉ (réseau / serveur) — à ne pas confondre
  /// avec « il n'y a personne » (écran « Impossible de charger les profils »).
  bool _loadFailed = false;
  final List<({RemoteProfile profile, List<String> photos})> _cards = [];

  final _scroll = ScrollController();

  void _retryLoad() {
    setState(() {
      _loadFailed = false;
      _feedLoading = true;
    });
    if (_filtered) {
      _loadFeed(countries: _filterCountries);
    } else {
      _bootstrap();
    }
  }

  /// Mes amis : ils n'ont plus à être découverts, au chargement du fil.
  Set<String> get _friendIds => {
        for (final f in _myFriendships)
          if (f.status == 'accepted' && f.peerOf(_myId).isNotEmpty)
            f.peerOf(_myId),
      };

  void _rebuildCards() {
    _cards.clear();
    final friends = _friendIds;
    for (final p in _profiles) {
      if (friends.contains(p.id)) continue;
      // Le genre ne filtre que le deck des pays choisis ; sans pays, tout le
      // monde (un choix mémorisé ne doit pas rester appliqué en silence).
      if (_filtered && _gender == GenderFilter.homme && p.gender != 'm') continue;
      if (_filtered && _gender == GenderFilter.femme && p.gender != 'f') continue;
      var photos = p.photos.where((u) => u.isNotEmpty).toList();
      if (photos.isEmpty && p.discoverPhotoUrl.isNotEmpty) {
        photos = [p.discoverPhotoUrl];
      } else if (photos.isEmpty && p.avatarUrl.isNotEmpty) {
        photos = [p.avatarUrl];
      }
      if (photos.isNotEmpty) _cards.add((profile: p, photos: photos));
    }
    if (_cards.isNotEmpty && !_filtered) {
      UserPrefs.saveDiscoverDeck([for (final c in _cards) c.profile.id]);
    }
  }

  /// Reload today's cached deck by profile id (bypasses the live feed filter
  /// so "Recommencer" still works after everyone was liked).
  Future<bool> _hydrateCachedDeck() async {
    final ids = await UserPrefs.loadDiscoverDeckToday();
    if (ids.isEmpty || !isSupabaseReady) return false;
    try {
      final profiles = await ProfileApi.fetchByIds(ids);
      if (profiles.isEmpty) return false;
      final byId = {for (final p in profiles) p.id: p};
      final ordered = [
        for (final id in ids)
          if (byId[id] != null) byId[id]!,
      ];
      if (ordered.isEmpty) return false;
      if (!mounted) return false;
      setState(() {
        _profiles = ordered;
        _rebuildCards();
      });
      return _cards.isNotEmpty;
    } catch (e) {
      debugPrint('discover: hydrate cache failed: $e');
      return false;
    }
  }

  List<Friendship> _myFriendships = const [];

  /// Les likes que le cœur vient de changer, avant que la base ait répondu.
  final Map<String, bool> _likeOverride = {};

  /// Retirer un like, même touché avant que son envoi soit terminé.
  late final LikeUndo _likeUndo = LikeUndo(
    (id) => FriendshipApi.retractLike(meId: _myId, friendshipId: id),
  );

  Set<String> get _likedIds {
    final liked = <String>{
      for (final f in _myFriendships)
        if (f.status == 'accepted')
          f.peerOf(_myId)
        else if (f.requester == _myId)
          f.addressee,
    };
    for (final e in _likeOverride.entries) {
      e.value ? liked.add(e.key) : liked.remove(e.key);
    }
    return liked;
  }

  /// Les personnes à qui j'ai demandé d'être amis (ou déjà amies).
  Set<String> get _requestedIds => {
        ..._friendIds,
        ..._askedHere,
        for (final f in _myFriendships)
          if (f.requester == _myId && f.isFriendRequest) f.addressee,
      };
  final Set<String> _askedHere = {};

  Future<void> _addFriend(RemoteProfile peer) async {
    if (_requestedIds.contains(peer.id)) return;
    HapticFeedback.mediumImpact();
    SwaycoSounds.play(SwSound.like);
    setState(() => _askedHere.add(peer.id));
    try {
      // Un like parti il y a un instant doit être écrit avant d'être changé.
      await _likeUndo.turn(peer.id);
      final res = await _inTurn(
          peer.id,
          () => FriendshipApi.like(
              meId: _myId, peerId: peer.id, kind: 'friend'));
      Analytics.track('friend_request_sent', props: {
        'source': 'discover',
        'kind': res.matched ? 'match' : 'friend',
      });
      await _refreshFriendships();
    } catch (e) {
      debugPrint('discover: friend request failed: $e');
      if (!mounted) return;
      setState(() => _askedHere.remove(peer.id));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Timer? _pollTimer;
  String _myId = '';

  /// Countries picked on the globe filter bar (world-atlas keys, e.g.
  /// {'France', 'Germany'}), empty for the unfiltered deck. When non-empty the
  /// feed is reloaded filtered to those countries' spoken languages and today's
  /// deck state is NOT persisted (the filtered view is ephemeral).
  Set<String> _countryKeys = {};

  /// Qui je veux rencontrer (page 2 du globe) ; `mixte` = tout le monde.
  GenderFilter _gender = GenderFilter.mixte;
  bool get _filtered => _countryKeys.isNotEmpty || _onlineOnly;

  /// La bulle « En ligne » : ne montrer que les personnes en ligne. Se combine
  /// avec les pays. Éteint par défaut, jamais mémorisé.
  bool _onlineOnly = false;

  /// Les photos qui défilent dans la bulle (comptes IA en ligne, voir
  /// [ProfileApi.fetchOnlineFaces]). Vide : la bulle n'apparaît pas — sauf si le
  /// filtre est allumé, pour qu'on puisse l'éteindre.
  List<String> _onlineFaces = const [];

  Timer? _presenceTimer;

  Future<void> _loadOnlineFaces() async {
    if (widget.backdrop || !isSupabaseReady) return;
    final faces = await ProfileApi.fetchOnlineFaces(
      countries: _filterCountries,
      gender: switch (_gender) {
        GenderFilter.homme => 'm',
        GenderFilter.femme => 'f',
        GenderFilter.mixte => '',
      },
    );
    if (!mounted) return;
    setState(() => _onlineFaces = faces);
  }

  Future<void> _toggleOnline() async {
    HapticFeedback.selectionClick();
    setState(() => _onlineOnly = !_onlineOnly);
    Analytics.track('screen_view', props: {
      'screen': 'discover',
      'online_filter': _onlineOnly,
      'source': 'row',
    });
    await _loadFeed(countries: _filterCountries);
  }

  /// Tous les filtres (pays ET en ligne) : retour au fil entier.
  void _clearAllFilters() {
    if (_onlineOnly) setState(() => _onlineOnly = false);
    if (_countryKeys.isNotEmpty) {
      _clearCountryFilter();
    } else {
      _loadFeed(countries: null);
    }
  }

  /// Le fil est remélangé à chaque ouverture (il est relu et tiré au hasard à
  /// chaque lancement) ET toutes les deux heures si l'app reste ouverte.
  static const Duration _kRemixEvery = Duration(hours: 2);

  /// Quand le fil affiché a été tiré.
  DateTime _mixedAt = DateTime.now();

  /// Deux heures passées sur le même tirage : on en tire un autre, sans rien
  /// demander — mais jamais pendant qu'on écrit, ni quand l'onglet n'est pas
  /// celui qu'on regarde.
  void _maybeRemix() {
    if (widget.backdrop || _composing || _feedLoading || _myId.isEmpty) return;
    if (NavTab.index.value != NavTab.discover) return;
    if (DateTime.now().difference(_mixedAt) < _kRemixEvery) return;
    _mixedAt = DateTime.now();
    unawaited(_loadFeed(countries: _filterCountries));
  }

  /// `last_seen` vient du chargement du fil : au bout de trois minutes, tout le
  /// monde aurait l'air parti. Une fois par minute (onglet visible), on relit
  /// seulement l'état de présence des premières cartes, et la pastille « En
  /// ligne » reste vraie — elle disparaît quand la personne part vraiment.
  Future<void> _refreshPresence() async {
    if (widget.backdrop || !isSupabaseReady || _cards.isEmpty || _composing) {
      return;
    }
    final ids = [for (final c in _cards.take(40)) c.profile.id];
    try {
      final fresh = await ProfileApi.fetchByIds(ids);
      if (!mounted || fresh.isEmpty) return;
      final byId = {for (final p in fresh) p.id: p};
      RemoteProfile seen(RemoteProfile p) {
        final f = byId[p.id];
        return f == null
            ? p
            : p.copyWith(
                lastSeen: f.lastSeen,
                hideOnlineStatus: f.hideOnlineStatus,
              );
      }

      setState(() {
        _profiles = [for (final p in _profiles) seen(p)];
        for (var i = 0; i < _cards.length; i++) {
          _cards[i] = (profile: seen(_cards[i].profile), photos: _cards[i].photos);
        }
      });
    } catch (_) {
      // La présence est un confort : un échec réseau ne casse rien.
    }
  }

  // Ring+Arrow transition shown while the globe-filtered feed loads — hidden
  // once BOTH the clip has played through AND the feed has actually landed,
  // so a slow network doesn't cut the animation short.
  bool _showFilterTransition = false;
  // Numéro de la lecture en cours : la clé du clip change à chaque ajout de
  // pays, sinon un 2e appui pendant la lecture ne la rejouait pas (et son
  // `onComplete` ne revenait jamais).
  int _transitionRun = 0;
  bool _transitionAnimDone = false;
  bool _transitionFeedDone = false;

  void _maybeHideFilterTransition() {
    if (_transitionAnimDone && _transitionFeedDone && mounted) {
      setState(() => _showFilterTransition = false);
    }
  }

  List<String> get _filterCountries => _countryKeys
      .map(globeCountryDbName)
      .whereType<String>()
      .toSet()
      .toList();

  /// Opens the spinning-globe country picker (multi-select). A non-empty
  /// result reloads the feed filtered to those countries (the peer's actual
  /// `profiles.country`, not what they speak).
  Future<void> _openGlobe() async {
    // La barre native, dessinée sous le globe, cassait le flou de son panneau
    // du bas (bande grise) : rangée le temps du globe.
    NavChrome.hide();
    final res = await showGeneralDialog<GlobeResult>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => DiscoverGlobeSheet(
        // Aucun pays présélectionné : le filtre en cours ne se coche pas à la
        // réouverture, on choisit à nouveau.
        initial: const {},
        initialGender: _gender,
      ),
      // Plein écran : apparaît SUR PLACE (fondu + très léger zoom), sans
      // monter du bas.
      transitionBuilder: (_, anim, _, child) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1.0)
              .animate(CurvedAnimation(parent: anim, curve: Curves.easeOut)),
          child: child,
        ),
      ),
    );
    NavChrome.show();
    if (!mounted || res == null || res.countries.isEmpty) return;
    final keys = res.countries;
    setState(() {
      _countryKeys = keys;
      _gender = res.gender;
    });
    UserPrefs.saveDiscoverGender(res.gender.name);
    Analytics.track('screen_view', props: {
      'screen': 'discover',
      'country_filter': keys.join(','),
      'gender_filter': res.gender.name,
    });
    // Le feed se charge PENDANT le voyage (globe -> escales -> avion), qui
    // remplace l'ancien chargement Lottie ; un appui saute l'animation.
    final load = _loadFeed(countries: _filterCountries);
    // La pub plein ecran part des que l'avion a fini (ou au saut), AVANT la
    // fermeture de l'ecran : on ne voit plus la premiere carte puis la video.
    await playGlobeVoyage(context, keys, onFinishing: _showFilterAd);
    await load;
  }

  /// Full-screen ad when a country filter is applied (a bubble switched ON,
  /// or "Lancer" on the globe), while the filtered feed loads underneath.
  /// Capped (45 s), Pro-exempt and best-effort in AdService — the filter
  /// never waits on it. After an ad actually watched: "how to skip" the first
  /// time, then the "go Premium, no ads" sheet at most once a day.
  void _showFilterAd() {
    unawaited(AdService.showDiscoverInterstitial().then((shown) {
      if (shown && mounted) showAfterAdSheet(context);
    }));
  }

  void _clearCountryFilter() {
    if (_countryKeys.isEmpty) return;
    // Plus aucun pays = plus aucun filtre : le choix homme/femme du globe
    // repart aussi à « mixte » (sinon le deck restait coincé sur un seul
    // genre, et le bouton du globe le gardait coché).
    setState(() {
      _countryKeys = {};
      _gender = GenderFilter.mixte;
      _showFilterTransition = false;
    });
    UserPrefs.saveDiscoverGender(GenderFilter.mixte.name);
    _loadFeed(countries: null);
  }

  /// A bubble of the country row is a filter toggle: it REPLACES the selected
  /// country (one at a time from the row; the globe can still pick several),
  /// or removes it via its ✕. Switched off = back to the whole deck.
  Future<void> _toggleCountry(String key) async {
    HapticFeedback.selectionClick();
    final removing = _countryKeys.contains(key);
    if (removing) {
      final rest = {..._countryKeys}..remove(key);
      if (rest.isEmpty) {
        _clearCountryFilter();
        return;
      }
      setState(() => _countryKeys = rest);
    } else {
      // Un seul pays à la fois depuis la rangée : choisir une bulle remplace la
      // précédente (le globe, lui, reste multi-sélection).
      setState(() => _countryKeys = {key});
      _showFilterAd();
    }
    // The "Go" loader animation only when a country is ADDED — removing one
    // just reloads the deck quietly.
    if (!removing) {
      setState(() {
        _transitionRun++;
        _showFilterTransition = true;
        _transitionAnimDone = false;
        _transitionFeedDone = false;
      });
    }
    Analytics.track('screen_view', props: {
      'screen': 'discover',
      'country_filter': _countryKeys.join(','),
      'source': 'row',
    });
    await _loadFeed(countries: _filterCountries);
    if (!mounted) return;
    _transitionFeedDone = true;
    _maybeHideFilterTransition();
  }

  // ── Écrire depuis une carte ───────────────────────────────────────────────

  /// Depuis une carte : [_kCardMessages] messages par personne au plus. Au-delà,
  /// la suite se passe dans la conversation, qui s'ouvre à la place du champ.
  Future<bool> _canWrite(RemoteProfile peer) async {
    final ids = [_myId, peer.id]..sort();
    final conv = 'dm-${ids[0]}-${ids[1]}';
    final sent =
        await ChatApi.countSent(conv, _myId, upTo: _kCardMessages);
    if (!mounted) return false;
    if (sent >= _kCardMessages) {
      final name = peer.displayName.trim();
      unawaited(Navigator.of(context).push<void>(
        chatThreadRoute(
          builder: (_) => ChatThreadScreen(
            conversationId: conv,
            title: name.isEmpty ? AppStrings.t('profile_anonymous') : name,
            peerDeviceId: peer.id,
          ),
        ),
      ));
      return false;
    }
    return true;
  }
  Future<bool> _sendFromCard(RemoteProfile peer, String body) async {
    try {
      final mine = await ProfileApi.fetchById(_myId);
      final ids = [_myId, peer.id]..sort();
      await ChatApi.sendMessage(
        conversationId: 'dm-${ids[0]}-${ids[1]}',
        senderId: _myId,
        senderName: (mine?.displayName.trim().isNotEmpty ?? false)
            ? mine!.displayName.trim()
            : 'Moi',
        recipientId: peer.id,
        body: body,
        language: (mine?.language.trim().isNotEmpty ?? false)
            ? mine!.language.trim()
            : AppStrings.currentBcp47.value,
        recipientLang: peer.language,
      );
      Analytics.track('message_sent',
          props: {'source': 'discover_feed', 'type': 'text'});
      if (!mounted) return true;
      showSentConfirmation(context, AppStrings.t('dm_sent'));
      return true;
    } catch (e) {
      debugPrint('discover: message from card failed: $e');
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      return false;
    }
  }

  // ── Le cœur ───────────────────────────────────────────────────────────────

  /// Les écritures en cours par personne : like et demande d'ami passent l'un
  /// après l'autre, jamais deux insertions à la fois.
  final Map<String, Future<void>> _writes = {};

  Future<T> _inTurn<T>(String peerId, Future<T> Function() write) {
    final before = _writes[peerId] ?? Future<void>.value();
    final next = before.then((_) => write());
    _writes[peerId] = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  void _toggleLike(RemoteProfile peer) {
    // Déjà amis, ou demande d'ami envoyée : le cœur reste plein, et le retirer
    // effacerait la demande (c'est la même ligne).
    if (_requestedIds.contains(peer.id)) return;
    if (_likedIds.contains(peer.id)) {
      HapticFeedback.lightImpact();
      SwaycoSounds.play(SwSound.undo);
      setState(() {
        _likeOverride[peer.id] = false;
        _askedHere.remove(peer.id);
      });
      unawaited(_unlike(peer.id));
    } else {
      HapticFeedback.mediumImpact();
      SwaycoSounds.play(SwSound.like);
      setState(() => _likeOverride[peer.id] = true);
      unawaited(_likePeer(peer));
    }
  }

  Future<void> _likePeer(RemoteProfile peer) async {
    final slot = _likeUndo.begin(peer.id);
    try {
      await _likeUndo.turn(peer.id);
      final res = await _inTurn(
        peer.id,
        () => FriendshipApi.like(
          meId: _myId,
          peerId: peer.id,
          notifyDelay: _kLikePushDelay,
        ),
      );
      slot.complete(res.created && !res.matched ? res.friendship?.id : null);
      Analytics.track(
        'friend_request_sent',
        props: {'source': 'discover', 'kind': res.matched ? 'match' : 'like'},
      );
      if (!mounted) return;
      // Premier like : « On te prévient dès qu'elle ou il te répond » (une fois).
      if (!res.matched && res.friendship != null) {
        unawaited(NotifEnableFlow.askAfterFirstLike(context));
      }
      await _refreshFriendships();
    } catch (e) {
      if (!slot.isCompleted) slot.complete(null);
      debugPrint('discover: like failed: $e');
      if (!mounted) return;
      setState(() => _likeOverride.remove(peer.id));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> _unlike(String peerId) async {
    try {
      var withdrawn = await _likeUndo.undo(peerId);
      if (withdrawn == null) {
        // Un like d'avant : sa ligne est déjà connue.
        for (final f in _myFriendships) {
          if (f.requester == _myId &&
              f.addressee == peerId &&
              f.status == 'pending') {
            if (await FriendshipApi.retractLike(
                meId: _myId, friendshipId: f.id)) {
              withdrawn = f.id;
            }
          }
        }
      }
      if (!mounted) return;
      await _refreshFriendships();
    } catch (e) {
      debugPrint('discover: unlike failed: $e');
    }
  }

  // ── Fil ───────────────────────────────────────────────────────────────────

  bool _composing = false;

  void _onScrollMoved(ScrollMetrics m, double delta) {
    if (_composing || NavTab.index.value != NavTab.discover) return;
    final y = m.pixels;
    // Le rebond du bas n'est pas un mouvement de la personne.
    if (y <= m.maxScrollExtent) {
      if (y > 40 && delta > 2 && m.maxScrollExtent > 200) {
        NavChrome.hideAuto();
      } else if (y < 20 || delta < -2) {
        // La barre du bas revient en remontant (ici), d'un toucher, ou toute
        // seule après un moment sans défiler.
        NavChrome.show();
      }
    }
    NavChrome.showAfter(const Duration(seconds: 5));
  }

  /// Où le doigt s'est posé, pour reconnaître un simple toucher.
  Offset? _tapStart;

  void _onPointerUp(PointerUpEvent e) {
    final start = _tapStart;
    _tapStart = null;
    if (start == null || (e.position - start).distance > kTouchSlop) return;
    if (NavChrome.autoHidden.value) NavChrome.show();
  }

  /// Pendant qu'on écrit : seule la barre du bas s'efface.
  void _onComposing(bool open) {
    setState(() => _composing = open);
    open ? NavChrome.hide() : NavChrome.show();
  }

  void _onNavTab() {
    if (NavTab.index.value != NavTab.discover) {
      NavChrome.show();
      VoiceIntroPlayer.stopActive();
    } else {
      // De retour sur Discover après deux heures ou plus : un nouveau tirage.
      _maybeRemix();
    }
  }

  // Une carte publicitaire toutes les 2 à 6 cartes (retiré au sort après
  // chacune, pour que le rythme ne se devine pas). Pro : deux fois plus espacée.
  static final Random _adRng = Random();
  static int _nextAdGap() =>
      _adRng.nextInt(5) + 2;

  Future<void> _openProfile(RemoteProfile p) async {
    FocusManager.instance.primaryFocus?.unfocus();
    VoiceIntroPlayer.stopActive();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => ProfileScreen(userId: p.id)),
    );
    if (!mounted) return;
    if (!_composing) NavChrome.show();
    _likeOverride.remove(p.id);
    await _refreshFriendships();
  }

  /// Reloads the Discover feed, optionally filtered by peer [countries].
  Future<void> _loadFeed({required List<String>? countries}) async {
    if (_myId.isEmpty || !isSupabaseReady) return;
    setState(() {
      _feedLoading = true;
      _composing = false;
    });
    NavChrome.show();
    // Les pays ou le genre ont changé : d'autres visages.
    unawaited(_loadOnlineFaces());
    try {
      final feed = await ProfileApi.fetchDiscoverFeed(
        myId: _myId,
        countries: countries,
        onlyGender: switch (_gender) {
          GenderFilter.homme => 'm',
          GenderFilter.femme => 'f',
          GenderFilter.mixte => '',
        },
        onlineOnly: _onlineOnly,
      ).timeout(const Duration(seconds: 8));
      if (!mounted) return;
      _mixedAt = DateTime.now();
      setState(() {
        _profiles = feed;
        _rebuildCards();
        _feedLoading = false;
        _loadFailed = _cards.isEmpty && ProfileApi.lastDiscoverFeedFailed;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _precacheFirst();
      });
    } catch (e) {
      debugPrint('discover: _loadFeed(countries=$countries) failed: $e');
      if (mounted) {
        setState(() {
          _feedLoading = false;
          _loadFailed = _cards.isEmpty;
        });
      }
    }
  }

  /// Le décor de l'inscription : le compte n'a pas encore de profil, le fil du
  /// serveur ne lui rendrait rien.
  Future<void> _loadBackdrop() async {
    var feed = const <RemoteProfile>[];
    try {
      final id = await DeviceId.getOrCreate();
      feed = await ProfileApi.fetchBackdropProfiles(myId: id)
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('discover: backdrop failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _profiles = feed;
      // Pas de [_rebuildCards] : ce paquet ne doit pas devenir celui du jour.
      for (final p in feed) {
        final photos = p.photos.where((u) => u.isNotEmpty).toList();
        if (photos.isEmpty) photos.add(p.discoverPhotoUrl);
        _cards.add((profile: p, photos: photos));
      }
      _feedLoading = false;
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.backdrop) {
      _loadBackdrop();
      return;
    }
    Analytics.track('screen_view', props: {'screen': 'discover'});
    // Le genre choisi la derniere fois : applique au deck des qu'il est lu.
    UserPrefs.loadDiscoverGender().then((v) {
      final g = GenderFilter.values.asNameMap()[v] ?? GenderFilter.mixte;
      if (!mounted || g == _gender) return;
      setState(() {
        _gender = g;
        _rebuildCards();
      });
    });
    _bootstrap();
    discoverCountryRequest.addListener(_onCountryRequest);
    NavTab.index.addListener(_onNavTab);
    // La présence des cartes : chaque minute tant que l'onglet Discover est
    // celui qu'on regarde (voir [_refreshPresence]).
    _presenceTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (NavTab.index.value != NavTab.discover) return;
      _refreshPresence();
      _loadOnlineFaces();
      _maybeRemix();
    });
    _pollTimer = WebPoll.every(const Duration(seconds: 12), _refreshFriendships);
    friendsChanged.addListener(_refreshFriendships);
    // Warm up the "Discover" interstitial (shown when a country bubble is
    // switched on) in the background. Never blocks or throws on failure.
    unawaited(AdService.preload());
  }

  @override
  void dispose() {
    if (!widget.backdrop) NavChrome.show();
    _pollTimer?.cancel();
    _presenceTimer?.cancel();
    friendsChanged.removeListener(_refreshFriendships);
    discoverCountryRequest.removeListener(_onCountryRequest);
    NavTab.index.removeListener(_onNavTab);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refreshFriendships() async {
    if (_myId.isEmpty || !isSupabaseReady) return;
    try {
      final mine = await FriendshipApi.fetchMine(_myId);
      if (!mounted) return;
      setState(() {
        _myFriendships = mine;
        // La base dit désormais ce que le cœur avait annoncé.
        final stored = {
          for (final f in mine)
            if (f.status == 'accepted')
              f.peerOf(_myId)
            else if (f.requester == _myId)
              f.addressee,
        };
        _likeOverride.removeWhere((id, liked) => stored.contains(id) == liked);
      });
    } catch (_) {}
  }

  /// Le coach « fais défiler » : une seule fois, à la première arrivée dans le
  /// fil.
  bool _scrollCoach = false;

  Future<void> _maybeShowScrollCoach() async {
    if (_cards.length < 2 || await UserPrefs.isScrollCoachSeen()) return;
    if (!mounted ||
        NavTab.index.value != NavTab.discover) {
      return;
    }
    setState(() => _scrollCoach = true);
    NavChrome.hide();
  }

  void _closeScrollCoach() {
    if (!_scrollCoach) return;
    setState(() => _scrollCoach = false);
    NavChrome.show();
    unawaited(UserPrefs.markScrollCoachSeen());
  }

  /// Le premier chargement est fini : une demande de pays arrivée avant
  /// (notification touchée à froid) ne doit pas être écrasée par lui.
  bool _booted = false;

  void _onCountryRequest() {
    final req = discoverCountryRequest.value;
    if (req == null || !_booted || _myId.isEmpty) return;
    discoverCountryRequest.value = null;
    final want = req.country.trim().toLowerCase();
    String? key;
    for (final e in kGlobeCountries.entries) {
      if (e.value.dbName.toLowerCase() == want) key = e.key;
    }
    if (key == null) return; // pays absent du globe : le fil normal
    setState(() {
      _countryKeys = {key!};
      _gender = req.gender == 'm' ? GenderFilter.homme : GenderFilter.femme;
    });
    Analytics.track('screen_view', props: {
      'screen': 'discover',
      'country_filter': key,
      'gender_filter': _gender.name,
      'source': 'online_broadcast',
    });
    unawaited(_loadFeed(countries: _filterCountries));
  }

  void _markBooted() {
    _booted = true;
    unawaited(_loadOnlineFaces());
    _onCountryRequest();
  }

  Future<void> _bootstrap() async {
    final id = await DeviceId.getOrCreate();
    if (!mounted) return;
    setState(() => _myId = id);
    if (!isSupabaseReady || id.isEmpty) {
      setState(() => _feedLoading = false);
      AppBoot.markHomeReady();
      return;
    }
    try {
      final results = await Future.wait(<Future<Object>>[
        FriendshipApi.fetchMine(id),
        ProfileApi.fetchDiscoverFeed(myId: id),
      ]).timeout(const Duration(seconds: 8));
      if (!mounted) return;
      final friendships = results[0] as List<Friendship>;
      final feed = results[1] as List<RemoteProfile>;

      // La limite par jour n’existe plus : un ancien rappel encore programmé
      // sur ce téléphone est annulé.
      unawaited(LocalNotifications.cancelSwipesBackReminder());
      _mixedAt = DateTime.now();
      setState(() {
        _myFriendships = friendships;
        _profiles = feed;
        _rebuildCards();
      });

      // Live feed empty (everyone already liked) but we still have today's
      // deck cached → restore it.
      if (_cards.isEmpty) {
        final ok = await _hydrateCachedDeck();
        debugPrint('discover: feed empty, cache hydrate=$ok');
      }

      if (!mounted) return;
      setState(() {
        _feedLoading = false;
        _loadFailed = _cards.isEmpty && ProfileApi.lastDiscoverFeedFailed;
      });
      debugPrint('discover: feed=${feed.length} cards=${_cards.length}');
      AppBoot.markHomeReady();
      _markBooted();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _precacheFirst();
      });
      unawaited(_maybeShowScrollCoach());
    } catch (e) {
      debugPrint('discover: bootstrap failed: $e');
      // Last resort: show today's cached deck if the network timed out.
      await _hydrateCachedDeck();
      if (mounted) {
        setState(() {
          _feedLoading = false;
          _loadFailed = _cards.isEmpty;
        });
      }
      AppBoot.markHomeReady();
      if (mounted) _markBooted();
    }
  }

  void _precacheFirst() {
    if (!mounted) return;
    for (final c in _cards.take(6)) {
      // Le MÊME fournisseur que la carte (cachedImage), sinon le préchargement
      // remplit une entrée de cache que la carte ne lit jamais.
      precacheImage(
        cachedImage(c.photos.first),
        context,
        onError: (_, _) {},
      ).ignore();
    }
  }

  /// Bas du fil : remonter en haut.
  void _backToTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
    );
  }

  /// Empty-state Restart. A live refetch alone often returns [] once everyone
  /// is liked, hence the cached deck as a fallback.
  Future<void> _reset() async {
    if (_myId.isEmpty) return;
    await _loadFeed(countries: null);
    if (mounted && _cards.isEmpty) await _hydrateCachedDeck();
  }

  @override
  Widget build(BuildContext context) {
    final safeTop = MediaQuery.paddingOf(context).top;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    // La ligne du logo, avec un peu d'air : sans barre d'état (web) le filtre
    // rangé touchait le bord et était coupé.
    final headTop = math.max(safeTop + 4, 12.0);
    final rowTop = headTop + _DiscoverHeader.height;
    // Toute la zone (pays, filtre, fond du fil) est fixe désormais : plus de
    // repli au défilement (`_collapsed` ne pilote plus que la barre du bas).
    // Demandé le 2026-11-30 : « même le fond même la bulle, sa reste fixe ».
    final listTop = rowTop + _CountryRow.height;
    const filterSize = 60.0;
    final bottomSpace = math.max(
      130.0,
      GlassNavBar.totalReservedHeight + safeBottom + 24,
    );
    // Le bas des boutons de la carte : 9 points de jour au-dessus du haut
    // VISIBLE de la barre, le même sur toutes les plateformes (la barre sait
    // où elle est : voir [GlassNavBar.visibleTop]).
    final buttonsBottom = GlassNavBar.visibleTop(safeBottom) + 9;
    final Widget body;
    if (_feedLoading) {
      body = Center(
        child: CircularProgressIndicator(color: SC.fg, strokeWidth: 2),
      );
    } else if (_loadFailed && _cards.isEmpty) {
      body = LoadFailedView(onRetry: _retryLoad);
    } else if (_cards.isEmpty && widget.backdrop) {
      body = const SizedBox.shrink();
    } else if (_cards.isEmpty) {
      body = _Empty(
        onReset: _filtered ? _clearAllFilters : _reset,
        onChooseCountries: _openGlobe,
        body: _onlineOnly
            ? AppStrings.t('feed_online_empty')
            : (_filtered ? AppStrings.t('globe_filter_empty') : null),
      );
    } else {
      body = DiscoverFeed(
        controller: _scroll,
        entries: _cards,
        likedIds: _likedIds,
        onToggleLike: _toggleLike,
        onAddFriend: _addFriend,
        requestedIds: _requestedIds,
        onOpenProfile: _openProfile,
        canWrite: _canWrite,
        onSend: _sendFromCard,
        onComposing: _onComposing,
        onScrollMoved: _onScrollMoved,
        nextAdGap: widget.backdrop ? () => 1 << 30 : _nextAdGap,
        footer: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: _DiscoverDone(onRestart: _backToTop),
        ),
        bottomSpace: bottomSpace,
        onlineOnly: _onlineOnly,
        buttonsBottom: buttonsBottom,
        // La carte descend jusqu'à ce que ses boutons soient juste au-dessus de
        // la barre : 14 de marge en haut, 27 = la moitié des boutons qui
        // dépassent sous la carte.
        maxCardHeight: MediaQuery.sizeOf(context).height -
            (rowTop + _CountryRow.height) -
            14 -
            27 -
            buttonsBottom,
      );
    }

    // Plus de dégradé à nous : le fond (halo de marque en Sombre, noir pur en
    // Noir, halo clair en Clair) vient du shell, comme les autres onglets
    // ([SwaycoBackground], root_shell). Seul l'aperçu de l'onboarding
    // ([widget.backdrop]), posé hors du shell, le porte lui-même.
    final page = Stack(
          children: [
            // ── Logo + Pro ────────────────────────────────────────────────
            Positioned(
              top: headTop,
              left: 0,
              right: 0,
              child: const _DiscoverHeader(),
            ),

            // ── Le fil (ou l'écran d'attente / de fin) ────────────────────
            Positioned(
              top: listTop,
              left: 0,
              right: 0,
              bottom: 0,
              child: Listener(
                onPointerDown: (e) => _tapStart = e.position,
                onPointerUp: _onPointerUp,
                child: body,
              ),
            ),

            // ── Les pays ──────────────────────────────────────────────────
            // Fixe : ne se décale plus et ne s'efface plus au défilement
            // (c'était piloté par `collapsed`, comme le reste de l'en-tête).
            // Demandé le 2026-11-30 : « les pays bougent plus ».
            Positioned(
              top: rowTop,
              left: 0,
              right: 0,
              height: _CountryRow.height,
              child: _CountryRow(
                selected: _countryKeys,
                onCountry: _toggleCountry,
                onlineFaces: _onlineFaces,
                onlineOn: _onlineOnly,
                onOnline: _toggleOnline,
              ),
            ),

            // ── Le filtre (le globe) ──────────────────────────────────────
            // Fixe aussi : même bulle, même place, plus de repli au
            // défilement (voir le commentaire de `listTop` ci-dessus).
            Positioned(
              top: rowTop + 6,
              left: 16,
              width: filterSize,
              height: filterSize,
              child: _FilterButton(onTap: _openGlobe),
            ),

            if (_scrollCoach)
              Positioned.fill(
                child: Stack(
                  children: [
                    ScrollCoachOverlay(onDismiss: _closeScrollCoach),
                  ],
                ),
              ),

            // ── Transition "Go" du filtre globe — icône Ring+Arrow (SANS
            //    wordmark, contrairement au splash de boot) + un "Chargement"
            //    séparé. ───────────────────────────────────────────────────
            if (_showFilterTransition)
              Positioned.fill(
                child: Stack(
                  children: [
                    LottieIconTransition(
                      key: ValueKey(_transitionRun),
                      asset: 'assets/discover_filter_transition.json',
                      onComplete: () {
                        _transitionAnimDone = true;
                        _maybeHideFilterTransition();
                      },
                    ),
                    Align(
                      alignment: const Alignment(0, 0.6),
                      child: Text(
                        AppStrings.t('profile_loading'),
                        style: TextStyle(
                          color: SC.fg,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
    return Scaffold(
      backgroundColor: SC.tabBg,
      extendBody: true,
      body: widget.backdrop ? SwaycoBackground(child: page) : page,
    );
  }
}

/// Le bouton « filtre » : 60 px à gauche des pays, 40 px sur la ligne du logo
/// quand le fil est descendu. Il ouvre le globe.
class _FilterButton extends StatefulWidget {
  const _FilterButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_FilterButton> createState() => _FilterButtonState();
}

class _FilterButtonState extends State<_FilterButton> {
  @override
  void initState() {
    super.initState();
    // Les mêmes nombres que le globe : rien ne s'affiche avant leur arrivée.
    GlobePlaces.load({
      for (final e in kGlobeCountries.entries) e.value.dbName: e.key,
    }).then((_) {
      if (mounted) setState(() {});
    });
  }

  /// Tous les profils des pays du globe.
  int get _total => [
        for (final k in kGlobeCountries.keys)
          GlobePlaces.country(k)?.count ?? 0,
      ].fold(0, (a, b) => a + b);

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final total = _total;
    return Semantics(
      button: true,
      label: total > 0
          ? '${AppStrings.t('globe_filter_cta')}, '
              '${AppStrings.t('country_profiles_count', args: {'n': '$total'})}'
          : AppStrings.t('globe_filter_cta'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        // La pastille du total déborde en haut à droite du rond.
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: light ? const Color(0xFFF8F9FC) : const Color(0xFF0D1A3A),
            border: Border.all(color: const Color(0xFF2B8CFF), width: 2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x592B7FFF),
                blurRadius: 12,
                spreadRadius: -4,
                offset: Offset(0, 5),
              ),
            ],
          ),
          child: Center(
            child: Icon(
              Icons.tune_rounded,
              size: 30,
              color: light ? const Color(0xFF04123A) : Colors.white,
            ),
          ),
        ),
            if (total > 0)
              Positioned(
                top: -7,
                right: -4,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: _TotalChip(
                      text: formatCount(
                        total,
                        Locale(AppStrings.currentBcp47.value
                            .split(RegExp('[-_]'))
                            .first),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Le total des profils, en puce jaune sur le bouton du globe.
class _TotalChip extends StatelessWidget {
  const _TotalChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: SC.accent,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          height: 1,
          color: SC.onAccent,
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Header — le logo swaycø, seul (handoff 3c : pas de loupe)
// ══════════════════════════════════════════════════════════════════════════════

class _DiscoverHeader extends StatelessWidget {
  const _DiscoverHeader();

  /// Hauteur sous la safe area. Resserrée (52 → 43) pour que l'écart logo →
  /// bulles pays soit le même (≈ 16) que bulles pays → carte et carte →
  /// boutons ; le logo, lui, garde sa place (voir le padding du build).
  static const double height = 43.0;

  /// Le logo d'origine, taille et place d'origine, centré horizontalement
  /// dans la bande. (Le SVG du handoff a été retiré à la demande.)
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Centre à 20 px du haut de la bande, comme avant le resserrement
            // (43 − 3 = 40 de zone utile).
            // Le texte garde 40 px de haut (sinon le bas du « y » est rogne) ;
            // la remontee de 8 px se fait par translation, sans toucher a la place.
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 3),
              child: Transform.translate(
                offset: const Offset(0, -8),
                child: const SwaycoWordmark(adaptive: true),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Rangée de pays — « Filtrer » (le globe) + tous les pays du globe, en filtres
// ══════════════════════════════════════════════════════════════════════════════

/// La rangée, à droite du bouton filtre : TOUS les pays du globe
/// ([kGlobeCountries]) dans une bande qui défile. Chaque bulle est un filtre
/// qu'on allume / éteint ; plusieurs peuvent l'être à la fois.
///
/// Ordre : les pays sélectionnés d'abord, le DERNIER choisi en tête (on voit
/// tout de suite ce qu'on vient d'allumer), puis les autres dans l'ordre du
/// globe. La bande revient au début à chaque changement.
/// Diamètre des bulles de la rangée (sans libellé dessous : plus grandes).
const double _kBubble = 55.0;

/// Où la bande des pays commence : juste après le bouton filtre (16 + 60).
const double _kRowStart = 80.0;

/// Pour les tests : la rangée des pays toute seule.
@visibleForTesting
Widget buildCountryRowForTest({
  required Set<String> selected,
  required ValueChanged<String> onCountry,
  List<String> onlineFaces = const [],
  bool onlineOn = false,
  VoidCallback? onOnline,
}) =>
    _CountryRow(
      selected: selected,
      onCountry: onCountry,
      onlineFaces: onlineFaces,
      onlineOn: onlineOn,
      onOnline: onOnline ?? () {},
    );

class _CountryRow extends StatefulWidget {
  const _CountryRow({
    required this.selected,
    required this.onCountry,
    required this.onlineFaces,
    required this.onlineOn,
    required this.onOnline,
  });

  /// La bulle « En ligne » : les photos qui y défilent (vide : pas de bulle,
  /// sauf filtre allumé), son état, et son toucher.
  final List<String> onlineFaces;
  final bool onlineOn;
  final VoidCallback onOnline;

  /// Pays sélectionnés, dans l'ordre où ils l'ont été (Set à insertion
  /// ordonnée : le dernier ajouté est le dernier de l'itération).
  final Set<String> selected;
  final ValueChanged<String> onCountry;

  /// 6 dessus (le retrait des bulles) + bulle + 14 pour le compteur dessous.
  static const double height = 6 + _kBubble + 14;

  @override
  State<_CountryRow> createState() => _CountryRowState();
}

class _CountryRowState extends State<_CountryRow> {
  final _scroll = ScrollController();

  /// L'ordre des bulles est TIRÉ AU SORT à chaque ouverture (la rangée est
  /// recréée à chaque lancement de l'app) et toutes les deux heures si elle reste
  /// ouverte : plus jamais les mêmes pays au même endroit.
  static const Duration _kMixEvery = Duration(hours: 2);
  final math.Random _rng = math.Random();
  late List<String> _mix = _freshMix();
  DateTime _mixedAt = DateTime.now();
  Timer? _mixTimer;

  List<String> _freshMix() => kGlobeCountries.keys.toList()..shuffle(_rng);

  /// Les pays dans l'ordre de leur DERNIER TOUCHER (choix ou retrait), le plus
  /// récent en tête. Un pays décoché reste donc en tête — là où on vient de le
  /// toucher — au lieu de retomber à sa place d'origine. Les pays jamais
  /// touchés suivent, dans l'ordre normal.
  late final List<String> _recent = [
    ...widget.selected.where(kGlobeCountries.containsKey).toList().reversed,
  ];

  @override
  void initState() {
    super.initState();
    // Les nombres des puces sont ceux du globe : même chargement, même source
    // (vue country_counts, ou le décompte local). Rien ne s'affiche avant.
    GlobePlaces.load({
      for (final e in kGlobeCountries.entries) e.value.dbName: e.key,
    }).then((_) {
      if (mounted) setState(() {});
    });
    // Deux heures passées sur le même ordre : on le tire de nouveau (la sélection
    // en cours reste en tête).
    _mixTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (DateTime.now().difference(_mixedAt) < _kMixEvery) return;
      setState(() {
        _mix = _freshMix();
        _mixedAt = DateTime.now();
        _recent
          ..clear()
          ..addAll(
            widget.selected.where(kGlobeCountries.containsKey).toList().reversed,
          );
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  int _countOf(String key) => GlobePlaces.country(key)?.count ?? 0;

  bool get _showOnline => widget.onlineFaces.isNotEmpty || widget.onlineOn;

  /// La bulle « En ligne » : un rond de 55 à anneau « story » (bleu → cyan), un
  /// liseré de la couleur du fond, puis les visages qui défilent. Dessous :
  /// « En ligne », jamais un nombre. Allumée : une petite croix pour l'éteindre,
  /// comme un pays choisi.
  Widget _onlineItem() {
    final on = widget.onlineOn;
    final bg = SwaycoPalette.of(context).bg;
    final circle = Container(
      width: _kBubble,
      height: _kBubble,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [SC.brandBlueDeep, SC.brandCyan],
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(shape: BoxShape.circle, color: bg),
        child: ClipOval(
          child: widget.onlineFaces.isEmpty
              // Filtre allumé, personne en ligne : pas de visage, mais la bulle
              // reste pour qu'on puisse l'éteindre.
              ? ColoredBox(
                  color: _kSurface,
                  child: Center(
                    child: Icon(Icons.bolt_rounded,
                        size: 24, color: SC.brandCyan),
                  ),
                )
              : _OnlineFaces(urls: widget.onlineFaces),
        ),
      ),
    );
    return _RowItem(
      key: const ValueKey('online'),
      label: AppStrings.t('online_now'),
      onTap: () {
        if (!on) widget.onOnline();
      },
      bubble: SizedBox(
        width: _kBubble,
        height: _kBubble,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            circle,
            // « En ligne » à la place du compteur des pays : toujours visible.
            Positioned(
              left: -8,
              width: _kBubble + 16,
              top: _kBubble + 11 - 17,
              height: 17,
              child: IgnorePointer(
                child: Center(
                  child: Text(
                    AppStrings.t('online_now'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: SC.light
                          ? const Color(0xD904123A)
                          : const Color(0xD9FFFFFF),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
                ),
              ),
            ),
            if (on)
              Positioned(
                top: 0,
                right: 0,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onOnline,
                  child: Semantics(
                    button: true,
                    label: AppStrings.t('cancel'),
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Align(
                        alignment: Alignment.topRight,
                        child: Container(
                          width: 17,
                          height: 17,
                          decoration: BoxDecoration(
                            color: _kSurface,
                            shape: BoxShape.circle,
                            border: Border.all(color: SC.accent, width: 1.5),
                          ),
                          child: Icon(
                            Icons.close_rounded,
                            color: SC.accentFg,
                            size: 11,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Le pays sous le doigt (appui) ou sous la souris (survol). Tant qu'il y en
  /// a un, TOUS les compteurs de la rangée sont visibles.
  String? _peek;

  void _setPeek(String key, bool on) {
    if (on) {
      if (_peek == key) return;
      setState(() => _peek = key);
    } else if (_peek == key) {
      setState(() => _peek = null);
    }
  }

  String _format(int n) => formatCount(
        n,
        Locale(AppStrings.currentBcp47.value.split(RegExp('[-_]')).first),
      );

  String _countLabel(int n) =>
      AppStrings.t('country_profiles_count', args: {'n': '$n'});

  void _touch(Iterable<String> keys) {
    for (final k in keys) {
      if (!kGlobeCountries.containsKey(k)) continue;
      _recent.remove(k);
      _recent.insert(0, k);
    }
  }

  @override
  void didUpdateWidget(_CountryRow old) {
    super.didUpdateWidget(old);
    // Ajoutés d'abord (dans l'ordre où ils ont été choisis), puis retirés : le
    // dernier pays touché passe en première position, choisi ou décoché.
    _touch(widget.selected.where((k) => !old.selected.contains(k)));
    _touch(old.selected.where((k) => !widget.selected.contains(k)));
    // Une sélection vient de changer : le pays choisi est passé en tête —
    // on y ramène la bande pour qu'il reste sous les yeux.
    if (old.selected.length != widget.selected.length ||
        old.onlineOn != widget.onlineOn ||
        !old.selected.containsAll(widget.selected)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _mixTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// En dessous de ce nombre de comptes, un pays passe au fond de la rangée.
  static const _kMinCountryCount = 15;

  List<String> get _orderedKeys {
    // Dans l'ordre du tirage ([_mix]), pas dans celui du globe.
    final rest = [
      for (final k in _mix)
        if (!_recent.contains(k)) k,
    ];
    return [
      ..._recent,
      for (final k in rest)
        if (_countOf(k) >= _kMinCountryCount) k,
      for (final k in rest)
        if (_countOf(k) < _kMinCountryCount) k,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final keys = _orderedKeys;
    return SizedBox(
      height: _CountryRow.height,
      // La bande commence à droite du bouton filtre : les bulles disparaissent
      // là, sans ressortir sous lui (leur compteur dépassait en dessous).
      child: Padding(
        padding: const EdgeInsets.only(left: _kRowStart),
        child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(88 - _kRowStart, 6, 20, 0),
              // La bulle « En ligne » s'ajoute aux pays, TOUJOURS la première.
              itemCount: keys.length + (_showOnline ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) {
                if (_showOnline && i == 0) return _onlineItem();
                final key = keys[_showOnline ? i - 1 : i];
                final code = kGlobeCountries[key]!.code;
                final on = widget.selected.contains(key);
                // Liseré de verre (blanc 20 %) d'1 px : juste de quoi détacher
                // la bulle du fond, choisie ou non ; c'est « Filtrer » qui porte
                // l'anneau en dégradé.
                // Choisie : l'anneau passe au bleu de la marque (2 px).
                final circle = Container(
                    width: _kBubble,
                    height: _kBubble,
                    padding: EdgeInsets.all(on ? 2 : 1),
                    decoration: BoxDecoration(
                      color: on
                          ? null
                          : (SC.light
                              ? const Color(0x2404123A)
                              : SC.glassBorderStrong),
                      gradient: on ? SC.brandGradient : null,
                      shape: BoxShape.circle,
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: _kSurface,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      // La silhouette remplit le rond et c'est la BULLE qui la
                      // rogne : elle en fait partie, pas posée dessus.
                      clipBehavior: Clip.antiAlias,
                      child: CountrySilhouette(
                        geoName: key,
                        iso2: code,
                        size: 44,
                      ),
                    ),
                  );
                return _RowItem(
                  // La clé suit le pays, pas sa place : quand l'ordre
                  // change, chaque bulle garde sa silhouette déjà chargée.
                  key: ValueKey(key),
                  label: _countOf(key) > 0
                      ? '${AppStrings.t('country_$code')}, '
                          '${_countLabel(_countOf(key))}'
                      : AppStrings.t('country_$code'),
                  // Un tap CHOISIT ce pays (et retire le précédent). Retirer
                  // passe par la petite croix, jamais par un tap sur la bulle.
                  onTap: () {
                    if (!on) widget.onCountry(key);
                  },
                  onPeek: (v) => _setPeek(key, v),
                  bubble: SizedBox(
                    width: _kBubble,
                    height: _kBubble,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        circle,
                        // Compteur : centré sous le rond, 8 px en dessous ; il
                        // reste dans la respiration de _CountryRow.height.
                        Positioned(
                          // Ancré sur le rond (la case, elle, prend toute la
                          // hauteur de la liste) : presque entièrement SOUS
                          // la bulle, 11 px en dessous (la silhouette ne laisse
                          // que 5,5 px de marge au bas du rond).
                          left: 0,
                          width: _kBubble,
                          top: _kBubble + 11 - 17,
                          height: 17,
                          child: IgnorePointer(
                            child: Center(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 150),
                                // Doigt ou souris sur UNE bulle : tous les compteurs
                                // s'affichent ensemble.
                                child: _peek != null && _countOf(key) > 0
                                    ? _CountCapsule(
                                        key: const ValueKey('count'),
                                        text: _format(_countOf(key)),
                                      )
                                    : const SizedBox.shrink(
                                        key: ValueKey('none'),
                                      ),
                              ),
                            ),
                          ),
                        ),
                        if (on)
                          Positioned(
                            top: 0,
                            right: 0,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => widget.onCountry(key),
                              child: Semantics(
                                button: true,
                                label: AppStrings.t('cancel'),
                                // Zone de tap 40, dessin 17 dans le coin : un tap
                                // sur une bulle déjà choisie ne fait rien d'autre,
                                // donc la zone peut mordre largement sur le rond.
                                child: SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: Align(
                                    alignment: Alignment.topRight,
                                    child: Container(
                                      width: 17,
                                      height: 17,
                                      decoration: BoxDecoration(
                                        color: _kSurface,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: SC.accent,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.close_rounded,
                                        color: SC.accentFg,
                                        size: 11,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
      ),
    );
  }
}

/// Les visages de la bulle « En ligne » : de 3 à 5 photos qui défilent en fondu,
/// chacune ~3 s, fondu de 0,5 s, en boucle ; la suivante est préchargée (la
/// maquette disait 1,8 s : trop rapide à l'œil, ralenti le 2026-12-17). Une
/// seule photo : elle ne bouge pas. « Réduire les animations » : la première
/// reste fixe.
class _OnlineFaces extends StatefulWidget {
  const _OnlineFaces({required this.urls});

  final List<String> urls;

  @override
  State<_OnlineFaces> createState() => _OnlineFacesState();
}

class _OnlineFacesState extends State<_OnlineFaces>
    with SingleTickerProviderStateMixin {
  static const Duration _period = Duration(milliseconds: 3500); // 3 s + fondu
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
    value: 1,
  );
  Timer? _timer;
  int _index = 0;
  int _prev = -1;

  ImageProvider<Object> _provider(String url) =>
      cachedImage(url, decodeWidth: decodeWidthFor(context, _kBubble));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restart();
  }

  @override
  void didUpdateWidget(_OnlineFaces old) {
    super.didUpdateWidget(old);
    if (old.urls.join('|') != widget.urls.join('|')) {
      _index = 0;
      _prev = -1;
      _fade.value = 1;
      _restart();
    }
  }

  void _restart() {
    _timer?.cancel();
    _timer = null;
    if (widget.urls.length < 2 || MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    _precacheNext();
    _timer = Timer.periodic(_period, (_) {
      if (!mounted) return;
      setState(() {
        _prev = _index;
        _index = (_index + 1) % widget.urls.length;
      });
      _fade.forward(from: 0);
      _precacheNext();
    });
  }

  void _precacheNext() {
    final next = widget.urls[(_index + 1) % widget.urls.length];
    precacheImage(_provider(next), context).catchError((_) {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  Widget _photo(String url) => Image(
        image: _provider(url),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(color: _kSurface),
      );

  @override
  Widget build(BuildContext context) {
    final urls = widget.urls;
    if (urls.isEmpty) return ColoredBox(color: _kSurface);
    final i = _index.clamp(0, urls.length - 1);
    return AnimatedBuilder(
      animation: _fade,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          // La précédente reste dessous le temps du fondu : pas de flash.
          if (_prev >= 0 && _prev < urls.length && _fade.value < 1)
            _photo(urls[_prev]),
          Opacity(opacity: _fade.value, child: _photo(urls[i])),
        ],
      ),
    );
  }
}

/// Le nombre de profils d'un pays, sous sa bulle (design C). Blanc sur bleu
/// nuit, liseré de la couleur du fond pour la détacher du rond. Aucun point
/// d'état : ce sont des profils, pas des gens en ligne.
class _CountCapsule extends StatelessWidget {
  const _CountCapsule({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    // Jamais plus large que la bulle (50), 6 px entre deux bulles.
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _kBubble),
      child: Container(
        height: 17,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF1B2A55),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: SC.bgDeep, width: 1.5),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.person_rounded, size: 10, color: Colors.white),
              const SizedBox(width: 2),
              Text(
                text,
                maxLines: 1,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  height: 1,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RowItem extends StatelessWidget {
  const _RowItem({
    super.key,
    required this.bubble,
    required this.label,
    required this.onTap,
    this.onPeek,
  });

  final Widget bubble;
  final String label;
  final VoidCallback onTap;

  /// Appelé avec true quand un doigt appuie ou que la souris survole la case,
  /// false quand il la quitte. Null : la case n'a pas de compteur à montrer.
  final ValueChanged<bool>? onPeek;

  @override
  Widget build(BuildContext context) {
    // Plus aucun nom sous les bulles, même choisies : la silhouette parle
    // d'elle-même et la croix jaune dit ce qui filtre. Le nom reste lu par
    // le lecteur d'écran.
    final item = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 60,
        child: Semantics(label: label, button: true, child: bubble),
      ),
    );
    final peek = onPeek;
    if (peek == null) return item;
    // Listener (et non un geste) : il ne joue pas dans l'arène, donc ni le tap
    // ni le défilement de la rangée ne changent.
    return MouseRegion(
      onEnter: (_) => peek(true),
      onExit: (_) => peek(false),
      child: Listener(
        onPointerDown: (_) => peek(true),
        onPointerUp: (_) => peek(false),
        onPointerCancel: (_) => peek(false),
        child: item,
      ),
    );
  }
}

/// Le panneau que la carte déplie : un PASSEPORT. Il monte fermé (une couverture
/// au dégradé de marque le recouvre), la couverture s'ouvre sur sa charnière
/// gauche, puis les pages se remplissent bloc après bloc et le tampon du pays
/// vient frapper. Il reste DANS la carte et se rabat d'un glissement vers le
/// bas. À la fermeture : aucune mise en scène, tout disparaît.
class ProfileInfoPanel extends StatefulWidget {
  const ProfileInfoPanel({
    super.key,
    required this.profile,
    required this.onClose,
    required this.open,
    this.hideFlag = false,
    this.bandInsetRight = 0,
    this.animateOnMount = false,
    this.bottomPadding = 96,
    this.alwaysScrollable = true,
    this.onContentHeight,
    this.fillFreeSpace = true,
  });

  /// Sans bio, la carte d'infos s'étire pour remplir la place libre du panneau.
  /// Faux dans la visionneuse du profil d'un pair : étirer ne sert à rien chez
  /// quelqu'un qui n'a presque rien.
  final bool fillFreeSpace;

  /// Hauteur dont le panneau a besoin pour montrer tout son contenu sans
  /// défiler (chrome compris). La visionneuse s'en sert pour n'agrandir le
  /// passeport que s'il y a beaucoup à afficher.
  final ValueChanged<double>? onContentHeight;

  /// Joue la mise en scène du Discover (couverture qui s'ouvre, blocs qui
  /// apparaissent, tampon) dès que le panneau est monté, même s'il est déjà
  /// `open` : le passeport du profil d'un pair.
  final bool animateOnMount;

  /// Marge sous le contenu : 96 sur la carte (la place des boutons ✕ / ❤), moins
  /// dans la visionneuse qui n'en a pas.
  final double bottomPadding;

  /// Faux : le contenu ne défile que s'il dépasse (le passeport du profil d'un
  /// pair est assez haut pour tenir sans défiler).
  final bool alwaysScrollable;

  /// Place laissée libre à droite du bandeau « SWAYCØ · PASSEPORT » (la
  /// visionneuse y pose son bouton ✕).
  final double bandInsetRight;

  final RemoteProfile profile;

  /// Vrai quand le panneau est déplié : c'est ce qui déclenche le passeport.
  final bool open;

  /// Aperçu de MA carte : pas de drapeau (on voit celui des autres, pas le sien).
  final bool hideFlag;
  final VoidCallback onClose;

  @override
  State<ProfileInfoPanel> createState() => _ProfileInfoPanelState();
}

/// Coins du passeport : 28 en haut, ceux de la carte en bas — le panneau
/// epouse le cadre au lieu de laisser deborder des angles carres.
const BorderRadius _kPassportRadius = BorderRadius.only(
  topLeft: Radius.circular(28),
  topRight: Radius.circular(28),
  bottomLeft: Radius.circular(_kCardRadius),
  bottomRight: Radius.circular(_kCardRadius),
);

class _ProfileInfoPanelState extends State<ProfileInfoPanel>
    with SingleTickerProviderStateMixin {
  /// Toute la mise en scène sur UN contrôleur : couverture à 350 ms (950 ms de
  /// rotation), blocs de 550 ms à 1,65 s, tampon à 1,5 s.
  static const int _totalMs = 2000;
  late final AnimationController _ctl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: _totalMs),
  );

  /// Distance parcourue vers le bas depuis le début du geste. Fermer sur le
  /// seul élan demandait un coup sec : un glissement lent, celui qu'on fait
  /// quand on croit scroller, mourait à zéro de vélocité et le panneau
  /// restait planté là.
  double _dragDy = 0;

  final GlobalKey _contentKey = GlobalKey();
  double _lastReported = 0;

  /// Mesure le contenu (hauteur naturelle de la colonne) après chaque image et
  /// rapporte la hauteur totale nécessaire : poignée + bandeau + marges + contenu.
  void _reportContentHeight() {
    final cb = widget.onContentHeight;
    if (cb == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final h = _contentKey.currentContext?.size?.height;
      if (h == null) return;
      // 22 (poignée) + 30 (bandeau) + 14 (marge haute) + marge basse.
      final needed = h + 22 + 30 + 14 + widget.bottomPadding;
      if ((needed - _lastReported).abs() > 1) {
        _lastReported = needed;
        cb(needed);
      }
    });
  }

  /// Vrai depuis l'instant où le débord a demandé la fermeture jusqu'au retour
  /// de la liste à sa position haute : sans lui, chaque image du geste
  /// rappellerait onClose.
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    if (widget.open) {
      if (widget.animateOnMount) {
        // Après la 1re image : l'animation ne démarre pas pendant la
        // transition d'ouverture de la visionneuse.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (MediaQuery.disableAnimationsOf(context)) {
            _ctl.value = 1;
          } else {
            _ctl.forward(from: 0);
          }
        });
      } else {
        _ctl.value = 1;
      }
    }
  }

  @override
  void didUpdateWidget(ProfileInfoPanel old) {
    super.didUpdateWidget(old);
    if (widget.open && !old.open) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _ctl.value = 1;
      } else {
        _ctl.forward(from: 0);
      }
    } else if (!widget.open && old.open) {
      // Fermeture : pas de couverture, tout est deja ouvert pendant que le
      // panneau redescend ; on remet a zero une fois hors ecran.
      _ctl.value = 1;
      Future<void>.delayed(const Duration(milliseconds: 320), () {
        if (mounted && !widget.open) _ctl.value = 0;
      });
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  /// Le débord vers le haut vaut fermeture. [ScrollUpdateNotification] porte
  /// des pixels négatifs quand la liste est tirée sous son point de départ —
  /// c'est là, et seulement là, que le glissement cesse d'être du défilement.
  bool _onPanelScroll(ScrollNotification n) {
    if (n is ScrollUpdateNotification) {
      final over = n.metrics.pixels;
      if (over >= 0) {
        _dismissing = false;
      } else if (!_dismissing && over < -70) {
        _dismissing = true;
        widget.onClose();
      }
    }
    return false;
  }

  /// Animation d'un bloc : opacité 0→1 et translation 10→0 sur 450 ms, à partir
  /// de [startMs].
  Animation<double> _at(int startMs, [int durMs = 450]) => _ctl.drive(
        CurveTween(
          curve: Interval(
            startMs / _totalMs,
            (startMs + durMs) / _totalMs,
            curve: Curves.easeOut,
          ),
        ),
      );

  Widget _reveal(int startMs, Widget child) {
    final a = _at(startMs);
    return FadeTransition(
      opacity: a,
      child: AnimatedBuilder(
        animation: a,
        builder: (_, c) =>
            Transform.translate(offset: Offset(0, 10 * (1 - a.value)), child: c),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) => _panel(context, c.maxHeight),
      );

  Widget _panel(BuildContext context, double panelHeight) {
    _reportContentHeight();
    final p = widget.profile;
    // Couleur du persona : halo du bas et bord haut du passeport.
    final accent =
        kPersonaColors[personaCategoryByLabel(p.personaCategory)?.label ?? ''] ??
            SC.brandCyan;
    final passNo = p.id.length >= 4
        ? p.id.substring(p.id.length - 4).toUpperCase()
        : '0001';

    // Les blocs, dans l'ordre d'apparition (550 / 650 / 700 / 800 / … ms).
    var step = 0;
    const starts = [550, 650, 700, 800, 900, 1000, 1100, 1200];
    int next() => starts[math.min(step++, starts.length - 1)];

    final content = <Widget>[
      _reveal(next(), _PanelHeader(profile: p, hideFlag: widget.hideFlag)),
      const SizedBox(height: 14),
      if (p.bio.trim().isNotEmpty) ...[
        _reveal(
          next(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                AppStrings.t('profile_bio_section').toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: bentoLabelStyle(),
              ),
              const SizedBox(height: 6),
              TranslatedProfileText(
                text: p.bio.trim(),
                profileId: p.id,
                field: 'bio',
                fromLang: p.language,
                showNote: true,
                style: TextStyle(
                  color: SC.light
                      ? const Color(0xB804123A)
                      : const Color(0xCCFFFFFF),
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ] else
        // Le rang du bio est consomme meme sans bio : les delais restent ceux
        // de la maquette.
        const SizedBox.shrink(),
      _reveal(
        next(),
        ProfileInfoCard(
          profile: p,
          showHeader: false,
          framed: false,
          signReveal: _at(1000, 700),
          // Sans bio, la carte prend la place libre : poignée, bandeau, marges
          // et en-tête (~226) retirés de la hauteur du panneau.
          fillHeight: widget.fillFreeSpace && p.bio.trim().isEmpty
              ? math.max(0.0, panelHeight - 226)
              : null,
          interestsBody: p.interests.isEmpty
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '$kFactEmojiInterests ${AppStrings.t('profile_interests_section').toUpperCase()}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: bentoLabelStyle(),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final tag in p.interests)
                          InterestPill(
                            label: interestPillText(tag),
                            prominent: true,
                          ),
                      ],
                    ),
                  ],
                ),
        ),
      ),
    ];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // Un glissement vers le bas suffit à le rabattre — pas de bouton. Un
      // coup sec OU 56 px parcourus : les deux ferment.
      onVerticalDragStart: (_) => _dragDy = 0,
      onVerticalDragUpdate: (d) => _dragDy += d.delta.dy,
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 120 || _dragDy > 56) widget.onClose();
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // ── La page intérieure ──────────────────────────────────────────
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: SC.light ? Colors.white : const Color(0xFF161B2E),
                borderRadius: _kPassportRadius,
                border: Border(
                  top: BorderSide(
                    color: accent.withValues(alpha: 0.6),
                    width: 1.2,
                  ),
                ),
              ),
              child: ClipRRect(
                borderRadius: _kPassportRadius,
                child: Stack(
                  children: [
                    // Halo de la couleur du persona, DANS le cadre : transparent en
                    // haut, 70 % d'opacité sur le bord bas, sur 62 % de la hauteur.
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: FractionallySizedBox(
                        widthFactor: 1,
                        heightFactor: 0.62,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: [
                                  accent.withValues(alpha: 0.70),
                                  accent.withValues(alpha: 0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // La poignée : elle dit "tire-moi vers le bas".
                        Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 8),
                          child: Center(
                            child: Container(
                              width: 44,
                              height: 4,
                              decoration: BoxDecoration(
                                color: SC.light
                                    ? const Color(0x471F5EFF)
                                    : const Color(0x38FFFFFF),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ),
                        // Bandeau « SWAYCØ · PASSEPORT ».
                        Container(
                          height: 30,
                          padding: EdgeInsets.fromLTRB(
                              20, 0, 20 + widget.bandInsetRight, 0),
                          decoration:
                              const BoxDecoration(gradient: SC.brandGradient),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  AppStrings.t('passport_band'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.ibmPlexMono(
                                    fontSize: 11,
                                    letterSpacing: 2,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.public_rounded,
                                size: 17,
                                color: SC.accent,
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          // Le contenu défile. Et comme un défilement s'approprie
                          // tout glissement vertical, c'est LUI qui porte la
                          // fermeture : tiré vers le bas alors qu'on est déjà en
                          // haut de la liste, le geste n'est plus du défilement,
                          // c'est un « referme-moi » (70 px de débord suffisent).
                          child: NotificationListener<ScrollNotification>(
                            onNotification: _onPanelScroll,
                            child: SingleChildScrollView(
                              physics: BouncingScrollPhysics(
                                parent: widget.alwaysScrollable
                                    ? const AlwaysScrollableScrollPhysics()
                                    : null,
                              ),
                              padding: EdgeInsets.fromLTRB(
                                  20, 14, 20, widget.bottomPadding),
                              child: Column(
                                key: _contentKey,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: content,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    // Tant que la couverture est fermée, la page est assombrie.
                    Positioned.fill(
                      child: IgnorePointer(
                        child: FadeTransition(
                          opacity: ReverseAnimation(_at(300, 800)),
                          child: const ColoredBox(color: Color(0x73000000)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // ── La couverture ───────────────────────────────────────────────
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _ctl,
                builder: (_, _) {
                  final ms = _ctl.value * _totalMs;
                  final open = ((ms - 350) / 950).clamp(0.0, 1.0);
                  final t = const Cubic(0.65, 0.05, 0.25, 1).transform(open);
                  // Face arrière masquée au-delà de la mi-course ; fondu entre
                  // 600 et 1000 ms.
                  if (t > 0.5 || ms >= 1000) return const SizedBox.shrink();
                  final fade = ms <= 600 ? 1.0 : 1 - (ms - 600) / 400;
                  return Opacity(
                    opacity: fade.clamp(0.0, 1.0),
                    child: Transform(
                      // Comme un livre : charniere a gauche (le dos), le bord droit
                      // se leve VERS NOUS et part vers la gauche.
                      alignment: Alignment.centerLeft,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.0007)
                        ..rotateY(115 * math.pi / 180 * t),
                      child: _PassportCover(
                        passNo: passNo,
                        title: AppStrings.t('passport_title'),
                        sub: AppStrings.t('passport_sub'),
                        // Carte de Découvrir : 100 (boutons flottants). Dans la
                        // visionneuse (marge basse réduite) : le texte se pose
                        // au bas du cadre, et la pastille évite le ✕.
                        bottomInset: widget.bottomPadding + 4,
                        rightInset: widget.bandInsetRight,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Couverture 11b : dégradé de marque, symbole de l'app en filigrane, pastille
/// jaune avec un globe, et en bas à gauche le numéro, « Passeport » et sa ligne.
class _PassportCover extends StatelessWidget {
  const _PassportCover({
    required this.passNo,
    required this.title,
    required this.sub,
    this.bottomInset = 100,
    this.rightInset = 0,
  });

  /// Distance du bloc de texte au bas du cadre : 100 sur la carte (au-dessus des
  /// boutons ✕ / ❤ flottants), beaucoup moins dans la visionneuse qui n'en a pas.
  final double bottomInset;

  /// Place réservée à droite en haut (le ✕ de la visionneuse) : la pastille
  /// globe se décale pour ne pas passer dessous.
  final double rightInset;

  final String passNo;
  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
    // Le filigrane suit la LARGEUR du cadre (≈ 400 px sur une carte de 360) au
    // lieu d'une taille fixe : dans un cadre plus étroit il ne déborde pas trop.
    final w = box.maxWidth.isFinite ? box.maxWidth : 360.0;
    final mark = w * 1.1;
    return ClipRRect(
      borderRadius: _kPassportRadius,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [SC.brandBlueDeep, SC.brandBlue, SC.brandCyan],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              right: -w * 0.42,
              top: -w * 0.14,
              width: mark,
              height: mark,
              child: Opacity(
                opacity: 0.16,
                child: Image.asset('assets/glyph-white.png', fit: BoxFit.contain),
              ),
            ),
            Positioned(
              right: 20 + rightInset,
              top: 20,
              child: Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: SC.accent,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.public_rounded,
                  size: 21,
                  color: Color(0xFF04123A),
                ),
              ),
            ),
            // Remonte au-dessus des boutons ✕ / message / ♥ (flottants par-dessus le
            // panneau) : a 28 du bas, ils cachaient le titre.
            Positioned(
              left: 24,
              bottom: bottomInset,
              right: 24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'N° $passNo · SWAYCØ',
                    style: GoogleFonts.ibmPlexMono(
                      fontSize: 10,
                      letterSpacing: 3,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: popupDisplay(
                      fontSize: 24,
                      letterSpacing: -1.0,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sub,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    });
  }
}

/// La première ligne de la page : prénom (Unbounded 800 19) + drapeau en image
/// ronde, puis « Pays - Ville » dessous.
class _PanelHeader extends StatelessWidget {
  const _PanelHeader({required this.profile, this.hideFlag = false});

  final RemoteProfile profile;
  final bool hideFlag;

  @override
  Widget build(BuildContext context) {
    final name = profile.displayName.trim().isEmpty
        ? AppStrings.t('profile_anonymous')
        : profile.displayName.trim();
    final country = profile.country.trim();
    final iso = hideFlag ? '' : countryIso2For(country);
    final emoji = hideFlag
        ? null
        : (countryFlagFor(country) ??
            findLanguageByCode(profile.language)?.flag);
    final city = profile.city.trim();
    final placeText = [
      if (country.isNotEmpty) country,
      if (city.isNotEmpty) city,
    ].join(' - ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: popupDisplay(
                  fontSize: 19,
                  letterSpacing: -0.76,
                  color: SC.light ? const Color(0xFF04123A) : Colors.white,
                ),
              ),
            ),
            if (iso.isNotEmpty || emoji != null) ...[
              const SizedBox(width: 8),
              iso.isNotEmpty
                  ? ClipOval(
                      child: Image(
                        image: cachedImage(
                            'https://flagcdn.com/w80/${iso.toLowerCase()}.png'),
                        width: 14,
                        height: 14,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Text(
                          emoji ?? '',
                          style: const TextStyle(fontSize: 13, height: 1),
                        ),
                      ),
                    )
                  : Text(
                      emoji ?? '',
                      style: const TextStyle(fontSize: 13, height: 1),
                    ),
            ],
          ],
        ),
        if (placeText.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            placeText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: SC.light
                  ? const Color(0xB304123A)
                  : const Color(0xBFFFFFFF),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Empty / end-of-deck
// ══════════════════════════════════════════════════════════════════════════════

/// Shown after the last Discover card — Restart replays from the first card.
class _DiscoverDone extends StatelessWidget {
  const _DiscoverDone({required this.onRestart});
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onRestart,
        borderRadius: BorderRadius.circular(28),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 78,
                  height: 78,
                  decoration: BoxDecoration(
                    color: SC.accent.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: SC.accent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Icon(
                    Icons.replay_rounded,
                    color: SC.accentFg,
                    size: 34,
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  AppStrings.t('discover_done'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: SC.fg,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  AppStrings.t('discover_done_back'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: SC.fg.withValues(alpha: 0.55),
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 22),
                TextButton.icon(
                  onPressed: onRestart,
                  icon: Icon(Icons.refresh, color: SC.accentFg),
                  label: Text(
                    AppStrings.t('restart'),
                    style: TextStyle(color: SC.accentFg),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatefulWidget {
  const _Empty({
    required this.onReset,
    required this.onChooseCountries,
    this.body,
  });
  final VoidCallback onReset;
  final VoidCallback onChooseCountries;

  /// Override for the sub-line — used by the country filter's empty state.
  final String? body;

  @override
  State<_Empty> createState() => _EmptyState();
}

class _EmptyState extends State<_Empty> with SingleTickerProviderStateMixin {
  late final AnimationController _waves = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  )..repeat();

  // Trois pays pris au hasard parmi ceux du globe, tirés une fois.
  late final List<String> _flags = (kGlobeCountries.values
          .map((c) => c.code)
          .toList()
        ..shuffle())
      .take(3)
      .toList();

  @override
  void dispose() {
    _waves.dispose();
    super.dispose();
  }

  Widget _wave(double delay) {
    return AnimatedBuilder(
      animation: _waves,
      builder: (_, _) {
        // 2,4 s d'onde, décalées de 0,8 s : phase sur un cycle de 3,2 s.
        final t = ((_waves.value * 3.2 - delay) / 2.4);
        if (t < 0 || t > 1) return const SizedBox.shrink();
        final e = Curves.easeOut.transform(t);
        return Opacity(
          opacity: 0.7 * (1 - e),
          child: Transform.scale(
            scale: 0.6 + 0.9 * e,
            child: Container(
              width: 160,
              height: 160,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: SC.brandCyan, width: 1.5),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _flag(String code) {
    return Container(
      width: 44,
      height: 30,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image(
          image: cachedImage('https://flagcdn.com/w160/$code.png'),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => ColoredBox(color: SC.fgA(0.2)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final custom = widget.body != null;
    return LayoutBuilder(
      builder: (context, box) => Stack(
        alignment: Alignment.center,
        children: [
          // Halo derrière le bloc, centré vers le haut.
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.45),
                    radius: 0.55,
                    colors: [
                      SC.brandBlue.withValues(alpha: 0.5),
                      SC.brandCyan.withValues(alpha: 0.14),
                      Colors.transparent,
                    ],
                    stops: const [0, 0.5, 1],
                  ),
                ),
              ),
            ),
          ),
          SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 220,
                    height: 220,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        _wave(0),
                        _wave(0.8),
                        _wave(1.6),
                        Container(
                          width: 160,
                          height: 160,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: const Alignment(-0.5, -1),
                              end: const Alignment(0.5, 1),
                              colors: SC.brandGradient.colors,
                              stops: SC.brandGradient.stops,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: SC.brandBlue.withValues(alpha: 0.5),
                                blurRadius: 40,
                                offset: const Offset(0, 14),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.public_rounded,
                            size: 70,
                            color: Colors.white,
                          ),
                        ),
                        Positioned(left: 4, top: 22, child: _flag(_flags[0])),
                        Positioned(right: 0, top: 86, child: _flag(_flags[1])),
                        Positioned(left: 14, bottom: 14, child: _flag(_flags[2])),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Text(
                      AppStrings.t('discover_end_title'),
                      textAlign: TextAlign.center,
                      style: popupDisplay(
                        fontSize: 26,
                        letterSpacing: -1.04,
                        height: 1.1,
                        color: SC.fg,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 30),
                    child: Text(
                      custom
                          ? widget.body!
                          : AppStrings.t('discover_end_body'),
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14.5,
                        height: 1.45,
                        color: SC.fgA(0.75),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onChooseCountries,
                      child: Container(
                        height: 54,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: SC.accent,
                          borderRadius: BorderRadius.circular(999),
                          boxShadow: [
                            BoxShadow(
                              color: SC.accent.withValues(alpha: 0.5),
                              blurRadius: 24,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.explore_rounded,
                              size: 20,
                              color: SC.onAccent,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                AppStrings.t('discover_end_countries'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: popupDisplay(
                                  fontSize: 14,
                                  color: SC.onAccent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onReset,
                      child: Container(
                        height: 50,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: SC.fgA(0.10),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: SC.fgA(0.25), width: 1.2),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.refresh_rounded, size: 19, color: SC.fg),
                            const SizedBox(width: 8),
                            Text(
                              AppStrings.t('discover_end_retry'),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: SC.fg,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
