import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../services/cached_image.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/app_strings.dart';
import '../services/locations.dart';
import '../services/notification_router.dart';
import '../services/open_thread.dart';
import '../services/profile_api.dart';
import 'flag_gradients.dart';
import 'glass_nav_bar.dart';
import 'profile_avatar.dart';
import 'profile_info_card.dart' show countryNameForIso;

/// « du Brésil », « de France », « d'Italie », « des États-Unis ».
String frenchFromCountry(String name) {
  const plural = {
    'États-Unis', 'Pays-Bas', 'Émirats arabes unis', 'Philippines', //
  };
  const masculine = {'Mexique', 'Cambodge', 'Mozambique', 'Zimbabwe'};
  const bare = {
    'Cuba', 'Chypre', 'Malte', 'Monaco', 'Singapour', 'Madagascar', 'Taïwan',
  };
  if (plural.contains(name)) return 'des $name';
  if (RegExp('^[AEIOUÉÈÎ]').hasMatch(name)) return "d'$name";
  if (masculine.contains(name)) return 'du $name';
  if (bare.contains(name) || name.endsWith('e')) return 'de $name';
  return 'du $name';
}

/// Le tampon du pays (maquette « 2a ») : à l'ouverture de l'app, le drapeau de
/// la personne qui a écrit tombe comme un tampon de passeport, sa photo arrive,
/// puis tout file vers l'onglet Messages.
abstract final class MessageStamp {
  static OverlayEntry? _entry;

  static bool get visible => _entry != null;

  static void show(
    OverlayState overlay, {
    required RemoteProfile peer,
    required String conversationId,
    required VoidCallback onOpen,
    bool anonymous = false,
  }) {
    dismiss();

    // Une conversation ouverte ou une notification touchée entre-temps.
    void watch() {
      if (OpenThread.conversationId.value == conversationId ||
          NotificationRouter.tappedRecently) {
        dismiss();
      }
    }

    OpenThread.conversationId.addListener(watch);
    NotificationRouter.pending.addListener(watch);
    _unwatch = () {
      OpenThread.conversationId.removeListener(watch);
      NotificationRouter.pending.removeListener(watch);
    };

    // Hors du builder : il est rappelé à chaque rafraîchissement de l'écran, et
    // une clé neuve ferait repartir l'animation de zéro.
    final key = UniqueKey();
    _entry = OverlayEntry(
      builder: (_) => MessageStampView(
        key: key,
        peer: peer,
        anonymous: anonymous,
        onOpen: () {
          dismiss();
          onOpen();
        },
        onClose: dismiss,
      ),
    );
    overlay.insert(_entry!);
  }

  static VoidCallback? _unwatch;

  static void dismiss() {
    _unwatch?.call();
    _unwatch = null;
    _entry?.remove();
    _entry = null;
  }
}

/// La valeur à l'instant [t] d'une suite d'images clés (secondes, valeur).
double _kf(double t, List<(double, double)> keys) {
  if (t <= keys.first.$1) return keys.first.$2;
  for (var i = 1; i < keys.length; i++) {
    final (end, to) = keys[i];
    if (t > end) continue;
    final (start, from) = keys[i - 1];
    final x = Curves.easeInOut.transform((t - start) / (end - start));
    return from + (to - from) * x;
  }
  return keys.last.$2;
}

@visibleForTesting
class MessageStampView extends StatefulWidget {
  const MessageStampView({
    super.key,
    required this.peer,
    required this.onOpen,
    required this.onClose,
    this.anonymous = false,
  });

  final RemoteProfile peer;

  /// Premier message sous cadenas : le pays seulement, ni prénom ni photo.
  final bool anonymous;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  State<MessageStampView> createState() => _MessageStampViewState();
}

class _MessageStampViewState extends State<MessageStampView>
    with SingleTickerProviderStateMixin {
  static const double _total = 5.2;
  static const double _impact = 0.95;

  late final _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (_total * 1000).round()),
  );

  bool _hit = false;
  bool _bumped = false;

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      final t = _c.value * _total;
      if (!_hit && t >= _impact) {
        _hit = true;
        unawaited(HapticFeedback.mediumImpact());
      }
      // L'onglet Messages rebondit à l'arrivée du tampon.
      if (!_bumped && t >= 5.0) {
        _bumped = true;
        navChatBump.value++;
      }
    });
    _c.forward().whenComplete(() {
      if (mounted) widget.onClose();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.peer;
    final iso = countryIso2For(p.country);
    final colors = flagRingColors(country: p.country, language: p.language);
    final primary = colors.first;
    // La mention se lit sur fond noir : une couleur trop sombre s'éclaircit.
    var secondary = p.country.trim() == 'Brésil'
        ? const Color(0xFFFFDF00)
        : colors.last;
    if (secondary.computeLuminance() < 0.18) {
      secondary = Color.lerp(secondary, Colors.white, 0.55)!;
    }
    final country = iso.isEmpty ? p.country : countryNameForIso(iso);
    final first = p.displayName.trim().split(RegExp(r'\s+')).first;

    return Positioned.fill(
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onClose,
          child: LayoutBuilder(
            builder: (context, box) {
              final size = box.biggest;
              final centre = Offset(size.width / 2, size.height * 0.33);
              // L'onglet Messages : le premier des quatre de la barre.
              final slot = (size.width - 2 * GlassNavBar.floatSide) / 4;
              final tab = Offset(
                GlassNavBar.floatSide + slot / 2,
                size.height -
                    MediaQuery.paddingOf(context).bottom -
                    GlassNavBar.floatBottom -
                    GlassNavBar.height / 2,
              );
              return AnimatedBuilder(
                animation: _c,
                builder: (context, _) {
                  final t = _c.value * _total;
                  final leave =
                      Curves.easeIn.transform(((t - 4.6) / 0.6).clamp(0, 1));
                  final bg = (t / 0.3).clamp(0.0, 1.0) * (1 - leave);
                  return Opacity(
                    opacity: bg,
                    child: ColoredBox(
                      color: const Color(0xFF0E0E0E),
                      child: Transform.translate(
                        offset: _shake(t) + (tab - centre) * leave,
                        child: Transform.scale(
                          scale: 1 - 0.7 * leave,
                          alignment: Alignment(
                            0,
                            centre.dy / size.height * 2 - 1,
                          ),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              _halo(primary, secondary),
                              _ink(t, centre, secondary),
                              _flag(t, centre, iso),
                              _photo(t, centre),
                              _texts(t, centre, secondary, country, first),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  /// La secousse de l'écran à l'impact.
  Offset _shake(double t) {
    final i = ((t - _impact) / 0.05).floor();
    const steps = [Offset(-5, 3), Offset(4, -3), Offset(-3, 2)];
    return i >= 0 && i < steps.length ? steps[i] : Offset.zero;
  }

  Widget _halo(Color primary, Color secondary) => Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -0.36),
              radius: 1.1,
              colors: [
                primary.withValues(alpha: 0.35),
                secondary.withValues(alpha: 0.10),
                const Color(0x000E0E0E),
              ],
              stops: const [0, 0.45, 0.75],
            ),
          ),
        ),
      );

  /// L'anneau d'encre qui s'élargit.
  Widget _ink(double t, Offset centre, Color color) {
    final x = ((t - _impact) / 1.4).clamp(0.0, 1.0);
    final on = t >= _impact && x < 1;
    return Positioned(
      left: centre.dx - 80,
      top: centre.dy - 80,
      child: Opacity(
        opacity: on ? 1 - x : 0,
        child: Transform.scale(
          scale: 0.6 + 1.8 * Curves.easeOut.transform(x),
          child: CustomPaint(
            size: const Size(160, 160),
            painter: _DashedRing(color.withValues(alpha: 0.8)),
          ),
        ),
      ),
    );
  }

  Widget _flag(double t, Offset centre, String iso) {
    final scale =
        _kf(t, const [(0.6, 2.6), (0.95, 0.92), (1.05, 1.04), (1.15, 1)]);
    final turn = _kf(t, const [(0.6, -24), (0.95, 4), (1.05, 0)]);
    final dx = _kf(t, const [(1.6, 0), (2.3, -36)]);
    return Positioned(
      left: centre.dx - 80 + dx,
      top: centre.dy - 80,
      child: Opacity(
        opacity: _kf(t, const [(0.6, 0), (0.8, 1)]),
        child: Transform.rotate(
          angle: turn * math.pi / 180,
          child: Transform.scale(
            scale: scale,
            child: GestureDetector(
              onTap: widget.onOpen,
              child: SizedBox(
                width: 160,
                height: 160,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: -14,
                      top: -14,
                      right: -14,
                      bottom: -14,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0x80FFFFFF),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                    Container(
                      width: 160,
                      height: 160,
                      clipBehavior: Clip.antiAlias,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF3A3A40),
                        boxShadow: [
                          BoxShadow(
                            color: Color(0x99000000),
                            blurRadius: 50,
                            offset: Offset(0, 18),
                          ),
                        ],
                      ),
                      foregroundDecoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 5),
                      ),
                      child: Image(
                        image: cachedImage('https://flagcdn.com/w320/$iso.png'),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _photo(double t, Offset centre) {
    final p = widget.peer;
    final scale = _kf(t, const [(1.6, 0), (2.05, 1.15), (2.3, 1)]);
    return Positioned(
      left: centre.dx + 24,
      top: centre.dy + 12,
      child: Transform.scale(
        scale: scale,
        child: GestureDetector(
          onTap: widget.onOpen,
          child: SizedBox(
            width: 90,
            height: 90,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFF0E0E0E),
                    ),
                    child: ProfileAvatar(
                      displayName: widget.anonymous ? '?' : p.displayName,
                      avatarUrl: widget.anonymous ? null : p.avatarUrl,
                      fallbackUrl:
                          widget.anonymous ? null : p.fallbackPhotoUrl,
                      size: 78,
                    ),
                  ),
                ),
                Positioned(
                  right: -6,
                  bottom: -4,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF1F5EFF),
                          Color(0xFF2B7FFF),
                          Color(0xFF18DDEA),
                        ],
                      ),
                      border: Border.all(
                        color: const Color(0xFF0E0E0E),
                        width: 3,
                      ),
                    ),
                    child: const Icon(Icons.chat_bubble_rounded,
                        size: 16, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _texts(
    double t,
    Offset centre,
    Color secondary,
    String country,
    String first,
  ) {
    final x = Curves.easeOut.transform(((t - 2.1) / 0.45).clamp(0.0, 1.0));
    final french = AppStrings.currentBcp47.value == 'fr';
    return Positioned(
      left: 24,
      right: 24,
      top: centre.dy + 128 + 16 * (1 - x),
      child: Opacity(
        opacity: x,
        child: GestureDetector(
          onTap: widget.onOpen,
          child: Column(
            children: [
              Text(
                AppStrings.t('stamp_tag',
                    args: {'country': country.toUpperCase()}),
                textAlign: TextAlign.center,
                style: GoogleFonts.ibmPlexMono(
                  color: secondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                AppStrings.t('stamp_title', args: {
                  'country': french ? frenchFromCountry(country) : country,
                }),
                textAlign: TextAlign.center,
                style: GoogleFonts.unbounded(
                  color: const Color(0xFFF5F7FF),
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.anonymous
                    ? AppStrings.t('msg_lock_push_body')
                    : AppStrings.t('stamp_line', args: {'name': first}),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xCCF5F7FF),
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashedRing extends CustomPainter {
  const _DashedRing(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final rect = (Offset.zero & size).deflate(1.5);
    const dashes = 36;
    const sweep = 2 * math.pi / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * sweep, sweep * 0.6, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedRing old) => old.color != color;
}
