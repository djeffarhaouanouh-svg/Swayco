import 'dart:async' show unawaited;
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
import '../services/persona_categories.dart';
import '../services/profile_api.dart';
import '../services/profile_text_i18n.dart';
import '../theme/swayco_theme.dart';
import 'discover_ad_card.dart';
import 'feed_snap.dart';
import 'interest_chip.dart' show interestPillText;
import 'round_flag.dart';
import 'discover_voice_mini.dart';
import 'swayco_animations.dart';
import 'translated_profile_text.dart';
import 'voice_intro_player.dart';
import '../theme/swayco_palette.dart';
import 'flag_gradients.dart';
import 'glass_frame.dart';

/// Une carte du fil : la personne et ses photos (au moins une).
typedef FeedEntry = ({RemoteProfile profile, List<String> photos});

const Color _kInk = Color(0xFF04123A);
const Color _kYellow = Color(0xFFF4FF1F);
const Color _kBlue = Color(0xFF1F5EFF);
const Color _kCyan = Color(0xFF18DDEA);

/// Le cadre en verre (maquette 5a) : 6 px autour d'une photo 4:5.
/// Le contour aux couleurs du drapeau : un trait de 3, des coins de 32.
const double _kFrame = 3;
const double _kFrameRadius = 32;
const double _kPhotoRadius = 29;

/// En écriture, la carte garde son cadre de verre de 6 (photo à coins de 26).
const double _kGlassFrame = 6;
const double _kGlassPhotoRadius = 26;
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
  });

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

class _DiscoverFeedState extends State<DiscoverFeed> {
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
    _heldItem = item;
    _snap.frozen = true;
    final text = _drafts[p.id] ?? '';
    _draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _writing = entry);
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
    if (entry == null) return;
    _drafts[entry.profile.id] = _draft.text;
    setState(() => _writing = null);
    _focus.unfocus();
    widget.onComposing(false);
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
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _draft.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _placeAds();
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
            // Les cartes s'estompent en glissant sous la rangée de pays. (Pas de
            // ShaderMask : il éteindrait le verre du cœur.)
            const Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 16,
              child: _Fade(top: true),
            ),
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

  /// Écrire : la carte rétrécit au-dessus du champ posé sur le clavier. Elle
  /// prend la place qui reste, donc rapetisse encore quand le message grandit.
  Widget _composeLayer(FeedEntry? entry, double cardHeight) {
    final p = entry?.profile;
    final first = p?.displayName.trim().split(RegExp(r'\s+')).first ?? '';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _closeComposer,
      child: Column(
        children: [
          Expanded(
            child: entry == null || p == null
                ? const SizedBox.expand()
                : LayoutBuilder(
              builder: (context, box) {
                final room = math.max(0.0, box.maxHeight - 2 * _kTopPad);
                final small = math.min(cardHeight, room);
                return TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, _) {
                    final from = math.min(cardHeight, box.maxHeight);
                    return Stack(
                      children: [
                        Positioned(
                          left: _kSide,
                          right: _kSide,
                          top: _fromTop + (_kTopPad - _fromTop) * t,
                          height: from + (small - from) * t,
                          child: _FeedCard(
                            entry: entry,
                            page: _page[p.id] ?? 0,
                            onPage: (n) => _page[p.id] = n,
                            onTap: _closeComposer,
                            writing: true,
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          // Toucher le champ ou l'envoi ne ferme pas le clavier.
          TextFieldTapRegion(
            child: _Composer(
              controller: _draft,
              focusNode: _focus,
              name: first,
              sending: _sending,
              onSend: _submit,
            ),
          ),
        ],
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
  });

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
    final light = SC.light;
    final photos = ClipRRect(
          borderRadius:
              BorderRadius.circular(writing ? _kGlassPhotoRadius : _kPhotoRadius),
          child: _CardPhotos(
            entry: entry,
            page: page,
            onPage: onPage,
            // En écrivant, un toucher ne fait que fermer le clavier.
            onSideTap: writing ? null : onTap,
            badges: !writing,
            // On peut faire défiler les photos en partant du texte : seul le
            // lecteur audio prend le toucher.
            overlay: Positioned.fill(
              child: Stack(
                children: [
                  Positioned(
                    left: 16,
                    // La place de l'éventail, quand il y en a un.
                    right: !writing && entry.photos.length > 1 ? 76 : 16,
                    // Au-dessus des boutons qui chevauchent le bas.
                    bottom: writing
                        ? 14
                        // La zone tactile du lecteur déborde de 7 sous lui.
                        : (entry.profile.hasVoiceIntro ? 35 : 42),
                    child: _CardInfo(
                      profile: entry.profile,
                      chips: !writing,
                      onName: writing ? null : onTap,
                    ),
                  ),
                  // « Il y a d'autres photos ».
                  if (!writing && entry.photos.length > 1)
                    Positioned(
                      right: 12,
                      bottom: 56,
                      child: IgnorePointer(
                        child: SizedBox(
                          width: 66 * _kFanScale,
                          height: 78 * _kFanScale,
                          child: FittedBox(
                            child: _PhotoFan(photos: entry.photos),
                          ),
                        ),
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
      // En écriture : le cadre de verre. Sinon : le contour aux couleurs du
      // drapeau du pays.
      child: writing
          ? GlassFrame(
              radius: _kFrameRadius,
              padding: _kGlassFrame,
              light: light,
              child: photos,
            )
          : _FlagRing(profile: entry.profile, child: photos),
    );
  }
}

/// Le contour de la carte : un dégradé aux couleurs du drapeau (3 à 4 couleurs
/// si le pays est connu) et une lueur dessous. La lueur descend plutôt qu'elle
/// ne monte : au repos elle ne doit pas passer sous les bulles des pays.
class _FlagRing extends StatelessWidget {
  const _FlagRing({required this.profile, required this.child});

  final RemoteProfile profile;
  final Widget child;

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

    final colors = [for (final c in g.colors) legible(c)];
    // La lueur est plus douce en clair : une grosse tache colorée sur du blanc
    // salit la page.
    final glowA = light ? 0.26 : 0.45;
    final glowB = light ? 0.20 : 0.35;
    return Container(
      padding: const EdgeInsets.all(_kFrame),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_kFrameRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
          stops: g.stops,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.first.withValues(alpha: glowA),
            blurRadius: 26,
            offset: const Offset(0, 8),
          ),
          BoxShadow(
            color: colors.last.withValues(alpha: glowB),
            blurRadius: 44,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// La taille de l'éventail par rapport à sa maquette.
const double _kFanScale = 0.85;

/// Le carrousel : on fait défiler les photos de gauche à droite dans la carte.
class _CardPhotos extends StatefulWidget {
  const _CardPhotos({
    required this.entry,
    required this.page,
    required this.onPage,
    required this.overlay,
    required this.badges,
    this.onSideTap,
  });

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
        ScrollConfiguration(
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
        if (widget.badges && p.isNewcomer)
          Positioned(
            top: 12,
            left: 12,
            child: IgnorePointer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (p.isNewcomer)
                    _Badge(
                      text: AppStrings.t('feed_new_badge'),
                      gradient:
                          const LinearGradient(colors: [_kBlue, _kCyan]),
                      textColor: Colors.white,
                    ),
                ],
              ),
            ),
          ),
      ],
      ),
    );
  }
}

/// L'éventail de photos en bas à droite de la carte (« Éventail » 1a) : de 2 à 5
/// photos selon le nombre réel, celle de devant en jaune avec une pastille ↗.
/// Il ne montre pas le nombre. Flotte 3,2 s en boucle (coupé si « réduire les
/// animations »). Il ne prend pas le toucher : c'est le bord droit de la photo.
class _PhotoFan extends StatefulWidget {
  const _PhotoFan({required this.photos});

  final List<String> photos;

  @override
  State<_PhotoFan> createState() => _PhotoFanState();
}

class _PhotoFanState extends State<_PhotoFan>
    with SingleTickerProviderStateMixin {
  late final AnimationController _float = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context);
    if (still) {
      _float.stop();
      _started = false;
    } else if (!_started) {
      _started = true;
      _float.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _float.dispose();
    super.dispose();
  }

  Widget _img(String url) => Image(
        // Vignette de 66 × 78 points : décodée petite, pas en pleine taille.
        image: cachedImage(url, decodeWidth: 300),
        frameBuilder: fadeInFrameBuilder,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF222222)),
      );

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    final shown = math.min(photos.length, 5);
    final behind = shown - 1;
    return AnimatedBuilder(
        animation: _float,
        builder: (context, child) {
          final t = Curves.easeInOut.transform(_float.value);
          return Transform.translate(
            offset: Offset(0, -6 * t),
            child: Transform.rotate(angle: 2 * t * math.pi / 180, child: child),
          );
        },
        child: SizedBox(
          width: 66,
          height: 78,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomRight,
            children: [
              // Lueur derrière.
              Positioned(
                right: -4,
                bottom: -2,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                  child: Container(
                    width: 76,
                    height: 76,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          Color(0x61F4FF1F),
                          Color(0x2E18DDEA),
                          Color(0x0018DDEA),
                        ],
                        stops: [0, 0.55, 0.72],
                      ),
                    ),
                  ),
                ),
              ),
              // Les photos du dessous : photos[0..behind-1], de -30° à +10°.
              for (var i = 0; i < behind; i++)
                Positioned(
                  right: ((6 + i * 3) * 0.55).round() + 4.0,
                  bottom: 4,
                  child: Transform.rotate(
                    angle: (behind == 1 ? -12 : -30 + i * (40 / (behind - 1))) *
                        math.pi /
                        180,
                    alignment: const Alignment(0.8, 1.0),
                    child: Container(
                      width: 38,
                      height: 52,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: Colors.white
                              .withValues(alpha: (0.5 + 0.1 * i).clamp(0.0, 1.0)),
                          width: 2,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x73000000),
                            blurRadius: 20,
                            offset: Offset(0, 10),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _img(photos[i]),
                    ),
                  ),
                ),
              // Celle de devant : la 2e photo, en jaune, tournée de +14°.
              Positioned(
                right: 2,
                bottom: 0,
                child: Transform.rotate(
                  angle: 14 * math.pi / 180,
                  alignment: Alignment.bottomRight,
                  child: SizedBox(
                    width: 44,
                    height: 58,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 40,
                          height: 54,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: SC.accent, width: 2.5),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFF4FF1F)
                                    .withValues(alpha: 0.25),
                                spreadRadius: 3,
                              ),
                              const BoxShadow(
                                color: Color(0x8C000000),
                                blurRadius: 26,
                                offset: Offset(0, 12),
                              ),
                              BoxShadow(
                                color: const Color(0xFFF4FF1F)
                                    .withValues(alpha: 0.4),
                                blurRadius: 24,
                              ),
                            ],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: _img(photos[1]),
                        ),
                        Positioned(
                          right: -4,
                          bottom: -4,
                          child: Container(
                            width: 15,
                            height: 15,
                            decoration: BoxDecoration(
                              color: SC.accent,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.arrow_outward_rounded,
                              size: 11,
                              color: SC.onAccent,
                            ),
                          ),
                        ),
                      ],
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

/// « Prénom, âge », le drapeau et le pays, puis les puces qui tiennent.
class _CardInfo extends StatelessWidget {
  const _CardInfo({required this.profile, this.chips = true, this.onName});

  final RemoteProfile profile;
  final bool chips;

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
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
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
              RoundFlag(country: country, language: p.language, size: 23),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  country,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    shadows: _shadow,
                  ),
                ),
              ),
            ],
          )),
        ],
        // La bio, deux lignes au plus.
        if (chips && p.bio.trim().isNotEmpty) ...[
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
        if (chips && p.hasVoiceIntro) ...[
          const SizedBox(height: 1),
          DiscoverVoiceMini(profile: p),
        ] else if (chips && labels.isNotEmpty) ...[
          const SizedBox(height: 8),
          IgnorePointer(child: _ChipRow(labels: labels)),
        ],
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
    required this.liked,
    required this.onMessage,
    required this.onLike,
    required this.requested,
    required this.onFriend,
  });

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
        Flexible(child: _MessageButton(onTap: onMessage)),
        const SizedBox(width: 10),
        _GlassButton(
          label: AppStrings.t('add_friend_short'),
          selected: requested,
          onTap: onFriend,
          child: Icon(
            requested ? Icons.how_to_reg_rounded : Icons.person_add_rounded,
            size: 23,
            color: Colors.white,
          ),
        ),
        const SizedBox(width: 10),
        _HeartButton(liked: liked, onTap: onLike),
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
  });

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
                width: _kButton,
                height: _kButton,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  // Le reflet du haut.
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x3DFFFFFF), Color(0x24FFFFFF)],
                    stops: [0, 0.5],
                  ),
                  border: Border.all(color: const Color(0x4DFFFFFF)),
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
  const _HeartButton({required this.liked, required this.onTap});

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
            // Liké : rouge, dans les deux thèmes.
            color: liked ? const Color(0xFFFF3B5C) : Colors.white,
          ),
        ),
      ),
    );
  }
}

/// La barre posée sur le clavier : le champ (jusqu'à 4 lignes) et l'envoi.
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
      child: Container(
        color: light ? const Color(0xF7F3F4F8) : const Color(0xF50E0E0E),
        padding: EdgeInsets.fromLTRB(
            12, 10, 12, 10 + MediaQuery.paddingOf(context).bottom),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.centerLeft,
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                decoration: BoxDecoration(
                  color: light ? Colors.white : const Color(0x1AFFFFFF),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: _kYellow, width: 1.5),
                ),
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  keyboardType: TextInputType.multiline,
                  cursorColor: light ? _kBlue : _kYellow,
                  style: TextStyle(color: ink, fontSize: 15, height: 1.4),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    hintText: AppStrings.t('feed_write_to',
                        args: {'name': name}),
                    hintMaxLines: 1,
                    hintStyle: TextStyle(
                      color: ink.withValues(alpha: 0.5),
                      fontSize: 15,
                      height: 1.4,
                    ),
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
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ready
                            ? _kYellow
                            : ink.withValues(alpha: light ? 0.1 : 0.14),
                      ),
                      child: sending
                          ? const Padding(
                              padding: EdgeInsets.all(14),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: _kInk,
                              ),
                            )
                          : Icon(
                              Icons.arrow_upward_rounded,
                              size: 24,
                              color: ready
                                  ? _kInk
                                  : ink.withValues(alpha: light ? 0.4 : 0.5),
                            ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
