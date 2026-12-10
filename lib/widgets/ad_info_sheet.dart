import 'package:flutter/material.dart';
import './tap_pad.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_strings.dart';
import '../theme/swayco_theme.dart';
import 'popup_kit.dart';

const _kInfoSeenKey = 'ad_info_sheet_seen';
/// Appelée juste après une pub regardée en entier : la première fois, la
/// feuille « comment passer les pubs ».
Future<void> showAfterAdSheet(BuildContext context) async {
  final SharedPreferences p;
  try {
    p = await SharedPreferences.getInstance();
  } catch (_) {
    return;
  }
  if (!context.mounted) return;
  if (p.getBool(_kInfoSeenKey) ?? false) return;
  await p.setBool(_kInfoSeenKey, true);
  if (!context.mounted) return;
  await _show(context, const _AdInfoSheet());
}
Future<T?> _show<T>(BuildContext context, Widget sheet) =>
    showModalBottomSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: PopupTokens.scrim,
      isScrollControlled: true,
      builder: (_) => sheet,
    );

class _SheetShell extends StatelessWidget {
  const _SheetShell({
    required this.title,
    required this.body,
    required this.ctaLabel,
    required this.onCta,
    this.extra,
  });

  final String title;
  final Widget body;
  final Widget? extra;
  final String ctaLabel;
  final VoidCallback onCta;

  @override
  Widget build(BuildContext context) {
    return PopupSurface(
      sheet: true,
      washHeight: 140,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  const PopupHandle(),
                  Align(
                    alignment: Alignment.centerRight,
                    child: PadTap(
                      onTap: () => Navigator.of(context).pop(),
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: PopupTokens.ghost,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          color: SC.fgA(0.7),
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              PopupTitle(title, fontSize: 21),
              const SizedBox(height: 12),
              body,
              if (extra != null) ...[const SizedBox(height: 18), extra!],
              const SizedBox(height: 22),
              PopupButton(label: ctaLabel, height: 54, onPressed: onCta),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdInfoSheet extends StatelessWidget {
  const _AdInfoSheet();

  @override
  Widget build(BuildContext context) {
    return _SheetShell(
      title: AppStrings.t('ad_info_title'),
      body: PopupBody(AppStrings.t('ad_info_body')),
      extra: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _SkipIcon(Icons.keyboard_double_arrow_right_rounded),
          _SkipIcon(Icons.last_page_rounded),
          _SkipIcon(Icons.close_rounded),
          _SkipIcon(Icons.skip_next_rounded),
        ],
      ),
      ctaLabel: 'OK',
      onCta: () => Navigator.of(context).pop(),
    );
  }
}

class _SkipIcon extends StatelessWidget {
  const _SkipIcon(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: PopupTokens.ghost,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PopupTokens.ghostBorder),
      ),
      child: Icon(icon, color: SC.fg, size: 20),
    );
  }
}
