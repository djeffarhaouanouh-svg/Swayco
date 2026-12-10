import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'analytics.dart';
import 'app_strings.dart';
import 'device_id.dart';
import 'notification_client.dart';
import 'permission_priming.dart';

/// Orchestrates the full notification opt-in from a contextual entry point
/// (the message-list banner). Three paths, driven by the current OS state:
///
///  - `enabled`      → nothing to do.
///  - `undetermined` → show the priming rationale, then the real OS prompt.
///  - `denied`       → the native prompt is spent; deep-link to Settings.
///
/// Returns true when notifications end up enabled.
abstract final class NotifEnableFlow {
  static const _afterLikeKey = 'notif_after_like_done';
  static const _afterMessageKey = 'notif_after_message_done';
  static const _incomingKey = 'notif_incoming_done';

  /// Une seule fenêtre à la fois, quel que soit le chemin qui la demande.
  static bool _showing = false;

  /// La première fois que quelqu'un lui écrit ou la demande en ami : on
  /// repropose, même à qui a dit « plus tard » (74 % le disaient, et on ne
  /// redemandait jamais). Ici pas de « plus tard » : un seul bouton, qui mène
  /// à la fenêtre du système.
  static Future<void> askOnFirstIncoming(BuildContext context) => _askOnce(
        context,
        moment: 'first_incoming',
        doneKey: _incomingKey,
        titleKey: 'notif_incoming_title',
        bodyKey: 'notif_incoming_body',
        confirmKey: 'notif_incoming_continue',
        mustContinue: true,
      );

  /// Juste après le PREMIER like : « Demande envoyée, on te prévient ? ». C'est
  /// le moment où l'autorisation a un sens (on attend une réponse), au lieu d'un
  /// écran froid à l'inscription. Les nouvelles inscrites qui n'avaient pas
  /// autorisé les notifications ne revenaient jamais : rien ne pouvait leur dire
  /// qu'on leur avait répondu.
  static Future<void> askAfterFirstLike(BuildContext context) => _askOnce(
        context,
        moment: 'first_like',
        doneKey: _afterLikeKey,
        titleKey: 'notif_like_title',
        bodyKey: 'notif_like_body',
      );

  /// Et une seconde chance après le PREMIER message envoyé (en tête-à-tête), pour
  /// qui a dit « plus tard » après son like.
  static Future<void> askAfterFirstMessage(BuildContext context) => _askOnce(
        context,
        moment: 'first_message',
        doneKey: _afterMessageKey,
        titleKey: 'notif_msg_title',
        bodyKey: 'notif_msg_body',
      );

  /// Une seule fois par installation et par moment, et seulement si le système
  /// n'a pas encore été interrogé (refusée une fois, la demande native est
  /// épuisée : on ne harcèle pas). Chaque issue est enregistrée
  /// (`notif_prompt` : granted / later / refused / blocked).
  static Future<void> _askOnce(
    BuildContext context, {
    required String moment,
    required String doneKey,
    required String titleKey,
    required String bodyKey,
    String confirmKey = 'notif_prime_enable',
    bool mustContinue = false,
  }) async {
    if (_showing) return;
    _showing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(doneKey) ?? false) return;
      final status = await NotificationClient.notifStatus();
      if (status == 'enabled') {
        await prefs.setBool(doneKey, true);
        return;
      }
      if (status != 'undetermined') {
        if (status == 'denied') {
          await prefs.setBool(doneKey, true);
          _track(moment, 'blocked');
        }
        return;
      }
      // Laisse l'animation du like / l'envoi se poser avant d'ouvrir une fenêtre.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (!context.mounted) return;
      await prefs.setBool(doneKey, true);
      // Ce `setBool` est un second point de suspension après le garde
      // ci-dessus : on revérifie juste avant d'utiliser le contexte, sinon la
      // fenêtre s'ouvre sur un écran déjà quitté.
      if (!context.mounted) return;
      final ok = await PermissionPriming.show(
        context,
        icon: Icons.notifications_active_rounded,
        title: AppStrings.t(titleKey),
        body: AppStrings.t(bodyKey),
        confirmLabel: AppStrings.t(confirmKey),
        mustContinue: mustContinue,
      );
      if (!ok) {
        _track(moment, 'later');
        return;
      }
      final uid = await DeviceId.getOrCreate();
      final enabled = await NotificationClient.register(uid);
      _track(moment, enabled ? 'granted' : 'refused');
    } catch (e) {
      debugPrint('NotifEnableFlow.$moment failed: $e');
    } finally {
      _showing = false;
    }
  }

  static void _track(String moment, String result) => Analytics.track(
        'notif_prompt',
        props: {'moment': moment, 'result': result},
      );

  /// [moment] : quand il est donné, l'issue de la demande est enregistrée.
  static Future<bool> run(BuildContext context, {String? moment}) async {
    if (_showing) return false;
    _showing = true;
    try {
      return await _run(context, moment);
    } finally {
      _showing = false;
    }
  }

  static Future<bool> _run(BuildContext context, String? moment) async {
    final status = await NotificationClient.notifStatus();
    if (!context.mounted) return false;
    if (status == 'enabled') return true;

    if (status == 'denied') {
      final ok = await PermissionPriming.show(
        context,
        icon: Icons.notifications_active_rounded,
        title: AppStrings.t('notif_prime_title'),
        body: AppStrings.t('notif_prime_settings_body'),
        confirmLabel: AppStrings.t('notif_prime_open_settings'),
      );
      if (ok) await openAppSettings();
      return false;
    }

    // undetermined — safe to ask. Prime first to protect the one-shot.
    final ok = await PermissionPriming.show(
      context,
      icon: Icons.notifications_active_rounded,
      title: AppStrings.t('notif_prime_title'),
      body: AppStrings.t('notif_prime_body'),
      // Juste après l'inscription : pas de « plus tard », on va à la fenêtre
      // du système.
      confirmLabel: AppStrings.t(
          moment == 'onboarding' ? 'notif_incoming_continue' : 'notif_prime_enable'),
      mustContinue: moment == 'onboarding',
    );
    if (!ok) {
      if (moment != null) _track(moment, 'later');
      return false;
    }
    final uid = await DeviceId.getOrCreate();
    final enabled = await NotificationClient.register(uid);
    if (moment != null) _track(moment, enabled ? 'granted' : 'refused');
    return enabled;
  }
}
