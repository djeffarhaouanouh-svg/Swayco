import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/cached_image.dart';
import '../services/profile_cache.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/ad_service.dart';
import '../services/analytics.dart';
import '../services/app_strings.dart';
import '../services/swayco_sounds.dart';
import '../services/device_id.dart';
import '../services/locations.dart';
import '../services/profile_api.dart';
import '../services/revenue_cat.dart';
import '../services/stripe_api.dart';
import '../theme/swayco_theme.dart';
import '../widgets/purchase_failure_sheets.dart';
import '../widgets/popup_kit.dart';
import '../widgets/sparkles.dart';
import '../services/new_contacts.dart';
import '../widgets/paywall_kit.dart';
import '../widgets/profile_views_kit.dart' show VisitorFace;

/// Les paywalls montent du bas, plein écran ; la croix les ferme.
Future<void> _pushPaywall(BuildContext context, Widget screen) {
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      fullscreenDialog: true,
      pageBuilder: (_, _, _) => screen,
      transitionsBuilder: (_, anim, _, child) => SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
            .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: child,
      ),
    ),
  );
}

/// Le paywall simple « Swayco Pro ». Un compte déjà Pro peut l'ouvrir aussi :
/// le bouton « Pro » de Discover et « Mon abonnement » ne restent jamais muets.
///
/// [source] : d'où on l'ouvre (`discover_bar`, `settings`, la limite des
/// nouvelles personnes…). Il part dans l'événement `paywall_vue`, pour savoir
/// QUEL écran amène les gens ici.
Future<void> showPaywallSheet(
  BuildContext context, {
  String source = 'unknown',
}) {
  return _pushPaywall(context, _SimplePaywall(source: source));
}

/// L'aperçu de mon profil, Gratuit / Pro (depuis le profil).
Future<void> showProPreviewPaywall(
  BuildContext context, {
  String source = 'unknown',
}) async {
  if (RevenueCat.proActive.value) return;
  await _pushPaywall(context, _ProPreviewPaywall(source: source));
}

/// « Qui a vu ton profil », avec les visages floutés de [viewers].
Future<void> showViewsPaywall(
  BuildContext context, {
  required List<RemoteProfile> viewers,
}) async {
  if (RevenueCat.proActive.value) return;
  await _pushPaywall(context, _ViewsPaywall(viewers: viewers));
}

/// L'offre Boost : 24 h en tête de Discover, achat unique. [onPurchased] runs
/// once the store confirmed (the webhook credits the Boost a few seconds later).
Future<void> showBoostPaywall(
  BuildContext context, {
  required Future<void> Function() onPurchased,
}) {
  return _pushPaywall(context, _BoostPaywall(onPurchased: onPurchased));
}

/// La feuille « Débloquer tous les messages » : un abonnement Pro (ouvre tout)
/// ou une pub ([onWatchAd], lancée après la fermeture de la feuille : elle ouvre
/// UNE conversation). [senders] donne les drapeaux.
Future<void> showMessagesProSheet(
  BuildContext context, {
  required List<RemoteProfile?> senders,
  required VoidCallback onWatchAd,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor:
        SC.light ? const Color(0x4D04123A) : const Color(0x99040A1E),
    builder: (_) => _MessagesSheet(senders: senders, onWatchAd: onWatchAd),
  );
}
// ══════════════════════════════════════════════════════════════════════════
// Shared purchase logic — identical for both paywalls.
// ══════════════════════════════════════════════════════════════════════════

mixin _PaywallPurchase<T extends StatefulWidget> on State<T> {
  /// Backend tier the web Stripe checkout sells for the Pro plan.
  static const String _stripeTier = 'plus';

  bool _busy = false;

  /// Mesure du paywall (`paywall_vue`, `achat_demarre`, `achat_annule`,
  /// `achat_reussi`, `achat_echoue`, `paywall_ferme`) : d'où il a été ouvert, et
  /// quelle offre.
  String paywallSource = 'unknown';
  String paywallPlan = 'pro';

  /// Depuis l'ouverture : la durée part dans `paywall_ferme` à la fermeture.
  final Stopwatch _openFor = Stopwatch()..start();

  @override
  void dispose() {
    _trackPaywall('paywall_ferme', {'seconds': _openFor.elapsed.inSeconds});
    super.dispose();
  }

  /// Un événement du paywall, avec toujours la source, l'offre, le prix affiché
  /// et l'essai gratuit s'il y en a un : c'est ce qui permet de comparer les
  /// offres et les écrans. Jamais bloquant.
  void _trackPaywall(String event, [Map<String, dynamic>? extra]) {
    try {
      Analytics.track(event, props: {
        'source': paywallSource,
        'plan': paywallPlan,
        if (_price != null) 'price': _price,
        if (_trialDays != null) 'trial_days': _trialDays,
        ...?extra,
      });
    } catch (_) {}
  }

  /// Store-localized price from RevenueCat ("8,99 €"). Null while loading,
  /// on web (Stripe shows its own price) or when the package can't load.
  String? _price;

  /// Free-trial length in days, only when the store says THIS user gets it.
  /// Null → no trial (none configured, already used, or eligibility unknown):
  /// the paywall then shows the plain price.
  int? _trialDays;

  void _loadPrice() {
    if (!RevenueCat.isSupported) return;
    RevenueCat.priceOf(RevenueCat.proPackageId).then((p) {
      if (mounted) setState(() => _price = p);
    });
    RevenueCat.trialDaysOf(RevenueCat.proPackageId).then((d) {
      if (mounted) setState(() => _trialDays = d);
    });
  }

  Future<void> _subscribe() async {
    if (_busy) return;
    setState(() => _busy = true);
    _trackPaywall('achat_demarre');
    try {
      // iOS/Android → always the native store (Stripe is forbidden there,
      // even if RevenueCat failed to configure). Web/desktop → Stripe.
      if (RevenueCat.isSupported) {
        await _subscribeViaStore();
      } else {
        await _subscribeViaStripe();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _subscribeViaStore() async {
    final outcome = await RevenueCat.purchasePackage(
      packageId: RevenueCat.proPackageId,
      entitlementId: RevenueCat.proEntitlementId,
    );
    // Le résultat est mesuré AVANT le test `mounted` : une personne qui ferme
    // l'écran pendant l'achat doit quand même compter.
    switch (outcome) {
      case PurchaseOutcome.success:
        _trackPaywall('achat_reussi');
      case PurchaseOutcome.cancelled:
        _trackPaywall('achat_annule');
      default:
        _trackPaywall('achat_echoue', {
          'outcome': outcome.name,
          'detail': RevenueCat.failureDetail(outcome),
        });
    }
    if (!mounted) return;
    if (outcome == PurchaseOutcome.success) {
      HapticFeedback.heavyImpact();
      SwaycoSounds.play(SwSound.purchase);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.t('paywall_snack_activated'))),
      );
      Navigator.of(context).maybePop();
      return;
    }
    // Échecs : une feuille qui dit ce qui s'est passé, si de l'argent a été
    // débité, et quoi faire (handoff « Échecs »). `cancelled` reste SILENCIEUX :
    // la personne a fermé la fenêtre du store.
    await showPurchaseFailure(
      context,
      outcome,
      onRetry: () {
        if (outcome == PurchaseOutcome.unavailable) {
          _loadPrice();
        }
        _subscribe();
      },
      onRestore: _restore,
      onActivated: () {
        if (!mounted) return;
        HapticFeedback.heavyImpact();
        SwaycoSounds.play(SwSound.purchase);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.t('paywall_snack_activated'))),
        );
        Navigator.of(context).maybePop();
      },
    );
  }

  Future<void> _subscribeViaStripe() async {
    final url = await StripeApi.startCheckout(_stripeTier);
    if (url == null || url.isEmpty) {
      _trackPaywall('achat_echoue', {'outcome': 'checkout_error'});
    }
    if (!mounted) return;
    if (url == null || url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.t('paywall_snack_checkout_error'))),
      );
      return;
    }
    await launchUrl(
      Uri.parse(url),
      webOnlyWindowName: '_self',
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _openExternal(String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(url)));
    }
  }

  /// Mobile → RevenueCat restore. Web → the Stripe customer portal.
  Future<void> _restore() async {
    if (RevenueCat.isSupported) {
      setState(() => _busy = true);
      final active = await RevenueCat.restoreEntitlements();
      if (!mounted) return;
      setState(() => _busy = false);
      if (active.contains(RevenueCat.proEntitlementId)) {
        HapticFeedback.heavyImpact();
        SwaycoSounds.play(SwSound.purchase);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.t('paywall_snack_restored'))),
        );
        Navigator.of(context).maybePop();
      } else {
        // 1d — « Aucun abonnement trouvé » (le chemin web garde son snackbar).
        await showNothingToRestoreSheet(context);
      }
      return;
    }
    final url = await StripeApi.openPortal();
    if (!mounted) return;
    if (url != null && url.isNotEmpty) {
      await _openExternal(url);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.t('paywall_snack_nothing_restore'))),
      );
    }
  }

  /// Where the charge lands, per platform — Apple's auto-renewal
  /// disclosure must name the billing account on the paywall itself.
  String _accountPhrase() {
    if (kIsWeb) return AppStrings.t('paywall_account_web');
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return AppStrings.t('paywall_account_apple');
      case TargetPlatform.android:
        return AppStrings.t('paywall_account_google');
      default:
        return AppStrings.t('paywall_account_other');
    }
  }

  /// Auto-renewable subscription disclosure required by App Store Guideline
  /// 3.1.2(c) — kept on both paywalls even though the mock-ups omit it.
  Widget _legalDisclosure({Color? color}) {
    final price = _price;
    final tiers = price == null
        ? 'Pro'
        : 'Pro $price${AppStrings.t('paywall_period_month')}';
    final days = _trialDays;
    return Text(
      AppStrings.t(
        // With a free trial the first charge happens when it ends, not at
        // purchase: the plain disclosure would be wrong.
        days != null && price != null ? 'paywall_legal_trial' : 'paywall_legal',
        args: {
          'tiers': tiers,
          'account': _accountPhrase(),
          if (days != null) 'days': '$days',
        },
      ),
      textAlign: TextAlign.center,
      style: TextStyle(
        color: color ?? PopupTokens.inkMuted,
        fontSize: 10,
        height: 1.35,
      ),
    );
  }

  /// "Restaurer · Conditions · Confidentialité" on ONE line.
  Widget _footer({Color? color}) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _FooterLink(AppStrings.t('paywall_restore'), _restore, color: color),
          _FooterDot(color: color),
          _FooterLink(
            AppStrings.t('paywall_terms'),
            () => _openExternal('https://www.swayco.fr/terms'),
            color: color,
          ),
          _FooterDot(color: color),
          _FooterLink(
            AppStrings.t('paywall_privacy'),
            () => _openExternal('https://www.swayco.fr/privacy'),
            color: color,
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// Paywall simple — Swayco Pro
// ══════════════════════════════════════════════════════════════════════════

/// Ce que partagent les écrans qui vendent l'abonnement : la carte d'offre, le
/// bouton et les mentions obligatoires.
mixin _ProOffer<T extends StatefulWidget> on _PaywallPurchase<T> {
  Widget _offerBlock() {
    final price = _price;
    final days = _trialDays;
    final perMonth = price == null
        ? null
        : '$price${AppStrings.t('paywall_period_month')}';
    // L'essai n'est annoncé que si la boutique l'accorde à CETTE personne.
    final trial = days != null && perMonth != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PwOffer(
          title: trial
              ? AppStrings.t('pwf_trial_title', args: {'days': '$days'})
              : 'Swayco Pro',
          detail: trial
              ? AppStrings.t('pw_trial_after', args: {'price': perMonth})
              : AppStrings.t('pwf_cancel'),
          trailing: trial ? AppStrings.t('pwf_today_free') : perMonth,
        ),
        const SizedBox(height: 14),
        PwButton(
          label: AppStrings.t(trial ? 'pwf_try' : 'pw_pro_switch'),
          busy: _busy,
          onPressed: _subscribe,
        ),
        const SizedBox(height: 10),
        // Obligations App Store 3.1.2 : la maquette les abrège, on les garde.
        _legalDisclosure(color: kPwGrey),
        const SizedBox(height: 6),
        _links(),
      ],
    );
  }

  Widget _links() => FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _FooterLink(
              AppStrings.t('paywall_terms'),
              () => _openExternal('https://www.swayco.fr/terms'),
              color: kPwGrey,
            ),
            const _FooterDot(color: kPwGrey),
            _FooterLink(
              AppStrings.t('paywall_privacy'),
              () => _openExternal('https://www.swayco.fr/privacy'),
              color: kPwGrey,
            ),
          ],
        ),
      );
}

class _SimplePaywall extends StatefulWidget {
  const _SimplePaywall({required this.source});

  /// D'où le paywall a été ouvert (voir [showPaywallSheet]).
  final String source;

  @override
  State<_SimplePaywall> createState() => _SimplePaywallState();
}

class _SimplePaywallState extends State<_SimplePaywall>
    with _PaywallPurchase, _ProOffer {
  @override
  void initState() {
    super.initState();
    paywallSource = widget.source;
    // Vu : une ouverture, avec sa source. Le prix et l'essai ne sont pas encore
    // chargés ici (ils arrivent du store) : ils sont dans les événements d'achat.
    _trackPaywall('paywall_vue');
    _loadPrice();
  }

  @override
  Widget build(BuildContext context) {
    final perks = [
      (Icons.forum_rounded, 'pw_arg_special'),
      (Icons.visibility_rounded, 'pwf_views'),
      (Icons.trending_up_rounded, 'pw_arg_visibility'),
      (Icons.local_fire_department_rounded, 'pw_arg_badge'),
      (Icons.block_rounded, 'pw_arg_less_ads'),
    ];
    return PaywallFrame(
      watermark: 'PRO',
      onClose: () => Navigator.of(context).maybePop(),
      onRestore: _restore,
      body: Column(
        children: [
          PwTitle(title: 'Swayco *Pro*', tagline: AppStrings.t('pwf_tagline')),
          const SizedBox(height: 24),
          for (final (i, perk) in perks.indexed) ...[
            if (i > 0) const SizedBox(height: 11),
            PwPerk(perk.$1, AppStrings.t(perk.$2)),
          ],
        ],
      ),
      bottom: _offerBlock(),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// 5b — Qui a vu ton profil (non Pro)
// ══════════════════════════════════════════════════════════════════════════

class _ViewsPaywall extends StatefulWidget {
  const _ViewsPaywall({required this.viewers});

  final List<RemoteProfile> viewers;

  @override
  State<_ViewsPaywall> createState() => _ViewsPaywallState();
}

class _ViewsPaywallState extends State<_ViewsPaywall>
    with _PaywallPurchase, _ProOffer {
  @override
  void initState() {
    super.initState();
    paywallSource = 'profile_views';
    _trackPaywall('paywall_vue');
    _loadPrice();
  }

  @override
  Widget build(BuildContext context) {
    final ids = <String>{};
    final faces = [
      for (final p in widget.viewers)
        if (ids.add(p.id)) p,
    ].take(4).toList();
    return PaywallFrame(
      watermark: 'PRO',
      onClose: () => Navigator.of(context).maybePop(),
      onRestore: _restore,
      body: Column(
        children: [
          PwTitle(title: 'Swayco *Pro*', tagline: AppStrings.t('pwf_interest')),
          if (faces.isNotEmpty) ...[
            const SizedBox(height: 28),
            _BlurredFaces(faces),
          ],
          const SizedBox(height: 28),
          PwPerk(
            Icons.visibility_rounded,
            AppStrings.t('pwf_views'),
            detail: AppStrings.t('pwf_views_d'),
          ),
          const SizedBox(height: 14),
          PwPerk(
            Icons.chat_bubble_rounded,
            AppStrings.t('pwf_write'),
            detail: AppStrings.t('pwf_write_d'),
          ),
        ],
      ),
      bottom: _offerBlock(),
    );
  }
}

/// Les visiteurs en noir et blanc, floutés, un cadenas au milieu.
class _BlurredFaces extends StatelessWidget {
  const _BlurredFaces(this.faces);

  final List<RemoteProfile> faces;

  static const _grey = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    const size = 64.0;
    const step = 50.0;
    return SizedBox(
      width: size + step * (faces.length - 1),
      height: 72,
      child: Stack(
        alignment: Alignment.center,
        children: [
          for (final (i, p) in faces.indexed)
            Positioned(
              left: step * i,
              top: 4,
              width: size,
              height: size,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: kPwBg,
                ),
                child: ColorFiltered(
                  colorFilter: _grey,
                  child: VisitorFace(profile: p, size: 60, blurred: true),
                ),
              ),
            ),
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0x990E0E0E),
              border: Border.all(color: const Color(0x4DFFFFFF)),
            ),
            child:
                const Icon(Icons.lock_rounded, size: 24, color: Colors.white),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// 5c — Aperçu de mon profil, Gratuit / Pro
// ══════════════════════════════════════════════════════════════════════════

class _ProPreviewPaywall extends StatefulWidget {
  const _ProPreviewPaywall({required this.source});

  final String source;

  @override
  State<_ProPreviewPaywall> createState() => _ProPreviewPaywallState();
}

class _ProPreviewPaywallState extends State<_ProPreviewPaywall>
    with _PaywallPurchase, _ProOffer {
  bool _pro = true;
  RemoteProfile? _me;

  @override
  void initState() {
    super.initState();
    paywallSource = widget.source;
    _trackPaywall('paywall_vue');
    _loadPrice();
    _loadMe();
  }

  Future<void> _loadMe() async {
    try {
      final id = await DeviceId.getOrCreate();
      // Mon profil est déjà en mémoire dans presque tous les cas : la carte
      // d'aperçu se peint tout de suite, puis se met à jour.
      final known = ProfileCache.getFull(id);
      if (known != null && mounted) setState(() => _me = known);
      final me = await ProfileApi.fetchById(id);
      if (mounted) setState(() => _me = me);
    } catch (_) {
      // The card falls back to its placeholder — nothing else depends on it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = [
      (
        Icons.forum_rounded,
        'pwf_new_people',
        _pro
            ? AppStrings.t('pwf_unlimited')
            : AppStrings.t('pwf_per_day',
                args: {'n': '${NewContacts.freeLimit}'}),
      ),
      (
        Icons.visibility_rounded,
        'pwf_views',
        AppStrings.t(_pro ? 'pw_row_visible' : 'pw_row_blurred'),
      ),
      (
        Icons.local_fire_department_rounded,
        'pw_arg_badge',
        AppStrings.t(_pro ? 'pwf_yes' : 'pwf_no'),
      ),
    ];
    return PaywallFrame(
      onClose: () => Navigator.of(context).maybePop(),
      headerCenter: _FreeProSwitch(
        pro: _pro,
        onChanged: (v) => setState(() => _pro = v),
      ),
      body: Column(
        children: [
          _PreviewCard(me: _me, pro: _pro),
          const SizedBox(height: 16),
          PwHighlight(
            AppStrings.t(_pro ? 'pwf_mine_pro' : 'pwf_mine_free'),
            style: popupDisplay(
              fontSize: 26,
              letterSpacing: -1,
              height: 1.15,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) const SizedBox(height: 8),
            _CompareRow(
              icon: row.$1,
              label: AppStrings.t(row.$2),
              value: row.$3,
              pro: _pro,
            ),
          ],
        ],
      ),
      bottom: _offerBlock(),
    );
  }
}

/// La bascule : l'option active est jaune.
class _FreeProSwitch extends StatelessWidget {
  const _FreeProSwitch({required this.pro, required this.onChanged});

  final bool pro;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(String label, bool active, bool value) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            decoration: BoxDecoration(
              color: active ? kPwYellow : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: active ? kPwBg : kPwGrey,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0x1AFFFFFF),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0x29FFFFFF)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          option(AppStrings.t('pw_free'), !pro, false),
          option('Pro', pro, true),
        ],
      ),
    );
  }
}

/// Ma carte Discover, penchée de −3° ; en Pro : contour jaune et « POPULAIRE ».
class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.me, required this.pro});

  final RemoteProfile? me;
  final bool pro;

  String get _photo {
    final p = me;
    if (p == null) return '';
    for (final u in p.photos) {
      if (u.isNotEmpty) return u;
    }
    if (p.discoverPhotoUrl.isNotEmpty) return p.discoverPhotoUrl;
    return p.avatarUrl;
  }

  @override
  Widget build(BuildContext context) {
    final p = me;
    final you = AppStrings.t('pw_you');
    final title = p?.age != null ? '$you, ${p!.age}' : you;
    final place = p == null
        ? ''
        : (p.city.trim().isNotEmpty ? p.city.trim() : p.country.trim());
    final photo = _photo;
    return Transform.rotate(
      angle: -3 * math.pi / 180,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: 140,
        height: 180,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: pro ? kPwYellow : const Color(0x29FFFFFF),
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: kPwYellow.withValues(alpha: pro ? 0.55 : 0),
              blurRadius: 50,
              spreadRadius: -8,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(25),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFF3A3A40)),
              if (photo.isNotEmpty)
                Image(
                  image: cachedImage(photo),
                  fit: BoxFit.cover,
                  alignment: const Alignment(0, -0.4),
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0xCC000000)],
                    stops: [0.5, 1],
                  ),
                ),
              ),
              if (pro)
                Positioned(
                  top: 10,
                  left: 10,
                  right: 10,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: kPwYellow,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          AppStrings.t('paywall_popular').toUpperCase(),
                          style: const TextStyle(
                            color: kPwBg,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 14,
                right: 10,
                bottom: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: popupDisplay(
                        fontSize: 18,
                        letterSpacing: -0.5,
                        color: Colors.white,
                      ),
                    ),
                    if (place.isNotEmpty)
                      Text(
                        place,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xD9FFFFFF),
                          fontSize: 12.5,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompareRow extends StatelessWidget {
  const _CompareRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.pro,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool pro;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x24FFFFFF)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0x1AFFFFFF),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(icon, size: 20, color: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            value,
            style: TextStyle(
              color: pro ? kPwYellow : kPwGrey,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// Yellow pill, 64 high: "Activer Pro" over "8,99 €/mois · résiliable…".
class _TwoLineCta extends StatelessWidget {
  const _TwoLineCta({
    required this.title,
    required this.subtitle,
    required this.busy,
    required this.onPressed,
  });

  final String title;
  final String subtitle;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cta = SizedBox(
      height: 64,
      width: double.infinity,
      child: FilledButton(
        onPressed: busy ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: SC.accent,
          foregroundColor: SC.onAccent,
          disabledBackgroundColor: SC.accent.withValues(alpha: 0.6),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 20),
        ),
        child: busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: SC.onAccent,
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: popupDisplay(fontSize: 15, color: SC.onAccent),
                  ),
                  const SizedBox(height: 1),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      subtitle,
                      maxLines: 1,
                      style: const TextStyle(
                        color: SC.onAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
    if (!SC.light) return cta;
    // En clair : ombre jaune sous la pilule.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: SC.accent.withValues(alpha: 0.55),
            blurRadius: 28,
            spreadRadius: -8,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: cta,
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// 5a — Boost 24 h, achat unique
// ══════════════════════════════════════════════════════════════════════════

class _BoostPaywall extends StatefulWidget {
  const _BoostPaywall({required this.onPurchased});

  final Future<void> Function() onPurchased;

  @override
  State<_BoostPaywall> createState() => _BoostPaywallState();
}

class _BoostPaywallState extends State<_BoostPaywall> {
  bool _busy = false;
  String? _price;
  final Stopwatch _openFor = Stopwatch()..start();

  @override
  void dispose() {
    _trackBoost('paywall_ferme', {'seconds': _openFor.elapsed.inSeconds});
    super.dispose();
  }

  /// Mesure du Boost : mêmes noms d'événements que le Pro, plan `boost`.
  void _trackBoost(String event, [Map<String, dynamic>? extra]) {
    try {
      Analytics.track(event, props: {
        'source': 'boost',
        'plan': 'boost',
        if (_price != null) 'price': _price,
        ...?extra,
      });
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _trackBoost('paywall_vue');
    if (RevenueCat.isSupported) {
      RevenueCat.priceOf(RevenueCat.boostPackageId).then((p) {
        if (mounted) setState(() => _price = p);
      });
    }
  }

  Future<void> _buy() async {
    if (_busy) return;
    setState(() => _busy = true);
    _trackBoost('achat_demarre');
    final outcome = await RevenueCat.purchaseConsumable(
      RevenueCat.boostPackageId,
    );
    switch (outcome) {
      case PurchaseOutcome.success:
      case PurchaseOutcome.pendingActivation:
        _trackBoost('achat_reussi');
      case PurchaseOutcome.cancelled:
        _trackBoost('achat_annule');
      default:
        _trackBoost('achat_echoue', {
          'outcome': outcome.name,
          'detail': RevenueCat.failureDetail(outcome),
        });
    }
    if (!mounted) return;
    setState(() => _busy = false);
    // Succès : le snackbar du Boost (et `pendingActivation`, ici sans objet :
    // le Boost est un achat à l'unité crédité par le webhook, pas un droit).
    if (outcome == PurchaseOutcome.success ||
        outcome == PurchaseOutcome.pendingActivation) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 4),
          content: Text(AppStrings.t('boost_snack_success')),
        ),
      );
    } else {
      // Échecs (1a, 1b, réseau) : la même feuille que le paywall Pro.
      // `cancelled` ne montre rien.
      await showPurchaseFailure(context, outcome, onRetry: _buy);
      return;
    }
    if (outcome == PurchaseOutcome.success) {
      HapticFeedback.heavyImpact();
      SwaycoSounds.play(SwSound.boost);
      Navigator.of(context).maybePop();
      await widget.onPurchased();
    }
  }

  Future<void> _openExternal(String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(url)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final price = _price;
    final rows = [
      (Icons.trending_up_rounded, 'pwf_b1', 'pwf_b1d'),
      (Icons.favorite_rounded, 'pwf_b2', 'pwf_b2d'),
      (Icons.schedule_rounded, 'pwf_b3', 'pwf_b3d'),
      (Icons.block_rounded, 'pwf_b4', 'pwf_b4d'),
    ];
    return PaywallFrame(
      watermark: '24H',
      onClose: () => Navigator.of(context).maybePop(),
      body: Column(
        children: [
          PwTitle(
            title: AppStrings.t('pwf_boost_title'),
            tagline: AppStrings.t('pwf_unlock'),
          ),
          const SizedBox(height: 28),
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) const SizedBox(height: 14),
            PwPerk(row.$1, AppStrings.t(row.$2), detail: AppStrings.t(row.$3)),
          ],
        ],
      ),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PwOffer(
            title: AppStrings.t('pwf_hours'),
            detail: AppStrings.t('pwf_b4d'),
            trailing: price,
          ),
          const SizedBox(height: 14),
          PwButton(
            label: price == null
                ? AppStrings.t('boost_my_profile')
                : AppStrings.t('pwf_boost_for', args: {'price': price}),
            busy: _busy,
            onPressed: _buy,
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: Text(
              AppStrings.t('pw_later'),
              style: const TextStyle(
                color: kPwGrey,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _FooterLink(
                  AppStrings.t('paywall_terms'),
                  () => _openExternal('https://www.swayco.fr/terms'),
                  color: kPwGrey,
                ),
                const _FooterDot(color: kPwGrey),
                _FooterLink(
                  AppStrings.t('paywall_privacy'),
                  () => _openExternal('https://www.swayco.fr/privacy'),
                  color: kPwGrey,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// Pop-up « Débloquer tous les messages » — feuille du bas sur la page Messages
// ══════════════════════════════════════════════════════════════════════════

class _MessagesSheet extends StatefulWidget {
  const _MessagesSheet({required this.senders, required this.onWatchAd});

  /// Les personnes dont le message est sous cadenas : leurs pays donnent
  /// la rangée de drapeaux.
  final List<RemoteProfile?> senders;

  /// Lancé APRÈS la fermeture de la feuille : regarder une pub ouvre UNE conversation.
  final VoidCallback onWatchAd;

  @override
  State<_MessagesSheet> createState() => _MessagesSheetState();
}

class _MessagesSheetState extends State<_MessagesSheet> with _PaywallPurchase {
  @override
  void initState() {
    super.initState();
    paywallSource = 'messages_sheet';
    paywallPlan = 'pro';
    _trackPaywall('paywall_vue');
    _loadPrice();
  }

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final ink = PopupTokens.ink;

    // Drapeaux : pays DISTINCTS des senders, cinq au plus.
    final seen = <String>{};
    final flagIsos = <String>[];
    for (final l in widget.senders) {
      if (l == null) continue;
      final c = countryIso2For(l.country.trim());
      if (c.isEmpty || !seen.add(c)) continue;
      flagIsos.add(c);
      if (flagIsos.length == 5) break;
    }

    // Bouton Pro : l'essai que CETTE personne obtient vraiment, sinon le prix.
    // Rien n'est écrit en dur : tout vient de RevenueCat.
    final trialDays = _trialDays;
    final price = _price;
    final trial = trialDays != null && price != null;
    final perMonth =
        price == null ? null : '$price${AppStrings.t('paywall_period_month')}';
    final proSub = AppStrings.t('msg_lock_pro_sub');
    final ctaSubtitle = trial
        ? '${AppStrings.t('pw_trial_after', args: {'price': perMonth!})}'
            ' · ${AppStrings.t('pw_cancel_anytime')}'
        : (perMonth == null ? proSub : '$proSub · $perMonth');

    final titleStyle = popupDisplay(
      fontSize: 25,
      height: 1.2,
      letterSpacing: -0.75,
      color: ink,
    );

    final surface = BoxDecoration(
      color: light ? Colors.white : null,
      gradient: light
          ? null
          : const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1A2040), Color(0xFF16161E), Color(0xFF131318)],
              stops: [0, 0.5, 1],
            ),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      border: Border.all(
        color: light ? const Color(0x291F5EFF) : const Color(0x1FFFFFFF),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DecoratedBox(
        decoration: surface,
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          child: Stack(
            children: [
              // Halo en haut.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 170,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment.topCenter,
                        radius: 1.1,
                        colors: light
                            ? const [
                                Color(0x332B7FFF),
                                Color(0x1418DDEA),
                                Color(0x001F5EFF),
                              ]
                            : const [
                                Color(0x572B7FFF),
                                Color(0x1418DDEA),
                                Color(0x001F5EFF),
                              ],
                        stops: const [0, 0.5, 1],
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 34),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Poignée.
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: light
                                ? const Color(0x401F5EFF)
                                : const Color(0x38FFFFFF),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      if (flagIsos.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final c in flagIsos)
                              Container(
                                width: 42,
                                height: 42,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: light
                                      ? const Color(0xFFF2F6FF)
                                      : const Color(0x1AFFFFFF),
                                  border: Border.all(
                                    color: light
                                        ? const Color(0x331F5EFF)
                                        : const Color(0x38FFFFFF),
                                    width: 1.5,
                                  ),
                                ),
                                child: _RoundFlag(iso: c, size: 24),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 14),
                      // « Débloquer » puis, dessous, « tous les profils » sur
                      // une pastille jaune qui ne se coupe pas.
                      Text(
                        AppStrings.t('msg_lock_title_a'),
                        textAlign: TextAlign.center,
                        style: titleStyle,
                      ),
                      const SizedBox(height: 2),
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: SC.accent,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            AppStrings.t('msg_lock_title_b'),
                            softWrap: false,
                            style: titleStyle.copyWith(color: SC.onAccent),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        AppStrings.t('msg_lock_sub'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: PopupTokens.textBody,
                          fontSize: 14,
                          height: 1.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Sparkles(
                        color: SC.onAccent,
                        child: _TwoLineCta(
                          title: trial
                              ? AppStrings.t(
                                  'pw_trial_cta',
                                  args: {'days': '$trialDays'},
                                )
                              : AppStrings.t('pw_pro_switch'),
                          subtitle: ctaSubtitle,
                          busy: _busy,
                          onPressed: _subscribe,
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (AdService.isSupported)
                      _WatchAdButton(
                        label: AppStrings.t('msg_lock_watch'),
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onWatchAd();
                        },
                      ),
                      const SizedBox(height: 14),
                      // Obligations App Store 3.1.2 : toujours là, discrètes.
                      _legalDisclosure(color: ink.withValues(alpha: 0.4)),
                      const SizedBox(height: 8),
                      _footer(color: ink.withValues(alpha: 0.4)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bouton « Regarder une pub » : pilule au dégradé de marque, 56 de haut.
class _WatchAdButton extends StatelessWidget {
  const _WatchAdButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      decoration: BoxDecoration(
        gradient: SC.brandGradient,
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: SC.brandBlue.withValues(alpha: 0.6),
            blurRadius: 24,
            spreadRadius: -8,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.play_circle_rounded,
                size: 22,
                color: Colors.white,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: popupDisplay(fontSize: 15, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Drapeau rond (flagcdn) ; l'emoji du pays à défaut.
class _RoundFlag extends StatelessWidget {
  const _RoundFlag({required this.iso, required this.size});

  final String iso;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget fallback() => SizedBox(width: size, height: size);
    if (iso.isEmpty) return fallback();
    return ClipOval(
      child: Image(
        image: cachedImage('https://flagcdn.com/w80/${iso.toLowerCase()}.png'),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback(),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// Shared bits
// ══════════════════════════════════════════════════════════════════════════

class _FooterLink extends StatelessWidget {
  const _FooterLink(this.label, this.onTap, {this.color});

  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? PopupTokens.inkSecondary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Text(
          label,
          style: TextStyle(
            color: c,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor: c,
          ),
        ),
      ),
    );
  }
}

class _FooterDot extends StatelessWidget {
  const _FooterDot({this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        '·',
        style: TextStyle(
          color: color ?? PopupTokens.inkSecondary,
          fontSize: 12,
        ),
      ),
    );
  }
}
