import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../services/app_strings.dart';
import '../theme/swayco_theme.dart';
import 'popup_kit.dart' show popupDisplay;

const Color _kInk = Color(0xFF04123A);
const Color _kYellow = Color(0xFFF4FF1F);
const Color _kBlue = Color(0xFF2B7FFF);
const Color _kCyan = Color(0xFF18DDEA);
const Color _kBlueDeep = Color(0xFF1F5EFF);

/// La limite des nouvelles personnes du jour (maquette « Popup Limite Contacts
/// 8c »). `true` : la personne veut passer en Pro. « Attendre demain », le voile
/// ou le retour : `false`.
Future<bool> showNewContactLimitDialog(
  BuildContext context, {
  required String name,
  required int limit,
}) async {
  HapticFeedback.lightImpact();
  final goPro = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    // Le voile flouté est dessiné par le pop-up lui-même.
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (ctx, _, _) => Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(ctx).pop(false),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
              child: const ColoredBox(color: Color(0x9E040A1E)),
            ),
          ),
        ),
        NewContactLimitCard(
          name: name,
          limit: limit,
          onChoice: (pro) => Navigator.of(ctx).pop(pro),
        ),
      ],
    ),
    transitionBuilder: (ctx, anim, _, child) =>
        FadeTransition(opacity: anim, child: child),
  );
  return goPro ?? false;
}

/// La carte du pop-up.
class NewContactLimitCard extends StatelessWidget {
  const NewContactLimitCard({
    super.key,
    required this.name,
    required this.limit,
    required this.onChoice,
  });

  /// La personne à qui on voulait écrire ; vide : titre sans prénom.
  final String name;
  final int limit;
  final ValueChanged<bool> onChoice;

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final ink = light ? _kInk : const Color(0xFFF5F7FF);
    final mute = ink.withValues(alpha: light ? 0.68 : 0.75);
    final words = name.trim().split(RegExp(r'\s+'));
    final first = words.first;
    final body = TextStyle(color: mute, fontSize: 14, height: 1.5);

    return Directionality(
      textDirection: AppStrings.currentBcp47.value == 'ar'
          ? TextDirection.rtl
          : TextDirection.ltr,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 360),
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
                        ),
                  borderRadius: BorderRadius.circular(28),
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
                  child: Stack(
                    children: [
                      const Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 120,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: Alignment.topCenter,
                              radius: 1,
                              colors: [
                                Color(0x992B7FFF),
                                Color(0x2418DDEA),
                                Color(0x001F5EFF),
                              ],
                              stops: [0, 0.42, 0.75],
                              transform: _Ellipse(),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 28, 22, 22),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 56,
                              height: 56,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [_kBlueDeep, _kBlue, _kCyan],
                                ),
                              ),
                              child: const Icon(Icons.group_rounded,
                                  size: 28, color: Colors.white),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: Text(
                                first.isEmpty
                                    ? AppStrings.t('new_contacts_title_noname')
                                    : AppStrings.t('new_contacts_title',
                                        args: {'name': first}),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: popupDisplay(
                                  fontSize: 20,
                                  letterSpacing: -0.6,
                                  height: 1.25,
                                  color: ink,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            // Une barre par personne contactée : toutes pleines.
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < limit; i++)
                                  Container(
                                    width: 20,
                                    height: 6,
                                    margin: EdgeInsetsDirectional.only(
                                        start: i == 0 ? 0 : 6),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(99),
                                      gradient: const LinearGradient(
                                          colors: [_kBlue, _kCyan]),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              AppStrings.t('new_contacts_body',
                                  args: {'n': '$limit'}),
                              textAlign: TextAlign.center,
                              style: body,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              AppStrings.t('new_contacts_note'),
                              textAlign: TextAlign.center,
                              style: body.copyWith(
                                  color: ink, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 20),
                            _Button(
                              label: AppStrings.t('new_contacts_cta'),
                              icon: Icons.workspace_premium_rounded,
                              fill: _kYellow,
                              ink: _kInk,
                              onTap: () => onChoice(true),
                            ),
                            const SizedBox(height: 8),
                            _Button(
                              label: AppStrings.t('new_contacts_later'),
                              outline:
                                  ink.withValues(alpha: light ? 0.25 : 0.28),
                              ink: ink,
                              onTap: () => onChoice(false),
                            ),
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
      ),
    );
  }
}

/// Le halo : un rayon étiré à 120 % de la largeur, haut comme sa boîte.
class _Ellipse extends GradientTransform {
  const _Ellipse();

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    // Un rayon 1 vaut le petit côté ; on l'étire en largeur autour du centre.
    final sx = 1.2 * bounds.width / bounds.shortestSide;
    final cx = bounds.center.dx;
    return Matrix4.identity()
      ..setEntry(0, 0, sx)
      ..setEntry(0, 3, cx * (1 - sx));
  }
}

class _Button extends StatelessWidget {
  const _Button({
    required this.label,
    required this.ink,
    required this.onTap,
    this.icon,
    this.fill,
    this.outline,
  });

  final String label;
  final Color ink;
  final IconData? icon;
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
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(99),
            border: outline == null
                ? null
                : Border.all(color: outline!, width: 1.5),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19, color: ink),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: ink, fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
