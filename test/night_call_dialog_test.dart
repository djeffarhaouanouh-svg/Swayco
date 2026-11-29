import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/widgets/night_call_dialog.dart';

void main() {
  test('la nuit va de 22 h à 7 h 59', () {
    expect(isNightHour(22), isTrue);
    expect(isNightHour(23), isTrue);
    expect(isNightHour(0), isTrue);
    expect(isNightHour(7), isTrue);
    expect(isNightHour(8), isFalse);
    expect(isNightHour(14), isFalse);
    expect(isNightHour(21), isFalse);
  });

  testWidgets('chaque bouton rend son choix, toucher à côté ne lance rien',
      (tester) async {
    // Les polices ne se téléchargent pas pendant un test.
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppStrings.setFromCode('fr');
    final choices = <NightCallChoice>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async => choices.add(await showNightCallDialog(
              context,
              name: 'Aiko',
              place: 'Osaka',
              hhmm: '23:40',
              countryIso: '',
            )),
            child: const Text('appeler'),
          ),
        ),
      ),
    ));

    Future<void> open() async {
      await tester.tap(find.text('appeler'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      tester.takeException();
      expect(find.text('Il est tard chez Aiko'), findsOneWidget);
    }

    Future<void> close(Finder what) async {
      await tester.tap(what);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      tester.takeException();
    }

    await open();
    await close(find.text('Envoyer un message'));
    await open();
    await close(find.text('Appeler quand même'));
    await open();
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    tester.takeException();
    expect(choices, [
      NightCallChoice.message,
      NightCallChoice.call,
      NightCallChoice.dismiss,
    ]);
    expect(find.text('Il est tard chez Aiko'), findsNothing);
  });
}
