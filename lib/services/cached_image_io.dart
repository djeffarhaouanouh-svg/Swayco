import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path_provider/path_provider.dart';

ImageProvider<Object> providerFor(String url) => DiskCachedImage(url);

/// Les octets des images du réseau, gardés sur l'appareil.
///
/// `Image.network` ne garde une image qu'en MÉMOIRE : elle est retéléchargée à
/// chaque lancement, et dès que le cache mémoire l'a évincée. Une photo de
/// profil déjà vue repassait donc par le réseau — d'où le rond gris, puis la
/// photo, à chaque ouverture d'un fil.
///
/// Ici, la première lecture écrit le fichier ; les suivantes le relisent, sans
/// réseau. Le dossier est celui des fichiers temporaires : le système peut le
/// vider s'il manque de place, et rien n'y est irremplaçable.
abstract final class ImageDiskCache {
  /// Au-delà, les fichiers les plus anciens sont supprimés (une fois par
  /// lancement).
  static const int maxBytes = 200 * 1024 * 1024;

  /// Passé cet âge, un fichier est retéléchargé — et resservi tel quel si le
  /// réseau ne répond pas. Les photos changent d'URL quand elles changent
  /// (suffixe `?v=`, chemin daté) ; ce délai couvre celles qui ne le feraient
  /// pas.
  static const Duration maxAge = Duration(days: 7);

  /// Le dossier du cache ; `null` s'il n'est pas disponible (tests, plateforme
  /// sans dossier temporaire) — on lit alors le réseau, comme avant.
  static Future<Directory?>? _dirFuture;

  /// Remplace le dossier (tests).
  @visibleForTesting
  static void debugSetDirectory(Directory? dir) {
    _dirFuture = Future.value(dir);
  }

  /// Remplace le client HTTP (tests).
  @visibleForTesting
  static http.Client? debugClient;

  /// Le délai est celui de la CONNEXION, porté par le client : un `timeout`
  /// posé sur chaque requête armerait un minuteur par image.
  static final http.Client _client = () {
    final inner = HttpClient();
    try {
      inner.connectionTimeout = const Duration(seconds: 15);
    } catch (_) {}
    return IOClient(inner);
  }();

  static final Map<String, Future<Uint8List>> _inFlight = {};

  /// Les écritures de fichiers en cours.
  static final Set<Future<void>> _writes = {};

  /// Attend la fin des écritures en cours (tests).
  @visibleForTesting
  static Future<void> debugFlush() => Future.wait(_writes.toList());

  static Future<Directory?> _dir() => _dirFuture ??= () async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory('${tmp.path}${Platform.pathSeparator}sw_img_cache');
      await dir.create(recursive: true);
      unawaited(_prune(dir));
      return dir;
    } catch (_) {
      return null;
    }
  }();

  static File _fileFor(Directory dir, String url) => File(
    '${dir.path}${Platform.pathSeparator}'
    '${sha1.convert(utf8.encode(url))}',
  );

  /// Les octets de [url] : le fichier s'il est là et frais, sinon le réseau
  /// (et le fichier est écrit pour la prochaine fois). Lève si rien ne répond.
  static Future<Uint8List> bytesFor(String url) {
    final pending = _inFlight[url];
    if (pending != null) return pending;
    final f = _bytesFor(url);
    _inFlight[url] = f;
    f.then((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_inFlight[url], f)) _inFlight.remove(url);
    });
    return f;
  }

  static Future<Uint8List> _bytesFor(String url) async {
    final dir = await _dir();
    final file = dir == null ? null : _fileFor(dir, url);
    Uint8List? stale;
    if (file != null) {
      try {
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            final age = DateTime.now().difference(await file.lastModified());
            if (age < maxAge) return bytes;
            stale = bytes;
          }
        }
      } catch (_) {
        // Fichier illisible : on repasse par le réseau.
      }
    }
    try {
      final res = await (debugClient ?? _client).get(Uri.parse(url));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
        throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
      }
      final bytes = res.bodyBytes;
      // L'image est rendue tout de suite ; son fichier s'écrit derrière.
      if (file != null) {
        final w = _write(file, bytes);
        _writes.add(w);
        unawaited(w.whenComplete(() => _writes.remove(w)));
      }
      return bytes;
    } catch (_) {
      // Réseau muet : un fichier périmé vaut mieux qu'un rond vide.
      if (stale != null) return stale;
      rethrow;
    }
  }

  /// Écrit à côté puis renomme : un fichier à moitié écrit (appli tuée au
  /// milieu) ne peut pas être relu comme une image.
  static Future<void> _write(File file, Uint8List bytes) async {
    try {
      final tmp = File('${file.path}.part');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      // Pas grave : l'image sera retéléchargée la prochaine fois.
    }
  }

  /// Oublie le fichier de [url] (image illisible).
  static Future<void> evict(String url) async {
    try {
      final dir = await _dir();
      if (dir == null) return;
      final f = _fileFor(dir, url);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Ramène le dossier sous [maxBytes] en supprimant les plus anciens.
  static Future<void> _prune(Directory dir) async {
    try {
      final files = <({File file, int size, DateTime at})>[];
      var total = 0;
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final st = await e.stat();
        // Un reste d'écriture interrompue.
        if (e.path.endsWith('.part')) {
          await e.delete();
          continue;
        }
        files.add((file: e, size: st.size, at: st.modified));
        total += st.size;
      }
      if (total <= maxBytes) return;
      files.sort((a, b) => a.at.compareTo(b.at));
      for (final f in files) {
        if (total <= maxBytes * 0.8) break;
        try {
          await f.file.delete();
          total -= f.size;
        } catch (_) {}
      }
    } catch (_) {}
  }
}

/// Une image du réseau, lue dans [ImageDiskCache].
class DiskCachedImage extends ImageProvider<DiskCachedImage> {
  const DiskCachedImage(this.url, {this.scale = 1.0});

  final String url;
  final double scale;

  @override
  Future<DiskCachedImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<DiskCachedImage>(this);

  @override
  ImageStreamCompleter loadImage(
    DiskCachedImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<DiskCachedImage>('Image key', key),
      ],
    );
  }

  static Future<ui.Codec> _load(
    DiskCachedImage key,
    ImageDecoderCallback decode,
  ) async {
    try {
      final bytes = await ImageDiskCache.bytesFor(key.url);
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (_) {
      // Comme NetworkImage : un échec ne reste pas en cache mémoire, la
      // prochaine demande retente. Et un fichier qui ne se décode pas est jeté.
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      unawaited(ImageDiskCache.evict(key.url));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is DiskCachedImage && other.url == url && other.scale == scale;

  @override
  int get hashCode => Object.hash(url, scale);

  @override
  String toString() => 'DiskCachedImage("$url", scale: $scale)';
}
