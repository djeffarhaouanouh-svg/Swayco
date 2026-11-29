import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:livekit_translate/services/profile_api.dart';
import 'package:livekit_translate/services/voice_clip.dart';
import 'package:livekit_translate/widgets/discover_feed.dart';
import 'package:livekit_translate/widgets/discover_voice_mini.dart';
import 'package:livekit_translate/widgets/voice_intro_player.dart';

class _FakeClip implements VoiceClip {
  final _playing = StreamController<bool>.broadcast(sync: true);
  final calls = <String>[];

  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<Duration> get position => const Stream.empty();
  @override
  Stream<Duration> get duration => const Stream.empty();
  @override
  Stream<void> get completed => const Stream.empty();
  @override
  Stream<String> get errors => const Stream.empty();
  @override
  Future<void> play(String url) async {
    calls.add('play');
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    _playing.add(false);
  }

  @override
  Future<void> resume() async {
    calls.add('resume');
    _playing.add(true);
  }

  @override
  Future<void> seek(Duration to) async {}
  @override
  Future<void> stop() async {
    calls.add('stop');
    _playing.add(false);
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('le lecteur remplace les pastilles ; le texte suit la lecture',
      (tester) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final clip = _FakeClip();
    final factory = VoiceIntroPlayer.clipFactory;
    VoiceIntroPlayer.clipFactory = () => clip;
    addTearDown(() => VoiceIntroPlayer.clipFactory = factory);

    final opened = <String>[];
    final controller = ScrollController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DiscoverFeed(
          controller: controller,
          entries: [
            (
              profile: const RemoteProfile(
                id: 'p',
                handle: 'p',
                displayName: 'Aiko',
                language: '',
                avatarColor: '',
                avatarUrl: '',
                interests: ['Manga'],
                voiceIntroUrl: 'https://x.test/a.m4a',
                voiceIntroDurationMs: 12000,
                voiceIntroTranscript: 'Salut, moi c’est Aiko.',
              ),
              photos: ['https://x.test/a.jpg'],
            ),
          ],
          likedIds: const {},
          onToggleLike: (_) {},
          onOpenProfile: (p) => opened.add(p.id),
          canWrite: (_) async => true,
          onSend: (_, _) async => true,
          onComposing: (_) {},
          onSeen: (_) {},
          onScrollMoved: (_, _) {},
          nextAdGap: () => 100,
          footer: const SizedBox(height: 300),
          bottomSpace: 148,
          maxCardHeight: 430,
        ),
      ),
    ));
    await tester.pump();
    tester.takeException();

    expect(find.byType(DiscoverVoiceMini), findsOneWidget);
    expect(find.textContaining('Manga'), findsNothing);
    expect(find.text('0:12'), findsOneWidget);
    expect(find.text('Salut, moi c’est Aiko.'), findsNothing);
    final restingName = tester.getTopLeft(find.text('Aiko')).dy;

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    tester.takeException();
    // Le toucher est resté dans le lecteur : pas de profil ouvert.
    expect(opened, isEmpty);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    expect(find.text('Salut, moi c’est Aiko.'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Aiko')).dy, lessThan(restingName));

    await tester.tap(find.byIcon(Icons.pause_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Salut, moi c’est Aiko.'), findsNothing);

    // Relancé puis le fil défile : l'audio s'arrête.
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -80), 600);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    tester.takeException();
    expect(clip.calls, contains('stop'));
    expect(find.text('Salut, moi c’est Aiko.'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
