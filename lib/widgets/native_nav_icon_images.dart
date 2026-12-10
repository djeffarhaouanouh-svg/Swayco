import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Images des icônes de la barre NATIVE (iOS 26), pastille comprise.
///
/// La barre native affiche nos PNG tels quels (vérifié sur capture : les
/// quatre icônes sont d'un blanc pur, y compris les inactives — iOS ne les
/// teinte pas). La couleur mise ici est donc celle qui s'affiche, et la
/// pastille jaune peut être DESSINÉE DANS l'image : ni vue par-dessus (les
/// calques Flutter et les vues du plugin ne s'affichaient pas, builds 261/262),
/// ni badge système (build 263), rien qui dépende d'un empilement de vues.
///
/// Même canevas pour les quatre onglets, avec ou sans pastille : les icônes
/// restent alignées.
abstract final class NativeNavIconImages {
  /// Côté de l'image, en points. Le glyphe en occupe 28, la marge en haut et à
  /// droite laisse la place à la pastille.
  static const double side = 34;
  static const double _glyph = 28;
  static const double _scale = 3; // pixels par point (iPhone @3x)

  static final Map<String, ui.Image> _sources = {};

  static Future<ui.Image> _load(String asset) async {
    final cached = _sources[asset];
    if (cached != null) return cached;
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    final frame = await codec.getNextFrame();
    return _sources[asset] = frame.image;
  }

  /// PNG de l'icône [asset] teintée [color]. [count] > 0 ajoute la pastille :
  /// un point si [label] est nul, sinon une pastille portant [label] (« +3 »).
  static Future<Uint8List> render(
    String asset, {
    required Color color,
    int count = 0,
    String? label,
    required Color badgeColor,
    required Color badgeTextColor,
  }) async {
    final src = await _load(asset);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_scale);

    // Le glyphe : blanc à alpha → teinté en gardant l'alpha (la carte de
    // derrière de Discover garde son 55 %).
    canvas.drawImageRect(
      src,
      Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      const Rect.fromLTWH(2, side - _glyph - 1, _glyph, _glyph),
      Paint()
        ..filterQuality = FilterQuality.high
        ..isAntiAlias = true
        ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn),
    );

    if (count > 0) {
      // Le fond sombre diffus qui relève le jaune fluo (comme avant).
      final halo = Paint()
        ..color = const Color(0x73000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
      final fill = Paint()
        ..color = badgeColor
        ..isAntiAlias = true;
      if (label == null) {
        const centre = Offset(side - 6.5, 6.5);
        canvas.drawCircle(centre, 6.5, halo);
        canvas.drawCircle(centre, 5, fill);
      } else {
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: badgeTextColor,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              height: 1,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        const h = 16.0;
        final w = math.max(h, tp.width + 8);
        final rect = RRect.fromLTRBR(
          side - w,
          0,
          side,
          h,
          const Radius.circular(h / 2),
        );
        canvas.drawRRect(rect.inflate(1.5), halo);
        canvas.drawRRect(rect, fill);
        tp.paint(
          canvas,
          Offset(rect.left + (w - tp.width) / 2, (h - tp.height) / 2),
        );
      }
    }

    final px = (side * _scale).round();
    final image = await recorder.endRecording().toImage(px, px);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return bytes!.buffer.asUint8List();
  }
}
