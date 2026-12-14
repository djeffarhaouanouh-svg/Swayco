import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/widgets/swayco_animations.dart';

/// Les photos ne doivent pas surgir d'un coup : une grande photo arrive avec
/// [popInFrameBuilder] (fondu + zoom), une vignette avec [fadeInFrameBuilder]
/// (fondu seul). Ces tests vérifient que l'opacité part bien de 0 et monte,
/// au lieu de sauter directement à 1 — le piège de TweenAnimationBuilder.

double _opacityOf(WidgetTester tester) {
  final o = tester.widgetList<Opacity>(find.byType(Opacity)).toList();
  expect(o, isNotEmpty, reason: 'aucun Opacity dans l\'arbre');
  return o.first.opacity;
}

double _animatedOpacityTargetOf(WidgetTester tester) {
  final o = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
  return o.opacity;
}

Widget _host(Widget child) =>
    MaterialApp(home: Scaffold(body: Center(child: child)));

void main() {
  testWidgets('fadeInFrameBuilder : rend l\'enfant tel quel si déjà en cache',
      (tester) async {
    const leaf = SizedBox(width: 10, height: 10);
    await tester.pumpWidget(_host(
      Builder(builder: (c) => fadeInFrameBuilder(c, leaf, 1, true)),
    ));
    expect(find.byType(AnimatedOpacity), findsNothing);
    expect(find.byWidget(leaf), findsOneWidget);
  });

  testWidgets('fadeInFrameBuilder : opacité 0 tant que la frame est nulle',
      (tester) async {
    const leaf = SizedBox(width: 10, height: 10);
    await tester.pumpWidget(_host(
      Builder(builder: (c) => fadeInFrameBuilder(c, leaf, null, false)),
    ));
    expect(_animatedOpacityTargetOf(tester), 0);
  });

  testWidgets('fadeInFrameBuilder : la frame arrivée, l\'opacité vise 1',
      (tester) async {
    const leaf = SizedBox(width: 10, height: 10);
    int? frame;
    late StateSetter setFrame;
    await tester.pumpWidget(_host(
      StatefulBuilder(builder: (c, set) {
        setFrame = set;
        return fadeInFrameBuilder(c, leaf, frame, false);
      }),
    ));
    expect(_animatedOpacityTargetOf(tester), 0);
    setFrame(() => frame = 1);
    await tester.pump();
    expect(_animatedOpacityTargetOf(tester), 1);
    await tester.pumpAndSettle();
  });

  testWidgets('popInFrameBuilder : rend l\'enfant tel quel si déjà en cache',
      (tester) async {
    const leaf = SizedBox(width: 10, height: 10);
    await tester.pumpWidget(_host(
      Builder(builder: (c) => popInFrameBuilder(c, leaf, 1, true)),
    ));
    expect(find.byType(Opacity), findsNothing);
    expect(find.byWidget(leaf), findsOneWidget);
  });

  testWidgets(
      'popInFrameBuilder : monté avant la frame, le fondu se joue vraiment',
      (tester) async {
    const leaf = SizedBox(width: 10, height: 10);
    int? frame;
    late StateSetter setFrame;
    await tester.pumpWidget(_host(
      StatefulBuilder(builder: (c, set) {
        setFrame = set;
        return popInFrameBuilder(c, leaf, frame, false);
      }),
    ));
    expect(_opacityOf(tester), 0, reason: 'invisible tant que frame est null');

    setFrame(() => frame = 1);
    await tester.pump();
    expect(_opacityOf(tester), 0, reason: 'le fondu part de 0');

    await tester.pump(const Duration(milliseconds: 160));
    final mid = _opacityOf(tester);
    expect(mid, greaterThan(0.0), reason: 'il a commencé à monter');
    expect(mid, lessThan(1.0), reason: 'il n\'a pas sauté à 1');

    await tester.pumpAndSettle();
    expect(_opacityOf(tester), 1, reason: 'il finit opaque');
  });
}
