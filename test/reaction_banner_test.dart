import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/chat_unread.dart';

void main() {
  final now = DateTime.utc(2026, 12, 13, 11);

  test('a reaction just made gets its banner', () {
    expect(
      ChatUnread.isRecentReaction(
          now.subtract(const Duration(seconds: 20)), now),
      isTrue,
    );
  });

  test('an old reaction coming back from the stream stays silent', () {
    expect(
      ChatUnread.isRecentReaction(now.subtract(const Duration(days: 6)), now),
      isFalse,
    );
  });
}
