import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:livekit_translate/services/cached_image_io.dart';

/// Le cache des images sur l'appareil (voir [ImageDiskCache]) : une image déjà
/// téléchargée ne repasse pas par le réseau.
void main() {
  late Directory dir;
  late int hits;
  var status = 200;
  var payload = Uint8List.fromList([1, 2, 3, 4]);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sw_img_cache_test');
    hits = 0;
    status = 200;
    payload = Uint8List.fromList([1, 2, 3, 4]);
    ImageDiskCache.debugSetDirectory(dir);
    ImageDiskCache.debugClient = MockClient((req) async {
      hits++;
      return http.Response.bytes(status == 200 ? payload : const [], status);
    });
  });

  /// L'écriture du fichier suit la réponse sans la retarder : on l'attend.
  Future<void> settle() => ImageDiskCache.debugFlush();

  tearDown(() async {
    await settle();
    ImageDiskCache.debugClient = null;
    ImageDiskCache.debugSetDirectory(null);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('le premier appel lit le réseau, le second le fichier', () async {
    const url = 'https://example.test/a.jpg';
    expect(await ImageDiskCache.bytesFor(url), payload);
    expect(hits, 1);
    await settle();
    expect(await ImageDiskCache.bytesFor(url), payload);
    expect(hits, 1, reason: 'le second appel ne doit pas toucher le réseau');
  });

  test('deux demandes simultanées de la même image : une seule requête',
      () async {
    const url = 'https://example.test/b.jpg';
    final both = await Future.wait([
      ImageDiskCache.bytesFor(url),
      ImageDiskCache.bytesFor(url),
    ]);
    expect(both[0], payload);
    expect(both[1], payload);
    expect(hits, 1);
  });

  test('deux adresses différentes ont chacune leur fichier', () async {
    await ImageDiskCache.bytesFor('https://example.test/c.jpg?v=1');
    await settle();
    payload = Uint8List.fromList([9, 9]);
    // Une photo changée change d'adresse (`?v=`) : c'est une autre image.
    expect(
      await ImageDiskCache.bytesFor('https://example.test/c.jpg?v=2'),
      [9, 9],
    );
    expect(hits, 2);
  });

  test('une erreur HTTP lève et ne laisse aucun fichier', () async {
    status = 404;
    await expectLater(
      ImageDiskCache.bytesFor('https://example.test/missing.jpg'),
      throwsA(isA<HttpException>()),
    );
    expect(await dir.list().toList(), isEmpty);
  });

  test('evict force un nouveau téléchargement', () async {
    const url = 'https://example.test/d.jpg';
    await ImageDiskCache.bytesFor(url);
    await settle();
    await ImageDiskCache.evict(url);
    await ImageDiskCache.bytesFor(url);
    expect(hits, 2);
  });

  test('un fichier périmé est retéléchargé — et resservi si le réseau tombe',
      () async {
    const url = 'https://example.test/e.jpg';
    await ImageDiskCache.bytesFor(url);
    await settle();
    final file = (await dir.list().toList()).whereType<File>().single;
    await file.setLastModified(
      DateTime.now().subtract(ImageDiskCache.maxAge + const Duration(days: 1)),
    );
    // Réseau en panne : l'ancienne image vaut mieux qu'un rond vide.
    status = 503;
    expect(await ImageDiskCache.bytesFor(url), payload);
    expect(hits, 2);
    // Réseau revenu : la nouvelle version remplace l'ancienne.
    status = 200;
    payload = Uint8List.fromList([7, 7, 7]);
    expect(await ImageDiskCache.bytesFor(url), [7, 7, 7]);
    expect(hits, 3);
  });

  test('sans dossier disponible, on lit simplement le réseau', () async {
    ImageDiskCache.debugSetDirectory(null);
    const url = 'https://example.test/f.jpg';
    expect(await ImageDiskCache.bytesFor(url), payload);
    expect(await ImageDiskCache.bytesFor(url), payload);
    expect(hits, 2);
  });
}
