import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/screens/discover_screen.dart';
import 'package:livekit_translate/services/app_settings.dart';

/// La bulle ⚡ « en ligne » de la rangée des pays de Discover.
void main() {
  Future<void> pump(WidgetTester tester,
      {int? count, bool on = false, VoidCallback? onOnline}) async {
    tester.view.physicalSize = const Size(390, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: buildCountryRowForTest(
          selected: const {},
          onCountry: (_) {},
          onlineCount: count,
          onlineOn: on,
          onOnline: onOnline ?? () {},
        ),
      ),
    ));
    await tester.pump();
  }

  setUp(() => AppSettings.hideOnlineLocal.value = false);

  testWidgets('la bulle éclair est là, en premier', (tester) async {
    await pump(tester, count: 12);
    expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
    // Le nombre en ligne, dans la capsule verte.
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('sans nombre (ou à zéro) : la bulle reste, pas de capsule',
      (tester) async {
    await pump(tester);
    expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
    await pump(tester, count: 0);
    expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
    expect(find.text('0'), findsNothing);
  });

  testWidgets('toucher la bulle allume le filtre', (tester) async {
    var taps = 0;
    await pump(tester, count: 3, onOnline: () => taps++);
    await tester.tap(find.byIcon(Icons.bolt_rounded));
    expect(taps, 1);
  });

  testWidgets('allumée : la croix pour l\'éteindre', (tester) async {
    var taps = 0;
    await pump(tester, count: 3, on: true, onOnline: () => taps++);
    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(taps, 1);
  });

  testWidgets('même en masquant son statut : la bulle reste', (tester) async {
    AppSettings.hideOnlineLocal.value = true;
    await pump(tester, count: 12);
    expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
  });
}
