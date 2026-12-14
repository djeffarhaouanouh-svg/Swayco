import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/widgets/empty_state.dart';

/// Un état vide dit qu'il n'y a rien. Quand il y a quelque chose à FAIRE,
/// il doit aussi porter la sortie : sans bouton, un nouvel inscrit qui ouvre
/// Messages lit qu'il n'a personne et n'a rien à toucher.

Widget _hote(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('titre et indice s\'affichent', (tester) async {
    await tester.pumpWidget(_hote(const EmptyState(
      icon: Icons.people_outline,
      title: 'Pas encore d\'amis',
      hint: 'Va voir qui est en ligne.',
    )));
    expect(find.text('Pas encore d\'amis'), findsOneWidget);
    expect(find.text('Va voir qui est en ligne.'), findsOneWidget);
  });

  testWidgets('sans action, aucun bouton n\'est dessiné', (tester) async {
    await tester.pumpWidget(_hote(const EmptyState(
      icon: Icons.block,
      title: 'Personne de bloqué',
    )));
    expect(find.byType(GestureDetector), findsNothing);
  });

  testWidgets('avec action, le bouton existe et se déclenche', (tester) async {
    var touches = 0;
    await tester.pumpWidget(_hote(EmptyState(
      icon: Icons.people_outline,
      title: 'Pas encore d\'amis',
      actionLabel: 'Découvrir',
      onAction: () => touches++,
    )));
    expect(find.text('Découvrir'), findsOneWidget);
    await tester.tap(find.text('Découvrir'));
    await tester.pumpAndSettle();
    expect(touches, 1);
  });

  testWidgets('un libellé sans geste ne dessine rien : les deux vont ensemble',
      (tester) async {
    await tester.pumpWidget(_hote(const EmptyState(
      icon: Icons.people_outline,
      title: 'Pas encore d\'amis',
      actionLabel: 'Découvrir',
    )));
    expect(find.text('Découvrir'), findsNothing);
  });
}
