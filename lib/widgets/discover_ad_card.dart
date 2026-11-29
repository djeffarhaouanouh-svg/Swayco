import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../services/ad_service.dart';
import '../services/app_strings.dart';
import '../theme/swayco_theme.dart';

/// A sponsored card dropped into the Discover feed every few cards: the same
/// blue glass frame as a profile card, holding one medium-rectangle AdMob
/// banner, clearly labelled "Publicité". The feed scrolls past it.
///
/// Never blocks the feed: if the banner hasn't loaded after a few seconds, or
/// fails, [onDone] fires and the card disappears.
class DiscoverAdCard extends StatefulWidget {
  const DiscoverAdCard({super.key, required this.onDone});

  /// Called when the card should go away (no ad to show).
  final VoidCallback onDone;

  @override
  State<DiscoverAdCard> createState() => _DiscoverAdCardState();
}

class _DiscoverAdCardState extends State<DiscoverAdCard> {
  static const _loadTimeout = Duration(seconds: 6);

  BannerAd? _banner;
  bool _loaded = false;
  bool _gaveUp = false;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    final unit = AdService.bannerAdUnitId;
    if (unit == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _giveUp());
      return;
    }
    _banner = BannerAd(
      adUnitId: unit,
      size: AdSize.mediumRectangle,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          _timeout?.cancel();
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('DiscoverAdCard: banner failed to load: $error');
          ad.dispose();
          _banner = null;
          _giveUp();
        },
      ),
    )..load();
    _timeout = Timer(_loadTimeout, () {
      if (!_loaded) _giveUp();
    });
  }

  void _giveUp() {
    if (_gaveUp || !mounted) return;
    _gaveUp = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _banner?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final banner = _banner;
    final light = SC.light;
    // Le cadre des cartes de profil du fil, et leur fond bleu nuit.
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: light ? const Color(0x0D04123A) : const Color(0x12FFFFFF),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(
          color: light ? const Color(0x1F04123A) : const Color(0x29FFFFFF),
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: light
                ? const [Color(0xFFFFFFFF), Color(0xFFE4EDFF)]
                : const [Color(0xFF26304F), Color(0xFF0D1A3A)],
          ),
        ),
        child: Stack(
          children: [
            Center(
              child: banner != null && _loaded
                  ? SizedBox(
                      width: banner.size.width.toDouble(),
                      height: banner.size.height.toDouble(),
                      child: AdWidget(ad: banner),
                    )
                  : SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: SC.fgA(0.24),
                      ),
                    ),
            ),
            Positioned(
              top: 12,
              left: 12,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: light
                      ? const Color(0x1404123A)
                      : const Color(0x24FFFFFF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: light
                        ? const Color(0x2404123A)
                        : const Color(0x38FFFFFF),
                  ),
                ),
                child: Text(
                  AppStrings.t('ad_label'),
                  style: TextStyle(
                    color: light ? const Color(0xFF04123A) : Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
