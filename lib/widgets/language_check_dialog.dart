import 'dart:ui' show ImageFilter;

import 'package:country_flags/country_flags.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/app_strings.dart';
import '../services/languages.dart';
import '../theme/swayco_theme.dart';
import 'popup_kit.dart' show popupDisplay;
import 'wheel_picker_sheet.dart';

/// « Quelle langue vas-tu parler ? » avant un appel (maquette « Popup Langue
/// Avant Appel 8c », écrans 1 sombre et 3 clair). [initial] est présélectionnée
/// (la langue du compte). La ligne de langue ouvre la roue ; le bouton lance
/// l'appel (ou, [incoming], continue celui qu'on vient de décrocher).
///
/// `null` : la personne renonce (voile ou « Annuler », appel sortant
/// seulement — un appel décroché ne s'annule pas d'ici).
Future<({String lang, bool dontAsk})?> showCallLanguageChoice({
  required BuildContext context,
  required String initial,
  bool incoming = false,
}) {
  HapticFeedback.mediumImpact();
  return showGeneralDialog<({String lang, bool dontAsk})>(
    context: context,
    barrierDismissible: false,
    barrierLabel: '',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (ctx, _, _) =>
        _CallLangChoice(initial: initial, incoming: incoming),
    transitionBuilder: (ctx, anim, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
      child: child,
    ),
  );
}

class _CallLangChoice extends StatefulWidget {
  const _CallLangChoice({required this.initial, required this.incoming});

  final String initial;
  final bool incoming;

  @override
  State<_CallLangChoice> createState() => _CallLangChoiceState();
}

class _CallLangChoiceState extends State<_CallLangChoice> {
  late String _lang = widget.initial;
  bool _dontAsk = false;

  static const Color _blue = Color(0xFF2B7FFF);

  void _done() => Navigator.of(context).pop((lang: _lang, dontAsk: _dontAsk));

  void _cancel() {
    // Un appel décroché ne s'annule pas : le voile garde la langue montrée.
    if (widget.incoming) {
      _done();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openWheel() async {
    HapticFeedback.selectionClick();
    final langs = callLanguages;
    final start = langs.indexWhere((l) => l.code == _lang);
    final picked = await showWheelPicker(
      context: context,
      title: AppStrings.t('call_lang_ask_title'),
      emoji: '🗣️',
      labels: [for (final l in langs) '${l.flag}  ${l.label}'],
      initialIndex: start < 0 ? 0 : start,
    );
    if (picked == null || !mounted) return;
    setState(() => _lang = langs[picked].code);
  }

  @override
  Widget build(BuildContext context) {
    final code = AppStrings.currentBcp47.value;
    final light = SC.light;
    final ink = light ? _kNavy : const Color(0xFFF5F7FF);
    final lang = findCallLanguageByCode(_lang);
    final label = lang?.label ?? _lang.toUpperCase();
    final titleStyle = code == 'ar'
        ? GoogleFonts.notoKufiArabic(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            height: 1.22,
            color: ink,
          )
        : popupDisplay(
            fontSize: code == 'ru' ? 18 : 20,
            letterSpacing: -0.6,
            height: 1.22,
            color: ink,
          );

    final card = Container(
      margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      constraints: const BoxConstraints(maxWidth: 380),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: light ? Colors.white : null,
        gradient: light
            ? null
            : const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFF1A2040),
                  Color(0xFF16161E),
                  Color(0xFF131318),
                ],
                stops: [0, 0.5, 1],
              ),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(
          color: light
              ? _kNavy.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.14),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x80000000),
            blurRadius: 60,
            offset: Offset(0, 24),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Le halo bleu en haut de la carte.
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 130,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.topCenter,
                  radius: 1.2,
                  colors: [
                    Color(0x8C2B7FFF),
                    Color(0x2418DDEA),
                    Color(0x001F5EFF),
                  ],
                  stops: [0, 0.42, 0.75],
                ),
              ),
            ),
          ),
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 26, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF1F5EFF),
                          Color(0xFF2B7FFF),
                          Color(0xFF18DDEA),
                        ],
                        stops: [0, 0.5, 1],
                      ),
                    ),
                    child: const Icon(
                      Icons.record_voice_over_rounded,
                      size: 28,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  AppStrings.t('call_lang_ask_title'),
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
                const SizedBox(height: 16),
                // La langue : un tap ouvre la roue.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openWheel,
                  child: Container(
                    height: 54,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: light
                          ? const Color(0xFF1F5EFF).withValues(alpha: 0.07)
                          : _blue.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: _blue.withValues(alpha: 0.7),
                        width: 1.5,
                      ),
                    ),
                    child: Row(
                      children: [
                        if ((lang?.countryCode ?? '').isNotEmpty) ...[
                          CountryFlag.fromCountryCode(
                            lang!.countryCode,
                            theme: const ImageTheme(
                              width: 28,
                              height: 28,
                              shape: Circle(),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ink,
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const Icon(Icons.unfold_more_rounded,
                            size: 24, color: _blue),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                // Une seule langue par appel.
                Container(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 14, 12),
                  decoration: BoxDecoration(
                    color: _kAmber.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _kAmber.withValues(alpha: 0.65),
                      width: 1.5,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment(-0.34, -0.94),
                            end: Alignment(0.34, 0.94),
                            colors: [Color(0xFFFFD23D), Color(0xFFFF8A1F)],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Color(0x80FF8A1F),
                              blurRadius: 14,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.warning_rounded,
                          size: 22,
                          color: Color(0xFF2A1600),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          AppStrings.t('call_lang_ask_warning'),
                          style: TextStyle(
                            color: ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // « Ne plus me demander ».
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _dontAsk = !_dontAsk);
                  },
                  child: Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: _dontAsk ? _blue : Colors.transparent,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            width: 2,
                            color: _dontAsk
                                ? _blue
                                : (light
                                    ? _kNavy.withValues(alpha: 0.25)
                                    : Colors.white.withValues(alpha: 0.28)),
                          ),
                        ),
                        child: _dontAsk
                            ? const Icon(Icons.check_rounded,
                                size: 16, color: Colors.white)
                            : null,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          AppStrings.t('call_lang_ask_dont_ask'),
                          style: TextStyle(
                            color: ink,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                _PopupBtn(
                  label: AppStrings.t(
                    widget.incoming
                        ? 'call_lang_ask_continue'
                        : 'call_lang_ask_call',
                    args: {'lang': label},
                  ),
                  primary: true,
                  ink: ink,
                  onTap: _done,
                ),
                if (!widget.incoming) ...[
                  const SizedBox(height: 9),
                  _PopupBtn(
                    label: AppStrings.t('cancel'),
                    primary: false,
                    ink: ink,
                    onTap: _cancel,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    return Directionality(
      textDirection: code == 'ar' ? TextDirection.rtl : TextDirection.ltr,
      child: Stack(
        children: [
          // Voile + flou sur l'appel ; le toucher = renoncer (sortant).
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _cancel,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: ColoredBox(
                  color: light
                      ? const Color(0x8C04123A)
                      : const Color(0xB8040A1E),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: Material(
                type: MaterialType.transparency,
                child: card,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Les deux pop-ups « warning » de langue d'appel (maquette « Popup Warning
// Langue 8c »). Les autres `showSwaycoNotice` ne bougent pas.

/// « On ne te comprend pas » : la langue d'écoute réglée ne correspond pas à ce
/// qu'on parle, elle est en pastille dans la phrase. `true` pour « Changer la
/// langue » (bouton ou pastille), `false` pour « C'est la bonne », `null` si on
/// touche le voile (= la bonne).
Future<bool?> showSwaycoLanguageCheck({
  required BuildContext context,
  required String languageCode,
}) {
  final lang = findCallLanguageByCode(languageCode);
  return _showWarning(
    context,
    (ctx) => _LangWarningCard(
      title: AppStrings.t('call_lang_check_title'),
      body: AppStrings.t('call_lang_check_body'),
      langLabel: lang?.label ?? languageCode.toUpperCase(),
      countryCode: lang?.countryCode ?? '',
      primaryLabel: AppStrings.t('call_lang_check_change'),
      secondaryLabel: AppStrings.t('call_lang_check_keep'),
    ),
  );
}

/// Aucune langue choisie. `true` pour « Choisir ma langue », `false` pour
/// « Annuler », `null` si on touche le voile. [cancellable] faux (déjà dans
/// l'appel) : un seul bouton.
Future<bool?> showSwaycoLanguageMissing({
  required BuildContext context,
  bool cancellable = true,
}) {
  return _showWarning(
    context,
    (ctx) => _LangWarningCard(
      title: AppStrings.t('call_lang_missing_title'),
      body: AppStrings.t('call_lang_missing'),
      primaryLabel: AppStrings.t('call_lang_missing_cta'),
      secondaryLabel: cancellable ? AppStrings.t('cancel') : null,
    ),
  );
}

Future<bool?> _showWarning(BuildContext context, WidgetBuilder card) {
  HapticFeedback.mediumImpact();
  return showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '',
    barrierColor: const Color(0xB3040A1E),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (ctx, _, _) => card(ctx),
    transitionBuilder: (ctx, anim, _, child) {
      final a = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOut,
        reverseCurve: Curves.easeIn,
      );
      return FadeTransition(
        opacity: a,
        child: AnimatedBuilder(
          animation: a,
          builder: (_, c) => Transform.translate(
            offset: Offset(0, 8 * (1 - a.value)),
            child: c,
          ),
          child: child,
        ),
      );
    },
  );
}

const Color _kNavy = Color(0xFF04123A);
const Color _kAmber = Color(0xFFFFB21A);
const Color _kStripe = Color(0xFFFFC21A);

class _LangWarningCard extends StatelessWidget {
  const _LangWarningCard({
    required this.title,
    required this.body,
    required this.primaryLabel,
    this.secondaryLabel,
    this.langLabel = '',
    this.countryCode = '',
  });

  final String title;

  /// Peut contenir `{lang}` : la pastille de langue y prend place.
  final String body;
  final String primaryLabel;
  final String? secondaryLabel;
  final String langLabel;
  final String countryCode;

  @override
  Widget build(BuildContext context) {
    final code = AppStrings.currentBcp47.value;
    final light = SC.light;
    final ink = light ? _kNavy : Colors.white;
    final titleStyle = code == 'ar'
        ? GoogleFonts.notoKufiArabic(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            height: 1.22,
            color: ink,
          )
        : popupDisplay(
            fontSize: code == 'ru' ? 18 : 20,
            letterSpacing: -0.6,
            height: 1.22,
            color: ink,
          );
    final bodyStyle = (code == 'ar'
            ? GoogleFonts.notoSansArabic(fontWeight: FontWeight.w500)
            : GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w500))
        .copyWith(
      fontSize: 14,
      height: 1.6,
      color: light ? const Color(0xC704123A) : const Color(0xD1F5F7FF),
    );

    final parts = body.split('{lang}');
    final spans = <InlineSpan>[
      TextSpan(text: parts.first),
      if (parts.length > 1) ...[
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: _LangChip(
              label: langLabel,
              countryCode: countryCode,
              ink: ink,
              onTap: () => Navigator.of(context).pop(true),
            ),
          ),
        ),
        TextSpan(text: parts.sublist(1).join('{lang}')),
      ],
    ];

    return Directionality(
      textDirection: code == 'ar' ? TextDirection.rtl : TextDirection.ltr,
      child: SafeArea(
        child: Center(
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
              constraints: const BoxConstraints(maxWidth: 360),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: light
                      ? const [Color(0xFFFFF3D6), Colors.white]
                      : const [
                          Color(0xFF2A2112),
                          Color(0xFF1A1A20),
                          Color(0xFF15151B),
                        ],
                  stops: light ? const [0, 0.4] : const [0, 0.38, 1],
                ),
                borderRadius: BorderRadius.circular(30),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x8C000000),
                    blurRadius: 60,
                    offset: Offset(0, 24),
                  ),
                ],
              ),
              // La bordure par-dessus : elle reste nette sur la bande rayée.
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(30),
                border: Border.all(
                  color: (light ? const Color(0xFFD67800) : _kAmber)
                      .withValues(alpha: 0.5),
                  width: 1.5,
                ),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(
                      height: 30,
                      child: CustomPaint(painter: _HazardStripes()),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Center(child: _WarningBadge()),
                          const SizedBox(height: 6),
                          Text(
                            AppStrings.t('call_lang_kicker'),
                            textAlign: TextAlign.center,
                            style: GoogleFonts.ibmPlexMono(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              // L'arabe se lie : pas d'espacement.
                              letterSpacing: code == 'ar' ? 0 : 1.6,
                              color:
                                  light ? const Color(0xFFB35A00) : _kStripe,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: titleStyle,
                          ),
                          const SizedBox(height: 10),
                          Text.rich(
                            TextSpan(children: spans),
                            textAlign: TextAlign.center,
                            style: bodyStyle,
                          ),
                          const SizedBox(height: 20),
                          _PopupBtn(
                            label: primaryLabel,
                            primary: true,
                            ink: ink,
                            onTap: () => Navigator.of(context).pop(true),
                          ),
                          if (secondaryLabel != null) ...[
                            const SizedBox(height: 10),
                            _PopupBtn(
                              label: secondaryLabel!,
                              primary: false,
                              ink: ink,
                              onTap: () => Navigator.of(context).pop(false),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// La bande hachurée jaune / noir en tête de carte : 45°, 14 px chacune.
class _HazardStripes extends CustomPainter {
  const _HazardStripes();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xFF1A1405));
    const stripe = 14 * 1.4142; // largeur mesurée à l'horizontale
    final yellow = Paint()..color = _kStripe;
    for (var x = -size.height; x < size.width + size.height; x += stripe * 2) {
      canvas.drawPath(
        Path()
          ..moveTo(x, 0)
          ..lineTo(x + stripe, 0)
          ..lineTo(x + stripe + size.height, size.height)
          ..lineTo(x + size.height, size.height)
          ..close(),
        yellow,
      );
    }
  }

  @override
  bool shouldRepaint(_HazardStripes oldDelegate) => false;
}

/// Deux anneaux ambre et la pastille au triangle d'alerte.
class _WarningBadge extends StatelessWidget {
  const _WarningBadge();

  @override
  Widget build(BuildContext context) {
    Widget ring(double size, double alpha) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _kAmber.withValues(alpha: alpha),
          ),
        );
    return SizedBox(
      width: 112,
      height: 112,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ring(112, 0.14),
          ring(84, 0.24),
          Container(
            width: 60,
            height: 60,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFD23D), Color(0xFFFF8A1F)],
              ),
              boxShadow: [
                BoxShadow(
                  color: Color(0x8CFF8A1F),
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: const Icon(
              Icons.warning_rounded,
              size: 36,
              color: Color(0xFF2A1600),
            ),
          ),
        ],
      ),
    );
  }
}

/// La pastille de langue dans la phrase : drapeau rond 18, nom, chevron « roue
/// qui défile ». Un tap = « Changer la langue ».
class _LangChip extends StatelessWidget {
  const _LangChip({
    required this.label,
    required this.countryCode,
    required this.ink,
    required this.onTap,
  });

  final String label;
  final String countryCode;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: _kAmber.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: _kAmber.withValues(alpha: 0.6)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (countryCode.isNotEmpty) ...[
              CountryFlag.fromCountryCode(
                countryCode,
                theme: const ImageTheme(
                  width: 18,
                  height: 18,
                  shape: Circle(),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: ink,
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.unfold_more_rounded,
                size: 18, color: Color(0xFFFFA51A)),
          ],
        ),
      ),
    );
  }
}

class _PopupBtn extends StatefulWidget {
  const _PopupBtn({
    required this.label,
    required this.primary,
    required this.ink,
    required this.onTap,
  });

  final String label;
  final bool primary;
  final Color ink;
  final VoidCallback onTap;

  @override
  State<_PopupBtn> createState() => _PopupBtnState();
}

class _PopupBtnState extends State<_PopupBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final primary = widget.primary;
    final ink = widget.ink;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: const Duration(milliseconds: 90),
        child: Container(
          height: 48,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            gradient: primary
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF1F5EFF),
                      Color(0xFF2B7FFF),
                      Color(0xFF18DDEA),
                    ],
                    stops: [0, 0.55, 1],
                  )
                : null,
            color: !primary && _down ? ink.withValues(alpha: 0.10) : null,
            borderRadius: BorderRadius.circular(999),
            border: primary
                ? null
                : Border.all(
                    color: ink.withValues(alpha: SC.light ? 0.22 : 0.28),
                    width: 1.5,
                  ),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: primary ? Colors.white : ink,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}
