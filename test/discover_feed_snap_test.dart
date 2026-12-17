import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/services/profile_api.dart';
import 'package:livekit_translate/widgets/discover_feed.dart';

RemoteProfile _person(int i) => RemoteProfile(
      id: 'p$i',
      handle: 'p$i',
      displayName: 'Nom$i',
      language: 'fr-FR',
      avatarColor: '',
      avatarUrl: '',
    );

void main() {
  const view = Size(390, 700);
  const bottom = 124.0;

  // L'éventail flotte sans fin : les animations sont réduites pendant les tests.
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
  });
  tearDown(binding.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final sent = <String>[];
  final composing = <bool>[];
  setUp(() {
    sent.clear();
    composing.clear();
  });

  Future<(ScrollController, List<String>, List<String>)> pump(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = view;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = ScrollController();
    final opened = <String>[];
    final liked = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DiscoverFeed(
          controller: controller,
          entries: [
            for (var i = 0; i < 5; i++)
              (
                profile: _person(i),
                photos: ['https://x.test/$i-a.jpg', 'https://x.test/$i-b.jpg'],
              ),
          ],
          likedIds: const {},
          onToggleLike: (p) => liked.add(p.id),
          onOpenProfile: (p) => opened.add(p.id),
          canWrite: (_) async => true,
          onSend: (p, text) async {
            sent.add('${p.id}:$text');
            return true;
          },
          onComposing: composing.add,
          onScrollMoved: (_, _) {},
          nextAdGap: () => 100,
          footer: const SizedBox(height: 300),
          bottomSpace: bottom + 24,
          maxCardHeight: 430,
        ),
      ),
    ));
    await tester.pump();
    return (controller, opened, liked);
  }

  /// La carte [i] est entière, au milieu, et au-dessus de la barre du bas.
  void expectShown(WidgetTester tester, int i) {
    final box = tester.getRect(find
        .ancestor(
          of: find.text('Nom$i'),
          matching: find.byType(ClipRRect),
        )
        .first);
    expect(box.top, greaterThanOrEqualTo(0));
    expect(box.bottom, lessThanOrEqualTo(view.height - bottom));
  }

  testWidgets('un petit geste vers le bas mène à la carte suivante',
      (tester) async {
    final (c, _, _) = await pump(tester);
    expect(c.offset, 0);
    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -80), 600);
    await tester.pumpAndSettle();
    final second = c.offset;
    expect(second, greaterThan(200));
    expectShown(tester, 1);

    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -80), 600);
    await tester.pumpAndSettle();
    // Une carte de plus, pas davantage (430 de haut + 27 de boutons qui
    // dépassent + 40 d'espace, agrandi pour que le haut de la carte
    // suivante ne depasse plus au-dessus de la barre du bas).
    expect(c.offset - second, closeTo(497, 1));
    expectShown(tester, 2);
  });

  testWidgets('un élan très rapide n’avance que d’une carte', (tester) async {
    final (c, _, _) = await pump(tester);
    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -120), 6000);
    await tester.pumpAndSettle();
    expectShown(tester, 1);
    expect(c.offset, lessThan(600));
  });

  testWidgets('un glissé lent revient ou avance selon la distance',
      (tester) async {
    final (c, _, _) = await pump(tester);
    await tester.timedDrag(find.byType(CustomScrollView),
        const Offset(0, -45), const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(c.offset, 0);
    await tester.timedDrag(find.byType(CustomScrollView),
        const Offset(0, -150), const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expectShown(tester, 1);
  });

  testWidgets('vers le haut, on revient à la première carte', (tester) async {
    final (c, _, _) = await pump(tester);
    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -80), 600);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(CustomScrollView), const Offset(0, 80), 600);
    await tester.pumpAndSettle();
    expect(c.offset, 0);
  });

  testWidgets('un cran de molette = une carte', (tester) async {
    final (c, _, _) = await pump(tester);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    mouse.hover(tester.getCenter(find.text('Nom0')));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    // La suite d'une rafale est ignorée.
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    await tester.pumpAndSettle();
    expectShown(tester, 1);
    expect(c.offset, lessThan(600));
  });

  testWidgets('sous la dernière carte, le défilement est libre',
      (tester) async {
    final (c, _, _) = await pump(tester);
    for (var i = 0; i < 6; i++) {
      await tester.fling(
          find.byType(CustomScrollView), const Offset(0, -120), 900);
      await tester.pumpAndSettle();
    }
    expect(c.offset, closeTo(c.position.maxScrollExtent, 1));
  });

  testWidgets('revenir en haut par le code n’est pas annulé', (tester) async {
    final (c, _, _) = await pump(tester);
    for (var i = 0; i < 3; i++) {
      await tester.fling(
          find.byType(CustomScrollView), const Offset(0, -80), 600);
      await tester.pumpAndSettle();
    }
    c.animateTo(0,
        duration: const Duration(milliseconds: 300), curve: Curves.linear);
    await tester.pumpAndSettle();
    expect(c.offset, 0);
  });

  testWidgets('toucher la photo ouvre le profil, cœur et ami aiment',
      (tester) async {
    final (_, opened, liked) = await pump(tester);
    await tester.tapAt(const Offset(195, 200));
    await tester.pump();
    expect(opened, ['p0']);
    await tester.tap(find.byIcon(Icons.favorite_border_rounded).first);
    await tester.pump();
    expect(liked, ['p0']);
    await tester.tap(find.byIcon(Icons.person_add_rounded).first);
    await tester.pump();
    expect(liked, ['p0', 'p0']);
    expect(opened, ['p0']);
  });

  testWidgets('la rangée de pays qui se range ne fait pas osciller le fil',
      (tester) async {
    tester.view.physicalSize = view;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = ScrollController();
    var collapsed = false;
    var toggles = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) {
            // La même règle que l'écran Discover.
            void moved(ScrollMetrics m, double delta) {
              if (m.pixels > m.maxScrollExtent) return;
              bool? next;
              if (m.pixels > 40 && delta > 2 && m.maxScrollExtent > 200) {
                next = true;
              } else if (m.pixels < 20 || delta < -8) {
                next = false;
              }
              if (next != null && next != collapsed) {
                toggles++;
                setState(() => collapsed = next!);
              }
            }

            return Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 400),
                  top: collapsed ? 50 : 140,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: DiscoverFeed(
                    controller: controller,
                    entries: [
                      for (var i = 0; i < 5; i++)
                        (profile: _person(i), photos: ['https://x.test/$i.jpg']),
                    ],
                    likedIds: const {},
                    onToggleLike: (_) {},
                    onOpenProfile: (_) {},
                    canWrite: (_) async => true,
                    onSend: (_, _) async => true,
                    onComposing: (_) {},
                    onScrollMoved: moved,
                    nextAdGap: () => 100,
                    footer: const SizedBox(height: 300),
                    bottomSpace: bottom + 24,
                    maxCardHeight: 420,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ));
    for (var i = 1; i <= 3; i++) {
      await tester.fling(
          find.byType(CustomScrollView), const Offset(0, -80), 600);
      await tester.pumpAndSettle();
      final card = tester.getRect(find
          .ancestor(
              of: find.text('Nom$i'), matching: find.byType(ClipRRect))
          .first);
      // Petit écran : posée juste au-dessus de la barre du bas, une fois la
      // liste agrandie (haut à 50), et non à l'ancienne place.
      // (la photo est 7 px à l'intérieur du cadre).
      expect(card.bottom, closeTo(view.height - bottom - 4 - 27 - 4, 2));
      expect(card.top, greaterThan(50));
    }
    expect(toggles, 1);
    await tester.fling(find.byType(CustomScrollView), const Offset(0, 80), 600);
    await tester.pumpAndSettle();
    expect(
      find.text('Nom2'),
      findsOneWidget,
    );
    expect(toggles, 2);
    final back = tester.getRect(find
        .ancestor(of: find.text('Nom2'), matching: find.byType(ClipRRect))
        .first);
    expect(back.top, greaterThanOrEqualTo(140));
    // (la place des boutons qui dépassent comprise)
    expect(back.bottom, lessThanOrEqualTo(view.height - bottom + 1));
  });

  testWidgets('la carte garde sa taille, les boutons chevauchent son bas',
      (tester) async {
    await pump(tester);
    final photo = tester.getRect(find
        .ancestor(of: find.text('Nom0'), matching: find.byType(ClipRRect))
        .first);
    final message = tester.getRect(find
        .ancestor(
            of: find.byIcon(Icons.chat_bubble_rounded).first,
            matching: find.byType(Container))
        .first);
    // Le bas de la carte : 4 px sous la photo (3 de contour, 1 de trait) ; le
    // bouton est à cheval dessus.
    expect(message.center.dy, closeTo(photo.bottom + 4, 1));
    expect(message.height, 54);
    expect(tester.getRect(find.text('Nom0')).bottom, lessThan(message.top));
  });

  testWidgets('écrire : la carte rétrécit, le brouillon reste, l’envoi part',
      (tester) async {
    final (c, opened, _) = await pump(tester);
    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -80), 600);
    await tester.pumpAndSettle();
    final offset = c.offset;
    Rect photo() => tester.getRect(find
        .ancestor(of: find.text('Nom1'), matching: find.byType(ClipRRect))
        .last);
    final before = photo().height;
    // Le bouton de CETTE carte (celui de la précédente dépasse encore).
    final message = find.descendant(
        of: find.byKey(const ValueKey('card-p1')),
        matching: find.text('Message'));

    await tester.tap(message);
    await tester.pump();
    // Le champ a la main et le clavier est demandé, sans rien attendre.
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(composing, [true]);
    // Le clavier monte : la liste perd 290 px, la carte rétrécit.
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    await tester.pumpAndSettle();
    expect(photo().height, lessThan(before));
    // La carte passe DERRIÈRE le champ (le bas flou), mais le prénom reste
    // au-dessus des réponses rapides et du champ.
    final field = tester.getRect(find.byType(TextField));
    expect(photo().bottom, greaterThan(field.top));
    final name = find.text('Nom1').last;
    expect(tester.getRect(name).bottom, lessThan(field.top));
    // Les deux réponses rapides sont là tant que rien n'est écrit.
    expect(find.text(AppStrings.t('feed_quick_1')), findsOneWidget);
    expect(find.text(AppStrings.t('feed_quick_2')), findsOneWidget);

    await tester.enterText(find.byType(TextField),
        'Salut !\nUne deuxième ligne\nune troisième\nune quatrième\ncinq');
    await tester.pumpAndSettle();
    // Le champ grandit (4 lignes au plus), les réponses rapides s'effacent, et
    // le prénom reste au-dessus du champ.
    final grown = tester.getRect(find.byType(TextField));
    expect(grown.height, greaterThan(field.height + 20));
    expect(tester.getRect(find.text('Nom1').last).bottom, lessThan(grown.top));
    expect(find.text(AppStrings.t('feed_quick_1')), findsNothing);

    // Toucher la carte referme ; le brouillon revient.
    await tester.tapAt(photo().center);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(composing, [true, false]);
    expect(opened, isEmpty);
    expect(c.offset, closeTo(offset, 1));

    await tester.tap(message);
    await tester.pumpAndSettle();
    expect(find.textContaining('une quatrième'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Salut !');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect(sent, ['p1:Salut !']);
    expect(find.byType(TextField), findsNothing);
    expect(c.offset, closeTo(offset, 1));

    // Après l'envoi, le brouillon est vide.
    await tester.tap(message);
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text, '');
  });

  testWidgets('toucher un bord change de photo, le milieu ouvre le profil',
      (tester) async {
    final (_, opened, _) = await pump(tester);
    Finder dots(int i) => find.byKey(ValueKey('dots-p0-$i'));
    // Au début, le bord gauche ne fait rien.
    await tester.tapAt(const Offset(50, 200));
    await tester.pumpAndSettle();
    expect(dots(0), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tapAt(const Offset(340, 200));
    await tester.pumpAndSettle();
    expect(dots(1), findsOneWidget);
    // Au bout, le bord droit reste sur la photo.
    await tester.tapAt(const Offset(340, 200));
    await tester.pumpAndSettle();
    expect(dots(1), findsOneWidget);
    await tester.tapAt(const Offset(50, 200));
    await tester.pumpAndSettle();
    expect(dots(0), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tapAt(const Offset(195, 200));
    await tester.pump();
    expect(opened, ['p0']);
  });

  testWidgets('avec une seule photo, un bord ouvre aussi le profil',
      (tester) async {
    final opened = <String>[];
    tester.view.physicalSize = view;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DiscoverFeed(
          controller: ScrollController(),
          entries: [
            (profile: _person(0), photos: ['https://x.test/0.jpg']),
          ],
          likedIds: const {},
          onToggleLike: (_) {},
          onOpenProfile: (p) => opened.add(p.id),
          canWrite: (_) async => true,
          onSend: (_, _) async => true,
          onComposing: (_) {},
          onScrollMoved: (_, _) {},
          nextAdGap: () => 100,
          footer: const SizedBox(height: 300),
          bottomSpace: bottom + 24,
          maxCardHeight: 430,
        ),
      ),
    ));
    await tester.pump();
    await tester.tapAt(const Offset(50, 200));
    await tester.tapAt(const Offset(340, 200));
    await tester.pump();
    expect(opened, ['p0', 'p0']);
    await tester.tapAt(const Offset(195, 200));
    await tester.pump();
    expect(opened, ['p0', 'p0', 'p0']);
  });

  testWidgets('les photos défilent dans la carte', (tester) async {
    final (c, opened, _) = await pump(tester);
    expect(find.byKey(const ValueKey('dots-p0-0')), findsOneWidget);
    await tester.fling(find.byType(PageView).first, const Offset(-200, 0), 900);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dots-p0-1')), findsOneWidget);
    expect(c.offset, 0);
    expect(opened, isEmpty);
  });

  testWidgets('une réponse rapide part comme un message normal', (tester) async {
    await pump(tester);
    final message = find.descendant(
        of: find.byKey(const ValueKey('card-p0')),
        matching: find.text('Message'));
    await tester.tap(message);
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.t('feed_quick_1')));
    await tester.pumpAndSettle();
    expect(sent, ['p0:${AppStrings.t('feed_quick_1')}']);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('fermer : la carte se replie, elle ne disparaît pas d\'un coup',
      (tester) async {
    // Ici les animations sont ACTIVES (les autres tests les coupent).
    binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await pump(tester);
    final message = find.descendant(
        of: find.byKey(const ValueKey('card-p0')),
        matching: find.text('Message'));
    await tester.tap(message);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    Rect photo() => tester.getRect(find
        .ancestor(of: find.text('Nom0'), matching: find.byType(ClipRRect))
        .last);
    final open = photo();

    await tester.tapAt(photo().center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    // À mi-fermeture : l'écriture est encore là, et la carte est en chemin.
    expect(find.byType(TextField), findsOneWidget);
    final mid = photo();
    expect(mid.height, lessThan(open.height));
    expect(mid.left, greaterThan(open.left));

    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('écriture : le cœur et l\'ami voyagent à la fermeture',
      (tester) async {
    binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await pump(tester);
    final heart = find.byIcon(Icons.favorite_border_rounded);
    final friend = find.byIcon(Icons.person_add_rounded);
    // Le fil : la carte [0] est la première ; son cœur est le premier trouvé.
    final listHeart = tester.getCenter(heart.first);
    final listFriend = tester.getCenter(friend.first);

    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('card-p0')),
        matching: find.text('Message')));
    await tester.pumpAndSettle();
    // En écriture : empilés à droite (le dernier trouvé est celui de la carte
    // d'écriture, posée après la liste cachée).
    final writeHeart = tester.getCenter(heart.last);
    final writeFriend = tester.getCenter(friend.last);
    expect(writeHeart.dx, greaterThan(listHeart.dx));
    expect(writeFriend.dy, greaterThan(writeHeart.dy), reason: 'ami sous le cœur');

    // La fermeture : à mi-chemin, ils ne sont ni à l'un ni à l'autre.
    await tester.tapAt(const Offset(60, 60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final midHeart = tester.getCenter(heart.last);
    final midFriend = tester.getCenter(friend.last);
    expect(midHeart, isNot(writeHeart));
    expect(midHeart, isNot(listHeart));
    expect(midFriend, isNot(writeFriend));
    expect(midFriend, isNot(listFriend));
    // Et ils sont sur le chemin : entre les deux positions, à la verticale.
    expect(midHeart.dy,
        inInclusiveRange(<double>[listHeart.dy, writeHeart.dy].reduce((a, b) => a < b ? a : b),
            <double>[listHeart.dy, writeHeart.dy].reduce((a, b) => a > b ? a : b)));

    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('écriture : le cœur et l\'ami répondent, sans fermer le champ',
      (tester) async {
    // Sur le web et le bureau, un toucher hors du champ lui retire le focus.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final (_, _, liked) = await pump(tester);
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('card-p0')),
        matching: find.text('Message')));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.byIcon(Icons.favorite_border_rounded).last);
    await tester.pumpAndSettle();
    expect(liked, ['p0']);
    // Le champ est toujours là : l'écriture n'a pas été fermée.
    expect(find.byType(TextField), findsOneWidget);
    // À remettre AVANT la fin du test : le banc vérifie qu'aucune variable de
    // debug n'est restée posée.
    debugDefaultTargetPlatformOverride = null;
  });
}
