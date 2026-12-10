import 'package:cupertino_native_plus/cupertino_native_plus.dart' as cnp;
import 'package:flutter/cupertino.dart' show CupertinoTheme, CupertinoThemeData;
import 'package:flutter/material.dart';

import '../services/platform_glass.dart';
import '../theme/swayco_theme.dart';

/// L'interrupteur d'Apple (iOS 26+, verre sous le doigt), sinon celui de
/// Material avec les mêmes couleurs qu'avant.
class GlassSwitch extends StatelessWidget {
  const GlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeThumbColor,
    this.activeTrackColor,
    this.inactiveThumbColor,
    this.inactiveTrackColor,
    this.trackOutlineColor,
    this.dark,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeThumbColor;
  final Color? activeTrackColor;
  final Color? inactiveThumbColor;
  final Color? inactiveTrackColor;
  final WidgetStateProperty<Color?>? trackOutlineColor;

  /// Force le verre sombre (écran d'appel). Null = suit le thème de l'app.
  final bool? dark;

  @override
  Widget build(BuildContext context) {
    if (!useNativeGlass) {
      return Switch(
        value: value,
        onChanged: onChanged,
        activeThumbColor: activeThumbColor,
        activeTrackColor: activeTrackColor,
        inactiveThumbColor: inactiveThumbColor,
        inactiveTrackColor: inactiveTrackColor,
        trackOutlineColor: trackOutlineColor,
      );
    }
    return CupertinoTheme(
      data: CupertinoThemeData(brightness: _brightness(dark)),
      child: cnp.CNSwitch(
        value: value,
        enabled: onChanged != null,
        // The native switch also reports a value that Dart has just set: only
        // pass on a real change, or a toggle undoes or repeats itself.
        onChanged: (v) {
          if (v != value) onChanged?.call(v);
        },
        color: activeTrackColor ?? SC.accent,
        height: 31,
      ),
    );
  }
}

/// Le curseur d'Apple (iOS 26+), sinon celui de Material.
class GlassSlider extends StatelessWidget {
  const GlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    required this.activeColor,
    required this.inactiveColor,
    this.dark,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final Color activeColor;
  final Color inactiveColor;
  final bool? dark;

  @override
  Widget build(BuildContext context) {
    if (!useNativeGlass) {
      return Slider(
        value: value,
        onChanged: onChanged,
        activeColor: activeColor,
        inactiveColor: inactiveColor,
      );
    }
    return CupertinoTheme(
      data: CupertinoThemeData(brightness: _brightness(dark)),
      child: cnp.CNSlider(
        value: value,
        onChanged: onChanged,
        color: activeColor,
        trackBackgroundColor: inactiveColor,
      ),
    );
  }
}

Brightness _brightness(bool? dark) =>
    (dark ?? !SC.light) ? Brightness.dark : Brightness.light;
