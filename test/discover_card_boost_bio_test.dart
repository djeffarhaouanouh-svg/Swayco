import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/services/profile_api.dart';
import 'package:livekit_translate/services/profile_text_i18n.dart';
import 'package:livekit_translate/widgets/discover_feed.dart';
import 'package:livekit_translate/widgets/discover_voice_mini.dart';

/// La carte Discover : la bio sur la photo et la pastille Boost.
void main() {
  RemoteProfile person({
    String bio = '',
    DateTime? boostedUntil,
    String voice = '',
  }) =>
      RemoteProfile(
        id: 'p0',
        handle: 'p0',
        displayName: 'Nom0',
        language: 'fr',
        avatarColor: '#161D30',
        avatarUrl: '',
        country: 'France',
        bio: bio,
        boostedUntil: boostedUntil,
        voiceIntroUrl: voice,
        voiceIntroDurationMs: voice.isEmpty ? 0 : 8000,
      );

  final opened = <String>[];
  setUp(opened.clear);

  Future<void> pump(WidgetTester tester, RemoteProfile p) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DiscoverFeed(
          controller: ScrollController(),
          entries: [(profile: p, photos: ['https://x.test/a.jpg'])],
          likedIds: const {},
          onToggleLike: (_) {},
          onOpenProfile: (p) => opened.add(p.id),
          canWrite: (_) async => true,
          onSend: (_, _) async => true,
          onComposing: (_) {},
          onScrollMoved: (_, _) {},
          nextAdGap: () => 100,
          footer: const SizedBox(height: 100),
          bottomSpace: 100,
          maxCardHeight: 389,
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('bio sur deux lignes au plus, sous le pays', (tester) async {
    final bio = 'Passionné de foot et de cuisine. ' * 8;
    await pump(tester, person(bio: bio));
    final text = tester.widget<Text>(find.text(bio.trim()));
    expect(text.maxLines, 2);
    expect(tester.getRect(find.text(bio.trim())).top,
        greaterThan(tester.getRect(find.text('France')).bottom));
    expect(find.text('Boost'), findsNothing);
  });

  testWidgets('bio traduite directement, « voir l\'original » sans ouvrir le profil',
      (tester) async {
    final lang = AppStrings.currentBcp47.value;
    AppStrings.currentBcp47.value = 'en';
    addTearDown(() => AppStrings.currentBcp47.value = lang);
    debugSeedProfileText(
        text: 'Salut à tous', profileId: 'p0', field: 'bio',
        translated: 'Hi all');
    await pump(tester, person(bio: 'Salut à tous'));
    expect(find.textContaining('Hi all'), findsOneWidget);
    expect(find.textContaining('Salut à tous'), findsNothing);
    // Le lien : sur la même ligne, quelques pixels après le dernier mot.
    final phrase = tester.getRect(find.textContaining('Hi all'));
    final link = tester.getRect(find.text('see original'));
    expect(link.center.dy, closeTo(phrase.center.dy, 6));
    expect(link.right, closeTo(phrase.right, 1));

    await tester.tap(find.text('see original'));
    await tester.pump();
    expect(find.textContaining('Salut à tous'), findsOneWidget);

    await tester.tap(find.text('see translation'));
    await tester.pump();
    expect(find.textContaining('Hi all'), findsOneWidget);
    expect(opened, isEmpty);
    // Toucher la phrase ouvre toujours le profil.
    await tester.tapAt(
        tester.getRect(find.textContaining('Hi all')).centerLeft +
            const Offset(20, 0));
    await tester.pump();
    expect(opened, ['p0']);
  });

  testWidgets('bio longue traduite : coupée, le lien reste visible',
      (tester) async {
    final lang = AppStrings.currentBcp47.value;
    AppStrings.currentBcp47.value = 'en';
    addTearDown(() => AppStrings.currentBcp47.value = lang);
    debugSeedProfileText(
        text: 'Bonjour', profileId: 'p0', field: 'bio',
        translated: 'I love football and cooking. ' * 8);
    await pump(tester, person(bio: 'Bonjour'));
    expect(find.textContaining('…'), findsOneWidget);
    final phrase = tester.getRect(find.textContaining('…'));
    final link = tester.getRect(find.text('see original'));
    expect(link.bottom, closeTo(phrase.bottom, 6));
    expect(link.right, lessThanOrEqualTo(phrase.right + 1));
  });

  testWidgets('Boost actif : la pastille, loin du nom', (tester) async {
    await pump(
      tester,
      person(
        bio: 'Salut ' * 60,
        boostedUntil: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    expect(find.text('Boost'), findsOneWidget);
    expect(tester.getRect(find.text('Nom0')).top,
        greaterThan(tester.getRect(find.text('Boost')).bottom));
  });

  testWidgets('Boost terminé : pas de pastille', (tester) async {
    await pump(
      tester,
      person(boostedUntil: DateTime.now().subtract(const Duration(hours: 1))),
    );
    expect(find.text('Boost'), findsNothing);
  });

  testWidgets('une seule photo : toucher un bord ouvre le profil',
      (tester) async {
    await pump(tester, person());
    await tester.tapAt(const Offset(40, 150));
    await tester.tapAt(const Offset(335, 150));
    await tester.pump();
    expect(opened, ['p0', 'p0']);
  });

  testWidgets('avec un audio, le lecteur reste à sa place, la bio au-dessus',
      (tester) async {
    await pump(tester, person(voice: 'https://x.test/v.m4a'));
    final before = tester.getRect(find.byType(DiscoverVoiceMini));
    await pump(tester, person(voice: 'https://x.test/v.m4a', bio: 'Salut'));
    expect(tester.getRect(find.byType(DiscoverVoiceMini)), before);
    expect(tester.getRect(find.text('Salut')).bottom,
        lessThanOrEqualTo(before.top));
  });
}
