import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'spring_press.dart';
import 'tap_pad.dart';

/// Wraps a tappable child with an iOS-style "squish": it scales down while
/// held and fires a light haptic on tap. Drop-in around buttons, icons and
/// CTAs so every tap feels responsive. When [onTap] and [onLongPress] are both
/// null it renders the child inert (no scale, no haptic).
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale,
    this.haptic = true,
    this.bounce = false,
    this.popScale,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// How far the child shrinks while pressed (1.0 = no shrink).
  ///
  /// Null — the default — mesure l'élément et choisit l'enfoncement d'après
  /// sa taille : voir [pressScaleFor]. Un petit contrôle s'écrase nettement,
  /// une carte pleine largeur bouge à peine.
  final double? scale;
  final bool haptic;

  /// When true, delegates to [SpringPress] for a real spring-physics bounce
  /// (compress then overshoot) — the same feel as the nav bar. When false, a
  /// plain ease-out squish.
  final bool bounce;

  /// Forwarded to [SpringPress.popScale] (bounce path only): when > 1.0 the
  /// release plays a bigger, marked grow-then-settle pop.
  final double? popScale;
  final HitTestBehavior behavior;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  /// Mesuré au toucher, jamais pendant `build` : `context.size` y est interdit.
  double _pressed = 1.0;

  void _set(bool v) {
    if (!mounted || _down == v) return;
    if (v) _pressed = _measureScale();
    setState(() => _down = v);
  }

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  double _measureScale() {
    final fixe = widget.scale;
    if (fixe != null) return fixe;
    final taille = context.size;
    return pressScaleFor(
      taille == null ? null : math.max(taille.width, taille.height),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Bounce path → the shared spring-physics press (same as the nav bar),
    // so every bounce button across the app uses one identical spring.
    // Zone de tap élargie à 44 px pour les petits boutons (la mise en page ne
    // bouge pas, voir [TapPad]) ; sans effet sur ce qui est déjà plus grand.
    if (widget.bounce) {
      return SpringPress(
        onTap: widget.onTap,
        pressedScale: widget.scale,
        popScale: widget.popScale,
        haptic: widget.haptic,
        behavior: widget.behavior,
        child: widget.child,
      );
    }
    // Plain squish (no overshoot) for callers that opt out of bounce.
    return TapPad(minSize: _enabled ? kMinTapTarget : 0, child: GestureDetector(
      behavior: widget.behavior,
      onTapDown: _enabled ? (_) => _set(true) : null,
      onTapUp: _enabled ? (_) => _set(false) : null,
      onTapCancel: _enabled ? () => _set(false) : null,
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) HapticFeedback.lightImpact();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? _pressed : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    ));
  }
}
