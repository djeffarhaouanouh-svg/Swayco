import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/swayco/wire_compat.dart';

/// La voix se tait quand les deux personnes parlent la même langue.
void main() {
  test('même langue : rien à dire', () {
    expect(spokenInListenedLanguage('fr', 'fr'), isTrue);
    expect(spokenInListenedLanguage('fr-FR', 'fr'), isTrue);
    expect(spokenInListenedLanguage('pt-BR', 'pt-PT'), isTrue);
  });

  test('langues différentes : la traduction se dit', () {
    expect(spokenInListenedLanguage('fr', 'en'), isFalse);
    expect(spokenInListenedLanguage('en', 'fr'), isFalse);
  });

  test('langue inconnue (ancienne version en face) : on lit comme avant', () {
    expect(spokenInListenedLanguage(null, 'fr'), isFalse);
    expect(spokenInListenedLanguage('', ''), isFalse);
  });
}
