import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/widgets/pressable.dart';

void main() {
  testWidgets('rester appuyé sur un Pressable simple ne lève rien', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: Pressable(
          haptic: false,
          onTap: () {},
          child: const SizedBox(width: 44, height: 44),
        ),
      ),
    ));
    final g = await tester.startGesture(tester.getCenter(find.byType(Pressable)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    final scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    expect(scale, lessThan(1.0));
    await g.up();
    await tester.pumpAndSettle();
  });
}
