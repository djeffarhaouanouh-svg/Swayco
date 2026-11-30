import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/app_strings.dart';
import 'popup_kit.dart' show popupDisplay;

// Le décor et les briques communs aux paywalls (maquettes « Paywall Simple 8c »
// et « Paywalls Famille 8c ») : noir et jaune, dans les deux thèmes.

const Color kPwYellow = Color(0xFFF4FF1F);
const Color kPwBg = Color(0xFF0E0E0E);
const Color kPwGrey = Color(0xFFA8A8B0);

/// Plein écran : la croix (et rien d'autre pour sortir), « Restaurer » si
/// [onRestore], un contenu qui défile et un bloc [bottom] toujours visible.
class PaywallFrame extends StatelessWidget {
  const PaywallFrame({
    super.key,
    required this.body,
    required this.bottom,
    required this.onClose,
    this.onRestore,
    this.headerCenter,
    this.watermark,
  });

  final Widget body;
  final Widget bottom;
  final VoidCallback onClose;
  final VoidCallback? onRestore;

  /// La bascule Gratuit / Pro de l'aperçu du profil.
  final Widget? headerCenter;

  /// « PRO » ou « 24H » en contour ; sans lui, deux cercles autour de la carte.
  final String? watermark;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final mark = watermark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Directionality(
        textDirection: AppStrings.currentBcp47.value == 'ar'
            ? TextDirection.rtl
            : TextDirection.ltr,
        child: Scaffold(
          backgroundColor: kPwBg,
          body: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _Backdrop(safeTop: top, preview: mark == null),
                ),
              ),
              if (mark != null)
                Positioned(
                  top: top + 48,
                  left: 0,
                  right: 0,
                  height: 150,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: OverflowBox(
                        maxWidth: double.infinity,
                        child: Text(
                          mark,
                          maxLines: 1,
                          softWrap: false,
                          textDirection: TextDirection.ltr,
                          textScaler: TextScaler.noScaling,
                          style: GoogleFonts.archivoBlack(
                            fontSize: 150,
                            height: 1,
                            letterSpacing: -9,
                            foreground: Paint()
                              ..style = PaintingStyle.stroke
                              ..strokeWidth = 1.5
                              ..color = const Color(0x1AFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 300,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x000E0E0E), kPwBg],
                        stops: [0, 0.62],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: Column(
                        children: [
                          _header(context),
                          Expanded(
                            child: SingleChildScrollView(
                              padding:
                                  const EdgeInsets.fromLTRB(24, 0, 24, 4),
                              child: SizedBox(
                                width: double.infinity,
                                child: body,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
                            child: bottom,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final restore = onRestore;
    return SizedBox(
      // Avec la bascule, la carte commence plus haut.
      height: headerCenter == null ? 68 : 56,
      child: Stack(
        children: [
          PositionedDirectional(
            start: 12,
            top: 6,
            child: IconButton(
              onPressed: onClose,
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              icon: const Icon(Icons.close_rounded,
                  size: 28, color: Colors.white),
            ),
          ),
          if (headerCenter case final center?)
            Positioned(
              left: 60,
              right: 60,
              top: 6,
              height: 44,
              child: Center(
                child: FittedBox(fit: BoxFit.scaleDown, child: center),
              ),
            ),
          if (restore != null)
            PositionedDirectional(
              end: 20,
              top: 6,
              height: 44,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: restore,
                child: Center(
                  child: Text(
                    AppStrings.t('pwf_restore'),
                    style: const TextStyle(
                      color: kPwGrey,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// La lueur jaune du haut, la trame de points et les cercles.
class _Backdrop extends CustomPainter {
  const _Backdrop({required this.safeTop, required this.preview});

  final double safeTop;
  final bool preview;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);

    // Ellipse de 90 % de large sur 46 % de haut, centrée en haut.
    final rx = size.width * 0.9;
    final ry = size.height * 0.46;
    canvas.save();
    canvas.translate(size.width / 2, 0);
    canvas.scale(1, ry / rx);
    final glow = Rect.fromCircle(center: Offset.zero, radius: rx);
    canvas.drawCircle(
      Offset.zero,
      rx,
      Paint()
        ..shader = const RadialGradient(
          radius: 0.5,
          colors: [Color(0x33F4FF1F), Color(0x0FF4FF1F), Color(0x00F4FF1F)],
          stops: [0, 0.45, 0.75],
        ).createShader(glow),
    );
    canvas.restore();

    // Points tous les 22 px, qui s'effacent avant la moitié de l'écran.
    final fadeMid = size.height * 0.28;
    final fadeEnd = size.height * 0.52;
    for (var y = 11.0; y < fadeEnd; y += 22) {
      final k = y < fadeMid
          ? 1 - 0.5 * y / fadeMid
          : 0.5 * (fadeEnd - y) / (fadeEnd - fadeMid);
      final dot = Paint()..color = Colors.white.withValues(alpha: 0.2 * k);
      for (var x = 11.0; x < size.width; x += 22) {
        canvas.drawCircle(Offset(x, y), 1.2, dot);
      }
    }

    final center = Offset(size.width / 2, safeTop + (preview ? 190 : 106));
    final rings = preview
        ? const [(330.0, 0.22), (500.0, 0.12)]
        : const [(250.0, 0.3), (410.0, 0.17), (580.0, 0.09)];
    for (final (diameter, alpha) in rings) {
      canvas.drawCircle(
        center,
        diameter / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = kPwYellow.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_Backdrop old) =>
      old.safeTop != safeTop || old.preview != preview;
}

/// Un texte dont les passages entre `*…*` sont en jaune.
class PwHighlight extends StatelessWidget {
  const PwHighlight(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final parts = text.split('*');
    return Text.rich(
      TextSpan(
        children: [
          for (final (i, part) in parts.indexed)
            TextSpan(
              text: part,
              style: i.isOdd ? const TextStyle(color: kPwYellow) : null,
            ),
        ],
      ),
      textAlign: TextAlign.center,
      style: style,
    );
  }
}

/// Le grand titre et la phrase dessous.
class PwTitle extends StatelessWidget {
  const PwTitle({super.key, required this.title, required this.tagline});

  final String title;
  final String tagline;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        PwHighlight(
          title,
          style: popupDisplay(
            fontSize: 32,
            letterSpacing: -1.2,
            height: 1.12,
            color: Colors.white,
          ).copyWith(
            shadows: const [Shadow(color: Color(0x59F4FF1F), blurRadius: 30)],
          ),
        ),
        const SizedBox(height: 12),
        PwHighlight(
          tagline,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
      ],
    );
  }
}

/// Un avantage : pastille de verre, icône blanche, titre et parfois une ligne.
class PwPerk extends StatelessWidget {
  const PwPerk(this.icon, this.title, {super.key, this.detail});

  final IconData icon;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final line = detail;
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: const Color(0x1AFFFFFF),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0x29FFFFFF)),
          ),
          child: Icon(icon, size: 24, color: Colors.white),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
              if (line != null)
                Text(
                  line,
                  style: const TextStyle(color: kPwGrey, fontSize: 13.5),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// La carte d'offre : bordure jaune, prix à droite.
class PwOffer extends StatelessWidget {
  const PwOffer({
    super.key,
    required this.title,
    required this.detail,
    this.trailing,
  });

  final String title;
  final String detail;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    const strong = TextStyle(
      color: Colors.white,
      fontSize: 16,
      fontWeight: FontWeight.w800,
    );
    final end = trailing;
    return Container(
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0x14F4FF1F),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kPwYellow, width: 2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x38F4FF1F),
            blurRadius: 28,
            blurStyle: BlurStyle.outer,
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: strong),
                Text(
                  detail,
                  style: const TextStyle(color: kPwGrey, fontSize: 13),
                ),
              ],
            ),
          ),
          if (end != null) ...[
            const SizedBox(width: 14),
            Text(end, style: strong),
          ],
        ],
      ),
    );
  }
}

/// Le bouton jaune.
class PwButton extends StatelessWidget {
  const PwButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      width: double.infinity,
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(999)),
        boxShadow: [
          BoxShadow(
            color: Color(0x66F4FF1F),
            blurRadius: 32,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: FilledButton(
        onPressed: busy ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: kPwYellow,
          foregroundColor: kPwBg,
          disabledBackgroundColor: kPwYellow.withValues(alpha: 0.6),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 18),
        ),
        child: busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: kPwBg,
                ),
              )
            : FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: const TextStyle(
                    color: kPwBg,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
      ),
    );
  }
}
