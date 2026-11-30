import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/screens/paywall_screen.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/services/profile_api.dart';
import 'package:livekit_translate/services/revenue_cat.dart';
import 'package:livekit_translate/widgets/paywall_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RevenueCat.proActive.value = false;
  });

  Future<void> open(
    WidgetTester tester,
    Future<void> Function(BuildContext) show, {
    Size size = const Size(390, 844),
    String lang = 'fr',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppStrings.currentBcp47.value = lang;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => show(context),
          child: const Text('ouvrir'),
        ),
      ),
    ));
    await tester.tap(find.text('ouvrir'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  const viewers = [
    RemoteProfile(
      id: 'a',
      handle: 'a',
      displayName: 'Alice',
      language: 'fr',
      avatarColor: '',
      avatarUrl: '',
    ),
  ];

  final screens = <String, Future<void> Function(BuildContext)>{
    'simple': (c) => showPaywallSheet(c, source: 'test'),
    'aperçu': (c) => showProPreviewPaywall(c, source: 'test'),
    'vues': (c) => showViewsPaywall(c, viewers: viewers),
    'boost': (c) => showBoostPaywall(c, onPurchased: () async {}),
  };

  for (final entry in screens.entries) {
    for (final (size, lang) in const [
      (Size(390, 844), 'fr'),
      (Size(320, 568), 'de'),
      (Size(375, 667), 'ar'),
    ]) {
      testWidgets('${entry.key} $lang ${size.width.toInt()} : rien ne déborde',
          (tester) async {
        await open(tester, entry.value, size: size, lang: lang);
        expect(find.byType(PaywallFrame), findsOneWidget);
        expect(find.byType(PwButton), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byIcon(Icons.close_rounded));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(PaywallFrame), findsNothing);
      });
    }
  }

  testWidgets('déjà Pro : les écrans d’abonnement ne s’ouvrent pas',
      (tester) async {
    RevenueCat.proActive.value = true;
    await open(tester, (c) => showPaywallSheet(c, source: 'test'));
    expect(find.byType(PaywallFrame), findsNothing);
  });

  testWidgets('l’aperçu : la bascule change les lignes', (tester) async {
    await open(tester, (c) => showProPreviewPaywall(c, source: 'test'));
    expect(find.text(AppStrings.t('pwf_unlimited')), findsOneWidget);
    await tester.tap(find.text(AppStrings.t('pw_free')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(AppStrings.t('pwf_unlimited')), findsNothing);
    expect(find.text(AppStrings.t('pw_row_blurred')), findsOneWidget);
  });
}
