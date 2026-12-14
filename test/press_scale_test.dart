import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/widgets/pressable.dart';
import 'package:livekit_translate/widgets/spring_press.dart';

/// Un seul pourcentage d'enfoncement ne peut pas servir une pastille de 28
/// points et une carte pleine largeur. L'échelle se mesure donc sur
/// l'élément : petit = net, grand = à peine.

/// L'échelle horizontale du Transform.
///
/// Surtout PAS `getMaxScaleOnAxis()` : il rend le maximum des trois axes, et
/// Transform.scale laisse Z à 1. Pour un rétrécissement il rendrait donc
/// toujours 1,0 — et le test passerait à côté de tout.
double _echelleApresAppui(WidgetTester tester, Finder cible) {
  final t = tester.widget<Transform>(
      find.descendant(of: cible, matching: find.byType(Transform)).first);
  return t.transform.storage[0];
}

void main() {
  group('pressScaleFor', () {
    test('un petit contrôle s\'écrase nettement', () {
      expect(pressScaleFor(40), closeTo(0.92, 0.001));
      expect(pressScaleFor(28), closeTo(0.92, 0.001), reason: 'borné en bas');
    });

    test('une grande surface bouge à peine', () {
      expect(pressScaleFor(320), closeTo(0.975, 0.001));
      expect(pressScaleFor(900), closeTo(0.975, 0.001), reason: 'borné en haut');
    });

    test('entre les deux, ça progresse', () {
      final petit = pressScaleFor(60);
      final moyen = pressScaleFor(160);
      final grand = pressScaleFor(280);
      expect(petit, lessThan(moyen));
      expect(moyen, lessThan(grand));
    });

    test('taille inconnue : une valeur du milieu, sûre partout', () {
      final v = pressScaleFor(null);
      expect(v, greaterThan(0.92));
      expect(v, lessThan(0.975));
    });
  });

  testWidgets('SpringPress mesure : le petit s\'écrase plus que le grand',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            SpringPress(
              key: const Key('petit'),
              onTap: () {},
              child: const SizedBox(width: 44, height: 44),
            ),
            SpringPress(
              key: const Key('grand'),
              onTap: () {},
              child: const SizedBox(width: 340, height: 64),
            ),
          ],
        ),
      ),
    ));

    final petit = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('petit'))));
    await tester.pump(); // démarre le ticker
    await tester.pump(const Duration(milliseconds: 120));
    final sPetit = _echelleApresAppui(tester, find.byKey(const Key('petit')));
    await petit.up();
    await tester.pumpAndSettle();

    final grand = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('grand'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final sGrand = _echelleApresAppui(tester, find.byKey(const Key('grand')));
    await grand.up();
    await tester.pumpAndSettle();

    expect(sPetit, lessThan(sGrand),
        reason: 'le petit bouton doit s\'enfoncer davantage que la carte');
    expect(sGrand, greaterThan(0.95), reason: 'la carte bouge à peine');
  });

  testWidgets('une échelle imposée gagne toujours', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Pressable(
            key: const Key('fixe'),
            scale: 0.5,
            onTap: () {},
            child: const SizedBox(width: 300, height: 60),
          ),
        ),
      ),
    ));
    final g = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('fixe'))));
    await tester.pump(); // démarre le ticker
    await tester.pump(const Duration(milliseconds: 150));
    expect(_echelleApresAppui(tester, find.byKey(const Key('fixe'))),
        closeTo(0.5, 0.02));
    await g.up();
    await tester.pumpAndSettle();
  });
}
