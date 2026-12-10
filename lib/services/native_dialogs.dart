import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../theme/swayco_theme.dart';
import 'app_strings.dart';
import 'platform_glass.dart';

/// Une ligne d'alerte ou de menu natif.
class NativeAction {
  const NativeAction(this.label, {this.destructive = false});

  final String label;
  final bool destructive;
}

/// Les alertes, menus du bas et saisies d'Apple (`UIAlertController`) : sur
/// iOS 26+ le système les dessine lui-même en Liquid Glass. Ailleurs
/// ([available] faux), chaque écran garde ses fenêtres Flutter.
///
/// Côté natif : `SwayNativeDialogs`, dans ios/Runner/SceneDelegate.swift.
abstract final class NativeDialogs {
  static const _channel = MethodChannel('swayco/native_dialogs');

  static bool get available =>
      useNativeGlass && defaultTargetPlatform == TargetPlatform.iOS;

  /// Alerte au centre. Rend l'index du bouton touché dans [actions], ou null
  /// pour le bouton d'annulation (s'il y en a un).
  static Future<int?> alert({
    String? title,
    String? message,
    required List<NativeAction> actions,
    String? cancelLabel,
  }) => _show('alert', title, message, actions, cancelLabel);

  /// Menu qui monte du bas. Null = annulé.
  static Future<int?> sheet({
    String? title,
    String? message,
    required List<NativeAction> actions,
  }) => _show('sheet', title, message, actions, AppStrings.t('cancel'));

  /// Saisie d'une ligne. Null = annulé.
  static Future<String?> prompt({
    required String title,
    required String initial,
    required int maxLength,
  }) => _channel.invokeMethod<String>('prompt', {
    'title': title,
    'initial': initial,
    'maxLength': maxLength,
    'ok': AppStrings.t('save'),
    'cancel': AppStrings.t('cancel'),
    'dark': !SC.light,
  });

  static Future<int?> _show(
    String method,
    String? title,
    String? message,
    List<NativeAction> actions,
    String? cancelLabel,
  ) => _channel.invokeMethod<int>(method, {
    'title': title,
    'message': message,
    'actions': [
      for (final a in actions)
        {'label': a.label, 'destructive': a.destructive},
    ],
    'cancel': cancelLabel,
    'dark': !SC.light,
  });
}
