import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/app_settings.dart';
import 'package:livekit_translate/services/app_strings.dart';
import 'package:livekit_translate/services/profile_api.dart';
import 'package:livekit_translate/services/profile_text_i18n.dart';
import 'package:livekit_translate/widgets/discover_feed.dart';
import 'package:livekit_translate/widgets/discover_voice_mini.dart';

/// La carte Discover : la bio sur la photo et la pastille Boost.
void main() {
  RemoteProfile person({
    String bio = '',
    DateTime? boostedUntil,
    String voice = '',
    DateTime? lastSeen,
    bool hideOnline = false,
    DateTime? createdAt,
  }) =>
      RemoteProfile(
        id: 'p0',
        handle: 'p0',
        displayName: 'Nom0',
        language: 'fr',
        avatarColor: '#161D30',
        avatarUrl: '',
        country: 'France',
        bio: bio,
        boostedUntil: boostedUntil,
        voiceIntroUrl: voice,
        voiceIntroDurationMs: voice.isEmpty ? 0 : 8000,
        lastSeen: lastSeen,
        hideOnlineStatus: hideOnline,
        createdAt: createdAt,
      );

  final opened = <String>[];
  setUp(opened.clear);

  Future<void> pump(WidgetTester tester, RemoteProfile p,
      {List<String> photos = const ['https://x.test/a.jpg'],
      bool onlineOnly = false}) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DiscoverFeed(
          controller: ScrollController(),
          entries: [(profile: p, photos: photos)],
          likedIds: const {},
          onToggleLike: (_) {},
          onOpenProfile: (p) => opened.add(p.id),
          canWrite: (_) async => true,
          onSend: (_, _) async => true,
          onComposing: (_) {},
          onScrollMoved: (_, _) {},
          nextAdGap: () => 100,
          footer: const SizedBox(height: 100),
          bottomSpace: 100,
          onlineOnly: onlineOnly,
          maxCardHeight: 389,
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('carrousel : toucher le prénom ou le pays ouvre le profil',
      (tester) async {
    await pump(tester, person(),
        photos: ['https://x.test/a.jpg', 'https://x.test/b.jpg']);
    await tester.tap(find.text('Nom0'), warnIfMissed: false);
    await tester.tap(find.text('France'), warnIfMissed: false);
    expect(opened, ['p0', 'p0']);
  });

  testWidgets('bio sur deux lignes au plus, sous le pays', (tester) async {
    final bio = 'Passionné de foot et de cuisine. ' * 8;
    await pump(tester, person(bio: bio));
    final text = tester.widget<Text>(find.text(bio.trim()));
    expect(text.maxLines, 2);
    expect(tester.getRect(find.text(bio.trim())).top,
        greaterThan(tester.getRect(find.text('France')).bottom));
    expect(find.text('Boost'), findsNothing);
  });

  testWidgets('bio traduite directement, « voir l\'original » sans ouvrir le profil',
      (tester) async {
    final lang = AppStrings.currentBcp47.value;
    AppStrings.currentBcp47.value = 'en';
    addTearDown(() => AppStrings.currentBcp47.value = lang);
    debugSeedProfileText(
        text: 'Salut à tous', profileId: 'p0', field: 'bio',
        translated: 'Hi all');
    await pump(tester, person(bio: 'Salut à tous'));
    expect(find.textContaining('Hi all'), findsOneWidget);
    expect(find.textContaining('Salut à tous'), findsNothing);
    // Le lien : sur la même ligne, quelques pixels après le dernier mot.
    final phrase = tester.getRect(find.textContaining('Hi all'));
    final link = tester.getRect(find.text('see original'));
    expect(link.center.dy, closeTo(phrase.center.dy, 6));
    expect(link.right, closeTo(phrase.right, 1));

    await tester.tap(find.text('see original'));
    await tester.pump();
    expect(find.textContaining('Salut à tous'), findsOneWidget);

    await tester.tap(find.text('see translation'));
    await tester.pump();
    expect(find.textContaining('Hi all'), findsOneWidget);
    expect(opened, isEmpty);
    // Toucher la phrase ouvre toujours le profil.
    await tester.tapAt(
        tester.getRect(find.textContaining('Hi all')).centerLeft +
            const Offset(20, 0));
    await tester.pump();
    expect(opened, ['p0']);
  });

  testWidgets('bio longue traduite : coupée, le lien reste visible',
      (tester) async {
    final lang = AppStrings.currentBcp47.value;
    AppStrings.currentBcp47.value = 'en';
    addTearDown(() => AppStrings.currentBcp47.value = lang);
    debugSeedProfileText(
        text: 'Bonjour', profileId: 'p0', field: 'bio',
        translated: 'I love football and cooking. ' * 8);
    await pump(tester, person(bio: 'Bonjour'));
    expect(find.textContaining('…'), findsOneWidget);
    final phrase = tester.getRect(find.textContaining('…'));
    final link = tester.getRect(find.text('see original'));
    expect(link.bottom, closeTo(phrase.bottom, 6));
    expect(link.right, lessThanOrEqualTo(phrase.right + 1));
  });

  testWidgets('une seule photo : toucher un bord ouvre le profil',
      (tester) async {
    await pump(tester, person());
    await tester.tapAt(const Offset(40, 150));
    await tester.tapAt(const Offset(335, 150));
    await tester.pump();
    expect(opened, ['p0', 'p0']);
  });

  testWidgets('bio OU audio, jamais les deux : l\'audio prend la place de la bio',
      (tester) async {
    await pump(tester, person(voice: 'https://x.test/v.m4a'));
    final before = tester.getRect(find.byType(DiscoverVoiceMini));
    await pump(tester, person(voice: 'https://x.test/v.m4a', bio: 'Salut'));
    // Le lecteur ne bouge pas, et la bio n'est pas affichée.
    expect(tester.getRect(find.byType(DiscoverVoiceMini)), before);
    expect(find.text('Salut'), findsNothing);
  });

  testWidgets('sans audio, la bio s\'affiche', (tester) async {
    await pump(tester, person(bio: 'Salut'));
    expect(find.text('Salut'), findsOneWidget);
  });

  testWidgets('en ligne : la pastille « En ligne » s\'affiche', (tester) async {
    await pump(tester, person(lastSeen: DateTime.now()));
    expect(find.text(AppStrings.t('online_now')), findsOneWidget);
  });

  testWidgets('hors ligne : pas de pastille « En ligne »', (tester) async {
    await pump(
      tester,
      person(lastSeen: DateTime.now().subtract(const Duration(hours: 2))),
    );
    expect(find.text(AppStrings.t('online_now')), findsNothing);
  });

  testWidgets('statut masqué : jamais « En ligne »', (tester) async {
    await pump(tester, person(lastSeen: DateTime.now(), hideOnline: true));
    expect(find.text(AppStrings.t('online_now')), findsNothing);
  });

  testWidgets('en ligne ET nouveau : seule « En ligne » s\'affiche',
      (tester) async {
    await pump(
      tester,
      person(lastSeen: DateTime.now(), createdAt: DateTime.now()),
    );
    expect(find.text(AppStrings.t('online_now')), findsOneWidget);
    expect(find.text(AppStrings.t('feed_new_badge')), findsNothing);
  });

  testWidgets('écrire : la bio reste et monte au-dessus du champ', (tester) async {
    await pump(tester, person(bio: 'Salut'));
    expect(find.text('Salut'), findsOneWidget);

    await tester.tap(find.text('Message'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // En route : elle est là, sur la carte d'écriture (et sur celle du fil,
    // cachée dessous), sans avoir disparu.
    expect(find.text('Salut'), findsNWidgets(2));

    await tester.pumpAndSettle();
    // Arrivée en écriture : toujours visible, posée AU-DESSUS du champ.
    expect(find.text('Salut'), findsNWidgets(2));
    final bio = tester.getRect(find.text('Salut').last);
    final field = tester.getRect(find.byType(TextField));
    expect(bio.bottom, lessThan(field.top));
  });

  testWidgets('fil « en ligne » : la pastille s\'affiche même si MON statut est masqué',
      (tester) async {
    AppSettings.hideOnlineLocal.value = true;
    addTearDown(() => AppSettings.hideOnlineLocal.value = false);
    await pump(tester, person(lastSeen: DateTime.now()), onlineOnly: true);
    expect(find.text(AppStrings.t('online_now')), findsOneWidget);
  });

  testWidgets('fil normal, statut masqué : toujours pas de pastille',
      (tester) async {
    AppSettings.hideOnlineLocal.value = true;
    addTearDown(() => AppSettings.hideOnlineLocal.value = false);
    await pump(tester, person(lastSeen: DateTime.now()));
    expect(find.text(AppStrings.t('online_now')), findsNothing);
  });

  testWidgets('fil « en ligne » : celui qui masque SON statut n\'a pas de pastille',
      (tester) async {
    await pump(tester, person(lastSeen: DateTime.now(), hideOnline: true),
        onlineOnly: true);
    expect(find.text(AppStrings.t('online_now')), findsNothing);
  });

  testWidgets('la pastille « En ligne » clignote', (tester) async {
    await pump(tester, person(lastSeen: DateTime.now()));
    await tester.pump(const Duration(milliseconds: 350));
    // Le point respire en boucle : une animation tourne.
    expect(tester.hasRunningAnimations, isTrue);
    // Et elle ne s'arrête pas (on avance d'un cycle entier, elle tourne encore).
    await tester.pump(const Duration(milliseconds: 1400));
    expect(tester.hasRunningAnimations, isTrue);
  });

  testWidgets('« réduire les animations » : la pastille ne clignote pas',
      (tester) async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(binding.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester, person(lastSeen: DateTime.now()));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text(AppStrings.t('online_now')), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
