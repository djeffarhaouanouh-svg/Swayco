import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/widgets/language_check_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> settle(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('présélection, case cochée, bouton « Appeler en … »',
      (tester) async {
    ({String lang, bool dontAsk})? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showCallLanguageChoice(
            context: context,
            initial: 'fr',
          ),
          child: const Text('ouvrir'),
        ),
      ),
    ));
    AppStrings.currentBcp47.value = 'fr';
    await tester.tap(find.text('ouvrir'));
    await settle(tester);

    expect(find.text('Quelle langue vas-tu parler ?'), findsOneWidget);
    expect(find.text('Français'), findsOneWidget);
    expect(find.text("Tu ne peux parler qu'une seule langue par appel"),
        findsOneWidget);
    expect(find.text('Annuler'), findsOneWidget);

    await tester.tap(find.text('Ne plus me demander'));
    await tester.pump();
    await tester.tap(find.text('Appeler en Français'));
    await settle(tester);

    expect(result, isNotNull);
    expect(result!.lang, 'fr');
    expect(result!.dontAsk, isTrue);
    expect(find.text('Quelle langue vas-tu parler ?'), findsNothing);
  });

  testWidgets('« Annuler » : rien ne part', (tester) async {
    var closed = false;
    ({String lang, bool dontAsk})? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showCallLanguageChoice(
              context: context,
              initial: 'ja',
            );
            closed = true;
          },
          child: const Text('ouvrir'),
        ),
      ),
    ));
    AppStrings.currentBcp47.value = 'fr';
    await tester.tap(find.text('ouvrir'));
    await settle(tester);
    expect(find.text('Appeler en 日本語'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    expect(closed, isTrue);
    expect(result, isNull);
  });

  testWidgets('appel décroché : « Continuer en … », pas d’Annuler',
      (tester) async {
    ({String lang, bool dontAsk})? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showCallLanguageChoice(
            context: context,
            initial: 'en',
            incoming: true,
          ),
          child: const Text('ouvrir'),
        ),
      ),
    ));
    AppStrings.currentBcp47.value = 'fr';
    await tester.tap(find.text('ouvrir'));
    await settle(tester);
    expect(find.text('Annuler'), findsNothing);
    await tester.tap(find.text('Continuer en English'));
    await settle(tester);
    expect(result?.lang, 'en');
    expect(result?.dontAsk, isFalse);
  });
}
