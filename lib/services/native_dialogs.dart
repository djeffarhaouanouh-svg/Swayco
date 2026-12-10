import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../theme/swayco_theme.dart';
import 'app_strings.dart';
import 'platform_glass.dart';

/// Une ligne d'alerte ou de menu natif.
class NativeAction {
  const NativeAction(this.label, {this.destructive = false, this.icon});

  final String label;
  final bool destructive;

  /// Nom du symbole Apple (SF Symbols) dans les menus.
  final String? icon;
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

  /// Dernier endroit touché : le menu s'ouvre là, comme chez Apple.
  static Offset? _lastTouch;

  /// À appeler une fois au démarrage.
  static void trackTouches() {
    if (!available) return;
    GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
      if (e is PointerDownEvent) _lastTouch = e.position;
    });
  }

  /// Le panneau de menu en verre, avec ses icônes. Null = fermé sans choisir.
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
        {'label': a.label, 'destructive': a.destructive, 'icon': a.icon},
    ],
    'cancel': cancelLabel,
    'dark': !SC.light,
    'x': _lastTouch?.dx,
    'y': _lastTouch?.dy,
  });
}
