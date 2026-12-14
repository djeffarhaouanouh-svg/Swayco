import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'tap_pad.dart';

/// De combien un élément s'enfonce sous le doigt, selon sa taille.
///
/// Un seul pourcentage ne peut pas servir une pastille de 28 points et une
/// carte pleine largeur : ce qui se lit comme un appui sur la première se lit
/// comme un soubresaut de l'écran sur la seconde. L'enfoncement va donc de
/// 8 % pour un petit contrôle à 2,5 % pour une grande surface.
///
/// [plusGrandCote] est le plus grand côté de l'élément ; null (taille pas
/// encore connue) rend la valeur du milieu, sûre partout.
double pressScaleFor(double? plusGrandCote) {
  const petit = 40.0, grand = 320.0;
  const scalePetit = 0.92, scaleGrand = 0.975;
  if (plusGrandCote == null) return 0.95;
  final t = ((plusGrandCote - petit) / (grand - petit)).clamp(0.0, 1.0);
  return scalePetit + (scaleGrand - scalePetit) * t;
}

/// Tappable wrapper with a REAL spring (physics) press bounce — the authentic
/// iOS "compress, then overshoot, then settle" feel, driven by a
/// [SpringSimulation] rather than a fixed curve. This is the same physics-based
/// approach native spring builders use; on a custom Flutter bar it's the way to
/// get the genuine "claque + rebond" instead of a flat ease-out.
///
/// On tap-down the child compresses to [pressedScale]; on release an
/// under-damped spring carries it back to 1.0 with a small overshoot.
/// Inert (no scale, no haptic) when [onTap] is null.
class SpringPress extends StatefulWidget {
  const SpringPress({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale,
    this.popScale,
    this.haptic = true,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// How far the child compresses while held (1.0 = no compression).
  ///
  /// Null — the default — measures the child at press time and picks the
  /// amount from its size: a small control squishes clearly, a wide card
  /// barely moves. A single percentage cannot serve both; 7 % on a 44-point
  /// icon reads as a press, the same 7 % on a full-width card reads as the
  /// screen lurching. See [pressScaleFor].
  final double? pressedScale;

  /// When set (> 1.0), the release plays a MARKED pop: the child grows past
  /// full size to this scale, then spring-settles back to 1.0 — a bigger, more
  /// visible bounce (like the nav bar's selection pop). Null → the plain
  /// compress-then-small-overshoot bounce.
  final double? popScale;
  final bool haptic;
  final HitTestBehavior behavior;

  @override
  State<SpringPress> createState() => _SpringPressState();
}

class _SpringPressState extends State<SpringPress>
    with SingleTickerProviderStateMixin {
  // Unbounded so the spring can overshoot past 1.0 (the "bounce").
  late final AnimationController _c =
      AnimationController.unbounded(vsync: this, value: 1.0);

  // Under-damped spring: damping (20) < critical (2·√(mass·stiffness) = 40),
  // so it overshoots once then settles — the lively iOS pop.
  static const _spring = SpringDescription(mass: 1, stiffness: 400, damping: 20);

  bool get _enabled => widget.onTap != null;

  /// L'échelle à l'enfoncement, mesurée si elle n'est pas imposée.
  double get _pressedScale {
    final fixe = widget.pressedScale;
    if (fixe != null) return fixe;
    final taille = context.size;
    if (taille == null) return pressScaleFor(null);
    return pressScaleFor(math.max(taille.width, taille.height));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _down(TapDownDetails _) {
    _c.stop();
    _c.animateTo(
      _pressedScale,
      duration: const Duration(milliseconds: 90),
      curve: Curves.easeOut,
    );
  }

  void _springBack() {
    _c.animateWith(SpringSimulation(_spring, _c.value, 1.0, _c.velocity));
  }

  void _up(TapUpDetails _) {
    if (widget.haptic) HapticFeedback.lightImpact();
    final pop = widget.popScale;
    if (pop != null && pop > 1.0) {
      // Marked pop: grow past full size, then let the spring carry it home —
      // a clearly visible "claque + rebond" rather than a subtle overshoot.
      _c
          .animateTo(pop,
              duration: const Duration(milliseconds: 130),
              curve: Curves.easeOut)
          .whenComplete(() {
        if (mounted) _springBack();
      });
    } else {
      _springBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    return TapPad(
      minSize: _enabled ? kMinTapTarget : 0,
      child: GestureDetector(
        behavior: widget.behavior,
        onTapDown: _enabled ? _down : null,
        onTapUp: _enabled ? _up : null,
        onTapCancel: _enabled ? _springBack : null,
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, child) => Transform.scale(scale: _c.value, child: child),
          child: widget.child,
        ),
      ),
    );
  }
}
