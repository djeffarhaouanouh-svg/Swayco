import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/services/call_text_log.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le texte des appels n'est gardé qu'une fois la personne prévenue.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppStrings.currentBcp47.value = 'fr';
  });

  test('pas prévenue : rien ; prévenue : gardé ; coupé : jamais', () async {
    await CallTextLog.load();
    await CallTextLog.setEnabled(true);
    expect(CallTextLog.flag, isNull);
    await CallTextLog.markSeen();
    expect(CallTextLog.flag, isTrue);
    await CallTextLog.setEnabled(false);
    expect(CallTextLog.flag, isFalse);
    // Relu au prochain appel.
    await CallTextLog.load();
    expect(CallTextLog.flag, isFalse);
    expect(CallTextLog.noticeSeen, isTrue);
  });

  testWidgets('la ligne s\'affiche une seule fois', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        }),
      ),
    ));
    final line = find.text(AppStrings.t('call_text_notice'));

    final first = CallTextLog.showNoticeIfNeeded(ctx);
    await tester.pumpAndSettle();
    expect(line, findsOneWidget);
    expect(CallTextLog.flag, isNull, reason: 'rien avant d\'avoir lu');
    await tester.tap(find.text(AppStrings.t('tip_got_it')));
    await tester.pumpAndSettle();
    await first;
    expect(CallTextLog.flag, isTrue);

    await CallTextLog.showNoticeIfNeeded(ctx);
    await tester.pumpAndSettle();
    expect(line, findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  test('traduit dans toutes les langues', () {
    for (final k in ['call_text_notice', 'settings_call_text_log']) {
      AppStrings.currentBcp47.value = 'en';
      final en = AppStrings.t(k);
      expect(en, isNot(k));
      for (final lang in [
        'fr', 'es', 'de', 'it', 'pt', 'nl', 'ar', 'ru', 'zh', 'ja', 'ko', //
      ]) {
        AppStrings.currentBcp47.value = lang;
        expect(AppStrings.t(k), isNot(en), reason: '$lang $k');
      }
    }
  });
}
