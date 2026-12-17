import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/screens/discover_screen.dart';
import 'package:livekit_translate/widgets/country_silhouette.dart';

/// Les bulles des pays : l'ordre est tiré au sort à chaque ouverture.
void main() {
  /// Les pays affichés, dans l'ordre, pour une rangée toute neuve.
  Future<List<String>> opened(WidgetTester tester, {Set<String>? selected}) async {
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
}
