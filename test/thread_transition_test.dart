import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/screens/chat_thread_screen.dart'
    show chatThreadRoute, chatThreadProgress, kThreadParallax;

/// La fermeture d'un fil : la page du dessous doit AVANCER avec lui, au tiers
/// de sa vitesse. Sans ce décalage, le fil glisse sur une image figée — c'est
/// ce qui faisait « cheap », pas la durée ni la courbe.

Widget _hote(GlobalKey<NavigatorState> nav, Widget dessous) => MaterialApp(
      navigatorKey: nav,
      home: Scaffold(
        body: ValueListenableBuilder<double>(
          valueListenable: chatThreadProgress,
          child: dessous,
          // La MÊME formule que root_shell. Si tu changes l'une, change
          // l'autre : c'est la seule chose que ce harnais copie de l'app.
          builder: (c, p, child) => FractionalTranslation(
            translation: Offset(-p * kThreadParallax, 0),
            child: child,
          ),
        ),
      ),
    );

void main() {
  testWidgets('au repos, la page du dessous est à sa place', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_hote(nav, const Text('liste')));
    expect(chatThreadProgress.value, 0);
  });

  testWidgets('fil ouvert : la page du dessous est poussée d\'un tiers',
      (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_hote(nav, const Text('liste')));
    nav.currentState!.push(chatThreadRoute(builder: (_) => const Text('fil')));
    await tester.pumpAndSettle();
    expect(chatThreadProgress.value, 1.0);
    expect(kThreadParallax, closeTo(1 / 3, 0.0001));
  });

  testWidgets('pendant la fermeture, elle suit — et revient à zéro à la fin',
      (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_hote(nav, const Text('liste')));
    nav.currentState!.push(chatThreadRoute(builder: (_) => const Text('fil')));
    await tester.pumpAndSettle();

    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    final mi = chatThreadProgress.value;
    expect(mi, lessThan(1.0), reason: 'elle a commencé à revenir');
    expect(mi, greaterThan(0.0), reason: 'elle n\'a pas sauté à zéro');

    await tester.pumpAndSettle();
    expect(chatThreadProgress.value, 0,
        reason: 'aucun décalage ne doit rester une fois le fil parti');
  });

  testWidgets('le PageView du dessous n\'est pas reconstruit quand ça bouge',
      (tester) async {
    // Reconstruire la page du dessous redémarrerait l'écran actif : c'est le
    // piège signalé le 2026-11-30. Le widget passe en `child:`, donc il doit
    // être construit UNE fois quelle que soit la progression.
    var constructions = 0;
    final nav = GlobalKey<NavigatorState>();
    final dessous = Builder(builder: (_) {
      constructions++;
      return const Text('liste');
    });
    await tester.pumpWidget(_hote(nav, dessous));
    final apresDemarrage = constructions;

    nav.currentState!.push(chatThreadRoute(builder: (_) => const Text('fil')));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();

    expect(constructions, apresDemarrage,
        reason: 'la page du dessous a été reconstruite pendant la transition');
  });

  testWidgets('le fil entre par la DROITE, comme toute page d\'iOS',
      (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_hote(nav, const Text('liste')));
    nav.currentState!.push(chatThreadRoute(
      builder: (_) => const Scaffold(body: Center(child: Text('fil'))),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    // À peine poussé, le fil doit être à DROITE de l'écran, pas à gauche.
    final ecran = tester.getSize(find.byType(MaterialApp)).width;
    final x = tester.getCenter(find.text('fil')).dx;
    expect(x, greaterThan(ecran / 2),
        reason: 'il entre par la droite : son centre part du côté droit');

    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('fil')).dx, closeTo(ecran / 2, 1),
        reason: 'une fois posé, il est centré');
  });

  testWidgets('la page du dessous recule vers la gauche', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_hote(nav, const Center(child: Text('liste'))));
    final avant = tester.getCenter(find.text('liste')).dx;

    nav.currentState!.push(chatThreadRoute(builder: (_) => const Text('fil')));
    await tester.pump();
    // En COURS de transition : une fois le fil posé, la route est opaque et
    // la page du dessous n'est plus peinte du tout.
    await tester.pump(const Duration(milliseconds: 160));

    final apres = tester.getCenter(find.text('liste')).dx;
    expect(apres, lessThan(avant),
        reason: 'elle doit partir vers la gauche, pas vers la droite');

    final ecran = tester.getSize(find.byType(MaterialApp)).width;
    final recul = avant - apres;
    expect(recul, greaterThan(0));
    expect(recul, lessThanOrEqualTo(ecran * kThreadParallax + 1),
        reason: 'jamais plus d\'un tiers de largeur');
    await tester.pumpAndSettle();
  });
}
