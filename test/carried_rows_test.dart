import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/services/chat_list_cache.dart';
import 'package:livekit_translate/services/profile_api.dart';

RemoteProfile _p(String id, [String name = '']) =>
    RemoteProfile(
      id: id,
      displayName: name,
      handle: id,
      language: 'fr',
      avatarColor: '',
      avatarUrl: '',
    );

void main() {
  final a = _p('a', 'Ana');
  final b = _p('b', 'Bea');

  test('un compte supprimé (absent de la réponse) disparaît', () {
    final kept = rowsToCarryOver([a, b], [_p('a', 'Ana')]);
    expect(kept.map((p) => p.id), ['a']);
  });

  test('tous supprimés : plus rien n\'est gardé', () {
    expect(rowsToCarryOver([a, b], const []), isEmpty);
  });

  test('lecture échouée : on garde tout, comme avant', () {
    expect(rowsToCarryOver([a, b], null).map((p) => p.id), ['a', 'b']);
  });

  test('le profil frais remplace l\'ancien', () {
    final kept = rowsToCarryOver([a], [_p('a', 'Ana Maria')]);
    expect(kept.single.displayName, 'Ana Maria');
  });
}
