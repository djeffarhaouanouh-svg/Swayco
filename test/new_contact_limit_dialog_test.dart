import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/widgets/new_contact_limit_dialog.dart';

void main() {
  Future<List<bool>> open(WidgetTester tester,
      {String name = 'Claire Dupont', Size size = const Size(390, 844)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppStrings.currentBcp47.value = 'fr';
    final results = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(
              await showNewContactLimitDialog(context, name: name, limit: 7)),
          child: const Text('ouvrir'),
        ),
      ),
    ));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    return results;
  }

  testWidgets('le texte parle de la personne, par son prénom', (tester) async {
    await open(tester);
    expect(find.text('Écris à Claire dès maintenant'), findsOneWidget);
    expect(find.text('Tes conversations restent ouvertes.'), findsOneWidget);
  });

  testWidgets('Passer en Pro rend vrai', (tester) async {
    final results = await open(tester);
    await tester.tap(find.text(AppStrings.t('new_contacts_cta')));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('Attendre demain rend faux', (tester) async {
    final results = await open(tester);
    await tester.tap(find.text('Attendre demain'));
    await tester.pumpAndSettle();
    expect(results, [false]);
  });

  testWidgets('toucher le voile ferme', (tester) async {
    final results = await open(tester);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(results, [false]);
    expect(find.byType(NewContactLimitCard), findsNothing);
  });

  testWidgets('sans prénom, petit écran : rien ne déborde', (tester) async {
    await open(tester, name: '', size: const Size(320, 480));
    expect(find.text('Continue d’écrire dès maintenant'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
