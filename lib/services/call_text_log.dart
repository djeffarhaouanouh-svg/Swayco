import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../swayco/asr/apple_stt_channel.dart';
import 'app_strings.dart';
import 'device_id.dart';
import 'permission_priming.dart';

/// Le texte des phrases d'appel, gardé 7 jours par le serveur pour corriger la
/// traduction (décidé le 2026-12-19). Activé par défaut, mais **jamais avant
/// que la personne ait vu la ligne qui le dit** (`call_text_notice`), et
/// coupable dans Réglages > Confidentialité. Jamais la voix ni la vidéo.
///
/// Rangé par compte : deux comptes sur un téléphone, deux réponses.
abstract final class CallTextLog {
  static String _uid = '';
  static bool _seen = false;
  static bool _on = true;

  static String _seenKey(String uid) => 'call_text_notice_seen_$uid';
  static String _onKey(String uid) => 'call_text_log_on_$uid';

  static bool get noticeSeen => _seen;
  static bool get enabled => _on;

  /// Ce qui part avec chaque phrase : `true` = gardée, `false` = la personne a
  /// coupé, `null` = elle n'a pas encore été prévenue (rien n'est gardé).
  static bool? get flag => !_on ? false : (_seen ? true : null);

  /// À relire au début de chaque appel : le compte a pu changer.
  static Future<void> load() async {
    try {
      final uid = await DeviceId.getOrCreate();
      final p = await SharedPreferences.getInstance();
      _uid = uid;
      _seen = p.getBool(_seenKey(uid)) ?? false;
      _on = p.getBool(_onKey(uid)) ?? true;
    } catch (_) {
      // Illisible : on fait comme si elle n'avait pas été prévenue.
      _seen = false;
    }
  }

  static Future<void> markSeen() async {
    if (_uid.isEmpty) return;
    _seen = true;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_seenKey(_uid), true);
    } catch (_) {}
  }

  static Future<void> setEnabled(bool value) async {
    if (_uid.isEmpty) await load();
    _on = value;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_onKey(_uid), value);
  }

  /// La ligne, une seule fois par compte. Rien sur le web (la voix n'y passe
  /// pas par ce journal) ni quand iOS n'a pas encore autorisé la
  /// reconnaissance vocale : la page de l'appel la porte alors elle-même.
  static Future<void> showNoticeIfNeeded(BuildContext context) async {
    if (kIsWeb) return;
    await load();
    if (_seen || !_on) return;
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        await AppleSttChannel.instance.authStatus() !=
            AppleSttAuth.authorized) {
      return;
    }
    if (!context.mounted) return;
    final ok = await PermissionPriming.show(
      context,
      icon: Icons.record_voice_over_rounded,
      title: AppStrings.t('speech_prime_title'),
      body: AppStrings.t('call_text_notice'),
      confirmLabel: AppStrings.t('tip_got_it'),
      mustContinue: true,
    );
    if (ok) await markSeen();
  }
}
