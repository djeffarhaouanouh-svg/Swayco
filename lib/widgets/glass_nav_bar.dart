import 'dart:ui';

import 'package:cupertino_native_plus/cupertino_native_plus.dart' as cnp;
import 'package:flutter/cupertino.dart' show CupertinoTheme, CupertinoThemeData;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../services/app_strings.dart';
import '../services/platform_glass.dart';
import '../theme/swayco_theme.dart';
import 'spring_press.dart';
import 'swayco_animations.dart';
import 'swayco_nav_icons.dart';
import '../theme/swayco_palette.dart';

/// Couleurs de la barre : blanc en sombre ; en clair, bleu #1F5EFF pour l'onglet
/// actif et gris-bleu pour les autres.
Color _navActiveColor() => SC.light ? SC.brandBlueDeep : Colors.white;
Color _navInactiveColor() =>
    SC.light ? const Color(0xFF8A94B0) : Colors.white.withValues(alpha: 0.50);

/// WhatsApp-style lens magnification for the nav icon at index [i], given the
/// continuous pill position [frac]. The icon swells as the pill slides PAST it
/// and returns to its normal size once the pill settles ON it: a parabolic
/// bump that is 1.0 at distance 0 (settled) and 1.0 at distance >= 1 (far),
/// peaking at ~`1 + amp` mid-transit. Tune [amp].
double _navLensScale(int i, double frac, {double amp = 0.45}) {
  final d = (i - frac).abs().clamp(0.0, 1.0);
  return 1.0 + amp * 4.0 * d * (1.0 - d);
}

/// Pill-centred lens magnification: the icon directly under the dragging pill
/// is the biggest (distance 0 → `1 + amp`), tapering back to 1.0 a slot away.
/// Used WHILE dragging the pill, where the icon under the finger should bulge.
double _navPeakLens(int i, double frac, {double amp = 0.45}) {
  final d = (i - frac).abs().clamp(0.0, 1.0);
  return 1.0 + amp * (1.0 - d);
}

/// Taille des icônes de la barre. Plus de nom dessous : elles récupèrent sa
/// place (icône 22 + écart 3 + nom 9 = ~34 de haut avant ; 22 pour l'icône seule).
const double _kNavIconSize = 29;

/// Fait rebondir l'icône Messages (la fin du tampon du pays).
final ValueNotifier<int> navChatBump = ValueNotifier<int>(0);

/// Label painted on a nav-bar unread chip. A single arrival is a dot
/// (`null`); two or more show `+N`, capped at `+99`.
String? navBarUnreadLabel(int count) {
  if (count <= 1) return null;
  return '+${count > 99 ? 99 : count}';
}

/// Floating island-style glass nav bar. Rendered by [RootShell] as a centred
/// pill that floats above the bottom safe area. Callers must reserve
/// [totalReservedHeight] at the bottom of their content.
class GlassNavBar extends StatefulWidget {
  const GlassNavBar({
    super.key,
    required this.selected,
    required this.unreadChat,
    required this.unreadRequests,
    required this.onSelect,
    this.hugTopCorners = false,  // kept for API compat — no longer used
    this.selectedFraction,
  });

  final int selected;

  /// Continuous tab position (e.g. 1.4 mid-swipe between tabs 1 and 2). When
  /// provided, the highlight pill tracks it in real time so it glides with
  /// the page swipe instead of snapping.
  final double? selectedFraction;
  final int unreadChat;
  final int unreadRequests;
  final ValueChanged<int> onSelect;
  final bool hugTopCorners; // no-op with floating design

  /// Height of the pill content area. A 22px icon + 3px gap + 9px caption is
  /// ~34px of actual content — 70 left it visibly padded/thick top and
  /// bottom; 60 keeps it a comfortable tap target without the extra bulk.
  static const double height = 60;

  /// Gap between the pill bottom and the screen safe-area top. Volontairement
  /// court : la barre est posée bas, près du pouce.
  static const double floatBottom = 8.0;

  /// Side inset of the floating island. Tight enough that four labelled
  /// tabs have room, without kissing the screen edge.
  static const double floatSide = 20.0;

  /// Total vertical space to reserve below content (height + float gap).
  static const double totalReservedHeight = height + floatBottom;

  // Kept for callers that still reference hugRadius — value unused in layout.
  static const double hugRadius = 28;

  @override
  State<GlassNavBar> createState() => _GlassNavBarState();
}

class _GlassNavBarState extends State<GlassNavBar>
    with SingleTickerProviderStateMixin {
  // ── Drag-to-switch (iOS-26 liquid glass): press & hold the bar, the pill
  // grows, then slide left/right to pick a tab; release snaps to the nearest.
  double? _dragFrac; // pill position override while dragging / settling
  bool _dragging = false; // finger held → pill grown + pill-centred lens
  double _slot = 1; // slot width, cached from the LayoutBuilder each build
  int _count = 1; // number of tabs
  int _lastHovered = -1; // last tab the pill crossed (for a tick of haptic)

  // Snap-back animation played on release: glides the pill from where the
  // finger let go to the nearest tab, then hands control back to the pager.
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  double _settleFrom = 0;
  double _settleTo = 0;

  @override
  void initState() {
    super.initState();
    _settle
      ..addListener(() {
        setState(() {
          _dragFrac = lerpDouble(
            _settleFrom,
            _settleTo,
            Curves.easeOutCubic.transform(_settle.value),
          );
        });
      })
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) {
          setState(() => _dragFrac = null);
        }
      });
    if (useNativeGlass) _loadNativeIcons();
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  // Map a local x (within the icon row) to a continuous tab position so the
  // pill centres under the finger.
  double _fracFromX(double dx) =>
      (dx / _slot - 0.5).clamp(0.0, (_count - 1).toDouble());

  void _onDragStart(double dx) {
    _settle.stop();
    final frac = _fracFromX(dx);
    _lastHovered = frac.round();
    HapticFeedback.selectionClick();
    setState(() {
      _dragging = true;
      _dragFrac = frac;
    });
  }

  void _onDragUpdate(double dx) {
    final frac = _fracFromX(dx);
    // A soft tick each time the pill crosses onto a new tab — iOS-style.
    final hovered = frac.round();
    if (hovered != _lastHovered) {
      _lastHovered = hovered;
      HapticFeedback.selectionClick();
    }
    setState(() => _dragFrac = frac);
  }

  void _onDragEnd() {
    final frac = _dragFrac ?? widget.selected.toDouble();
    final nearest = frac.round().clamp(0, _count - 1);
    widget.onSelect(nearest);
    setState(() => _dragging = false); // pill shrinks + lens off
    _settleFrom = frac;
    _settleTo = nearest.toDouble();
    _settle.forward(from: 0);
  }

  // ── Barre NATIVE (iOS 26+) : le vrai UITabBar d'Apple, en Liquid Glass.
  //
  // La liste d'items est créée UNE fois : `CNTabBar` recrée sa vue native dès
  // que la liste change d'IDENTITÉ (List == compare les références), et la
  // barre est reconstruite à chaque image du PageController.
  // Les pastilles ne sont PAS dans la vue native (voir _NativeBarBadges) : leur
  // dessin natif dépend de l'empilement interne d'UIKit sur iOS 26.
  // Pas de nom sous l'icône : décision déjà prise sur la barre Flutter.
  //
  // Les icônes sont les nôtres (SwaycoNavIcon), rendues en PNG blanc dans
  // assets/nav/ ; iOS les teinte (couleur active / grise), la carte de derrière
  // de Discover garde son 55 % d'opacité. Si le dessin de swayco_nav_icons.dart
  // change, ces PNG sont à régénérer.
  //
  // Chargées en OCTETS depuis Flutter : le chemin d'asset (recherche dans le
  // bundle iOS côté natif) n'a rien affiché sur le build 262.
  static const Size _navIconSize = Size(28, 28);
  static const List<String> _navIconFiles = [
    'chat',
    'discover',
    'requests',
    'profile',
  ];
  List<cnp.CNTabBarItem>? _nativeItems;

  Future<void> _loadNativeIcons() async {
    try {
      final data = await Future.wait([
        for (final n in _navIconFiles) rootBundle.load('assets/nav/$n.png'),
      ]);
      if (!mounted) return;
      setState(() {
        _nativeItems = [
          for (final d in data)
            cnp.CNTabBarItem(
              icon: cnp.CNIcon.png(
                d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes),
                size: _navIconSize,
              ),
            ),
        ];
      });
    } catch (_) {
      // Images illisibles : on garde une barre utilisable, en SF Symbols.
      if (!mounted) return;
      setState(() {
        _nativeItems = const [
          cnp.CNTabBarItem(icon: cnp.CNIcon.symbol('bubble.left.fill')),
          cnp.CNTabBarItem(icon: cnp.CNIcon.symbol('rectangle.stack.fill')),
          cnp.CNTabBarItem(icon: cnp.CNIcon.symbol('heart.fill')),
          cnp.CNTabBarItem(icon: cnp.CNIcon.symbol('person.fill')),
        ];
      });
    }
  }

  Widget _buildNative(BuildContext context) {
    final items = _nativeItems;
    // Le temps de lire les 4 petites images (quelques ms) : la place est gardée.
    if (items == null) return const SizedBox(height: GlassNavBar.height);
    // Le plugin lit la luminosité du thème Cupertino, pas SC.light : on la lui
    // impose, sinon une app en sombre sur un iPhone en clair aurait des
    // icônes inactives sombres sur fond sombre.
    return CupertinoTheme(
      data: CupertinoThemeData(
        brightness: SC.light ? Brightness.light : Brightness.dark,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          cnp.CNTabBar(
            items: items,
            currentIndex: widget.selected,
            onTap: widget.onSelect,
            tint: _navActiveColor(),
            // Pleine largeur de l'emplacement (comme la barre Flutter) : les
            // quatre onglets restent aux mêmes endroits, le tampon de message
            // (message_stamp.dart) retombe donc toujours sur Messages.
            shrinkCentered: false,
          ),
          // Les pastilles par-dessus la vue native, en Flutter : même jaune,
          // même fond sombre qu'avant, et aucun toucher intercepté.
          Positioned.fill(
            child: IgnorePointer(
              child: _NativeBarBadges(
                counts: [widget.unreadChat, 0, widget.unreadRequests, 0],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (useNativeGlass) return _buildNative(context);
    final selected = widget.selected;
    final selectedFraction = widget.selectedFraction;
    final unreadChat = widget.unreadChat;
    final unreadRequests = widget.unreadRequests;
    final onSelect = widget.onSelect;
    const height = GlassNavBar.height;
    final items = <_NavItemData>[
      _NavItemData(
        kind: SwaycoNavKind.chat,
        label: AppStrings.t('nav_chat'),
        badge: unreadChat,
      ),
      _NavItemData(
        // Les deux cartes de Discover ; la Terre est passée sur la bulle
        // « Filtrer » de la page.
        kind: SwaycoNavKind.discover,
        label: AppStrings.t('nav_search'),
      ),
      _NavItemData(
        kind: SwaycoNavKind.requests,
        label: AppStrings.t('nav_demandes'),
        badge: unreadRequests,
      ),
      _NavItemData(
        kind: SwaycoNavKind.profile,
        label: AppStrings.t('nav_tab3'),
      ),
    ];

    // The pill + items row — identical in every rendering path.
    final inner = SizedBox(
      height: height,
      child: LayoutBuilder(
            builder: (context, constraints) {
              // Each tab gets an equal slice of the full width; the pill and
              // the icons share the same slot geometry so they line up. Cache
              // slot/count so the drag gesture can map x → tab position.
              final slot = constraints.maxWidth / items.length;
              _slot = slot;
              _count = items.length;
              // Continuous pill position: a live drag (or its snap-back)
              // overrides everything, then the pager fraction (glides with a
              // swipe), else the settled tab. Drives the pill AND the lens.
              final frac =
                  _dragFrac ?? selectedFraction ?? selected.toDouble();
              final tracking = _dragFrac != null;
              final pillLeft = slot * frac;
              final pill = Center(
                child: AnimatedScale(
                  // Grows while the finger is held, springs back on release.
                  scale: _dragging ? 1.14 : 1.0,
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutBack,
                  child: Container(
                    // Marge latérale dans le slot : 6 de chaque côté. La pastille
                    // enveloppe l'icône ET sa légende plutôt que de les serrer.
                    width: slot - 12,
                    height: height - 10,
                    decoration: BoxDecoration(
                      color: SC.light
                          ? SwaycoPalette.light.navActive
                          : Colors.white
                              .withValues(alpha: _dragging ? 0.26 : 0.18),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: SC.light
                            ? Colors.transparent
                            : Colors.white.withValues(alpha: 0.28),
                      ),
                    ),
                  ),
                ),
              );
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Press & hold then slide to switch tabs. A quick tap on an
                // icon still wins the gesture arena (handled by _NavItem).
                onLongPressStart: (d) => _onDragStart(d.localPosition.dx),
                onLongPressMoveUpdate: (d) =>
                    _onDragUpdate(d.localPosition.dx),
                onLongPressEnd: (_) => _onDragEnd(),
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    // Sliding highlight pill. A live drag / its snap-back and
                    // a pager swipe both track immediately (plain Positioned);
                    // otherwise it animates between integer slots on tap.
                    if (tracking || selectedFraction != null)
                      Positioned(
                        left: pillLeft,
                        top: 0,
                        bottom: 0,
                        width: slot,
                        child: pill,
                      )
                    else
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                        left: pillLeft,
                        top: 0,
                        bottom: 0,
                        width: slot,
                        child: pill,
                      ),
                    // Items — one equal-width slot each.
                    Row(
                      children: [
                        for (var i = 0; i < items.length; i++)
                          Expanded(
                            child: SizedBox(
                              height: height,
                              child: _NavItem(
                                data: items[i],
                                selected: selected == i,
                                // Dragging → a lens centred on the pill (icon
                                // under the finger bulges). Otherwise the swipe
                                // bump that settles back to normal size.
                                magnify: _dragging
                                    ? _navPeakLens(i, frac)
                                    : _navLensScale(i, frac),
                                onTap: () => onSelect(i),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
      );

    // Half the (now shorter) bar height, so the outer shell stays a true
    // pill instead of over-rounding into a blob at the new proportions.
    const radius = BorderRadius.all(Radius.circular(GlassNavBar.height / 2));

    // Shader Liquid Glass path (natif). Sauf Android en CLAIR : le verre à shader
    // s'y confondait avec le fond blanc, il prend la barre pleine ci-dessous.
    final lightAndroid = SC.light &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;
    if (useShaderGlass && !lightAndroid) {
      return lg.GlassContainer(
        useOwnLayer: true,
        clipBehavior: Clip.antiAlias,
        shape: const lg.LiquidRoundedSuperellipse(
          borderRadius: GlassNavBar.height / 2,
        ),
        settings: lg.LiquidGlassSettings(
          blur: 12,
          thickness: 14,
          glassColor: SC.light ? const Color(0xB8FFFFFF) : const Color(0x14FFFFFF),
          refractiveIndex: 1.28,
        ),
        child: inner,
      );
    }

    // BackdropFilter glass path (Android / web).
    final glass = ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(
          decoration: BoxDecoration(
            // En clair, un blanc presque plein et un bord net : sur un fond
            // blanc, le verre translucide ne se voyait pas du tout.
            color: SC.light
                ? const Color(0xF2FFFFFF)
                : Colors.white.withValues(alpha: 0.13),
            borderRadius: radius,
            border: Border.all(
              color: SC.light
                  ? const Color(0x2604123A)
                  : Colors.white.withValues(alpha: 0.22),
              width: 1.2,
            ),
          ),
          child: inner,
        ),
      ),
    );
    if (!SC.light) return glass;
    // L'ombre est AUTOUR de la découpe : posée à l'intérieur, elle était rognée
    // et la barre n'avait plus aucun relief.
    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Color(0x3304123A),
            blurRadius: 24,
            spreadRadius: -4,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: glass,
    );
  }
}


/// Pastilles de la barre native : un emplacement par onglet, à égale largeur
/// (la barre native occupe toute la largeur, comme l'ancienne barre Flutter).
/// Rien à 0, un point à 1, « +N » ensuite. Même rendu que `_NavItemState._badged`.
class _NativeBarBadges extends StatelessWidget {
  const _NativeBarBadges({required this.counts});

  final List<int> counts;

  static const List<BoxShadow> _backdrop = [
    BoxShadow(color: Color(0x73000000), blurRadius: 7, spreadRadius: 1),
  ];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final slot = box.maxWidth / counts.length;
        final midY = box.maxHeight / 2;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < counts.length; i++)
              if (counts[i] > 0)
                Positioned(
                  // Coin haut-droit de l'icône (≈ 24 pt, centrée dans l'onglet).
                  left: slot * (i + 0.5) + 6,
                  top: midY - 17,
                  child: _chip(counts[i]),
                ),
          ],
        );
      },
    );
  }

  Widget _chip(int count) {
    final label = navBarUnreadLabel(count);
    return PopBadge(
      count: count,
      child: label == null
          ? Container(
              width: 10,
              height: 10,
              decoration: const BoxDecoration(
                color: SC.accent,
                shape: BoxShape.circle,
                boxShadow: _backdrop,
              ),
            )
          : Container(
              height: 17,
              constraints: const BoxConstraints(minWidth: 17),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: SC.accent,
                borderRadius: BorderRadius.circular(999),
                boxShadow: _backdrop,
              ),
              child: Text(
                label,
                style: const TextStyle(
                  color: SC.onAccent,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  height: 1,
                ),
              ),
            ),
    );
  }
}

class _NavItemData {
  const _NavItemData({
    this.icon,
    this.selectedIcon,
    this.assetIcon,
    this.assetSelectedIcon,
    this.kind,
    required this.label,
    this.badge = 0,
  }) : assert(
          kind != null ||
              (assetIcon != null && assetSelectedIcon != null) ||
              (icon != null && selectedIcon != null),
        );

  /// Icône dessinée au Path (variante B « Plein arrondi »), prioritaire.
  final SwaycoNavKind? kind;
  final IconData? icon;
  final IconData? selectedIcon;

  /// Set instead of [icon] when the tab is drawn from an SVG (the coconut).
  final String? assetIcon;
  final String? assetSelectedIcon;
  final String label;
  final int badge;
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.data,
    required this.selected,
    required this.magnify,
    required this.onTap,
  });

  final _NavItemData data;
  final bool selected;

  /// Proximity scale from the sliding pill (1.0 far → larger right under it).
  final double magnify;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem>
    with SingleTickerProviderStateMixin {
  // One-shot "pop" played the instant this tab becomes selected: the icon
  // grows past its size, then springs back to normal — the grow-then-shrink
  // on click. Layered (multiplied) on top of the swipe lens magnification.
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );
  late final Animation<double> _popScale = TweenSequence<double>([
    // Quick grow to the overshoot peak…
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: 1.35)
          .chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 35,
    ),
    // …then a springy settle back to normal size.
    TweenSequenceItem(
      tween: Tween(begin: 1.35, end: 1.0)
          .chain(CurveTween(curve: Curves.elasticOut)),
      weight: 65,
    ),
  ]).animate(_pop);

  bool get _isChat => widget.data.kind == SwaycoNavKind.chat;

  void _bounce() => _pop.forward(from: 0);

  @override
  void initState() {
    super.initState();
    if (_isChat) navChatBump.addListener(_bounce);
  }

  @override
  void didUpdateWidget(_NavItem old) {
    super.didUpdateWidget(old);
    if ((widget.selected && !old.selected) ||
        (_isChat && widget.data.badge > old.data.badge)) {
      _pop.forward(from: 0);
    }
  }

  @override
  void dispose() {
    navChatBump.removeListener(_bounce);
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Real spring (physics) bounce on press; the pop adds the grow-then-shrink
    // on selection; the swipe lens magnifies as the pill nears.
    return SpringPress(
      onTap: widget.onTap,
      child: Semantics(
        // Le nom n'est plus affiché : le lecteur d'écran le lit toujours.
        label: widget.data.label,
        button: true,
        selected: widget.selected,
        excludeSemantics: true,
        child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _badged(
            AnimatedBuilder(
              animation: _popScale,
              builder: (context, child) => Transform.scale(
                // Swipe lens × selection pop — icon only, the caption stays put.
                scale: widget.magnify * _popScale.value,
                child: child,
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: widget.data.kind != null
                    ? SwaycoNavIcon(
                        kind: widget.data.kind!,
                        key: ValueKey(widget.selected),
                        size: _kNavIconSize,
                        color: widget.selected ? _navActiveColor() : _navInactiveColor(),
                      )
                    : widget.data.assetIcon != null
                    ? SvgPicture.asset(
                        widget.selected
                            ? widget.data.assetSelectedIcon!
                            : widget.data.assetIcon!,
                        key: ValueKey(widget.selected),
                        width: _kNavIconSize,
                        height: _kNavIconSize,
                        // The filled coconut carries its own two-tone shading
                        // (the dark rim of the opening) — flattening it through
                        // a srcIn filter would erase that, so only the outline
                        // one gets tinted, to the same muted white as the other
                        // unselected tabs.
                        colorFilter: widget.selected
                            ? null
                            : ColorFilter.mode(
                                Colors.white.withValues(alpha: 0.50),
                                BlendMode.srcIn,
                              ),
                      )
                    : Icon(
                        widget.selected
                            ? widget.data.selectedIcon
                            : widget.data.icon,
                        key: ValueKey(widget.selected),
                        size: _kNavIconSize,
                        color: widget.selected ? _navActiveColor() : _navInactiveColor(),
                      ),
              ),
            ),
            widget.data.badge,
          ),
          // Plus de nom sous l'icône : seule l'icône parle. Le nom reste lu par
          // le lecteur d'écran (Semantics ci-dessus).
        ],
      ),
      ),
    );
  }

  /// Le fond sombre et diffus derrière une pastille jaune (clair ET sombre).
  static const List<BoxShadow> _lightBadgeBackdrop = [
    BoxShadow(color: Color(0x73000000), blurRadius: 7, spreadRadius: 1),
  ];

  Widget _badged(Widget child, int count) {
    if (count <= 0) return child;
    final label = navBarUnreadLabel(count);
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        child,
        Positioned(
          top: label == null ? -1 : -6,
          right: label == null ? -1 : -10,
          child: PopBadge(
            count: count,
            child: label == null
              ? Container(
                  width: 8,
                  height: 8,
                  // Le jaune fluo est relevé par un fond sombre doux derrière, sans
                  // contour — en clair comme en sombre.
                  decoration: const BoxDecoration(
                    color: SC.accent,
                    shape: BoxShape.circle,
                    boxShadow: _lightBadgeBackdrop,
                  ),
                )
              : Container(
                  height: 16,
                  constraints: const BoxConstraints(minWidth: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  // La bulle reste jaune, un fond sombre doux derrière la relève,
                  // sans contour — en clair comme en sombre.
                  decoration: BoxDecoration(
                    color: SC.accent,
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: _lightBadgeBackdrop,
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      // Du blanc sur du jaune fluo ne se lit pas : texte sombre.
                      color: SC.onAccent,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      height: 1,
                    ),
                  ),
                ),
          ),
        ),
      ],
    );
  }
}
