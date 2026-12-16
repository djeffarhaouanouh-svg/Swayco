import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/screens/chat_thread_screen.dart'
    show chatThreadRoute, chatThreadProgress, chatThreadSettled, kThreadParallax;

/// La fermeture d'un fil : la page du dessous doit AVANCER avec lui, au tiers
/// de sa vitesse. Sans ce décalage, le fil glisse sur une image figée — c'est
/// ce qui faisait « cheap », pas la durée ni la courbe.

Widget _hote(GlobalKey<NavigatorState> nav, Widget dessous) => MaterialApp(
      navigatorKey: nav,
      home: Scaffold(
        body: ValueListenableBuilder<double>(
          valueListenable: chatThreadProgress,
          child: dessous,
          builder: (c, p, child) => FractionalTranslation(
            translation: Offset(p * kThreadParallax, 0),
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

  testWidgets('il arrive par la droite et repart par la gauche', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_hote(nav, const Text('liste')));
    final milieu = tester.view.physicalSize.width /
        tester.view.devicePixelRatio /
        2;

    nav.currentState!.push(chatThreadRoute(
      builder: (_) => const Center(child: Text('fil')),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getCenter(find.text('fil')).dx, greaterThan(milieu),
        reason: 'à l\'entrée il vient de la droite');
    expect(chatThreadProgress.value, lessThan(0),
        reason: 'la page du dessous recule à gauche');

    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.getCenter(find.text('fil')).dx, lessThan(milieu),
        reason: 'à la sortie il part vers la gauche');
    expect(chatThreadProgress.value, greaterThan(0),
        reason: 'la page du dessous revient depuis la droite');
    await tester.pumpAndSettle();
  });

  testWidgets('verre natif : seulement quand le fil est posé', (tester) async {
    // Une vue native ne suit pas une page qui glisse : elle laissait un
    // rectangle bleu nuit sur la photo et le prénom pendant la transition.
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_hote(nav, const Text('liste')));
    expect(chatThreadSettled.value, isFalse);

    nav.currentState!.push(chatThreadRoute(builder: (_) => const Text('fil')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(chatThreadSettled.value, isFalse, reason: 'il entre encore');

    await tester.pumpAndSettle();
    expect(chatThreadSettled.value, isTrue, reason: 'il est posé');

    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(chatThreadSettled.value, isFalse, reason: 'il repart');

    await tester.pumpAndSettle();
    expect(chatThreadSettled.value, isFalse, reason: 'plus aucun fil');
  });
}
