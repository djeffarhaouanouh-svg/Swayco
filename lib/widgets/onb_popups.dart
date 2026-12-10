import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/app_strings.dart';
import '../services/languages.dart';
import '../services/locations.dart';
import '../services/persona_categories.dart';
import '../screens/discover_screen.dart';
import '../services/nav_tab.dart';
import 'discover_globe.dart' show kGlobeCountries;
import 'glass_nav_bar.dart';
import 'profile_info_card.dart' show countryNameForIso;
import 'round_flag.dart';

/// L'inscription en pop-ups bleues par-dessus un Discover flouté.

const Color _kYellow = Color(0xFFF4FF1F);
const Color _kInk = Color(0xFF04123A);
const Color _kBlue = Color(0xFF2B7FFF);
const Color _kDeep = Color(0xFF1F5EFF);
const Color _kCyan = Color(0xFF18DDEA);

TextStyle _text(double size,
        [FontWeight weight = FontWeight.w600, Color color = Colors.white]) =>
    GoogleFonts.plusJakartaSans(
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: 1.3,
    );

TextStyle _display(double size, [Color color = Colors.white]) =>
    GoogleFonts.unbounded(
      fontSize: size,
      fontWeight: FontWeight.w800,
      letterSpacing: -size * 0.04,
      height: 1.15,
      color: color,
    );

// ════════════════════════════════════════════════════════════════════════════
// Le fond et la carte
// ════════════════════════════════════════════════════════════════════════════

/// Le vrai Discover, avec sa barre du bas : on l'entrevoit, flouté, derrière
/// les pop-ups. Rien ne s'y touche.
class OnbBackdrop extends StatelessWidget {
  const OnbBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          child: ExcludeFocus(
            child: IgnorePointer(
              // Le clavier de la pop-up ne doit pas resserrer le décor.
              child: MediaQuery(
                data: media.copyWith(
                  viewInsets: EdgeInsets.zero,
                  disableAnimations: true,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const DiscoverScreen(backdrop: true),
                    Positioned(
                      left: GlassNavBar.side,
                      right: GlassNavBar.side,
                      bottom: media.padding.bottom + GlassNavBar.floatBottom,
                      child: GlassNavBar(
                        selected: NavTab.discover,
                        unreadChat: 0,
                        unreadRequests: 0,
                        onSelect: (_) {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5),
            child: const ColoredBox(color: Color(0x38040A1E)),
          ),
        ),
      ],
    );
  }
}

/// Où se pose la pop-up : grande et centrée, presque plein écran, ou petite.
enum OnbShape { centered, tall, small }

/// La carte bleue. [step] (1 à 4) affiche la barre de progression.
class OnbCard extends StatelessWidget {
  const OnbCard({
    super.key,
    required this.shape,
    required this.child,
    this.step,
    this.footer,
  });

  final OnbShape shape;
  final int? step;
  final Widget child;

  /// Collé en bas des cartes hautes (le bouton principal).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final tall = shape == OnbShape.tall;
    final small = shape == OnbShape.small;
    final padding = switch (shape) {
      OnbShape.centered => const EdgeInsets.fromLTRB(26, 36, 26, 30),
      OnbShape.tall => const EdgeInsets.fromLTRB(22, 30, 22, 26),
      OnbShape.small => const EdgeInsets.fromLTRB(22, 30, 22, 24),
    };
    final bar = step == null
        ? null
        : Row(
            children: [
              for (var i = 1; i <= 4; i++) ...[
                if (i > 1) const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= step! ? _kYellow : const Color(0x47FFFFFF),
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
              ],
            ],
          );
    final gap = shape == OnbShape.centered ? 26.0 : 18.0;
    final body = SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [child],
      ),
    );
    final column = Column(
      mainAxisSize: tall ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (bar != null) ...[bar, SizedBox(height: gap)],
        if (tall) Expanded(child: body) else Flexible(child: body),
        if (footer != null) ...[SizedBox(height: gap), footer!],
      ],
    );
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: tall
                ? const EdgeInsets.fromLTRB(12, 12, 12, 16)
                : EdgeInsets.symmetric(
                    horizontal: small ? 28 : 12, vertical: 12),
            child: Container(
              padding: padding,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment(-0.35, -1),
                  end: Alignment(0.35, 1),
                  colors: [_kDeep, _kBlue, _kCyan],
                  stops: [0, 0.52, 1],
                ),
                borderRadius: BorderRadius.circular(small ? 30 : 34),
                border: Border.all(color: const Color(0x4DFFFFFF)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x8C040A1E),
                    blurRadius: 60,
                    offset: Offset(0, 24),
                  ),
                ],
              ),
              // Les champs et les puces ont leurs effets au toucher.
              child: Material(type: MaterialType.transparency, child: column),
            ),
          ),
        ),
      ),
    );
  }
}

/// Un titre dont la partie entre crochets est dans une pilule jaune :
/// « Créons ton [compte] ».
class OnbTitle extends StatelessWidget {
  const OnbTitle(this.text, {super.key, this.subtitle, this.size = 27});

  final String text;
  final String? subtitle;
  final double size;

  @override
  Widget build(BuildContext context) {
    final open = text.indexOf('[');
    final close = text.indexOf(']');
    final has = open >= 0 && close > open;
    return Column(
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: has ? text.substring(0, open) : text),
              if (has)
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 3),
                    decoration: BoxDecoration(
                      color: _kYellow,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      text.substring(open + 1, close),
                      style: _display(size, _kInk),
                    ),
                  ),
                ),
              if (has) TextSpan(text: text.substring(close + 1)),
            ],
          ),
          textAlign: TextAlign.center,
          style: _display(size),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 10),
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: _text(15, FontWeight.w500, const Color(0xEBFFFFFF)),
          ),
        ],
      ],
    );
  }
}

/// La pilule jaune. Pâlie quand il manque une réponse (elle reste touchable :
/// le message dit ce qui manque).
class OnbButton extends StatelessWidget {
  const OnbButton({
    super.key,
    required this.label,
    required this.onTap,
    this.ready = true,
    this.busy = false,
    this.icon,
  });

  final String label;
  final VoidCallback onTap;
  final bool ready;
  final bool busy;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: ready ? 1 : 0.55,
      child: Material(
        color: _kYellow,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: busy ? null : onTap,
          child: SizedBox(
            height: 62,
            child: Center(
              child: busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: _kInk),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (icon != null) ...[
                              Icon(icon, size: 22, color: _kInk),
                              const SizedBox(width: 8),
                            ],
                            Text(
                              label,
                              style: _display(17, _kInk).copyWith(
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0),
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

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Text(text,
            style: _text(14, FontWeight.w700, const Color(0xE6FFFFFF))),
      );
}

class _Help extends StatelessWidget {
  const _Help(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 7),
        child: Text(text,
            style: _text(12, FontWeight.w500, const Color(0xCCFFFFFF))),
      );
}

/// Une case blanche qui ouvre un choix : drapeau, valeur, et un rond bleu avec
/// la flèche, pour qu'on voie bien qu'elle se touche. Vide, elle porte un
/// liseré jaune.
class OnbSelectBox extends StatelessWidget {
  const OnbSelectBox({
    super.key,
    required this.value,
    required this.placeholder,
    required this.leading,
    required this.onTap,
  });

  final String value;
  final String placeholder;
  final Widget leading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final empty = value.isEmpty;
    return Semantics(
      button: true,
      child: Material(
        color: Colors.white,
        elevation: 6,
        shadowColor: const Color(0x6604123A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
              color: empty ? _kYellow : Colors.white, width: empty ? 3 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          splashColor: const Color(0x332B7FFF),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: SizedBox(
            height: 66,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 12, 0),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      empty ? placeholder : value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text(16, FontWeight.w700,
                          empty ? const Color(0x9904123A) : _kInk),
                    ),
                  ),
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                        color: _kBlue, shape: BoxShape.circle),
                    child: const Icon(Icons.expand_more_rounded,
                        color: Colors.white, size: 26),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// 1 · Hello : langue et genre
// ════════════════════════════════════════════════════════════════════════════

/// « Bonjour » qui change de langue : on n'a pas encore choisi la sienne.
class _Greeting extends StatefulWidget {
  const _Greeting();

  @override
  State<_Greeting> createState() => _GreetingState();
}

class _GreetingState extends State<_Greeting> {
  static const _words = <(String, String)>[
    ('Bon', 'jour'),
    ('Hel', 'lo'),
    ('Ho', 'la'),
    ('Ci', 'ao'),
    ('こん', 'にちは'),
    ('O', 'lá'),
    ('Hal', 'lo'),
  ];
  int _i = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 1800), (_) {
      if (mounted) setState(() => _i = (_i + 1) % _words.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = _words[_i];
    return SizedBox(
      height: 62,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: FittedBox(
          key: ValueKey(_i),
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            textDirection: TextDirection.ltr,
            children: [
              Text(w.$1, style: _display(44)),
              const SizedBox(width: 4),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
                decoration: BoxDecoration(
                  color: _kYellow,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(w.$2, style: _display(44, _kInk)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class OnbHello extends StatelessWidget {
  const OnbHello({
    super.key,
    required this.language,
    required this.gender,
    required this.onLanguage,
    required this.onGender,
  });

  /// Code du sélecteur (« pt-BR » compris), ou null.
  final String? language;
  final String? gender;
  final ValueChanged<String> onLanguage;
  final ValueChanged<String> onGender;

  @override
  Widget build(BuildContext context) {
    final lang = interfaceLanguages.where((l) => l.code == language);
    final current = lang.isEmpty ? null : lang.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Greeting(),
        const SizedBox(height: 12),
        Text(AppStrings.t('onb_before_start'),
            textAlign: TextAlign.center, style: _text(17, FontWeight.w500)),
        const SizedBox(height: 26),
        _Label(AppStrings.t('onb_language_title')),
        OnbSelectBox(
          value: current?.label ?? '',
          placeholder: AppStrings.t('onb_language_picker_label'),
          leading: current == null
              ? const Icon(Icons.language_rounded, color: _kBlue, size: 26)
              : Text(current.flag, style: const TextStyle(fontSize: 24)),
          onTap: () async {
            final picked = await _pickLanguage(context, language);
            if (picked != null) onLanguage(picked);
          },
        ),
        _Help(AppStrings.t('onb_lang_help')),
        const SizedBox(height: 26),
        _Label(AppStrings.t('onb_gender_q')),
        Row(
          children: [
            for (final (value, key) in const [
              ('f', 'onb_gender_female'),
              ('m', 'onb_gender_male'),
              ('x', 'onb_gender_neutral'),
            ]) ...[
              if (value != 'f') const SizedBox(width: 8),
              Expanded(
                child: _GenderButton(
                  label: AppStrings.t(key),
                  selected: gender == value,
                  onTap: () => onGender(value),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _GenderButton extends StatelessWidget {
  const _GenderButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: selected ? Colors.white : const Color(0x24FFFFFF),
            shape: StadiumBorder(
              side: BorderSide(
                  color: selected ? Colors.white : const Color(0x4DFFFFFF)),
            ),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () {
                HapticFeedback.selectionClick();
                onTap();
              },
              child: Container(
                height: 60,
                width: double.infinity,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                // Les mots longs tiennent sur deux lignes.
                child: Text(
                  label,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  style: _text(14, selected ? FontWeight.w700 : FontWeight.w500,
                          selected ? _kInk : Colors.white)
                      .copyWith(height: 1.15),
                ),
              ),
            ),
          ),
          if (selected) const PositionedDirectional(
            top: -5,
            end: 10,
            child: _Check(size: 20, ring: true),
          ),
        ],
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check({required this.size, this.ring = false});

  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: _kYellow,
          shape: BoxShape.circle,
          border: ring ? Border.all(color: _kBlue, width: 2) : null,
        ),
        child: Icon(Icons.check_rounded, size: size * 0.65, color: _kInk),
      );
}

/// Le choix de la langue : chaque langue est une case.
Future<String?> _pickLanguage(BuildContext context, String? current) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
    ),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
          children: [
            Text(AppStrings.t('onb_language_picker_label'),
                textAlign: TextAlign.center,
                style: _display(18, _kInk)),
            const SizedBox(height: 14),
            for (final l in interfaceLanguages)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OnbChoiceTile(
                  leading:
                      Text(l.flag, style: const TextStyle(fontSize: 24)),
                  label: l.label,
                  selected: l.code == current,
                  onTap: () => Navigator.of(ctx).pop(l.code),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Une case à toucher dans une liste claire (langue, pays).
class OnbChoiceTile extends StatelessWidget {
  const OnbChoiceTile({
    super.key,
    required this.leading,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Widget leading;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? const Color(0xFFE7F0FF) : const Color(0xFFF5F7FC),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: selected ? _kBlue : const Color(0x2904123A),
            width: selected ? 2.5 : 1.2,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          splashColor: const Color(0x402B7FFF),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(
                  child: Text(label,
                      style: _text(15.5, FontWeight.w700, _kInk)),
                ),
                // Un rond à cocher : c'est bien un choix.
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? _kBlue : Colors.transparent,
                    border: Border.all(
                      color: selected ? _kBlue : const Color(0x4D04123A),
                      width: 2,
                    ),
                  ),
                  child: selected
                      ? const Icon(Icons.check_rounded,
                          size: 15, color: Colors.white)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// 2 · Créons ton compte
// ════════════════════════════════════════════════════════════════════════════

class OnbAccount extends StatelessWidget {
  const OnbAccount({
    super.key,
    required this.nameCtrl,
    required this.country,
    required this.locating,
    required this.onPickCountry,
    required this.onLocate,
    required this.onSubmit,
  });

  final TextEditingController nameCtrl;
  final String country;
  final bool locating;
  final VoidCallback onPickCountry;
  final VoidCallback onLocate;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final iso = countryIso2For(country);
    final shown = iso.isEmpty ? country : countryNameForIso(iso);
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: c, width: w),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OnbTitle(AppStrings.t('onb_account_title'), size: 30),
        const SizedBox(height: 26),
        _Label(AppStrings.t('onb_first_name_q')),
        TextField(
          controller: nameCtrl,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => onSubmit(),
          cursorColor: _kBlue,
          style: _text(17, FontWeight.w700, _kInk),
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            hintText: AppStrings.t('onb_first_name_hint'),
            hintStyle: _text(16, FontWeight.w500, const Color(0x8004123A)),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
            border: border(Colors.white),
            enabledBorder: border(Colors.white),
            focusedBorder: border(_kYellow, 3),
          ),
        ),
        const SizedBox(height: 26),
        _Label(AppStrings.t('onb_country_q')),
        OnbSelectBox(
          value: shown,
          placeholder: AppStrings.t('onb_pick_country'),
          leading: country.isEmpty
              ? const Icon(Icons.public_rounded, color: _kBlue, size: 26)
              : RoundFlag(country: country, size: 28),
          onTap: onPickCountry,
        ),
        const SizedBox(height: 10),
        Material(
          color: const Color(0x24FFFFFF),
          shape: const StadiumBorder(
              side: BorderSide(color: Color(0x4DFFFFFF))),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: locating ? null : onLocate,
            child: SizedBox(
              height: 60,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (locating)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  else
                    const Icon(Icons.my_location_rounded,
                        size: 22, color: Colors.white),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      AppStrings.t('onb_locate_me'),
                      overflow: TextOverflow.ellipsis,
                      style: _text(15, FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        _Help(AppStrings.t('onb_country_privacy')),
      ],
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// 3 · Ce qui te définit
// ════════════════════════════════════════════════════════════════════════════

class OnbPersona extends StatelessWidget {
  const OnbPersona({super.key, required this.selected, required this.onSelect});

  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        OnbTitle(AppStrings.t('onb_def_title'),
            subtitle: AppStrings.t('onb_def_sub')),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final c in kPersonaCategories)
              _PersonaChip(
                label: '${c.emoji} ${personaCategoryLabel(c.label)}',
                selected: selected == c.label,
                onTap: () => onSelect(c.label),
              ),
          ],
        ),
      ],
    );
  }
}

class _PersonaChip extends StatelessWidget {
  const _PersonaChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? Colors.white : const Color(0x24FFFFFF),
        shape: StadiumBorder(
          side: BorderSide(
              color: selected ? Colors.white : const Color(0x4DFFFFFF)),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: SizedBox(
            height: 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text(
                          13.5,
                          selected ? FontWeight.w700 : FontWeight.w600,
                          selected ? _kInk : Colors.white),
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(width: 6),
                    const _Check(size: 17),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// 4 · La photo
// ════════════════════════════════════════════════════════════════════════════

class OnbPhoto extends StatelessWidget {
  const OnbPhoto({
    super.key,
    required this.photo,
    required this.onPick,
    required this.hideFromCountry,
    required this.onHideFromCountry,
  });

  final Uint8List? photo;
  final VoidCallback onPick;
  final bool hideFromCountry;
  final ValueChanged<bool> onHideFromCountry;

  @override
  Widget build(BuildContext context) {
    final bytes = photo;
    return Column(
      children: [
        OnbTitle(AppStrings.t('onb_add_title'),
            subtitle: AppStrings.t('onb_add_sub')),
        const SizedBox(height: 22),
        Semantics(
          button: true,
          label: AppStrings.t('onb_add_label'),
          child: GestureDetector(
            onTap: onPick,
            child: CustomPaint(
              foregroundPainter: bytes == null ? const _Dashed() : null,
              child: Container(
                width: 200,
                height: 260,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: const Color(0x1AFFFFFF),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: bytes != null
                    ? Image.memory(bytes, fit: BoxFit.cover)
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: const BoxDecoration(
                                color: _kYellow, shape: BoxShape.circle),
                            child: const Icon(Icons.add_a_photo_rounded,
                                size: 32, color: _kInk),
                          ),
                          const SizedBox(height: 12),
                          Text(AppStrings.t('onb_add_label'),
                              textAlign: TextAlign.center,
                              style: _text(14, FontWeight.w700)),
                        ],
                      ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        // Pour qui hésite à montrer son visage. Jamais cochée d'avance.
        Semantics(
          checked: hideFromCountry,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onHideFromCountry(!hideFromCountry),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _kInk.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: _kYellow.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: hideFromCountry ? _kYellow : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _kYellow, width: 2),
                    ),
                    child: hideFromCountry
                        ? const Icon(Icons.check_rounded,
                            size: 18, color: _kInk)
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      AppStrings.t('onb_add_invisible'),
                      style: _text(12.5, FontWeight.w700)
                          .copyWith(color: _kYellow),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Dashed extends CustomPainter {
  const _Dashed();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1), const Radius.circular(29)));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xA6FFFFFF);
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 14) {
        canvas.drawPath(metric.extractPath(d, d + 8), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashed old) => false;
}

// ════════════════════════════════════════════════════════════════════════════
// 4 ter · Ton compte est créé
// ════════════════════════════════════════════════════════════════════════════

class OnbSuccess extends StatefulWidget {
  const OnbSuccess({super.key, required this.onOk});

  final VoidCallback onOk;

  @override
  State<OnbSuccess> createState() => _OnbSuccessState();
}

class _OnbSuccessState extends State<OnbSuccess>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  )..forward();

  @override
  void initState() {
    super.initState();
    HapticFeedback.mediumImpact();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// La coche : 0 → 1,15 → 1.
  double _pop(double t) => t < 0.6
      ? 1.15 * Curves.easeOut.transform(t / 0.6)
      : 1.15 - 0.15 * Curves.easeInOut.transform((t - 0.6) / 0.4);

  @override
  Widget build(BuildContext context) {
    // (décalage x, y depuis le centre, taille, couleur)
    const dots = <(double, double, double, Color)>[
      (-87, -65, 10, _kYellow),
      (88, -80, 7, Colors.white),
      (-97, 13, 6, _kCyan),
      (100, 11, 9, _kYellow),
      (-66, 90, 7, Colors.white),
      (77, 91, 6, _kYellow),
    ];
    return Column(
      children: [
        SizedBox(
          width: 220,
          height: 190,
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final t = _c.value;
              final spread = Curves.easeOutCubic.transform(t);
              Widget ring(double size, double alpha) => Container(
                    width: size * (0.6 + 0.4 * spread),
                    height: size * (0.6 + 0.4 * spread),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _kYellow.withValues(alpha: alpha),
                        width: 1.5,
                      ),
                    ),
                  );
              return Stack(
                alignment: Alignment.center,
                children: [
                  ring(170, 0.35),
                  ring(140, 0.6),
                  for (final (x, y, size, color) in dots)
                    Transform.translate(
                      offset: Offset(x * spread, y * spread),
                      child: Container(
                        width: size,
                        height: size,
                        decoration: BoxDecoration(
                            color: color, shape: BoxShape.circle),
                      ),
                    ),
                  Transform.scale(
                    scale: _pop(t),
                    child: Container(
                      width: 112,
                      height: 112,
                      decoration: const BoxDecoration(
                        color: _kYellow,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Color(0x7304123A),
                            blurRadius: 34,
                            offset: Offset(0, 14),
                          ),
                        ],
                      ),
                      child: const Icon(Icons.check_rounded,
                          size: 70, color: _kInk),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        OnbTitle(AppStrings.t('onb_success_title')),
        const SizedBox(height: 12),
        Text(AppStrings.t('onb_success_welcome'),
            textAlign: TextAlign.center, style: _text(17)),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: const Color(0x29FFFFFF),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: const Color(0x4DFFFFFF)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.photo_camera_rounded,
                  size: 18, color: _kYellow),
              const SizedBox(width: 8),
              Flexible(
                child: Text(AppStrings.t('onb_success_photo'),
                    style: _text(13, FontWeight.w700)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        SizedBox(
          width: double.infinity,
          child: OnbButton(
              label: AppStrings.t('onb_ok'), onTap: widget.onOk),
        ),
      ],
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// 5 · Le pays rêvé
// ════════════════════════════════════════════════════════════════════════════

/// Les pays ouverts de l'app (jamais les pays verrouillés), dans l'ordre de la
/// maquette.
const List<String> _kDreamOrder = [
  'jp', 'kr', 'br', 'es', 'fr', 'de', 'ca', 'be', 'se', 'ar', 'co', 'ph',
];

class OnbDream extends StatelessWidget {
  const OnbDream({super.key, required this.selected, required this.onSelect});

  /// `dbName` du pays choisi, ou null.
  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final countries = [
      for (final code in _kDreamOrder)
        for (final c in kGlobeCountries.values)
          if (c.code == code) c,
    ];
    return Column(
      children: [
        Text(
          AppStrings.t('onb_dream_last').toUpperCase(),
          textAlign: TextAlign.center,
          style: GoogleFonts.ibmPlexMono(
            fontSize: 11,
            letterSpacing: 1,
            color: const Color(0xD9FFFFFF),
          ),
        ),
        const SizedBox(height: 14),
        OnbTitle(AppStrings.t('onb_dream_title')),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, box) {
            final width = math.max(0.0, (box.maxWidth - 16) / 3);
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in countries)
                  _DreamTile(
                    width: width.floorToDouble(),
                    dbName: c.dbName,
                    name: countryNameForIso(c.code),
                    selected: selected == c.dbName,
                    onTap: () => onSelect(c.dbName),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _DreamTile extends StatelessWidget {
  const _DreamTile({
    required this.width,
    required this.dbName,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final double width;
  final String dbName;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: SizedBox(
        width: width,
        height: 84,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            Material(
              color: selected ? Colors.white : const Color(0x24FFFFFF),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color: selected ? _kYellow : const Color(0x4DFFFFFF),
                  width: selected ? 3 : 1,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () {
                  HapticFeedback.selectionClick();
                  onTap();
                },
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    RoundFlag(country: dbName, size: 30),
                    const SizedBox(height: 7),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          name,
                          style: _text(
                              12.5,
                              selected ? FontWeight.w700 : FontWeight.w600,
                              selected ? _kInk : Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (selected)
              const PositionedDirectional(
                top: -5,
                end: -3,
                child: _Check(size: 22, ring: true),
              ),
          ],
        ),
      ),
    );
  }
}
