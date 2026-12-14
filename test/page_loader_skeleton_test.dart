import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/widgets/page_loader.dart';

/// Une page qui n'a rien à montrer annonce la FORME de ce qui arrive, au lieu
/// de faire tourner un indicateur. L'indicateur reste pour ce qui n'a pas de
/// forme connue — et pour une action en cours, qui ne passe pas par ici.

Widget _host(Widget child, {bool reduceMotion = false, Size? size}) =>
    MediaQuery(
      data: MediaQueryData(
        disableAnimations: reduceMotion,
        size: size ?? const Size(390, 844),
      ),
      child: MaterialApp(
        home: Scaffold(body: child),
      ),
    );

void main() {
  testWidgets('PageLoader() garde l\'indicateur : forme inconnue',
      (tester) async {
    await tester.pumpWidget(_host(const PageLoader()));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(SkeletonBox), findsNothing);
  });

  testWidgets('rows() : des gens, pas un indicateur', (tester) async {
    await tester.pumpWidget(_host(const PageLoader.rows()));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(SkeletonBox), findsWidgets);
  });

  testWidgets('rows() remplit la hauteur au lieu d\'un nombre fixe',
      (tester) async {
    await tester.pumpWidget(_host(
      const SizedBox(height: 300, child: PageLoader.rows()),
    ));
    final court = find.byType(SkeletonBox).evaluate().length;

    await tester.pumpWidget(_host(
      const SizedBox(height: 900, child: PageLoader.rows()),
    ));
    final grand = find.byType(SkeletonBox).evaluate().length;

    expect(grand, greaterThan(court),
        reason: 'un écran plus haut doit porter plus de lignes');
  });

  testWidgets('rows(count:) respecte un nombre imposé', (tester) async {
    await tester.pumpWidget(_host(const PageLoader.rows(count: 3)));
    // 3 lignes × (1 rond + 2 barres)
    expect(find.byType(SkeletonBox), findsNWidgets(9));
  });

  testWidgets('profile() : la photo, le texte, les puces et les boutons',
      (tester) async {
    await tester.pumpWidget(_host(const PageLoader.profile()));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(SkeletonBox).evaluate().length, greaterThan(8));
  });

  testWidgets('le battement s\'arrête si l\'appareil réduit les animations',
      (tester) async {
    await tester.pumpWidget(_host(const PageLoader.rows(count: 2),
        reduceMotion: true));
    await tester.pump(const Duration(milliseconds: 300));
    // Sans arrêt, pumpAndSettle tournerait sans fin sur une animation qui
    // se répète : s'il rend la main, c'est que rien ne bat.
    await tester.pumpAndSettle();
    expect(find.byType(SkeletonBox), findsWidgets);
  });

  testWidgets('sinon, le bloc respire vraiment', (tester) async {
    await tester.pumpWidget(_host(const PageLoader.rows(count: 1)));
    Color couleur() {
      final c = tester.widgetList<Container>(find.descendant(
        of: find.byType(SkeletonBox),
        matching: find.byType(Container),
      )).first;
      return (c.decoration! as BoxDecoration).color!;
    }

    final a = couleur();
    await tester.pump(const Duration(milliseconds: 700));
    expect(couleur(), isNot(a), reason: 'l\'opacité doit avoir bougé');
  });
}
