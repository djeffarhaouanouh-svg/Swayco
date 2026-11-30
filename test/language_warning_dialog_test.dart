import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/widgets/language_check_dialog.dart';

void main() {
  Future<List<bool?>> open(
    WidgetTester tester,
    Future<bool?> Function(BuildContext) show, {
    Size size = const Size(390, 780),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppStrings.currentBcp47.value = 'fr';
    final results = <bool?>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(await show(context)),
          child: const Text('ouvrir'),
        ),
      ),
    ));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    return results;
  }

  testWidgets('langue manquante : texte court, Choisir rend vrai',
      (tester) async {
    final results = await open(
        tester, (c) => showSwaycoLanguageMissing(context: c));
    expect(find.text('Choisis ta langue'), findsOneWidget);
    await tester.tap(find.text('Choisir ma langue'));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('dans l’appel : pas d’Annuler', (tester) async {
    await open(tester,
        (c) => showSwaycoLanguageMissing(context: c, cancellable: false));
    expect(find.text(AppStrings.t('cancel')), findsNothing);
  });

  testWidgets('mauvaise langue : C’est la bonne rend faux, petit écran',
      (tester) async {
    final results = await open(
      tester,
      (c) => showSwaycoLanguageCheck(context: c, languageCode: 'fr'),
      size: const Size(320, 480),
    );
    expect(tester.takeException(), isNull);
    final keep = find.text(AppStrings.t('call_lang_check_keep'));
    await tester.ensureVisible(keep);
    await tester.pumpAndSettle();
    await tester.tap(keep);
    await tester.pumpAndSettle();
    expect(results, [false]);
  });
}
