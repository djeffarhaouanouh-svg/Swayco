// scroll_coach_overlay.dart — le coach « fais défiler », montré une seule fois
// à la première arrivée dans le fil Discover.
//
// Le parent l'affiche dans un Stack et le retire dans [onDismiss] : un toucher,
// un glissement vertical ou la molette le ferment.

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/app_strings.dart';
import '../theme/swayco_theme.dart';
import 'sway_onb_kit.dart';

class ScrollCoachOverlay extends StatefulWidget {
  const ScrollCoachOverlay({
    super.key,
    this.speedSeconds = 4.0,
    this.onDismiss,
  });

  /// Durée d'un cycle.
  final double speedSeconds;

  /// Appelé au premier tap : le parent retire l'overlay et pose le flag.
  final VoidCallback? onDismiss;

  @override
  State<ScrollCoachOverlay> createState() => _ScrollCoachOverlayState();
}

class _ScrollCoachOverlayState extends State<ScrollCoachOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _controller;
  late final AnimationController _fade;
  bool _open = true;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (widget.speedSeconds * 1000).round()),
    )..repeat();
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    _fade.dispose();
    super.dispose();
  }

  Future<void> _dismiss() async {
    if (!_open) return;
    _open = false;
    await _fade.reverse();
    if (!mounted) return;
    widget.onDismiss?.call();
  }

  /// Décalage vertical de la carte : elle monte une fois par cycle.
  double _cardDy(double t) {
    if (t < 0.12) return 0;
    if (t < 0.48) return _lerp(0, -84, (t - 0.12) / 0.36);
    if (t < 0.58) return _lerp(-84, 0, (t - 0.48) / 0.10);
    return 0;
  }

  double _lerp(double a, double b, double f) => a + (b - a) * f.clamp(0, 1);

  double _pulse(double t, double center, double width) {
    final d = (t - center).abs();
    if (d > width) return 0;
    return 1 - (d / width);
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: FadeTransition(
        opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOut),
        child: Listener(
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) _dismiss();
          },
          child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _dismiss,
          onVerticalDragStart: (_) => _dismiss(),
          child: Container(
            color: Colors.black.withValues(alpha: .82),
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = _controller.value;
                final dy = _cardDy(t);
                final handScale = 1 - 0.14 * (dy.abs() / 84);
                final active = (t >= 0.28 && t <= 0.46) ? 1.0 : 0.28;
                final ring = _pulse(t, 0.14, 0.07);

                return SafeArea(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 288,
                            height: 260,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                // Le seul repère : en bas, au centre.
                                Positioned(
                                  bottom: 0,
                                  child: _Hint(
                                    label: AppStrings.t('scroll_coach_hint'),
                                    opacity: active,
                                  ),
                                ),
                                Transform.translate(
                                  offset: Offset(0, dy - 15),
                                  child: Container(
                                    width: 172,
                                    height: 200,
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: Colors.white
                                            .withValues(alpha: .85),
                                        width: 1.5,
                                      ),
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                  ),
                                ),
                                Transform.translate(
                                  offset: Offset(0, dy - 5),
                                  child: Transform.scale(
                                    scale: handScale,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Opacity(
                                          opacity: ring * .55,
                                          child: Container(
                                            width: 76,
                                            height: 76,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: SC.accent,
                                                width: 1.5,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const Text('\u{1F446}',
                                            style: TextStyle(fontSize: 64)),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 24),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Text(
                              AppStrings.t('scroll_coach_title'),
                              textAlign: TextAlign.center,
                              style: GoogleFonts.archivoBlack(
                                fontSize: 24,
                                height: 1.15,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Text(
                              AppStrings.t('scroll_coach_body'),
                              textAlign: TextAlign.center,
                              style: GoogleFonts.dmSans(
                                fontSize: 15,
                                height: 1.5,
                                fontWeight: FontWeight.w500,
                                color: SwayOnb.muted,
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            AppStrings.t('swipe_coach_cta').toUpperCase(),
                            textAlign: TextAlign.center,
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.4,
                              color: Colors.white.withValues(alpha: .5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          ),
        ),
      ),
    );
  }
}

/// La double flèche et son mot : ils s'allument quand la carte monte.
class _Hint extends StatelessWidget {
  const _Hint({required this.label, required this.opacity});

  final String label;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: opacity,
      duration: const Duration(milliseconds: 160),
      child: SizedBox(
        width: 120,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.keyboard_double_arrow_down_rounded,
                color: SC.accent, size: 30),
            const SizedBox(height: 4),
            Text(
              label.toUpperCase(),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.dmSans(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: .8,
                color: SC.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
