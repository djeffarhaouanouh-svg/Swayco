import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/screens/discover_screen.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/widgets/country_silhouette.dart';

/// Les bulles des pays : l'ordre est tiré au sort à chaque ouverture.
void main() {
  /// Les pays affichés, dans l'ordre, pour une rangée toute neuve.
  Future<List<String>> opened(
    WidgetTester tester, {
    Set<String>? selected,
    List<String> faces = const [],
    bool on = false,
    VoidCallback? onOnline,
  }) async {
    tester.view.physicalSize = const Size(390, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Une rangée neuve à chaque appel : la précédente est démontée.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: buildCountryRowForTest(
          selected: selected ?? const {},
          onCountry: (_) {},
          onlineFaces: faces,
          onlineOn: on,
          onOnline: onOnline,
        ),
      ),
    ));
    await tester.pump();
    return [
      for (final w in tester.widgetList<CountrySilhouette>(
        find.byType(CountrySilhouette),
      ))
        w.geoName,
    ];
  }

  testWidgets('chaque ouverture tire un autre ordre', (tester) async {
    final orders = <String>{};
    for (var i = 0; i < 8; i++) {
      final shown = await opened(tester);
      expect(shown, isNotEmpty);
      orders.add(shown.join(','));
    }
    // Huit ouvertures : plus d'un ordre (le hasard peut répéter, jamais huit
    // fois de suite le même).
    expect(orders.length, greaterThan(1));
  });

  testWidgets('un pays choisi reste en tête, mélange ou non', (tester) async {
    for (var i = 0; i < 5; i++) {
      final shown = await opened(tester, selected: {'Japan'});
      expect(shown.first, 'Japan');
    }
  });

  group('bulle « En ligne » : les visages', () {
    final online = AppStrings.t('online_now');
    const faces = [
      'https://x.test/a.jpg',
      'https://x.test/b.jpg',
      'https://x.test/c.jpg',
    ];

    testWidgets('aucun visage : pas de bulle', (tester) async {
      await opened(tester);
      expect(find.text(online), findsNothing);
    });

    testWidgets('des visages : la bulle est là, avec « En ligne », sans nombre',
        (tester) async {
      await opened(tester, faces: faces);
      expect(find.text(online), findsOneWidget);
      // Aucun chiffre dans la bulle : le seul texte qu'elle porte est « En ligne ».
      expect(find.text('3'), findsNothing);
    });

    testWidgets('une seule photo : elle ne défile pas', (tester) async {
      await opened(tester, faces: const ['https://x.test/a.jpg']);
      await tester.pump(const Duration(milliseconds: 3700));
      await tester.pump(const Duration(milliseconds: 100));
      // Rien ne bouge (aucun fondu en cours).
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('plusieurs photos : elles défilent en fondu', (tester) async {
      await opened(tester, faces: faces);
      // Chaque photo reste ~3 s, puis un fondu de 0,5 s (ralenti le
      // 2026-12-17 : 1,8 s était trop rapide).
      await tester.pump(const Duration(milliseconds: 2000));
      // Pas encore de fondu : la première photo est toujours seule.
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pump(const Duration(milliseconds: 1550));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle(const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate, const Duration(milliseconds: 800));
    });

    testWidgets('« réduire les animations » : la première photo reste fixe',
        (tester) async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(binding.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await opened(tester, faces: faces);
      await tester.pump(const Duration(milliseconds: 3700));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('toucher la bulle allume le filtre', (tester) async {
      var taps = 0;
      await opened(tester, faces: faces, onOnline: () => taps++);
      await tester.tap(find.text(online));
      expect(taps, 1);
    });

    testWidgets('filtre allumé, personne en ligne : la bulle reste, avec sa croix',
        (tester) async {
      var taps = 0;
      await opened(tester, on: true, onOnline: () => taps++);
      expect(find.text(online), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      expect(taps, 1);
    });
  });
}
