import 'dart:ui' show ImageFilter;

import 'package:cupertino_native_plus/cupertino_native_plus.dart' as cnp;
import 'package:flutter/cupertino.dart' show CupertinoTheme, CupertinoThemeData;
import 'package:flutter/material.dart';

import '../services/platform_glass.dart';
import '../theme/swayco_theme.dart';

/// A round glass button.
///
/// iOS 26+: Apple's own Liquid Glass — a native `UIButton` with the glass
/// effect, interactive (it swells and catches the light under the finger).
/// Everywhere else: the app's frosted glass (white .13, blur 14, white .22
/// rim), the same recipe as the nav bar.
///
/// The native path is a platform view: use it on STATIC chrome only (action
/// row, filter bubble). Inside the swiped card or next to the keyboard it
/// flickered — see commits 051f0fd and c4003fb.
class LiquidGlassButton extends StatefulWidget {
  const LiquidGlassButton({
    super.key,
    required this.icon,
    required this.sfSymbol,
    required this.onTap,
    this.size = 58,
    this.iconSize = 26,
    this.iconColor,
    this.semanticLabel,
    this.tint,
    this.dark,
    this.allowNative = true,
  });

  /// False : toujours le verre de l'app, même sur iOS 26. Pour une page qui
  /// glisse : une vue native ne suit pas la translation et laisse un
  /// rectangle sur ce qui l'entoure.
  final bool allowNative;

  /// Material icon for the Flutter glass.
  final IconData icon;

  /// SF Symbol name for the native glass (e.g. 'xmark', 'heart.fill').
  final String sfSymbol;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  /// Null = encre en clair, blanc en sombre ([SC.fg]).
  final Color? iconColor;
  final String? semanticLabel;

  /// Teinte le verre natif (bouton plein : « + » jaune, raccrocher rouge).
  final Color? tint;

  /// Force le verre natif sombre (écran d'appel). Null = thème de l'app.
  final bool? dark;

  @override
  State<LiquidGlassButton> createState() => _LiquidGlassButtonState();
}

class _LiquidGlassButtonState extends State<LiquidGlassButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    if (useNativeGlass && widget.allowNative) {
      final isDark = widget.dark ?? !SC.light;
      final iconColor = widget.iconColor ?? SC.fg;
      return Semantics(
        button: true,
        label: widget.semanticLabel,
        child: SizedBox(
          width: s,
          height: s,
          child: CupertinoTheme(
            data: CupertinoThemeData(
              brightness: isDark ? Brightness.dark : Brightness.light,
            ),
            child: cnp.CNButton.icon(
              // A new view when the look changes (mic on/off…): simpler and
              // surer than asking the native button to restyle itself.
              key: ValueKey((widget.sfSymbol, iconColor, widget.tint, isDark)),
              icon: cnp.CNIcon.symbol(
                widget.sfSymbol,
                size: Size(widget.iconSize, widget.iconSize),
                color: iconColor,
              ),
              onPressed: widget.onTap,
              // NOT `tint:` — on iOS 26 the plugin paints the ICON with it and
              // leaves the glass clear. The glass takes `backgroundColor`.
              theme: cnp.CNButtonTheme(
                iconColor: iconColor,
                backgroundColor: widget.tint,
              ),
              config: cnp.CNButtonConfig(
                style: cnp.CNButtonStyle.glass,
                width: s,
                minHeight: s,
                glassEffectInteractive: true,
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.92 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: ClipOval(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: SC.blurThin, sigmaY: SC.blurThin),
              child: Container(
                width: s,
                height: s,
                decoration: BoxDecoration(
                  color: SC.fill.withValues(alpha: 0.13), boxShadow: SC.lift,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: SC.stroke.withValues(alpha: 0.22),
                    width: 1.2,
                  ),
                ),
                child: Icon(
                  widget.icon,
                  color: widget.iconColor ?? SC.fg,
                  size: widget.iconSize,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
