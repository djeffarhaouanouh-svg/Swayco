import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/app_navigator.dart';
import 'package:livekit_translate/services/chat_unread.dart';
import 'package:livekit_translate/services/message_banner.dart';
import 'package:livekit_translate/widgets/glass_nav_bar.dart';
import 'package:livekit_translate/widgets/message_stamp.dart';

/// Le tampon du pays et la bannière d'un nouveau message.
void main() {
  Map<String, dynamic> msg(String id, String conv, String at) =>
      {'id': id, 'conversation_id': conv, 'created_at': at};

  final since = DateTime.parse('2026-12-08T10:00:00Z');

  test('deux messages reçus : seul le dernier est annoncé', () {
    final got = ChatUnread.latestToAnnounce(
      [
        msg('2', 'dm-b', '2026-12-08T12:00:00Z'),
        msg('1', 'dm-a', '2026-12-08T11:00:00Z'),
      ],
      since: since,
      seenAt: (_) => null,
    );
    expect(got?['id'], '2');
  });

  test('déjà annoncé : rien, pas même un plus ancien', () {
    final got = ChatUnread.latestToAnnounce(
      [msg('1', 'dm-a', '2026-12-08T09:00:00Z')],
      since: since,
      seenAt: (_) => null,
    );
    expect(got, isNull);
  });

  test('quelqu\'un à qui j\'ai déjà écrit n\'a pas de tampon', () {
    final rows = [
      msg('2', 'dm-b', '2026-12-08T12:00:00Z'),
      msg('1', 'dm-a', '2026-12-08T11:00:00Z'),
    ];
    Map<String, dynamic>? pick(Set<String> spokenTo) =>
        ChatUnread.latestToAnnounce(
          rows,
          since: since,
          seenAt: (_) => null,
          spokenTo: spokenTo,
        );
    // La nouvelle personne passe, même si un habitué a écrit après elle.
    expect(pick({'dm-b'})?['id'], '1');
    expect(pick({'dm-a', 'dm-b'}), isNull);
  });

  test('un fil déjà lu est ignoré', () {
    final got = ChatUnread.latestToAnnounce(
      [
        msg('2', 'dm-b', '2026-12-08T12:00:00Z'),
        msg('1', 'dm-a', '2026-12-08T11:00:00Z'),
      ],
      since: since,
      seenAt: (c) =>
          c == 'dm-b' ? DateTime.parse('2026-12-08T13:00:00Z') : null,
    );
    expect(got?['id'], '1');
  });

  test('l\'article français du pays', () {
    expect(frenchFromCountry('Brésil'), 'du Brésil');
    expect(frenchFromCountry('France'), 'de France');
    expect(frenchFromCountry('Italie'), "d'Italie");
    expect(frenchFromCountry('États-Unis'), 'des États-Unis');
    expect(frenchFromCountry('Mexique'), 'du Mexique');
    expect(frenchFromCountry('Japon'), 'du Japon');
  });

  testWidgets('pastille Messages : le total, même pour un seul', (tester) async {
    Future<void> pump(int unread) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 335,
                child: GlassNavBar(
                  selected: 1,
                  unreadChat: unread,
                  unreadRequests: 0,
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        ));
    await pump(1);
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
    await pump(120);
    await tester.pumpAndSettle();
    expect(find.text('99+'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('une page qui s\'ouvre ne fait pas repartir l\'animation',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: rootNavigatorKey,
      home: const Scaffold(),
    ));
    MessageBanner.offer(const MessageBannerIntent(
      conversationId: 'dm-a',
      peerId: '',
      senderName: 'Claire',
      preview: 'x',
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final before = tester.state(find.byType(MessageBannerView));
    rootNavigatorKey.currentState!.push<void>(
      MaterialPageRoute<void>(builder: (_) => const Scaffold()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.state(find.byType(MessageBannerView)), same(before));
    // Elle part à l'heure prévue.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(MessageBannerView), findsNothing);
  });

  testWidgets('bannière : le nom, jamais le message ; part après 3 s',
      (tester) async {
    var tapped = 0;
    var gone = 0;
    await tester.pumpWidget(MaterialApp(
      home: Stack(
        children: [
          MessageBannerView(
            intent: const MessageBannerIntent(
              conversationId: 'dm-a',
              peerId: 'a',
              senderName: 'Claire',
              preview: "t'a envoyé un message",
            ),
            onTap: () => tapped++,
            onDismiss: () => gone++,
          ),
        ],
      ),
    ));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Claire'), findsOneWidget);
    await tester.tap(find.text('Claire'));
    expect(tapped, 1);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(gone, 1);
  });
}
