import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:purchases_flutter/purchases_flutter.dart';

/// Outcome of a store purchase attempt — plain enum so callers (the paywall)
/// never need to import `purchases_flutter` types directly.
/// - [pendingActivation] : le store a bien débité mais le droit n'est pas encore
///   actif (on ne le traite PAS comme un refus de paiement).
/// - [network] : pas de connexion pendant l'achat.
enum PurchaseOutcome {
  success,
  cancelled,
  unavailable,
  error,
  pendingActivation,
  network,
}

/// RevenueCat wrapper for in-app subscriptions on **iOS / Android**.
///
/// The WEB build keeps using the Stripe checkout ([StripeApi]) — RevenueCat's
/// native SDK has no web purchasing — so every method here no-ops (returns an
/// empty / false result) on web and other unsupported platforms.
///
/// Offerings, products and the entitlement id are configured on the
/// RevenueCat dashboard; this client only:
///   * configures the SDK with the public store key,
///   * ties purchases to the signed-in Supabase user ([identify] / [logOut]),
///   * exposes fetch-offerings / purchase / restore / entitlement helpers.
///
/// The keys below are *public* SDK keys (safe to ship in the binary — they are
/// not secrets, unlike the Stripe / Supabase service keys).
abstract final class RevenueCat {
  /// iOS public SDK key (from the RevenueCat dashboard → API keys → Apple).
  static const String _appleApiKey = 'appl_RgjIujVqOxrRtMNPtBIfCtLfSZI';

  /// Android public SDK key (from the RevenueCat dashboard → API keys → Google).
  static const String _googleApiKey = 'goog_peRXRVHvLKErMZAtOqvGlbPuBvu';

  /// Package identifier in the RevenueCat offering — the same on both stores
  /// (iOS product `pro_monthly`, Android `pro_monthly:monthly`).
  ///
  /// `$rc_monthly`, not `pro_monthly`: the package was created through
  /// RevenueCat's default-package flow, which assigns this reserved
  /// identifier and doesn't allow renaming it from the dashboard. Matching
  /// on the display name would have worked too, but the package identifier
  /// is the value `Purchases.getOfferings()` actually exposes as
  /// `Package.identifier` — see [_package].
  static const String proPackageId = '\$rc_monthly';
  static const String proEntitlementId = 'pro';

  /// Consumable Boost package (iOS `Boost_1`, Android `boost_1`). No
  /// entitlement: the backend webhook credits it (profiles.boosted_until).
  static const String boostPackageId = 'Boost';

  /// Whether the `pro` entitlement is active for the current store user. Kept
  /// current by the SDK listener and after every purchase / restore / login.
  static final ValueNotifier<bool> proActive = ValueNotifier(false);

  static bool _configured = false;

  /// Compte connecté avant que le SDK soit prêt ; rattaché dès configure.
  static String? _pendingUserId;

  /// True once [init] has successfully run on this device.
  static bool get isConfigured => _configured;

  /// True only on a platform whose native RevenueCat SDK we support
  /// (iOS / Android, never web).
  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// Configure the SDK once at app start. Safe to call on web / unsupported
  /// platforms (returns immediately). [appUserId] ties purchases to a known
  /// user when one is already signed in at boot.
  static Future<void> init({String? appUserId}) async {
    if (_configured || !isSupported) return;
    final apiKey =
        defaultTargetPlatform == TargetPlatform.iOS ? _appleApiKey : _googleApiKey;
    if (apiKey.isEmpty) {
      debugPrint('RevenueCat: no API key for this platform — skipping');
      return;
    }
    try {
      await Purchases.setLogLevel(kDebugMode ? LogLevel.debug : LogLevel.warn);
      await Purchases.configure(
        PurchasesConfiguration(apiKey)..appUserID = appUserId,
      );
      _configured = true;
      Purchases.addCustomerInfoUpdateListener(_onCustomerInfo);
      final pending = _pendingUserId;
      if (pending != null) {
        // Un compte s'est connecté pendant la configuration : on le rattache
        // tout de suite (logIn rend directement ses droits actifs).
        await identify(pending);
      } else {
        unawaited(Purchases.getCustomerInfo().then(_onCustomerInfo, onError: (_) {}));
      }
      debugPrint('RevenueCat configured (appUserID=${appUserId ?? '<anon>'})');
    } catch (e) {
      _configureError = '$e';
      debugPrint('RevenueCat configure failed: $e');
    }
  }

  static String _configureError = '';

  /// Short reason for the last "unavailable" outcome — surfaced in the
  /// paywall/Boost snackbar because TestFlight builds have no readable
  /// console, and guessing the cause cost several build cycles.
  static String lastUnavailableReason = '';

  /// Raison technique du dernier achat refusé par le store (code RevenueCat,
  /// code natif, message), pour la mesure du paywall. Jamais montrée telle
  /// quelle à la personne.
  static String lastPurchaseError = '';

  /// Ce qu'on joint à l'événement `achat_echoue` : la raison technique, courte.
  static String failureDetail(PurchaseOutcome outcome) {
    final raw = outcome == PurchaseOutcome.unavailable
        ? lastUnavailableReason
        : lastPurchaseError;
    return raw.length > 240 ? raw.substring(0, 240) : raw;
  }

  static String _describe(PlatformException e, PurchasesErrorCode code) =>
      '${code.name} ${e.code} ${e.message ?? ''}'.trim();

  /// Attach purchases to the signed-in Supabase user id (call on sign-in).
  static Future<void> identify(String userId) async {
    if (userId.isEmpty) return;
    // La connexion peut arriver AVANT la fin de `configure` (démarrage à
    // froid, réseau lent) : on retient l'identifiant, et `init` le rejoue.
    // Sans ça, l'abonnement d'un compte qui se reconnecte n'était jamais
    // rattaché et l'app le croyait gratuit.
    _pendingUserId = userId;
    if (!_configured) return;
    _pendingUserId = null;
    try {
      _onCustomerInfo((await Purchases.logIn(userId)).customerInfo);
    } catch (e) {
      debugPrint('RevenueCat logIn failed: $e');
    }
  }

  /// Hand RevenueCat the AppsFlyer device id so it reports purchases,
  /// renewals and refunds to AppsFlyer **server-side** (see [Attribution]).
  /// Called once at boot; a failure only costs purchase attribution, never
  /// the purchase itself.
  static Future<void> setAppsflyerId(String appsflyerId) async {
    if (!_configured || appsflyerId.isEmpty) return;
    try {
      // The id alone is not enough: RevenueCat also needs the device
      // identifiers (IDFA / IDFV / GAID / IP) to match a purchase back to the
      // install AppsFlyer attributed. RevenueCat's own integration guide calls
      // both, and warns that "if the AppsFlyer ID is missing, some events may
      // not be delivered" — collecting only half the pair is how a purchase
      // silently never shows up on the AppsFlyer side.
      await Purchases.collectDeviceIdentifiers();
      await Purchases.setAppsflyerID(appsflyerId);
    } catch (e) {
      debugPrint('RevenueCat setAppsflyerID failed: $e');
    }
  }

  /// Detach the user on sign-out (reverts to an anonymous RevenueCat id).
  static Future<void> logOut() async {
    _pendingUserId = null;
    // Déconnexion : plus rien n'est accordé, ni par le store ni par le serveur.
    _storePro = false;
    _serverGrantedPro = false;
    proActive.value = false;
    if (!_configured) return;
    try {
      await Purchases.logOut();
    } catch (e) {
      debugPrint('RevenueCat logOut failed: $e');
    }
  }

  /// The current offering's purchasable packages. Empty when unsupported, not
  /// configured, or no current offering is set on the dashboard.
  static Future<List<Package>> fetchPackages() async {
    if (!_configured) {
      lastUnavailableReason = _configureError.isEmpty
          ? 'not configured'
          : 'configure failed: $_configureError';
      return const [];
    }
    try {
      final offerings = await Purchases.getOfferings();
      final current = offerings.current;
      if (current == null) {
        lastUnavailableReason =
            'no current offering (all: ${offerings.all.keys.join(', ')})';
        return const [];
      }
      if (current.availablePackages.isEmpty) {
        lastUnavailableReason =
            'offering "${current.identifier}" has 0 packages from the store';
      }
      return current.availablePackages;
    } on PlatformException catch (e) {
      lastUnavailableReason =
          'getOfferings: ${e.code} ${e.message ?? ''}'.trim();
      debugPrint('RevenueCat getOfferings failed: $e');
      return const [];
    } catch (e) {
      lastUnavailableReason = 'getOfferings: $e';
      debugPrint('RevenueCat getOfferings failed: $e');
      return const [];
    }
  }

  /// Buy [package]. Returns the updated [CustomerInfo] on success, or null on
  /// cancellation / failure (the SDK shows the native store sheet itself).
  static Future<CustomerInfo?> purchase(Package package) async {
    if (!_configured) return null;
    try {
      final result = await Purchases.purchase(PurchaseParams.package(package));
      return result.customerInfo;
    } catch (e) {
      // Includes user cancellation — caller treats null as "no change".
      debugPrint('RevenueCat purchase failed/cancelled: $e');
      return null;
    }
  }

  /// Store product id behind each package id we look up, used as a fallback
  /// match: the base id (Android's `:basePlan` suffix stripped) is the same
  /// on both stores up to case (`Boost_1` / `boost_1`).
  static const Map<String, String> _productFallback = {
    proPackageId: 'pro_monthly',
    boostPackageId: 'boost_1',
  };

  /// The package for [packageId] in the current offering — matched on the
  /// RevenueCat package identifier first, then on the store product id, so
  /// a dashboard-side identifier we guessed wrong can't make it vanish.
  static Future<Package?> _package(String packageId) async {
    lastUnavailableReason = '';
    final packages = await fetchPackages();
    final wanted = packageId.toLowerCase();
    final wantedProduct = _productFallback[packageId]?.toLowerCase();
    for (final p in packages) {
      if (p.identifier.toLowerCase() == wanted) return p;
    }
    if (wantedProduct != null) {
      for (final p in packages) {
        final base = p.storeProduct.identifier.split(':').first.toLowerCase();
        if (base == wantedProduct) return p;
      }
    }
    if (packages.isNotEmpty) {
      lastUnavailableReason = 'package "$packageId" missing (have: '
          '${packages.map((p) => '${p.identifier}=${p.storeProduct.identifier}').join(', ')})';
    }
    debugPrint('RevenueCat: $lastUnavailableReason');
    return null;
  }

  /// Exact store ids to ask the store for directly when a package is missing
  /// from the offering. iOS ids are case-sensitive (`Boost_1`); unknown ids
  /// are simply ignored by the store.
  static const Map<String, List<String>> _storeIds = {
    proPackageId: ['pro_monthly'],
    boostPackageId: ['Boost_1', 'boost_1'],
  };

  static void _appendReason(String s) {
    lastUnavailableReason =
        lastUnavailableReason.isEmpty ? s : '$lastUnavailableReason · $s';
  }

  /// When the offering came back without [packageId], ask StoreKit / Play
  /// for the product directly. RevenueCat drops a package from the offering
  /// whenever its store product didn't load, so this both explains why
  /// (appended to [lastUnavailableReason], with the account's storefront)
  /// and lets the purchase go through if the store does know the product.
  static Future<StoreProduct?> _storeProductFallback(String packageId) async {
    final ids = _storeIds[packageId];
    if (ids == null || !_configured) return null;
    var country = '?';
    try {
      country = (await Purchases.storefront)?.countryCode ?? 'none';
    } catch (_) {}
    try {
      final products = await Purchases.getProducts(
        ids,
        productCategory: packageId == boostPackageId
            ? ProductCategory.nonSubscription
            : ProductCategory.subscription,
      );
      _appendReason(
        'store[${ids.join('/')}]='
        '${products.isEmpty ? 'NOT FOUND' : products.first.identifier}'
        ' storefront=$country',
      );
      return products.isEmpty ? null : products.first;
    } on PlatformException catch (e) {
      _appendReason(
        'store lookup: ${e.code} ${e.message ?? ''} storefront=$country',
      );
      return null;
    } catch (e) {
      _appendReason('store lookup: $e storefront=$country');
      return null;
    }
  }

  /// Purchase params for [packageId]: the offering package when present,
  /// else the store product fetched directly, else null (unavailable).
  static Future<PurchaseParams?> _purchaseParams(String packageId) async {
    final pkg = await _package(packageId);
    if (pkg != null) return PurchaseParams.package(pkg);
    final product = await _storeProductFallback(packageId);
    return product == null ? null : PurchaseParams.storeProduct(product);
  }

  /// Store-localized price of [packageId] (e.g. "8,99 €"), or null when the
  /// product can't be loaded at all.
  static Future<String?> priceOf(String packageId) async =>
      (await _package(packageId))?.storeProduct.priceString ??
      (await _storeProductFallback(packageId))?.priceString;

  /// Free-trial length, in days, that the CURRENT user would really get when
  /// buying [packageId] — or null when there is no free trial or the user is
  /// not (or not provably) eligible, in which case the paywall shows the plain
  /// price. Read from the store data, never assumed:
  ///   * Android: RevenueCat's `defaultOption` is the offer this user is
  ///     eligible for; a trial shows up there as `freePhase`, and an ineligible
  ///     user simply gets the base plan (no free phase).
  ///   * iOS: the product's introductory price must be free AND
  ///     `checkTrialOrIntroductoryPriceEligibility` must say "eligible"
  ///     (unknown counts as not eligible, as RevenueCat advises).
  /// Only day/week trials are reported; anything else is hidden rather than
  /// approximated.
  static Future<int?> trialDaysOf(String packageId) async {
    if (!_configured) return null;
    try {
      final product = (await _package(packageId))?.storeProduct ??
          await _storeProductFallback(packageId);
      if (product == null) return null;

      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final intro = product.introductoryPrice;
        if (intro == null || intro.price != 0) return null;
        final eligibility = await Purchases.checkTrialOrIntroductoryPriceEligibility(
          [product.identifier],
        );
        if (eligibility[product.identifier]?.status !=
            IntroEligibilityStatus.introEligibilityStatusEligible) {
          return null;
        }
        return _days(intro.periodUnit, intro.periodNumberOfUnits * intro.cycles);
      }

      final free = product.defaultOption?.freePhase;
      final period = free?.billingPeriod;
      if (free == null || period == null) return null;
      return _days(period.unit, period.value * (free.billingCycleCount ?? 1));
    } catch (e) {
      debugPrint('RevenueCat trialDaysOf failed: $e');
      return null;
    }
  }

  static int? _days(PeriodUnit unit, int n) {
    final days = switch (unit) {
      PeriodUnit.day => n,
      PeriodUnit.week => n * 7,
      _ => 0,
    };
    // A 1-day "trial" or an unknown unit isn't worth announcing.
    return days >= 2 ? days : null;
  }

  /// High-level purchase: buy the offering package [packageId] and report
  /// whether [entitlementId] is active afterwards. Keeps `purchases_flutter`
  /// types out of the UI.
  static Future<PurchaseOutcome> purchasePackage({
    required String packageId,
    required String entitlementId,
  }) async {
    lastPurchaseError = '';
    final params = await _purchaseParams(packageId);
    if (params == null) return PurchaseOutcome.unavailable;
    try {
      final result = await Purchases.purchase(params);
      _onCustomerInfo(result.customerInfo);
      return result.customerInfo.entitlements.active.containsKey(entitlementId)
          ? PurchaseOutcome.success
          : PurchaseOutcome.pendingActivation;
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) {
        return PurchaseOutcome.cancelled;
      }
      debugPrint('RevenueCat purchase error: ${e.message}');
      lastPurchaseError = _describe(e, code);
      if (code == PurchasesErrorCode.networkError) return PurchaseOutcome.network;
      return PurchaseOutcome.error;
    } catch (e) {
      debugPrint('RevenueCat purchase error: $e');
      lastPurchaseError = '$e';
      return PurchaseOutcome.error;
    }
  }

  /// Buy the consumable [packageId] once. Success = the store charged; what it
  /// grants is credited server-side by the RevenueCat webhook.
  static Future<PurchaseOutcome> purchaseConsumable(String packageId) async {
    lastPurchaseError = '';
    final params = await _purchaseParams(packageId);
    if (params == null) return PurchaseOutcome.unavailable;
    try {
      await Purchases.purchase(params);
      return PurchaseOutcome.success;
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) {
        return PurchaseOutcome.cancelled;
      }
      debugPrint('RevenueCat consumable error: ${e.message}');
      lastPurchaseError = _describe(e, code);
      if (code == PurchasesErrorCode.networkError) return PurchaseOutcome.network;
      return PurchaseOutcome.error;
    } catch (e) {
      debugPrint('RevenueCat consumable error: $e');
      lastPurchaseError = '$e';
      return PurchaseOutcome.error;
    }
  }

  /// Re-attach existing purchases on a reinstall / new device.
  static Future<CustomerInfo?> restore() async {
    if (!_configured) return null;
    try {
      return await Purchases.restorePurchases();
    } catch (e) {
      debugPrint('RevenueCat restore failed: $e');
      return null;
    }
  }

  /// Restore purchases and return the set of entitlement ids active after —
  /// e.g. `{'pro'}`. Empty when nothing to restore.
  static Future<Set<String>> restoreEntitlements() async {
    if (!_configured) return const {};
    try {
      final info = await Purchases.restorePurchases();
      _onCustomerInfo(info);
      return info.entitlements.active.keys.toSet();
    } catch (e) {
      debugPrint('RevenueCat restore failed: $e');
      return const {};
    }
  }

  /// True when [entitlementId] is currently active for the signed-in user.
  static Future<bool> hasEntitlement(String entitlementId) async {
    if (!_configured) return false;
    try {
      final info = await Purchases.getCustomerInfo();
      return info.entitlements.active.containsKey(entitlementId);
    } catch (e) {
      debugPrint('RevenueCat getCustomerInfo failed: $e');
      return false;
    }
  }

  /// Abonnement du STORE (l'entitlement RevenueCat de cet appareil).
  static bool _storePro = false;

  /// Pro accordé par le SERVEUR sur le compte (`profiles.is_pro` / palier) :
  /// un compte donné à la main, ou payé sur le web (Stripe). Sans ça, un compte
  /// Pro en base mais sans achat sur ce téléphone restait « gratuit » partout
  /// dans l'app (pubs, swipes, likes, réglages).
  static bool _serverGrantedPro = false;

  /// À appeler quand MON profil est lu : `isPro || isPlus`. Le colonne est
  /// protégée côté base (seul le serveur l'écrit), donc on peut s'y fier.
  static void setServerGrantedPro(bool granted) {
    if (_serverGrantedPro == granted) return;
    _serverGrantedPro = granted;
    proActive.value = _storePro || _serverGrantedPro;
  }

  static void _onCustomerInfo(CustomerInfo info) {
    _storePro = info.entitlements.active.containsKey(proEntitlementId);
    proActive.value = _storePro || _serverGrantedPro;
  }
}
