import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/swayco_theme.dart';
import '../services/interests.dart';
import 'popup_kit.dart';

/// « ⚽ Football » — le texte d'une puce d'intérêt : l'emoji de sa catégorie
/// puis son libellé traduit.
String interestPillText(String tag) =>
    [interestEmoji(tag), interestLabel(tag)].where((s) => s.isNotEmpty).join(' ');

/// La puce d'intérêt de l'app (celle de la carte Découvrir) : pilule sombre,
/// liseré blanc discret, emoji + libellé. Remplace les pastilles colorées
/// « Relief 3D » partout où l'on AFFICHE des intérêts (carte, panneau,
/// profil) — seul le sélecteur, qui a besoin d'un état coché, garde
/// [InterestTagChip].
class InterestPill extends StatelessWidget {
  const InterestPill({
    super.key,
    required this.label,
    this.onPhoto = false,
    this.prominent = false,
    this.forceDark = false,
    this.onTap,
  });

  /// Texte déjà composé — [interestPillText] pour un intérêt.
  final String label;

  /// Posée sur une photo : verre flouté (lisible sur n'importe quel cliché).
  /// Sinon, aplat sombre — pas de flou inutile sur un fond uni.
  final bool onPhoto;

  /// Profil : puce un peu plus marquée (blanc 10 %, bord 20 %, 13 / 800).
  final bool prominent;

  /// Posée sur un panneau sombre (Discover) : style sombre même en clair.
  final bool forceDark;
  final VoidCallback? onTap;

  static const double padH = 12;
  static const TextStyle textStyle = TextStyle(
    color: Colors.white,
    fontSize: 13,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      padding: EdgeInsets.symmetric(
        horizontal: prominent ? 13 : padH,
        vertical: prominent ? 8 : 7,
      ),
      decoration: BoxDecoration(
        // Sur photo : verre sombre. Sur le fond : en clair, puce blanche +
        // bord bleuté + ombre ; en sombre, blanc translucide comme avant.
        color: onPhoto
            ? Colors.black.withValues(alpha: 0.28)
            : (SC.light && !forceDark
                ? SC.fill
                // Style Discover : gris foncé (≈ blanc 10 % sur #141517),
                // visible même posé sur un panneau blanc.
                : (SC.light
                    ? const Color(0xFF2A2B2E)
                    : Colors.white.withValues(alpha: prominent ? 0.10 : 0.07))),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: onPhoto || !SC.light || forceDark
              ? Colors.white.withValues(alpha: prominent ? 0.20 : 0.16)
              : SC.stroke,
        ),
        boxShadow: onPhoto || forceDark ? null : SC.lift,
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: (prominent
                ? textStyle.copyWith(fontWeight: FontWeight.w800)
                : textStyle)
            .copyWith(color: onPhoto || forceDark ? Colors.white : SC.fg),
      ),
    );
    final surface = onPhoto
        ? ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: SC.blurThin, sigmaY: SC.blurThin),
              child: pill,
            ),
          )
        : pill;
    if (onTap == null) return surface;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: surface,
    );
  }
}

/// Interest tag pill — Style "Relief 3D" (design handoff).
///
/// Solid palette colour, Archivo Black, 13px radius, hard bottom lip + soft
/// drop shadow. Presses sink the chip by 2px (hover equivalent on touch).
class InterestTagChip extends StatefulWidget {
  const InterestTagChip({
    super.key,
    required this.label,
    required this.color,
    this.selected = true,
    this.showCheck = false,
    this.compact = false,
    this.onTap,
  });

  /// Tighter pill — smaller text/padding/shadow. Used on the Discover card
  /// where the persona chip shares the frame with the name and location.
  final bool compact;

  /// Raw stored interest key (localised via [interestLabel] for display).
  final String label;
  final Color color;

  /// Whether this tag is currently picked (picker). Display chips stay true.
  /// Selection is shown with the check — colours stay fully opaque either way.
  final bool selected;

  /// Leading check — picker only, for already-picked options.
  final bool showCheck;
  final VoidCallback? onTap;

  @override
  State<InterestTagChip> createState() => _InterestTagChipState();
}

class _InterestTagChipState extends State<InterestTagChip> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (!_enabled) return;
    if (mounted && _pressed != v) setState(() => _pressed = v);
  }

  bool get _enabled => widget.onTap != null;

  @override
  Widget build(BuildContext context) {
    final lip = interestDarken(widget.color, 0.38);
    final c = widget.compact;
    final fontSize = c ? 14.0 : 16.0;
    final chip = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: const Cubic(0.2, 0.8, 0.3, 1.0),
      transform: Matrix4.translationValues(0, _pressed ? 2.0 : 0.0, 0),
      transformAlignment: Alignment.center,
      padding: EdgeInsets.symmetric(
        horizontal: c ? 14 : 18,
        vertical: c ? 8 : 10,
      ),
      decoration: BoxDecoration(
        color: widget.color,
        borderRadius: BorderRadius.circular(c ? 10 : 13),
        boxShadow: [
          BoxShadow(
            color: lip,
            offset: Offset(0, c ? 3 : 5),
            blurRadius: 0,
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: c ? 0.35 : 0.45),
            offset: Offset(0, c ? 6 : 10),
            blurRadius: c ? 12 : 20,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showCheck) ...[
            Icon(Icons.check_rounded, size: c ? 14 : 18, color: Colors.white),
            SizedBox(width: c ? 4 : 6),
          ],
          Text(
            interestLabel(widget.label),
            style: GoogleFonts.archivo(
              color: Colors.white,
              fontSize: fontSize,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.005 * fontSize,
              height: 1.0,
            ),
          ),
        ],
      ),
    );

    final tappable = GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      behavior: HitTestBehavior.opaque,
      child: chip,
    );

    // Always full colour — selection is the leading check, not a grey veil.
    return Semantics(
      selected: widget.selected,
      button: _enabled,
      child: _enabled ? tappable : chip,
    );
  }
}

/// Puce du sélecteur d'intérêts (feuille « Mes choix ») : une ligne, jamais
/// coupée. Choisie : sombre = jaune 16 % + bord jaune + coche ; clair = fond
/// jaune plein, texte sombre. [dimmed] = limite atteinte (non choisie, inactive).
class InterestPickChip extends StatelessWidget {
  const InterestPickChip({
    super.key,
    required this.label,
    required this.selected,
    this.dimmed = false,
    this.onTap,
  });

  final String label;
  final bool selected;
  final bool dimmed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final Color fill;
    final Color border;
    final double bw;
    if (selected) {
      fill = light ? SC.accent : const Color(0x29F4FF1F);
      border = SC.accent;
      bw = 1.5;
    } else {
      fill = PopupTokens.ghost;
      border = PopupTokens.ghostBorder;
      bw = 1.2;
    }
    final fg = selected && light ? const Color(0xFF04123A) : PopupTokens.ink;
    final checkColor = light ? const Color(0xFF04123A) : SC.accent;
    return Opacity(
      opacity: dimmed ? 0.4 : 1,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: dimmed ? null : onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border, width: bw),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                Icon(Icons.check_rounded, size: 15, color: checkColor),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
