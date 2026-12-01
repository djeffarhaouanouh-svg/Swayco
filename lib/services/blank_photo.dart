import 'dart:typed_data';
import 'dart:ui' as ui;

/// Une image d'une seule couleur (blanche, noire, unie) à la place d'une photo.
class BlankPhotoException implements Exception {
  const BlankPhotoException();

  @override
  String toString() => 'BlankPhotoException: image d’une seule couleur';
}

/// Au-delà de cette part de pixels proches de la teinte moyenne, il n'y a rien
/// à voir sur l'image.
const double _kUniformShare = 0.98;

/// Écart toléré par canal (le bruit d'un JPEG).
const int _kTolerance = 12;

/// Vrai si [bytes] est une image d'une seule couleur. Une image illisible ici
/// n'est pas refusée : dans le doute, la photo passe.
Future<bool> isBlankPhoto(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 32,
      targetHeight: 32,
    );
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData();
    image.dispose();
    codec.dispose();
    if (data == null) return false;
    final rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final count = rgba.length ~/ 4;
    if (count == 0) return false;
    // Les pixels sont prémultipliés : ce qui est transparent se lit sur blanc.
    int channel(int i, int c) => (rgba[i + c] + 255 - rgba[i + 3]).clamp(0, 255);
    final mean = [0.0, 0.0, 0.0];
    for (var i = 0; i < rgba.length; i += 4) {
      for (var c = 0; c < 3; c++) {
        mean[c] += channel(i, c) / count;
      }
    }
    var near = 0;
    for (var i = 0; i < rgba.length; i += 4) {
      if ([0, 1, 2].every((c) => (channel(i, c) - mean[c]).abs() <= _kTolerance)) {
        near++;
      }
    }
    return near / count > _kUniformShare;
  } catch (_) {
    return false;
  }
}

/// À appeler avant tout envoi d'une photo de profil.
Future<void> ensureRealPhoto(Uint8List bytes) async {
  if (await isBlankPhoto(bytes)) throw const BlankPhotoException();
}
