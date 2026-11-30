import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/message_reactions.dart';

MessageReaction _r(String conv, int minute, [String emoji = '😂']) =>
    MessageReaction(
      id: '$conv-$minute',
      messageId: '1',
      conversationId: conv,
      userId: 'elle',
      userName: 'Elle',
      messageAuthorId: 'moi',
      emoji: emoji,
      createdAt: DateTime(2026, 11, 30, 12, minute),
    );

void main() {
  test('une réaction par conversation, la plus récente', () {
    final out = latestReactionByConversation(
        [_r('a', 1), _r('a', 5, '❤️'), _r('b', 2), _r('c', 3, '')]);
    expect(out.keys, ['a', 'b']);
    expect(out['a']!.emoji, '❤️');
  });

  test('montrée seulement si plus récente que le dernier message', () {
    final r = _r('a', 10);
    DateTime at(int m) => DateTime(2026, 11, 30, 12, m);
    expect(reactionForRow(r, lastMessageAt: at(9)), r);
    expect(reactionForRow(r, lastMessageAt: at(11)), isNull);
    expect(reactionForRow(r, lastMessageAt: at(9), clearedAt: at(11)), isNull);
    expect(reactionForRow(r), r);
    expect(reactionForRow(null, lastMessageAt: at(9)), isNull);
  });
}
