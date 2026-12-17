import 'dart:async' show Timer, unawaited;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        PointerDeviceKind,
        PointerScrollEvent,
        PointerSignalEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/ad_service.dart';
import '../services/app_strings.dart';
import '../services/cached_image.dart';
import '../services/locations.dart' show countryIso2For;
import '../services/persona_categories.dart';
import '../services/presence_service.dart' show isPeerOnline, peerLooksOnline;
import '../services/profile_api.dart';
import '../services/profile_text_i18n.dart';
import '../theme/swayco_theme.dart';
import 'discover_ad_card.dart';
import 'feed_snap.dart';
import 'interest_chip.dart' show interestPillText;
import 'round_flag.dart';
import 'country_silhouette.dart';
import 'discover_globe.dart' show kGlobeCountries;
import 'discover_voice_mini.dart';
import 'swayco_animations.dart';
import 'translated_profile_text.dart';
import 'voice_intro_player.dart';
import '../theme/swayco_palette.dart';
import 'flag_gradients.dart';

/// Une carte du fil : la personne et ses photos (au moins une).
typedef FeedEntry = ({RemoteProfile profile, List<String> photos});

const Color _kInk = Color(0xFF04123A);
const Color _kBlue = Color(0xFF1F5EFF);
const Color _kCyan = Color(0xFF18DDEA);

/// Le contour aux couleurs du drapeau : un trait de 3, des coins de 32 (la
/// photo dedans a donc des coins de 29).
const double _kFrame = 3;
const double _kFrameRadius = 32;

const double _kSide = 14;
const double _kGap = 40;
const double _kTopPad = 14;

/// Les boutons chevauchent le bas de la carte : autant dedans que dehors.
const double _kButton = 54;
const double _kOverhang = _kButton / 2;

/// En dessous, la publicité (bannière 300 × 250 et son bouton) ne tient plus.
const double _kMinCardHeight = 380;

/// Discover en fil : une carte par personne, et le défilement s'arrête au
/// milieu de la carte suivante — un geste, une carte.
class DiscoverFeed extends StatefulWidget {
  const DiscoverFeed({
    super.key,
    required this.controller,
    required this.entries,
    required this.likedIds,
    required this.onToggleLike,
    this.onAddFriend,
    this.requestedIds = const {},
    required this.onOpenProfile,
    required this.canWrite,
    required this.onSend,
    required this.onComposing,
    required this.onScrollMoved,
    required this.nextAdGap,
    required this.footer,
    required this.bottomSpace,
    this.buttonsBottom,
    required this.maxCardHeight,
    this.onlineOnly = false,
  });

  /// Le fil « en ligne » (bulle ⚡ allumée) : chaque carte porte la pastille «
  /// En ligne », même si MON statut est masqué (je l'ai demandé).
  final bool onlineOnly;

  final ScrollController controller;
  final List<FeedEntry> entries;
  final Set<String> likedIds;
  final ValueChanged<RemoteProfile> onToggleLike;

  /// Le bouton ami ; sans lui, il fait comme le cœur.
  final ValueChanged<RemoteProfile>? onAddFriend;

  /// Demande d'ami envoyée (ou déjà amis).
  final Set<String> requestedIds;

  /// Toucher la carte : la page profil (c'est là qu'on écrit).
  final ValueChanged<RemoteProfile> onOpenProfile;

  /// Puis-je écrire à cette personne ? (limite du jour des comptes gratuits)
  final Future<bool> Function(RemoteProfile) canWrite;

  /// Envoie le message ; `true` quand il est parti.
  final Future<bool> Function(RemoteProfile, String) onSend;

  /// Le champ de message s'ouvre / se ferme.
  final ValueChanged<bool> onComposing;


  /// À chaque mouvement du défilement.
  final void Function(ScrollMetrics metrics, double delta) onScrollMoved;

  /// Nombre de cartes avant la prochaine publicité.
  final int Function() nextAdGap;

  /// Sous la dernière carte.
  final Widget footer;

  /// Marge sous la liste (la barre du bas).
  final double bottomSpace;

  /// Distance entre le bas de l'écran et le bas des boutons Message / ami /
  /// cœur quand une carte est posée.
  final double? buttonsBottom;

  /// La plus grande hauteur qu'une carte peut prendre sur cet écran.
  final double maxCardHeight;

  @override
  State<DiscoverFeed> createState() => _DiscoverFeedState();
}

class _DiscoverFeedState extends State<DiscoverFeed>
    with SingleTickerProviderStateMixin {
  final _viewportKey = GlobalKey();
  final Map<String, GlobalKey> _cardKeys = {};
  final _snap = FeedSnap();

  /// Les personnes APRÈS lesquelles s'insère une publicité.
  final Set<String> _adAfter = {};

  /// Publicités fermées : elles ne reviennent pas.
  final Set<String> _adDone = {};

  /// Dernier cran de molette reçu : une rafale (pavé tactile) = une carte.
  DateTime _lastWheel = DateTime.fromMillisecondsSinceEpoch(0);

  /// La photo affichée par chaque carte (gardée quand on écrit).
  final Map<String, int> _page = {};

  // ── Écrire ────────────────────────────────────────────────────────────────

  FeedEntry? _writing;
  bool _sending = false;

  /// La carte d'écriture qui s'ouvre (0 → 1) et se referme (1 → 0). C'est elle
  /// qui rend la fermeture douce : sans elle, tout basculait d'un coup.
  late final AnimationController _compose = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    reverseDuration: const Duration(milliseconds: 380),
  );
  late final Animation<double> _composeT = CurvedAnimation(
    parent: _compose,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );

  /// La fermeture est en cours : la carte revient à sa place.
  bool _closing = false;
  final _draft = TextEditingController();
  final Map<String, String> _drafts = {};
  late final FocusNode _focus = FocusNode()..addListener(_onFocus);

  /// D'où la carte part pour rétrécir, et où remettre la liste ensuite.
  double _fromTop = _kTopPad;
  int _heldItem = 0;

  /// La réponse à « puis-je écrire ? » de la personne en cours.
  Future<bool> _allowed = Future.value(true);

  /// Tout se fait dans le toucher lui-même : sur le web (iPhone surtout), le
  /// clavier ne s'ouvre que si le champ prend la main pendant le geste. La
  /// limite du jour est donc vérifiée après, et referme le champ au besoin.
  void _openComposer(FeedEntry entry, int item) {
    final p = entry.profile;
    if (_writing != null) return;
    VoiceIntroPlayer.stopActive();
    HapticFeedback.selectionClick();
    final viewport = _viewportKey.currentContext?.findRenderObject();
    final card = _cardKeys[p.id]?.currentContext?.findRenderObject();
    _fromTop = viewport is RenderBox && card is RenderBox && card.attached
        ? card.localToGlobal(Offset.zero, ancestor: viewport).dy
        : _kTopPad;
    Rect? rectOf(GlobalKey key) {
      final ro = key.currentContext?.findRenderObject();
      if (viewport is RenderBox && ro is RenderBox && ro.attached && ro.hasSize) {
        return ro.localToGlobal(Offset.zero, ancestor: viewport) & ro.size;
      }
      return null;
    }

    final keys = _buttonKeysOf(p.id);
    _fromMessage = rectOf(keys[0]);
    _fromFriend = rectOf(keys[1]);
    _fromHeart = rectOf(keys[2]);
    _heldItem = item;
    _snap.frozen = true;
    final text = _drafts[p.id] ?? '';
    _draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _closing = false;
    final still = MediaQuery.disableAnimationsOf(context);
    _compose
      ..duration = still ? Duration.zero : const Duration(milliseconds: 300)
      ..reverseDuration =
          still ? Duration.zero : const Duration(milliseconds: 380);
    setState(() => _writing = entry);
    _compose.forward(from: 0);
    _focus.requestFocus();
    widget.onComposing(true);
    final allowed = widget.canWrite(p);
    _allowed = allowed;
    allowed.then((ok) {
      if (!ok && mounted && _writing?.profile.id == p.id) _closeComposer();
    });
  }

  /// Le clavier s'en va : le champ se referme.
  void _onFocus() {
    if (!_focus.hasFocus && !_sending) _closeComposer();
  }

  /// Referme le champ ; ce qui est écrit reste en brouillon.
  void _closeComposer() {
    final entry = _writing;
    if (entry == null || _closing) return;
    _drafts[entry.profile.id] = _draft.text;
    _closing = true;
    _focus.unfocus();
    widget.onComposing(false);
    // La carte d'écriture se REPLIE vers sa place dans le fil (le champ s'efface
    // pendant que le clavier descend) ; ce n'est qu'à la fin que la liste
    // reprend la main.
    _compose.reverse().whenCompleteOrCancel(_finishClose);
  }

  void _finishClose() {
    if (!mounted || !_closing) return;
    _closing = false;
    setState(() => _writing = null);
    // La liste revient sur la même carte.
    _snap
      ..frozen = false
      ..hold(_heldItem);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.controller.hasClients) return;
      final position = widget.controller.position;
      position.jumpTo(_snap.offsetOf(_heldItem, position));
    });
  }

  Future<void> _submit() async {
    final entry = _writing;
    final text = _draft.text.trim();
    if (entry == null || text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await _allowed && await widget.onSend(entry.profile, text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (!ok || _writing?.profile.id != entry.profile.id) return;
    _draft.clear();
    _closeComposer();
  }

  @override
  void dispose() {
    _presenceTimer?.cancel();
    _compose.dispose();
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _draft.dispose();
    super.dispose();
  }

  /// « En ligne » se lit sur `lastSeen`, chargé avec le fil : sans relecture la
  /// pastille resterait figée. Une minute suffit pour qu'elle disparaisse quand
  /// la personne part (la fenêtre de [PresenceService.onlineWindow] fait le
  /// reste).
  Timer? _presenceTimer;

  @override
  void initState() {
    super.initState();
    _placeAds();
    _presenceTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(DiscoverFeed old) {
    super.didUpdateWidget(old);
    if (old.entries.length != widget.entries.length) _placeAds();
  }

  void _placeAds() {
    if (!AdService.cardAdsEnabled) return;
    var since = 0;
    var gap = widget.nextAdGap();
    for (var i = 0; i < widget.entries.length - 1; i++) {
      since++;
      final id = widget.entries[i].profile.id;
      if (_adAfter.contains(id)) {
        since = 0;
      } else if (since >= gap) {
        _adAfter.add(id);
        since = 0;
        gap = widget.nextAdGap();
      }
    }
  }

  GlobalKey _keyOf(String id) => _cardKeys.putIfAbsent(id, GlobalKey.new);

  /// Les trois boutons de la carte du fil (Message, ami, cœur) : leur place est
  /// lue à l'ouverture de l'écriture, pour que les deux ronds de verre VOYAGENT
  /// de leur place à leur place d'écriture (et reviennent à la fermeture) au lieu
  /// de s'effacer.
  final Map<String, List<GlobalKey>> _btnKeys = {};
  List<GlobalKey> _buttonKeysOf(String id) => _btnKeys.putIfAbsent(
        id,
        () => [GlobalKey(), GlobalKey(), GlobalKey()],
      );

  /// Leur place dans le fil quand on a ouvert l'écriture, dans le repère de
  /// la zone du fil. `null` : on ne sait pas, ils se contentent d'apparaître.
  Rect? _fromMessage;
  Rect? _fromFriend;
  Rect? _fromHeart;

  // ── Molette / pavé tactile ─────────────────────────────────────────────────

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy.abs() < 1 || dy.abs() < event.scrollDelta.dx.abs()) return;
    // Pris ici : la liste ne bouge pas d'elle-même.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final now = DateTime.now();
      final quiet = now.difference(_lastWheel).inMilliseconds > 180;
      _lastWheel = now;
      if (!quiet || !widget.controller.hasClients) return;
      _snap.step(widget.controller.position, dy > 0 ? 1 : -1);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Les cartes et les publicités, dans l'ordre.
    final items = <({FeedEntry? entry, String ad})>[];
    for (final e in widget.entries) {
      items.add((entry: e, ad: ''));
      final id = e.profile.id;
      if (_adAfter.contains(id) && !_adDone.contains(id)) {
        items.add((entry: null, ad: id));
      }
    }
    return LayoutBuilder(
      builder: (context, box) {
        // La carte occupe toute la zone disponible (plus de plafond à la
        // hauteur naturelle 4:5) pour que le bas de la carte précédente ne
        // reste plus visible dessous à chaque arrêt ; la photo se recadre.
        final height = math.max(_kMinCardHeight, widget.maxCardHeight);
        // La carte, puis la moitié des boutons qui dépasse dessous.
        final block = height + _kOverhang;
        final extent = block + _kGap;
        final writing = _writing;
        _snap
          ..count = items.length
          ..extent = extent
          ..cardHeight = block
          ..topPad = _kTopPad
          // - 4 : la marge que l'aimantation garde sous la carte.
          ..bottomInset = math.max(
              0, (widget.buttonsBottom ?? widget.bottomSpace - 20) - 4);
        return Stack(
          key: _viewportKey,
          children: [
            Positioned.fill(
              // Cachée mais gardée pendant qu'on écrit.
              child: Visibility(
                visible: writing == null,
                maintainState: true,
                maintainSize: true,
                maintainAnimation: true,
                child: NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n.depth != 0 || n.metrics.axis != Axis.vertical) {
                    return false;
                  }
                  if (n is ScrollStartNotification) {
                    VoiceIntroPlayer.stopActive();
                  }
                  if (n is ScrollStartNotification && n.dragDetails != null) {
                    _snap.dragStarted(n.metrics);
                  }
                  if (n is ScrollUpdateNotification) {
                    var delta = n.scrollDelta ?? 0;
                    // Pendant l'aimantation, un recalage à contresens (la liste
                    // change de hauteur) n'est pas un mouvement de la personne.
                    if (n.dragDetails == null &&
                        delta.sign != _snap.direction) {
                      delta = 0;
                    }
                    widget.onScrollMoved(n.metrics, delta);
                  }
                  return false;
                },
                child: ScrollConfiguration(
                  // La souris fait glisser le fil aussi (web).
                  behavior: ScrollConfiguration.of(context).copyWith(
                    dragDevices: PointerDeviceKind.values.toSet(),
                    scrollbars: false,
                  ),
                  child: CustomScrollView(
                    controller: widget.controller,
                    physics: FeedSnapPhysics(
                      _snap,
                      parent: const AlwaysScrollableScrollPhysics(),
                    ),
                    // ignore: deprecated_member_use
                    cacheExtent: 900,
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                            _kSide, _kTopPad, _kSide, 0),
                        sliver: SliverFixedExtentList(
                          itemExtent: extent,
                          delegate: SliverChildBuilderDelegate(
                            (context, i) {
                              final item = items[i];
                              final entry = item.entry;
                              if (entry == null) {
                                return _KeepAlive(
                                  key: ValueKey('ad-${item.ad}'),
                                  child: _wheel(
                                    Align(
                                      alignment: Alignment.topCenter,
                                      child: SizedBox(
                                        height: height,
                                        child: DiscoverAdCard(
                                          onDone: () {
                                            if (mounted) {
                                              setState(
                                                  () => _adDone.add(item.ad));
                                            }
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }
                              final p = entry.profile;
                              // Les bios des cartes suivantes, traduites avant
                              // qu'on y arrive.
                              for (final next in items.skip(i + 1).take(3)) {
                                final n = next.entry?.profile;
                                if (n == null || n.bio.trim().isEmpty) continue;
                                unawaited(translateProfileText(
                                  text: n.bio.trim(),
                                  profileId: n.id,
                                  field: 'bio',
                                  fromLang: n.language,
                                ));
                              }
                              return KeyedSubtree(
                                key: ValueKey('card-${p.id}'),
                                child: _wheel(
                                  Stack(
                                    children: [
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        top: 0,
                                        height: height,
                                        child: KeyedSubtree(
                                          key: _keyOf(p.id),
                                          child: _FeedCard(
                                            forceOnline: widget.onlineOnly,
                                            entry: entry,
                                            page: _page[p.id] ?? 0,
                                            onPage: (n) => _page[p.id] = n,
                                            onTap: () =>
                                                widget.onOpenProfile(p),
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        top: height - _kOverhang,
                                        height: _kButton,
                                        child: _Actions(
                                          messageKey: _buttonKeysOf(p.id)[0],
                                          friendKey: _buttonKeysOf(p.id)[1],
                                          heartKey: _buttonKeysOf(p.id)[2],
                                          liked:
                                              widget.likedIds.contains(p.id),
                                          onMessage: () =>
                                              _openComposer(entry, i),
                                          onLike: () => widget.onToggleLike(p),
                                          requested: widget.requestedIds
                                              .contains(p.id),
                                          onFriend: () =>
                                              (widget.onAddFriend ??
                                                  widget.onToggleLike)(p),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                            childCount: items.length,
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(child: widget.footer),
                      SliverToBoxAdapter(
                        child: SizedBox(height: widget.bottomSpace),
                      ),
                    ],
                  ),
                ),
                ),
              ),
            ),
            // Pas de fondu en haut : une bande de la couleur du fond y dessinait un
            // trait sombre en travers du halo, entre les bulles des pays et la
            // carte (le fond y est dégradé, pas uni). La liste est coupée net sous
            // la rangée des pays.
            //
            // En bas, le fond est uni : le fondu y est invisible, il reste.
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 96,
              child: _Fade(top: false),
            ),
            // Toujours là, hors scène au repos : le champ doit exister au moment
            // du toucher pour ouvrir le clavier.
            Positioned.fill(
              child: PopScope(
                canPop: writing == null,
                onPopInvokedWithResult: (_, _) => _closeComposer(),
                child: Offstage(
                  offstage: writing == null,
                  child: _composeLayer(writing, height),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// La hauteur de ce qui est posé sur le clavier (réponses rapides + champ),
  /// mesurée : la carte passe DERRIÈRE, et ses infos se posent au-dessus.
  double _bottomH = 150;

  void _sendQuick(String text) {
    _draft.text = text;
    unawaited(_submit());
  }

  /// Le cœur et l'ami : au repos du fil ils sont dans la rangée de boutons à
  /// cheval sur le bas de la carte ; en écriture, empilés à droite. Chacun glisse
  /// de l'une à l'autre, et grossit / rétrécit de 54 à 52.
  List<Widget> _travellingCircles(RemoteProfile p, BoxConstraints box, double t) {
    // Le bas du rond d'ami : 60 au-dessus de ce qui est posé sur le clavier
    // (douze de marge, puis soixante pour passer au-dessus de la bio).
    final endBottom = box.maxHeight - (_bottomH + 12 + 60);
    final endX = box.maxWidth - 16 - 26;
    final endFriend = Offset(endX, endBottom - 26);
    final endHeart = Offset(endX, endBottom - 52 - 10 - 26);

    Widget place(Rect? from, Offset end, Widget Function(double size) build) {
      // Sans place d'origine : il apparaît en fondu, comme avant.
      final centre = from == null ? end : Offset.lerp(from.center, end, t)!;
      final size = from == null ? 52.0 : 54 + (52 - 54) * t;
      return Positioned(
        left: centre.dx - size / 2,
        top: centre.dy - size / 2,
        width: size,
        height: size,
        // Dans la zone du champ : toucher un de ces ronds ne retire pas le
        // focus (sur le web et le bureau, un toucher HORS du champ ferme le
        // clavier, donc l'écriture — le cœur et l'ami ne répondaient pas).
        child: TextFieldTapRegion(
          child: Opacity(opacity: from == null ? t : 1, child: build(size)),
        ),
      );
    }

    final requested = widget.requestedIds.contains(p.id);
    return [
      place(
        _fromHeart,
        endHeart,
        (size) => _HeartButton(
          size: size,
          liked: widget.likedIds.contains(p.id),
          onTap: () => widget.onToggleLike(p),
        ),
      ),
      place(
        _fromFriend,
        endFriend,
        (size) => _GlassButton(
          size: size,
          label: AppStrings.t('add_friend_short'),
          selected: requested,
          onTap: () => (widget.onAddFriend ?? widget.onToggleLike)(p),
          child: Icon(
            requested ? Icons.how_to_reg_rounded : Icons.person_add_rounded,
            size: 23,
            color: Colors.white,
          ),
        ),
      ),
    ];
  }

  /// Écrire : la carte passe en pleine largeur et prend toute la place au-dessus
  /// du clavier ; les réponses rapides et le champ sont posés SUR sa partie
  /// floue. Le comportement ne change pas : on s'y ouvre par « Message », toucher
  /// la carte ferme, le clavier qui part ferme aussi.
  ///
  /// Tout dépend d'un seul nombre, `t` (0 = la carte du fil, 1 = la carte
  /// d'écriture), qui monte à l'ouverture et redescend à la fermeture : la
  /// taille, les marges, les coins, le contour, le flou, la place des infos, le
  /// champ et les boutons le suivent ensemble.
  Widget _composeLayer(FeedEntry? entry, double cardHeight) {
    final p = entry?.profile;
    final first = p?.displayName.trim().split(RegExp(r'\s+')).first ?? '';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _closeComposer,
      child: entry == null || p == null
          ? const SizedBox.expand()
          : LayoutBuilder(
              builder: (context, box) {
                final target = math.max(0.0, box.maxHeight - _kTopPad);
                return AnimatedBuilder(
                  animation: _composeT,
                  builder: (context, _) {
                    final t = _composeT.value.clamp(0.0, 1.0);
                    final from = math.min(cardHeight, box.maxHeight);
                    final side = _kSide * (1 - t);
                    // Les infos montent de leur place dans le fil jusqu'au-dessus
                    // des réponses rapides.
                    final listInfo = p.hasVoiceIntro ? 35.0 : 42.0;
                    final infoBottom = listInfo + (_bottomH + 12 - listInfo) * t;
                    return Stack(
                      children: [
                        Positioned(
                          left: side,
                          right: side,
                          top: _fromTop + (_kTopPad - _fromTop) * t,
                          height: from + (target - from) * t,
                          child: _FeedCard(
                            forceOnline: widget.onlineOnly,
                            entry: entry,
                            page: _page[p.id] ?? 0,
                            onPage: (n) => _page[p.id] = n,
                            onTap: _closeComposer,
                            writing: true,
                            writeT: t,
                            infoBottom: infoBottom,
                            blurBlock: _bottomH * t,
                          ),
                        ),
                        // Message : il s'efface en se laissant quitter par la carte (il
                        // n'existe pas en écriture).
                        if (_fromMessage != null && t < 0.56)
                          Positioned(
                            left: _fromMessage!.left,
                            top: _fromMessage!.top,
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: (1 - t * 1.8).clamp(0.0, 1.0),
                                child: _MessageButton(onTap: () {}),
                              ),
                            ),
                          ),
                        // Cœur et ami : deux ronds de verre empilés à droite, à
                        // hauteur du prénom (52). Ils VOYAGENT depuis leur place
                        // dans la rangée du fil (54) et y reviennent à la
                        // fermeture.
                        ..._travellingCircles(p, box, t),
                        // Les réponses rapides et le champ : ils apparaissent et
                        // s'effacent avec la carte ; toucher ne ferme pas le
                        // clavier.
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Opacity(
                            opacity: t,
                            child: TextFieldTapRegion(
                              child: _MeasureSize(
                                onHeight: (h) {
                                  if ((h - _bottomH).abs() > 0.5 && mounted) {
                                    setState(() => _bottomH = h);
                                  }
                                },
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    // Les deux puces disparaissent dès qu'on
                                    // écrit : elles ne remplacent pas un brouillon.
                                    ValueListenableBuilder<TextEditingValue>(
                                      valueListenable: _draft,
                                      builder: (context, v, _) =>
                                          v.text.isEmpty && !_sending
                                              ? _QuickReplies(
                                                  onPick: _sendQuick)
                                              : const SizedBox.shrink(),
                                    ),
                                    _Composer(
                                      controller: _draft,
                                      focusNode: _focus,
                                      name: first,
                                      sending: _sending,
                                      onSend: _submit,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
    );
  }

  /// Une carte, son espace dessous, et la molette qui passe à la suivante.
  Widget _wheel(Widget child) => Listener(
        onPointerSignal: _onPointerSignal,
        child: Padding(
          padding: const EdgeInsets.only(bottom: _kGap),
          child: child,
        ),
      );
}

/// Le fondu en haut et en bas de la liste, à la couleur de la page.
class _Fade extends StatelessWidget {
  const _Fade({required this.top});

  final bool top;

  @override
  Widget build(BuildContext context) {
    // La couleur du fond de la page (celle du shell) : le fondu se confond avec
    // lui, halo ou non, dans les trois apparences.
    final Color color = SwaycoPalette.of(context).bg;
    final solid = color.withValues(alpha: top ? 0.7 : 0.85);
    final clear = color.withValues(alpha: 0);
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: top ? [solid, clear] : [clear, solid],
          ),
        ),
      ),
    );
  }
}

/// Garde la publicité chargée quand elle sort de l'écran.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({super.key, required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

// ════════════════════════════════════════════════════════════════════════════
// La carte
// ════════════════════════════════════════════════════════════════════════════

class _FeedCard extends StatelessWidget {
  const _FeedCard({
    required this.entry,
    required this.page,
    required this.onPage,
    required this.onTap,
    this.writing = false,
    this.writeT = 0,
    this.infoBottom = 14,
    this.blurBlock = 0,
    this.forceOnline = false,
  });

  /// Voir [DiscoverFeed.onlineOnly].
  final bool forceOnline;

  /// En écriture : où en est la carte, de 0 (celle du fil) à 1 (pleine
  /// largeur) : contour, coins, flou et taille du prénom la suivent.
  final double writeT;

  /// La hauteur, en pixels, de ce que la carte porte sur son bas (réponses
  /// rapides et champ), qui grandit avec [writeT].
  final double blurBlock;

  /// En écriture : la distance entre le bas de la carte et le bas des infos
  /// (la carte passe DERRIÈRE les réponses rapides et le champ).
  final double infoBottom;

  final FeedEntry entry;
  final int page;
  final ValueChanged<int> onPage;

  /// Toucher la carte : le profil ; pendant qu'on écrit, fermer le clavier.
  final VoidCallback onTap;

  /// Rétrécie au-dessus du champ : la photo, le prénom et le pays seulement
  /// (ni bio ni puces).
  final bool writing;

  @override
  Widget build(BuildContext context) {
    // 0 : la carte du fil ; 1 : pleine largeur. Le contour s'amincit et s'efface,
    // les coins du bas s'ouvrent, à mesure.
    final tt = writing ? writeT.clamp(0.0, 1.0) : 0.0;
    final frame = _kFrame * (1 - tt);
    final outerBottom = _kFrameRadius * (1 - tt);
    final innerTop = Radius.circular(_kFrameRadius - frame);
    final innerBottom = Radius.circular(math.max(0.0, outerBottom - frame));
    final photos = ClipRRect(
          borderRadius: BorderRadius.only(
            topLeft: innerTop,
            topRight: innerTop,
            bottomLeft: innerBottom,
            bottomRight: innerBottom,
          ),
          child: _CardPhotos(
            forceOnline: forceOnline,
            blurBottom: writing,
            blurBlock: blurBlock,
            entry: entry,
            page: page,
            onPage: onPage,
            // En écrivant, un toucher ne fait que fermer le clavier.
            onSideTap: writing ? null : onTap,
            badges: true,
            badgeOpacity: 1 - tt,
            // On peut faire défiler les photos en partant du texte : seul le
            // lecteur audio prend le toucher.
            overlay: Positioned.fill(
              child: Stack(
                children: [
                  Positioned(
                    left: 16,
                    right: 16,
                    // Au-dessus des boutons qui chevauchent le bas.
                    bottom: writing
                        ? infoBottom
                        // La zone tactile du lecteur déborde de 7 sous lui.
                        : (entry.profile.hasVoiceIntro ? 35 : 42),
                    child: _CardInfo(
                      profile: entry.profile,
                      chips: true,
                      compact: writing,
                      extrasT: 1 - tt,
                      nameSize: 26 + 2 * tt,
                      onName: writing ? null : onTap,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      // Le contour aux couleurs du drapeau ; en écriture il s'efface à mesure
      // que la carte passe en pleine largeur, et un liseré blanc le remplace en
      // haut.
      child: () {
        final ring = _FlagRing(
          profile: entry.profile,
          frame: frame,
          bottomRadius: outerBottom,
          alpha: 1 - tt,
          child: photos,
        );
        return writing
            ? CustomPaint(foregroundPainter: _TopRimPainter(opacity: tt), child: ring)
            : ring;
      }(),
    );
  }
}

/// Le liseré du haut de la carte pleine largeur (mode écriture) : 1,6 px, blanc à
/// 45 %, qui s'efface en descendant.
class _TopRimPainter extends CustomPainter {
  const _TopRimPainter({this.opacity = 1});

  /// Apparaît avec la carte pleine largeur (0 : invisible).
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    const r = Radius.circular(_kFrameRadius);
    final rrect = RRect.fromRectAndCorners(
      Offset.zero & size,
      topLeft: r,
      topRight: r,
    ).deflate(0.8);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x73FFFFFF), Color(0x00FFFFFF)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, 96));
    if (opacity <= 0) return;
    canvas.saveLayer(Offset.zero & size, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    canvas.drawRRect(rrect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TopRimPainter old) => old.opacity != opacity;
}

/// Le contour de la carte : un trait de 3 points en dégradé aux couleurs du
/// drapeau (3 à 4 couleurs si le pays est connu). Aucune lueur : le néon faisait
/// des taches bizarres autour de la carte.
class _FlagRing extends StatelessWidget {
  const _FlagRing({
    required this.profile,
    required this.child,
    this.frame = _kFrame,
    this.bottomRadius = _kFrameRadius,
    this.alpha = 1,
  });

  final RemoteProfile profile;
  final Widget child;

  /// L'épaisseur du trait, les coins du bas et l'opacité : la carte d'écriture
  /// les fait tomber à zéro en s'ouvrant, et remonter en se refermant.
  final double frame;
  final double bottomRadius;
  final double alpha;

  @override
  Widget build(BuildContext context) {
    final g = flagRingGradient(
      country: profile.country,
      language: profile.language,
    );
    final light = SC.light;
    // Un blanc disparaît sur un fond clair, un noir sur un fond noir : ces
    // couleurs-là prennent un gris bleuté qui reste lisible dans les deux
    // modes. Les autres gardent leur valeur.
    Color legible(Color c) {
      final l = c.computeLuminance();
      if (light && l > 0.85) return const Color(0xFFB4C0DA);
      if (!light && l < 0.03) return const Color(0xFF59627A);
      return c;
    }

    final colors = [
      for (final c in g.colors) legible(c).withValues(alpha: alpha),
    ];
    return Container(
      padding: EdgeInsets.all(frame),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(_kFrameRadius),
          topRight: const Radius.circular(_kFrameRadius),
          bottomLeft: Radius.circular(bottomRadius),
          bottomRight: Radius.circular(bottomRadius),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
          stops: g.stops,
        ),
      ),
      child: child,
    );
  }
}

/// Le carrousel : on fait défiler les photos de gauche à droite dans la carte.
class _CardPhotos extends StatefulWidget {
  const _CardPhotos({
    required this.entry,
    required this.page,
    required this.onPage,
    required this.overlay,
    required this.badges,
    this.onSideTap,
    this.blurBottom = false,
    this.blurBlock = 0,
    this.badgeOpacity = 1,
    this.forceOnline = false,
  });

  /// Voir [DiscoverFeed.onlineOnly].
  final bool forceOnline;

  /// L'opacité des pastilles « En ligne » / « NOUVEAU » : elles s'effacent à
  /// mesure que la carte passe en écriture (et reviennent à la fermeture).
  final double badgeOpacity;

  /// Mode écriture : une copie floutée de la photo remplit le fond, et la vraie
  /// photo fond dessus, derrière les réponses rapides et le champ.
  final bool blurBottom;

  /// La hauteur de ce qui est posé sur le bas de la carte (réponses rapides et
  /// champ) : le flou la couvre entièrement, et la photo nette reprend juste
  /// au-dessus. En pixels, pas en pourcentage : la carte grandit et rétrécit
  /// avec l'écran, le champ non.
  final double blurBlock;

  /// Non nul : toucher un bord de la photo passe à la précédente / suivante
  /// (jamais le profil), et le milieu appelle ceci (le profil).
  final VoidCallback? onSideTap;

  final FeedEntry entry;
  final int page;
  final ValueChanged<int> onPage;

  /// Le nom et les puces, posés sur la photo.
  final Widget overlay;
  final bool badges;

  @override
  State<_CardPhotos> createState() => _CardPhotosState();
}

class _CardPhotosState extends State<_CardPhotos> {
  late final PageController _pages = PageController(initialPage: widget.page);
  late int _index = widget.page;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// En ligne ? Règle unique ([isPeerOnline]) ; dans le fil « en ligne » on ne
  /// regarde que l'autre ([peerLooksOnline]) : c'est ce que j'ai demandé.
  bool _online(RemoteProfile p) =>
      widget.forceOnline ? peerLooksOnline(p) : isPeerOnline(p);

  /// La part de la largeur, de chaque côté, qui change de photo.
  static const double _side = 0.3;

  /// Bord gauche : photo précédente ; bord droit : suivante (en plus du
  /// glissement). Seul le milieu ouvre le profil.
  void _tap(TapUpDetails d) {
    final width = context.size?.width ?? 0;
    final x = d.localPosition.dx;
    // Une seule photo : rien à faire défiler, tout le toucher ouvre le profil.
    final way = widget.entry.photos.length < 2
        ? 0
        : (x < width * _side ? -1 : (x > width * (1 - _side) ? 1 : 0));
    if (way == 0) {
      widget.onSideTap!();
      return;
    }
    final next = _index + way;
    // Au bout, on reste sur la photo.
    if (next < 0 || next >= widget.entry.photos.length) return;
    _pages.jumpToPage(next);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.entry.profile;
    final photos = widget.entry.photos;
    final dots = photos.length > 5 ? 5 : photos.length;
    final index = photos.isEmpty ? 0 : _index.clamp(0, photos.length - 1);
    // Au-delà de 5 photos, le point avance en proportion.
    final active = photos.length <= 5
        ? index
        : (index * 4 / (photos.length - 1)).round();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: widget.onSideTap == null ? null : _tap,
      child: Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF26304F)),
        if (widget.blurBottom && photos.isNotEmpty)
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: 28,
                sigmaY: 28,
                tileMode: TileMode.clamp,
              ),
              child: Image(
                image: cachedImage(photos[index], decodeWidth: 240),
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.55),
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        _FadeBottom(
          enabled: widget.blurBottom,
          block: widget.blurBlock,
          child: ScrollConfiguration(
          // La souris aussi fait défiler (web).
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: PointerDeviceKind.values.toSet(),
            scrollbars: false,
            overscroll: false,
          ),
          child: PageView.builder(
            controller: _pages,
            physics: const PageScrollPhysics(parent: ClampingScrollPhysics()),
            itemCount: photos.length,
            onPageChanged: (i) {
              widget.onPage(i);
              setState(() => _index = i);
            },
            itemBuilder: (context, i) => Image(
              image: cachedImage(photos[i]),
              frameBuilder: popInFrameBuilder,
              fit: BoxFit.cover,
              // Cadrée sur le visage.
              alignment: const Alignment(0, -0.55),
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
        ),
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x4D000000),
                  Color(0x00000000),
                  Color(0x00000000),
                  Color(0xB8000000),
                ],
                stops: [0, 0.22, 0.52, 1],
              ),
            ),
          ),
        ),
        // En écriture : un dégradé vers la couleur du fond, pour que le texte se
        // lise au-dessus des réponses rapides et du champ.
        if (widget.blurBottom)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: widget.blurBlock + 24,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      SwaycoPalette.of(context).bg.withValues(alpha: 0),
                      SwaycoPalette.of(context).bg.withValues(alpha: 0.7),
                    ],
                  ),
                ),
              ),
            ),
          ),
        widget.overlay,
        if (dots > 1)
          Positioned(
            left: 0,
            right: 0,
            top: 12,
            child: IgnorePointer(
              child: Row(
                key: ValueKey('dots-${p.id}-$active'),
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < dots; i++)
                    Container(
                      width: i == active ? 18 : 5,
                      height: 5,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: Colors.white
                            .withValues(alpha: i == active ? 1 : 0.55),
                        borderRadius: BorderRadius.circular(99),
                        boxShadow: const [
                          BoxShadow(color: Color(0x59000000), blurRadius: 4),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        // En haut à gauche : « En ligne » (règle unique : [isPeerOnline],
        // réciprocité comprise), sinon « NOUVEAU ». Jamais les deux.
        if (widget.badges &&
            widget.badgeOpacity > 0 &&
            (_online(p) || p.isNewcomer))
          Positioned(
            top: 12,
            left: 12,
            child: IgnorePointer(
              child: Opacity(
                opacity: widget.badgeOpacity.clamp(0.0, 1.0),
                child: _online(p)
                    ? const _OnlinePill()
                    : _Badge(
                        text: AppStrings.t('feed_new_badge'),
                        gradient:
                            const LinearGradient(colors: [_kBlue, _kCyan]),
                        textColor: Colors.white,
                      ),
              ),
            ),
          ),
      ],
      ),
    );
  }
}

/// La vraie photo fond sur les 20 % du bas (mode écriture), laissant voir la
/// copie floutée dessous. (Pas de BackdropFilter dedans : un ShaderMask
/// l'éteindrait.)
class _FadeBottom extends StatelessWidget {
  const _FadeBottom({
    required this.enabled,
    required this.child,
    required this.block,
  });

  final bool enabled;
  final Widget child;

  /// La hauteur, en pixels, de ce qui est posé sur le bas : toute cette zone est
  /// floue ; la photo nette reprend 44 px plus haut, en fondu.
  final double block;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) {
        final h = rect.height <= 0 ? 1.0 : rect.height;
        final end = ((h - block + 8) / h).clamp(0.0, 1.0);
        final start = ((h - block - 44) / h).clamp(0.0, end);
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Colors.white, Colors.white, Colors.transparent],
          stops: [0, start, end],
        ).createShader(rect);
      },
      child: child,
    );
  }
}

/// « Prénom, âge », le drapeau et le pays, puis les puces qui tiennent.
class _CardInfo extends StatelessWidget {
  const _CardInfo({
    required this.profile,
    this.chips = true,
    this.compact = false,
    this.nameSize,
    this.extrasT = 1,
    this.onName,
  });

  /// Combien des puces d'intérêts reste visible : 1 sur la carte du fil, 0 en
  /// écriture. Entre les deux elles se replient et s'effacent en montant avec le
  /// prénom, au lieu de disparaître d'un coup (et de resurgir à la fermeture).
  final double extrasT;

  Widget _collapse(Widget w) {
    final t = extrasT.clamp(0.0, 1.0);
    if (t >= 1) return w;
    return ClipRect(
      child: Align(
        alignment: Alignment.topLeft,
        heightFactor: t,
        child: Opacity(opacity: t, child: w),
      ),
    );
  }

  /// La taille du prénom : 26 sur la carte du fil, 28 en écriture, et tout ce
  /// qu'il y a entre pendant que la carte s'ouvre.
  final double? nameSize;

  final RemoteProfile profile;
  final bool chips;

  /// Mode écriture : prénom à 28, l'audio s'il y en a un, ni bio ni puces.
  final bool compact;

  /// Toucher le prénom ou le pays ouvre le profil. Sans ça, sur une carte à
  /// plusieurs photos, ils tombaient dans la zone « photo précédente ».
  final VoidCallback? onName;

  /// Translucide : le toucher est pris ici, mais un glissement parti du texte
  /// fait toujours défiler les photos dessous.
  Widget _opensProfile(Widget row) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: onName,
        child: IgnorePointer(child: row),
      );

  static const _shadow = [Shadow(color: Color(0x80000000), blurRadius: 6)];

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final name = p.displayName.trim().isEmpty ? '—' : p.displayName.trim();
    final title = p.age != null ? '$name, ${p.age}' : name;
    final country = p.country.trim();
    // La clé anglaise du pays (celle du globe), si le globe le connaît.
    String? geoKey;
    for (final e in kGlobeCountries.entries) {
      if (e.value.dbName == country) {
        geoKey = e.key;
        break;
      }
    }
    final persona = personaCategoryByLabel(p.personaCategory);
    final labels = <String>[
      if (persona != null)
        '${persona.emoji} ${personaCategoryLabel(p.personaCategory)}',
      for (final tag in p.interests) interestPillText(tag),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _opensProfile(
          Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: nameSize ?? (compact ? 28 : 26),
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.5,
                  height: 1.15,
                  shadows: _shadow,
                ),
              ),
            ),
            if (p.isVerified) ...[
              const SizedBox(width: 8),
              Container(
                width: 22,
                height: 22,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [_kBlue, _kCyan],
                  ),
                ),
                child: const Icon(Icons.check_rounded,
                    size: 15, color: Colors.white),
              ),
            ],
          ],
        )),
        if (country.isNotEmpty) ...[
          const SizedBox(height: 8),
          _opensProfile(
            Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // La silhouette du pays aux couleurs de son drapeau, comme dans la
              // rangée du haut ; un pays absent du globe garde le drapeau rond.
              // Un petit halo lumineux derrière, aux couleurs du drapeau.
              if (geoKey != null)
                _GlowBehind(
                  child: CountrySilhouette(
                    geoName: geoKey,
                    iso2: countryIso2For(country),
                    size: 30,
                  ),
                )
              else
                _GlowBehind(
                  child: RoundFlag(
                    country: country,
                    language: p.language,
                    size: 30,
                  ),
                ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  country,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontFamily: SC.brandFont,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                    shadows: _shadow,
                  ),
                ),
              ),
            ],
          )),
        ],
        // Bio OU audio, jamais les deux : l'audio, quand il y en a un, prend la
        // place de la bio ET des puces. Sans audio : la bio, deux lignes au plus.
        // La bio reste (deux lignes au plus) : en écriture elle MONTE avec le
        // prénom et le pays, au-dessus des réponses rapides.
        if (chips && !p.hasVoiceIntro && p.bio.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          // Directement dans la langue de l'interface, avec « voir l'original ».
          TranslatedProfileText(
            text: p.bio.trim(),
            profileId: p.id,
            field: 'bio',
            fromLang: p.language,
            toggle: true,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xEBFFFFFF),
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              height: 1.4,
              shadows: [
                Shadow(
                  color: Color(0x99000000),
                  blurRadius: 6,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ],
        // Une présentation vocale remplace les pastilles d'intérêts.
        if ((chips || compact) && p.hasVoiceIntro) ...[
          const SizedBox(height: 1),
          DiscoverVoiceMini(profile: p),
        ] else if (chips && labels.isNotEmpty)
          _collapse(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                IgnorePointer(child: _ChipRow(labels: labels)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Un petit halo lumineux derrière un drapeau : une copie floue de lui-même,
/// dessous. Il suit donc la forme du pays et prend ses couleurs (le jaune du
/// Brésil, le rouge du Japon…), sans aucune teinte à choisir.
class _GlowBehind extends StatelessWidget {
  const _GlowBehind({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
          child: Opacity(opacity: 0.85, child: child),
        ),
        child,
      ],
    );
  }
}

/// Une seule ligne de puces : celle qui ne tient pas en entier n'est pas
/// affichée.
class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.labels});

  final List<String> labels;

  static const double _gap = 6;
  static const double _padding = 11;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: Colors.white,
      fontSize: 13,
      fontWeight: FontWeight.w700,
      height: 1.2,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final shown = <String>[];
        var used = 0.0;
        for (final label in labels) {
          final painter = TextPainter(
            text: TextSpan(
              text: label,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          // + 2 : le liseré, + 1 : les arrondis de mesure.
          final width = painter.width + 2 * _padding + 3;
          painter.dispose();
          final next = used == 0 ? width : used + _gap + width;
          if (next > box.maxWidth) continue;
          used = next;
          shown.add(label);
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, label) in shown.indexed) ...[
              if (i > 0) const SizedBox(width: _gap),
              Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: _padding),
                decoration: BoxDecoration(
                  color: const Color(0x24FFFFFF),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: const Color(0x38FFFFFF)),
                ),
                child: Center(
                  widthFactor: 1,
                  child: Text(label, maxLines: 1, style: style),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// La pastille « En ligne » : verre sombre, bord vert, un point qui CLIGNOTE :
/// il respire (de 45 % à 100 %) pendant qu'un anneau grandit de 9 à 26 en
/// s'effaçant, 1,4 s en boucle. Figé si « réduire les animations ».
class _OnlinePill extends StatefulWidget {
  const _OnlinePill();

  @override
  State<_OnlinePill> createState() => _OnlinePillState();
}

class _OnlinePillState extends State<_OnlinePill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: SC.blurThin, sigmaY: SC.blurThin),
        child: Container(
          height: 28,
          padding: const EdgeInsets.only(left: 9, right: 11),
          decoration: BoxDecoration(
            color: const Color(0x8C070D1F),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: SC.online.withValues(alpha: 0.55),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 9,
                height: 9,
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, _) => Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      if (_pulse.isAnimating)
                        Container(
                          width: 9 + 17 * _pulse.value,
                          height: 9 + 17 * _pulse.value,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: SC.online
                                .withValues(alpha: 0.6 * (1 - _pulse.value)),
                          ),
                        ),
                      // Le point lui-même respire : plein, puis presque éteint.
                      Opacity(
                        opacity: _pulse.isAnimating
                            ? 0.45 +
                                0.55 *
                                    (0.5 + 0.5 * math.cos(2 * math.pi * _pulse.value))
                            : 1,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: SC.online,
                            border: Border.all(
                              color: const Color(0xFF070D1F),
                              width: 1,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                AppStrings.t('online_now'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.text,
    required this.textColor,
    required this.gradient,
  });

  final String text;
  final Color textColor;
  final Gradient gradient;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: textColor,
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

/// Message (dégradé bleu), ami et cœur (verre), à cheval sur le bas de la
/// carte.
class _Actions extends StatelessWidget {
  const _Actions({
    this.messageKey,
    this.friendKey,
    this.heartKey,
    required this.liked,
    required this.onMessage,
    required this.onLike,
    required this.requested,
    required this.onFriend,
  });

  /// Pour lire leur place à l'ouverture de l'écriture.
  final GlobalKey? messageKey;
  final GlobalKey? friendKey;
  final GlobalKey? heartKey;

  /// Demande d'ami envoyée (ou déjà amis) : le bouton ami.
  final bool requested;
  final VoidCallback onFriend;

  /// Like envoyé (ou déjà amis) : le cœur.
  final bool liked;
  final VoidCallback onMessage;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: KeyedSubtree(
            key: messageKey,
            child: _MessageButton(onTap: onMessage),
          ),
        ),
        const SizedBox(width: 10),
        KeyedSubtree(
          key: friendKey,
          child: _GlassButton(
            onPage: true,
          label: AppStrings.t('add_friend_short'),
          selected: requested,
          onTap: onFriend,
          child: Icon(
            requested ? Icons.how_to_reg_rounded : Icons.person_add_rounded,
            size: 23,
            color: SC.light ? _kInk : Colors.white,
          ),
        ),
        ),
        const SizedBox(width: 10),
        KeyedSubtree(
          key: heartKey,
          child: _HeartButton(liked: liked, onTap: onLike, onPage: true),
        ),
      ],
    );
  }
}

class _MessageButton extends StatelessWidget {
  const _MessageButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: _kButton,
        padding: const EdgeInsets.symmetric(horizontal: 30),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [_kBlue, Color(0xFF2B7FFF), _kCyan],
            stops: [0, 0.52, 1],
          ),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: const Color(0x47FFFFFF)),
          // Calmé (26 -> 14, 0x80 -> 0x59) : à pleine hauteur, le halo
          // remontait assez pour percer sous les bulles pays quand la
          // carte précédente n'est plus censée se voir.
          boxShadow: const [
            BoxShadow(
              color: Color(0x592B7FFF),
              blurRadius: 14,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Center(
          widthFactor: 1,
          // Une langue longue ou un petit écran : le tout rétrécit.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.chat_bubble_rounded,
                    size: 21, color: Colors.white),
                const SizedBox(width: 8),
                Text(
                  AppStrings.t('profile_message'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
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

/// Un rond de verre de 54 px (verre Flutter, pas de vue native).
class _GlassButton extends StatelessWidget {
  const _GlassButton({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
    this.size = _kButton,
    this.onPage = false,
  });

  /// Le diamètre : 54 sous la carte, 52 en mode écriture.
  final double size;

  /// Posé sur la PAGE (la rangée du bas du fil, qui dépasse de la carte) et non
  /// sur la photo. En mode clair, un verre blanc y disparaît : il prend alors
  /// une teinte d'encre.
  final bool onPage;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      toggled: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            // Ombre dehors seulement (sous le verre, elle le noircirait), et
            // sans décalage : décalée, elle dessinait un second rond.
            boxShadow: [
              BoxShadow(
                color: Color(0x4D000000),
                blurRadius: 14,
                blurStyle: BlurStyle.outer,
              ),
            ],
          ),
          child: ClipOval(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: SC.blurRegular, sigmaY: SC.blurRegular),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  // Le reflet du haut.
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: onPage && SC.light
                        ? const [Color(0x2904123A), Color(0x1A04123A)]
                        : const [Color(0x3DFFFFFF), Color(0x24FFFFFF)],
                    stops: const [0, 0.5],
                  ),
                  border: Border.all(
                    color: onPage && SC.light
                        ? const Color(0x4D04123A)
                        : const Color(0x4DFFFFFF),
                  ),
                ),
                child: Center(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Le cœur : en contour au repos, il se remplit au toucher, avec un « pop ».
class _HeartButton extends StatefulWidget {
  const _HeartButton({
    required this.liked,
    required this.onTap,
    this.size = _kButton,
    this.onPage = false,
  });

  final double size;
  final bool onPage;
  final bool liked;
  final VoidCallback onTap;

  @override
  State<_HeartButton> createState() => _HeartButtonState();
}

class _HeartButtonState extends State<_HeartButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
    value: 1,
  );

  @override
  void didUpdateWidget(_HeartButton old) {
    super.didUpdateWidget(old);
    if (widget.liked && !old.liked) _pop.forward(from: 0);
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  /// 0,4 → 1,3 (à 60 %) → 1.
  double _scale(double t) {
    if (t < 0.6) return 0.4 + 0.9 * Curves.easeOut.transform(t / 0.6);
    return 1.3 - 0.3 * Curves.easeInOut.transform((t - 0.6) / 0.4);
  }

  @override
  Widget build(BuildContext context) {
    final liked = widget.liked;
    return _GlassButton(
      size: widget.size,
      onPage: widget.onPage,
      label: AppStrings.t('discover_like_label'),
      selected: liked,
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _pop,
        builder: (context, child) =>
            Transform.scale(scale: _scale(_pop.value), child: child),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Icon(
            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            key: ValueKey(liked),
            size: 24,
            // Liké : rouge, dans les deux thèmes. Sinon blanc, ou l'encre sur la
            // page en mode clair.
            color: liked
                ? const Color(0xFFFF3B5C)
                : (widget.onPage && SC.light ? _kInk : Colors.white),
          ),
        ),
      ),
    );
  }
}

/// Mesure la hauteur de son enfant, à chaque changement (le champ grandit avec
/// le texte) : la carte posée derrière en a besoin pour placer ses infos.
class _MeasureSize extends StatefulWidget {
  const _MeasureSize({required this.child, required this.onHeight});

  final Widget child;
  final ValueChanged<double> onHeight;

  @override
  State<_MeasureSize> createState() => _MeasureSizeState();
}

class _MeasureSizeState extends State<_MeasureSize> {
  void _report() {
    if (!mounted) return;
    final size = context.size;
    if (size != null && size.height > 0) widget.onHeight(size.height);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _report());
        return true;
      },
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
  }
}

/// Deux réponses rapides au-dessus du champ : toucher envoie le texte comme un
/// message normal (traduit comme les autres).
class _QuickReplies extends StatelessWidget {
  const _QuickReplies({required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final texts = [
      AppStrings.t('feed_quick_1'),
      AppStrings.t('feed_quick_2'),
    ];
    // Côte à côte quand ça tient, chacune à la largeur de son texte — et le
    // texte EN ENTIER : sur un écran étroit, la seconde passe à la ligne au lieu
    // d'être coupée avec « … ».
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in texts)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onPick(t),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    // Du verre blanc à 16 %, un bord à 30 %.
                    color: const Color(0x29FFFFFF),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: const Color(0x4DFFFFFF)),
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      t,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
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

/// Le champ posé sur le clavier : une pilule de 58 au bord en dégradé de marque,
/// transparente tout autour (la photo et le fond passent), et l'envoi — un rond
/// de 46 en dégradé de marque, grisé tant que le champ est vide.
class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.name,
    required this.sending,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String name;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final ink = light ? _kInk : Colors.white;
    // Un tap sur la barre ne ferme rien.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            12, 0, 12, 10 + MediaQuery.paddingOf(context).bottom),
        child: Container(
          constraints: const BoxConstraints(minHeight: 58),
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            gradient: SC.brandGradient,
            borderRadius: BorderRadius.circular(29),
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 4, 6, 4),
            decoration: BoxDecoration(
              color: light ? Colors.white : const Color(0xFF0D1A3A),
              borderRadius: BorderRadius.circular(27),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    keyboardType: TextInputType.multiline,
                    cursorColor: light ? _kBlue : Colors.white,
                    style: TextStyle(
                      color: ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      hintText:
                          AppStrings.t('feed_write_to', args: {'name': name}),
                      hintMaxLines: 1,
                      hintStyle: TextStyle(
                        color: ink.withValues(alpha: 0.5),
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: controller,
                  builder: (context, value, _) {
                    final ready = value.text.trim().isNotEmpty;
                    return Semantics(
                      button: true,
                      label: AppStrings.t('send_emoji'),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: ready && !sending ? onSend : null,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: ready ? SC.brandGradient : null,
                            color: ready
                                ? null
                                : ink.withValues(alpha: light ? 0.1 : 0.14),
                          ),
                          child: sending
                              ? const Padding(
                                  padding: EdgeInsets.all(13),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  Icons.send_rounded,
                                  size: 22,
                                  color: ready
                                      ? Colors.white
                                      : ink.withValues(
                                          alpha: light ? 0.4 : 0.5),
                                ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
