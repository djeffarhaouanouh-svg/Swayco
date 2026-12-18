import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/debug_overlay.dart';
import 'package:livekit_translate/swayco/asr/apple_stt_channel.dart';
import 'package:livekit_translate/swayco/asr/asr_service.dart';

/// iPhone sans autorisation de reconnaissance vocale : on ne télécharge pas les
/// 244 Mo du modèle de secours, qu'aucun appel ne pourrait utiliser.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('swayco/apple_stt');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final asked = <String>[];

  void answerAuth(int raw) =>
      messenger.setMockMethodCallHandler(channel, (call) async {
        asked.add(call.method);
        return call.method == 'authStatus' || call.method == 'requestAuth'
            ? raw
            : null;
      });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    DebugOverlay.lines.value = const [];
    asked.clear();
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('les numéros d\'iOS : 1 = refusé, 2 = bloqué, 3 = autorisé', () async {
    const expected = {
      0: AppleSttAuth.notDetermined,
      1: AppleSttAuth.denied,
      2: AppleSttAuth.restricted,
      3: AppleSttAuth.authorized,
    };
    for (final e in expected.entries) {
      answerAuth(e.key);
      expect(await AppleSttChannel.instance.authStatus(), e.value);
    }
  });

  // 0 : pas encore demandée (fin d'inscription). iOS ne pose la question
  // qu'une fois : c'est l'écran d'appel qui la pose, après l'explication.
  for (final raw in [0, 1, 2]) {
    test('autorisation $raw : ni demande à l\'écran, ni modèle', () async {
      answerAuth(raw);
      await AsrService.instance.ensureLanguageInstalled('fr');
      final log = DebugOverlay.lines.value.join('\n');
      expect(asked, isNot(contains('requestAuth')));
      expect(log, contains('no model download'));
      expect(log, isNot(contains('stt load lang')));
      expect(AsrService.instance.isReady, isFalse);
    });
  }
}
