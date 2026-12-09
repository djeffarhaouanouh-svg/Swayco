import 'package:flutter/material.dart';
import '../services/cached_image.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:google_fonts/google_fonts.dart';

import '../services/app_strings.dart';
import '../theme/swayco_theme.dart';
import 'popup_kit.dart' show popupDisplay;

/// Ce que la personne choisit devant « Il est tard chez … ».
enum NightCallChoice { call, message, dismiss }

/// Entre 22 h et 7 h 59 à l'heure de la personne appelée.
bool isNightHour(int hour) => hour >= 22 || hour < 8;

const Color _kInk = Color(0xFF04123A);
const Color _kClock = Color(0xFFFF9F43);

/// Le petit conseil avant d'appeler quelqu'un chez qui il fait nuit. Toucher à
/// côté (ou le retour) ferme sans rien lancer.
Future<NightCallChoice> showNightCallDialog(
  BuildContext context, {
  required String name,
  required String place,
  required String hhmm,
  required String countryIso,
}) async {
  HapticFeedback.lightImpact();
  final choice = await showGeneralDialog<NightCallChoice>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0xB3040A1E),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (ctx, _, _) => NightCallCard(
      name: name,
      place: place,
      hhmm: hhmm,
      countryIso: countryIso,
      onChoice: (c) => Navigator.of(ctx).pop(c),
    ),
    transitionBuilder: (ctx, anim, _, child) => FadeTransition(
      opacity: anim,
      child: AnimatedBuilder(
        animation: anim,
        builder: (_, shown) => Transform.translate(
          offset: Offset(0, 8 * (1 - anim.value)),
          child: shown,
        ),
        child: child,
      ),
    ),
  );
  return choice ?? NightCallChoice.dismiss;
}

/// La carte du pop-up.
class NightCallCard extends StatelessWidget {
  const NightCallCard({
    super.key,
    required this.name,
    required this.place,
    required this.hhmm,
    required this.countryIso,
    required this.onChoice,
  });

  final String name;
  final String place;
  final String hhmm;
  final String countryIso;
  final ValueChanged<NightCallChoice> onChoice;

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final ink = light ? _kInk : const Color(0xFFF5F7FF);
    final accent = light ? const Color(0xFF1F5EFF) : const Color(0xFF18DDEA);
    final who = name.trim().isEmpty
        ? AppStrings.t('call_locked_peer_fallback')
        : name.trim();

    return Directionality(
      textDirection: AppStrings.currentBcp47.value == 'ar'
          ? TextDirection.rtl
          : TextDirection.ltr,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 360),
                padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
                decoration: BoxDecoration(
                  color: light ? Colors.white : null,
                  gradient: light
                      ? null
                      : const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF1A2040), Color(0xFF16161E)],
                        ),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: light
                        ? const Color(0x1F04123A)
                        : const Color(0x24FFFFFF),
                  ),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x73000000),
                        blurRadius: 60,
                        offset: Offset(0, 24)),
                  ],
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0x471F5EFF), Color(0x3318DDEA)],
                          ),
                          border:
                              Border.all(color: const Color(0x5918DDEA)),
                        ),
                        child: Icon(Icons.bedtime_rounded,
                            size: 28, color: accent),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        AppStrings.t('night_call_title', args: {'name': who}),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: popupDisplay(
                          fontSize: 20,
                          letterSpacing: -0.6,
                          height: 1.25,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: ink.withValues(alpha: light ? 0.04 : 0.12),
                          borderRadius: BorderRadius.circular(99),
                          border:
                              Border.all(color: ink.withValues(alpha: 0.18)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (countryIso.isNotEmpty) ...[
                              ClipOval(
                                child: Image(
                                  image: cachedImage(
                                      'https://flagcdn.com/w80/${countryIso.toLowerCase()}.png'),
                                  width: 16,
                                  height: 16,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) =>
                                      const SizedBox(width: 16, height: 16),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    if (place.isNotEmpty)
                                      TextSpan(text: '$place · '),
                                    TextSpan(
                                      text: hhmm,
                                      style: const TextStyle(color: _kClock),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.ibmPlexMono(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        AppStrings.t('night_call_body', args: {'time': hhmm}),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: ink.withValues(alpha: light ? 0.68 : 0.75),
                          fontSize: 14,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 20),
                      _Button(
                        label: AppStrings.t('night_call_write'),
                        fill: const Color(0xFFF4FF1F),
                        ink: _kInk,
                        onTap: () => onChoice(NightCallChoice.message),
                      ),
                      const SizedBox(height: 8),
                      _Button(
                        label: AppStrings.t('night_call_anyway'),
                        outline: ink.withValues(alpha: light ? 0.25 : 0.28),
                        ink: ink,
                        onTap: () => onChoice(NightCallChoice.call),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({
    required this.label,
    required this.ink,
    required this.onTap,
    this.fill,
    this.outline,
  });

  final String label;
  final Color ink;
  final Color? fill;
  final Color? outline;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 48,
          width: double.infinity,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(99),
            border: outline == null
                ? null
                : Border.all(color: outline!, width: 1.5),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: ink, fontSize: 15, fontWeight: FontWeight.w800),
          ),
        ),
      ),
    );
  }
}
