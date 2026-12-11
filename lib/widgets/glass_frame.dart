import 'package:flutter/material.dart';

/// Un cadre de verre « liquide » : une nappe translucide et un liseré qui
/// accroche la lumière en haut à gauche et en bas à droite, comme les bords
/// du verre d'Apple. Dessiné par Flutter : il suit le défilement et marche sur
/// le web. [light] : sur fond clair le blanc ne se voit pas, le liseré prend
/// du bleu.
class GlassFrame extends StatelessWidget {
  const GlassFrame({
    super.key,
    required this.child,
    required this.radius,
    required this.padding,
    required this.light,
  });

  final Widget child;
  final double radius;
  final double padding;
  final bool light;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _GlassFramePainter(radius: radius, light: light, rim: false),
      foregroundPainter:
          _GlassFramePainter(radius: radius, light: light, rim: true),
      child: Padding(padding: EdgeInsets.all(padding), child: child),
    );
  }
}

class _GlassFramePainter extends CustomPainter {
  const _GlassFramePainter({
    required this.radius,
    required this.light,
    required this.rim,
  });

  final double radius;
  final bool light;

  /// Le liseré (par-dessus) ou la nappe (dessous).
  final bool rim;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(rim ? 0.8 : 0);
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final colors = rim
        ? (light
            ? const [
                Color(0xB31F5EFF),
                Color(0x331F5EFF),
                Color(0x2604123A),
                Color(0x8018DDEA),
              ]
            : const [
                Color(0xF2FFFFFF),
                Color(0x3DFFFFFF),
                Color(0x24FFFFFF),
                Color(0xB3FFFFFF),
              ])
        : (light
            ? const [
                Color(0x261F5EFF),
                Color(0x0D04123A),
                Color(0x0804123A),
                Color(0x2618DDEA),
              ]
            : const [
                Color(0x52FFFFFF),
                Color(0x17FFFFFF),
                Color(0x0DFFFFFF),
                Color(0x38FFFFFF),
              ]);
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors,
        stops: const [0, 0.28, 0.7, 1],
      ).createShader(rect);
    if (rim) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
    }
    canvas.drawRRect(shape, paint);
  }

  @override
  bool shouldRepaint(_GlassFramePainter old) =>
      old.radius != radius || old.light != light || old.rim != rim;
}