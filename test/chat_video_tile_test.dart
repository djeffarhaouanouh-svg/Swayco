import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/widgets/chat_video.dart';
import 'package:video_player/video_player.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Un lecteur factice : une vidéo verticale de 720 × 1280, ou un fichier
/// illisible.
class _FakePlatform extends VideoPlayerPlatform {
  _FakePlatform({this.broken = false});

  final bool broken;
  final calls = <String>[];

  @override
  Future<void> init() async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async =>
      calls.add('mix $mixWithOthers');
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final events = StreamController<VideoEvent>();
    if (broken) {
      events.addError(PlatformException(code: 'illisible', message: 'illisible'));
    } else {
      events.add(VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 5),
        size: const Size(720, 1280),
      ));
    }
    return events.stream;
  }

  @override
  Future<void> setVolume(int playerId, double volume) async =>
      calls.add('volume $volume');
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async =>
      calls.add('seek');
  @override
  Future<void> play(int playerId) async => calls.add('play');
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> dispose(int playerId) async => calls.add('dispose');
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Colors.green);
}

void main() {
  Future<void> pump(WidgetTester tester, _FakePlatform platform) async {
    VideoPlayerPlatform.instance = platform;
    await tester.pumpWidget(const MaterialApp(
      home: Center(child: ChatVideoTile(url: 'https://x.test/v.mp4')),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('la vignette montre l’image de la vidéo, à ses proportions',
      (tester) async {
    final platform = _FakePlatform();
    await pump(tester, platform);
    expect(find.byType(VideoPlayer), findsOneWidget);
    final size = tester.getSize(find.byType(ChatVideoTile));
    expect(size.height, 280);
    expect(size.width, closeTo(157.5, 0.1));
    expect(platform.calls, containsAll(['mix true', 'volume 0.0', 'seek']));
    expect(platform.calls, isNot(contains('play')));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(platform.calls, contains('dispose'));
  });

  testWidgets('fichier illisible : la tuile sombre et son bouton restent',
      (tester) async {
    await pump(tester, _FakePlatform(broken: true));
    expect(find.byType(VideoPlayer), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(tester.getSize(find.byType(ChatVideoTile)), const Size(200, 140));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
