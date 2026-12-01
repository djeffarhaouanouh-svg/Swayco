import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/blank_photo.dart';

Future<Uint8List> _png(void Function(ui.Canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(ui.Canvas(recorder));
  final image = await recorder.endRecording().toImage(90, 120);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void _fill(ui.Canvas c, ui.Color color) => c.drawRect(
    const ui.Rect.fromLTWH(0, 0, 90, 120), ui.Paint()..color = color);

void main() {
  testWidgets('une image unie ou vide est refusée', (tester) async {
    await tester.runAsync(() async {
      for (final color in const [
        ui.Color(0xFFFFFFFF),
        ui.Color(0xFF000000),
        ui.Color(0xFF3366CC),
      ]) {
        expect(await isBlankPhoto(await _png((c) => _fill(c, color))), isTrue);
      }
      // Entièrement transparente.
      expect(await isBlankPhoto(await _png((_) {})), isTrue);
      await expectLater(
        ensureRealPhoto(
            await _png((c) => _fill(c, const ui.Color(0xFFFFFFFF)))),
        throwsA(isA<BlankPhotoException>()),
      );
    });
  });

  testWidgets('une photo, même sur fond blanc, passe', (tester) async {
    await tester.runAsync(() async {
      final subject = await _png((c) {
        _fill(c, const ui.Color(0xFFFFFFFF));
        c.drawCircle(const ui.Offset(45, 55), 22,
            ui.Paint()..color = const ui.Color(0xFF8A5A3C));
      });
      expect(await isBlankPhoto(subject), isFalse);
      final gradient = await _png((c) => c.drawRect(
            const ui.Rect.fromLTWH(0, 0, 90, 120),
            ui.Paint()
              ..shader = ui.Gradient.linear(
                ui.Offset.zero,
                const ui.Offset(90, 120),
                const [ui.Color(0xFF101010), ui.Color(0xFFE0C0A0)],
              ),
          ));
      expect(await isBlankPhoto(gradient), isFalse);
    });
  });

  testWidgets('un fichier illisible ne bloque pas', (tester) async {
    await tester.runAsync(() async {
      expect(await isBlankPhoto(Uint8List.fromList([1, 2, 3])), isFalse);
    });
  });
}
