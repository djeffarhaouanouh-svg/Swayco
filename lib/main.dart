import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show LiquidGlassWidgets;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'firebase_options.dart';
import 'screens/call_screen.dart';
import 'screens/guest_join_screen.dart';
import 'screens/login_screen.dart';
import 'screens/new_password_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/root_shell.dart';
import 'services/app_theme.dart';
import 'services/swayco_sounds.dart';
import 'services/muted_calls.dart';
import 'services/native_dialogs.dart';
import 'services/analytics.dart';
import 'services/error_reporter.dart';
import 'services/app_settings.dart';
import 'services/remote_config.dart';
import 'services/app_strings.dart';
import 'services/app_boot.dart';
import 'services/attribution.dart';
import 'services/auth_service.dart';
import 'services/call_alert.dart';
import 'services/chat_unread.dart';
import 'services/official_api.dart';
import 'services/group_api.dart';
import 'services/app_navigator.dart';
import 'services/guest_invite_api.dart';
import 'services/local_notifications.dart';
import 'services/notif_enable_flow.dart';
import 'services/notification_client.dart';
import 'services/open_thread.dart';
import 'services/account_guard.dart';
import 'services/account_switcher.dart';
import 'services/friend_request_unread.dart';
import 'services/nav_tab.dart';
import 'services/presence_service.dart';
import 'services/profile_api.dart';
import 'swayco/asr/asr_service.dart';
import 'swayco/speech/speech_service.dart';
import 'services/revenue_cat.dart';
import 'services/supabase_service.dart';
import 'services/user_prefs.dart';
import 'services/ui_variant.dart';
import 'theme/swayco_theme.dart';
// Streamed realtime translation (web + native). The live engine and chunk pipelines are
// left intact in the tree for store builds / revert.
import 'swayco/sway_stream_translation.dart';
import 'swayco/realtime_translation_port.dart';
import 'widgets/splash_screen_animation.dart';
import 'widgets/web_access_gate.dart';

/// Runs in a dedicated background isolate when a data push lands while the
/// app is backgrounded or killed. For an incoming call it rings a
/// full-screen, ongoing notification (WhatsApp-style). Other event types
/// carry a `notification` block and are shown by the OS automatically, so
/// there's nothing to do for them here.
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (_) {}
  final data = message.data;
  // L'appelant a renoncé. Il FAUT l'écouter ici : la sonnerie Android est une
  // notification `ongoing` + `autoCancel: false`, donc l'utilisateur ne peut
  // pas la balayer, et seul du code peut la retirer. Sans ce cas, un appel
  // manqué laissait « Appel entrant » planté sur le téléphone — et rouvrir
  // l'app n'y changeait rien, la sonnerie périmée étant écartée d'avance par
  // le garde-fou des 45 secondes.
  //
  // iOS a son équivalent depuis toujours, dans AppDelegate ; Android ne l'a
  // jamais eu.
  if (data['type'] == 'call_cancel') {
    await LocalNotifications.cancelIncomingCall();
    return;
  }
  if (data['type'] != 'incoming_call') {
    // Message en DONNEES SEULES (Android, photo de l'acteur en grande icone,
    // façon Instagram / Snap) : le systeme n'affiche rien, c'est a nous de le
    // faire. Quand le push porte un bloc `notification`, l'OS s'en charge.
    if (message.notification == null) {
      final t = (data['title'] ?? '').toString().trim();
      if (t.isNotEmpty) {
        final b = (data['body'] ?? '').toString().trim();
        await LocalNotifications.showMessage(
          id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
          title: t,
          body: b.isEmpty ? null : b,
          imageUrl: (data['imageUrl'] ?? '').toString(),
          data: Map<String, dynamic>.from(data),
        );
      }
    }
    return;
  }
  final title = (data['title'] ?? data['callerName'] ?? '').toString().trim();
  final body = (data['body'] ?? '').toString().trim();
  await LocalNotifications.showIncomingCall(
    // Anglais, et pas français : ce repli ne sert que si la poussée n'a porté
    // aucun titre — l'expéditeur les localise normalement dans la langue du
    // DESTINATAIRE (`AppStrings.tIn`). Quand il n'y arrive pas, le français
    // n'est la bonne langue que pour un tiers de nos marchés, l'anglais est
    // celle que tout le monde décode à peu près. Même mot que
    // `push_incoming_call_title` côté anglais, pour ne pas inventer une
    // seconde formulation.
    title: title.isEmpty ? 'Incoming call' : title,
    body: body.isEmpty ? null : body,
    imageUrl: (data['imageUrl'] ?? '').toString(),
  );
}

/// Foreground push: the OS suppresses the tray banner while the app is
/// open, so present it ourselves. Incoming calls are already surfaced by
/// the in-app dialog (see RootShell), so they're skipped here.
void _handleForegroundMessage(RemoteMessage message) {
  final data = message.data;
  if (data['type'] == 'incoming_call') return;
  // Un renoncement n'est pas une nouvelle : il ÉTEINT la sonnerie de fond si
  // elle avait démarré avant que l'app revienne. Et il doit sortir avant la
  // bannière plus bas, sinon l'utilisateur verrait passer un message intitulé
  // « call_cancel » — c'est le titre que le client envoie, puisque /api/notify
  // en exige un alors que ce type-là n'affiche jamais rien.
  if (data['type'] == 'call_cancel') {
    unawaited(LocalNotifications.cancelIncomingCall());
    return;
  }
  final n = message.notification;
  final title = (n?.title ?? data['title'] ?? '').toString().trim();
  final body = (n?.body ?? data['body'] ?? '').toString().trim();
  if (title.isEmpty) return;
  // Already looking at this conversation — the bubble (or the 👍 chip) is
  // on screen; a tray banner on top of it is the same noise MessageBanner
  // already suppresses.
  final convId = data['conversationId']?.toString() ?? '';
  if (convId.isNotEmpty && OpenThread.conversationId.value == convId) return;
  // Un message à deux : la bannière de l'app EST la notification. Sans ça,
  // Android en affichait une seconde par-dessus, avec le texte du message.
  if (data['type'] == 'message' && convId.startsWith('dm-')) return;
  unawaited(LocalNotifications.showMessage(
    id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
    title: title,
    body: body.isEmpty ? null : body,
    imageUrl: (data['imageUrl'] ?? n?.android?.imageUrl ?? '').toString(),
    data: Map<String, dynamic>.from(data),
  ));
}

/// Captured from the launch URL *before* `Supabase.initialize` consumes and
/// clears it. True when the app was opened from a Supabase password-recovery
/// email link (implicit flow: `#…&type=recovery`). `main.dart` then shows
/// [NewPasswordScreen] instead of routing on the short-lived session the link
/// establishes. The PKCE flow (`?code=…`, no `type` marker) is caught instead
/// by the `AuthChangeEvent.passwordRecovery` listener below.
bool _launchedForPasswordRecovery = false;

Future<void> main() async {
  // Wrap the whole boot in runZonedGuarded + FlutterError.onError so a
  // silent Release-mode throw never ends up as a blank screen with
  // nothing in the device logs. Every error path debugPrint's the
  // exception — it's the only thing we have left after the 6.1.2+17
  // bisect proved the boot path is otherwise clean.
  await runZonedGuarded<Future<void>>(() async {
    WidgetsFlutterBinding.ensureInitialized();
    // iOS 26 : les menus s'ouvrent là où on a touché.
    NativeDialogs.trackTouches();
  // Apparence (clair / sombre / système) lue AVANT le premier build.
  await AppTheme.load();
  await SwaycoSounds.init();
    // Les deux gestionnaires ne faisaient qu'un debugPrint, muet en release :
    // toute erreur non rattrapée disparaissait en production. ErrorReporter
    // garde ce comportement de debug et ajoute la remontée vers
    // `analytics_events` (événement `app_error`), dédupliquée et expurgée des
    // données privées. Voir lib/services/error_reporter.dart.
    ErrorReporter.install();
    // Decode the call-splash mark into the image cache now, so it paints
    // on the splash's very first frame instead of a beat later. It used
    // to be warmed from RootShell's post-frame callback, which a cold
    // launch straight into a call (CallKit / full-screen intent) skips
    // entirely — exactly the path where the blank beat showed. Holding
    // the stream (see CallSplashImage) also keeps the cache from evicting
    // it behind a few hundred scrolled Discover photos.
    CallSplashImage.warm();
    // Read the launch URL for a recovery link BEFORE Supabase.initialize —
    // on web it detects the session in the URL and then rewrites the address
    // bar, so `type=recovery` is gone by the time bootstrap runs.
    if (kIsWeb) {
      final u = Uri.base;
      final frag = Uri.splitQueryString(u.fragment);
      _launchedForPasswordRecovery = frag['type'] == 'recovery' ||
          u.queryParameters['type'] == 'recovery';
    }
    // Les initialisations qui ne dépendent de rien d'autre partent ENSEMBLE.
    //
    // Elles s'attendaient l'une l'autre (Supabase, puis Firebase, puis
    // RevenueCat, puis AdMob, puis les réglages, puis les shaders) : l'écran de
    // démarrage durait la SOMME de leurs temps, alors qu'aucune n'a besoin du
    // résultat d'une autre. Chacune garde son propre garde-fou (try/catch +
    // plafond de temps), donc une qui échoue ou traîne ne retient toujours pas
    // les autres. Ce qui dépend de Supabase reste rangé après lui, plus bas.
    //
    // Native push (FCM). Best-effort — a missing google-services on a
    // dev build shouldn't crash the app.
    final firebaseReady = kIsWeb
        ? Future<void>.value()
        : () async {
            try {
              await Firebase.initializeApp(
                options: DefaultFirebaseOptions.currentPlatform,
              ).timeout(const Duration(seconds: 5));
              // WhatsApp-style incoming calls + chat banners. The background
              // isolate handler rings full-screen on a data-only call push even
              // when the app is killed; foreground pushes are shown inline (the
              // OS suppresses the tray banner while the app is open).
              FirebaseMessaging.onBackgroundMessage(
                _firebaseMessagingBackgroundHandler,
              );
              FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
            } catch (e) {
              debugPrint('Firebase init slow/failed: $e');
            }
          }();
    // RevenueCat (in-app subscriptions on iOS/Android). No-op on web, which
    // keeps the Stripe checkout. Best-effort — a store hiccup mustn't gate boot.
    final storeReady = () async {
      try {
        await RevenueCat.init().timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint('RevenueCat init slow/failed: $e');
      }
    }();
    // Seed the hide-online cache so presence renders are correct on
    // the first frame. 2s cap — SharedPreferences must never block.
    final settingsReady = () async {
      try {
        await AppSettings.hydrate().timeout(const Duration(seconds: 2));
      } catch (e) {
        debugPrint('AppSettings hydrate slow/failed: $e');
      }
    }();
    // Native (iOS/Android): pre-warm the Liquid Glass shaders so the first
    // glass surface doesn't flash white. Web stays EXACTLY as before — no
    // Liquid Glass wrap, no shader pre-warm.
    final glassReady = kIsWeb
        ? Future<void>.value()
        : () async {
            try {
              await LiquidGlassWidgets.initialize()
                  .timeout(const Duration(seconds: 3));
            } catch (e) {
              debugPrint('LiquidGlass init slow/failed: $e');
            }
          }();
    // AdMob (google_mobile_ads) — SDK init only. Mobile only: the plugin has no
    // web support. PAS attendu : c'était l'initialisation la plus lente du
    // démarrage (elle réveille ses adaptateurs), et aucun écran n'a besoin
    // d'une pub pour s'afficher. Une pub demandée avant la fin de cette
    // initialisation la déclenche d'elle-même.
    if (!kIsWeb) {
      unawaited(() async {
        try {
          await MobileAds.instance.initialize().timeout(
            const Duration(seconds: 5),
          );
        } catch (e) {
          debugPrint('AdMob init slow/failed: $e');
        }
      }());
    }
    // Supabase keys come from --dart-define at build time. 15s cap so a
    // reviewer device on a bad network still boots — the earlier 5s cap
    // was actively harmful (it cut Hive session recovery mid-flight and
    // left the singleton with an uninitialised `client`).
    try {
      await initSupabase().timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('Supabase init slow/failed: $e');
    }
    // Remote config (kill-switches / tunables like the online badge) —
    // best-effort, non-blocking; widgets rebuild via RemoteConfig.version.
    unawaited(RemoteConfig.load());
    // Per-device call-mute list — read once so the ring handler is sync.
    unawaited(MutedCalls.load());
    // Pick up a notification tap that cold-launched the app (fully killed),
    // stashed natively by AppDelegate.swift because FirebaseMessaging.
    // getInitialMessage() can miss that case on iOS — no Firebase dependency,
    // so this runs before Firebase.initializeApp below. Sets
    // NotificationRouter.pending, which RootShell picks up once it mounts.
    if (!kIsWeb) {
      unawaited(NotificationClient.consumeColdLaunchIntent());
    }
    // Tout ce qui est parti plus haut est rejoint ici : la suite (attribution,
    // premier écran) trouve Firebase, le magasin, les réglages et les shaders
    // dans l'état où elle les trouvait avant.
    await Future.wait([firebaseReady, storeReady, settingsReady, glassReady]);
    // AppsFlyer install attribution (iOS/Android, no-op on web). Not awaited:
    // it sends its own session once ready and must never hold up boot.
    unawaited(Attribution.init(customerUserId: AuthService.currentUserId));
    // Warm up the premium on-device voice for the account language so it is
    // loaded before the first call. Native-only; a no-op on web, and it never
    // blocks boot (fire-and-forget). Languages picked mid-call are spoken by
    // flutter_tts and need no warm-up.
    if (!kIsWeb) {
      unawaited(SpeechService.instance.init());
    }
    // Analytics for the admin dashboard. Wrapped because a flaky
    // PlatformDispatcher.locale read on a niche device shouldn't gate
    // runApp.
    try {
      Analytics.start();
      Analytics.track('app_open', props: {
        'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
      });
    } catch (e) {
      debugPrint('Analytics start failed: $e');
    }
    if (kIsWeb) {
      // Web stays EXACTLY as before — no Liquid Glass wrap, no shader
      // pre-warm. The whole redesign is native-only (iPhone build). Gated
      // behind an access code so the public URL isn't wide open pre-launch.
      runApp(const WebAccessGate(child: LiveKitTranslateApp()));
    } else {
      // Native (iOS/Android): the Liquid Glass shaders were pre-warmed above
      // (glassReady), so the first glass surface doesn't flash white; wrap
      // the app. respectSystemAccessibility honours iOS "Reduce Transparency /
      // Motion"; adaptiveQuality caps shader quality on slow hardware.
      runApp(
        LiquidGlassWidgets.wrap(
          child: const LiveKitTranslateApp(),
          respectSystemAccessibility: true,
          adaptiveQuality: true,
        ),
      );
    }
  }, (e, s) {
    debugPrint('Uncaught zone error: $e\n$s');
    // Le troisième filet, et le plus important : il attrape ce qui échappe aux
    // deux autres, notamment une exception asynchrone pendant le démarrage —
    // exactement le cas qui donnait un écran blanc sans aucune trace.
    ErrorReporter.report(e, s, source: 'zone', fatal: true);
  });
}

/// L'écran de démarrage, qui dit quand il a fini de s'effacer.
class _BootSplash extends StatefulWidget {
  const _BootSplash({super.key});

  @override
  State<_BootSplash> createState() => _BootSplashState();
}

class _BootSplashState extends State<_BootSplash> {
  @override
  void initState() {
    super.initState();
    AppBoot.splashGone.value = false;
  }

  @override
  void dispose() {
    // Après le démontage : un auditeur peut vouloir toucher à l'écran.
    scheduleMicrotask(() => AppBoot.splashGone.value = true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SplashScreenAnimation();
}

class LiveKitTranslateApp extends StatefulWidget {
  const LiveKitTranslateApp({super.key});

  @override
  State<LiveKitTranslateApp> createState() => _LiveKitTranslateAppState();
}

class _LiveKitTranslateAppState extends State<LiveKitTranslateApp>
    with WidgetsBindingObserver {
  static const _minSplash = Duration(seconds: 3);

  bool _loading = true;
  /// False until [_minSplash] has elapsed since this state was created, so
  /// a fast bootstrap still shows the boot video for a beat.
  bool _minSplashElapsed = false;
  bool _needsOnboarding = false;
  bool _authed = false;
  /// Opened from a password-recovery link. Takes priority over every other
  /// route in [_buildHome]: the link hands us a live session, but the user
  /// must set a new password (and re-login) rather than land in the app.
  bool _passwordRecovery = _launchedForPasswordRecovery;
  /// Set when the app was opened via a guest-invite link (`/c/<room>` on
  /// web). Non-null → skip login entirely and show [GuestJoinScreen].
  GuestInvite? _guestInvite;
  /// Lazy — constructed on first access via [_getTranslation], so
  /// `livekit_client` and `flutter_webrtc` Dart-side warm-up is
  /// deferred until the user actually navigates to a call.
  // TEST: was `SwayLiveTranslation` — swapped for the streamed pipeline.
  // Web uses the realtime STT pipeline (SwayStreamTranslation): streams my
  // local mic to cloud realtime STT via MediaStreamTrackProcessor (Web Audio gave
  // level=0), translates, and pushes the cloud voice to the peer voice-only (no
  // subtitle). Native keeps the receiver-side chunk pipeline for now.
  RealtimeTranslationPort? _translation;
  RealtimeTranslationPort _getTranslation() {
    // Streamed realtime on web AND native: each phone captures its OWN mic (web:
    // getUserMedia; native: record → PCM16 WS) and forwards the translated cloud voice
    // voice to the peer, who plays it. Native can't tap the remote track, but it
    // doesn't need to — the peer sends its own translation.
    final RealtimeTranslationPort created = SwayStreamTranslation();
    return _translation ??= created;
  }
  StreamSubscription<AuthState>? _authSub;

  /// Le compte dont l'app affiche les données.
  String _activeUid = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future<void>.delayed(_minSplash, () {
      if (mounted) setState(() => _minSplashElapsed = true);
    });
    _bootstrap();
    // React to sign-in / sign-out events anywhere in the app.
    if (isSupabaseReady) {
      AccountSwitcher.changed.addListener(_onAccountChanged);
      _authSub = AuthService.onAuthStateChange.listen((state) {
        // Une bascule de compte est en cours : ses étapes intermédiaires ne
        // nous regardent pas, [_onAccountChanged] suivra.
        if (AccountSwitcher.busy) return;
        // Garde le jeton le plus récent (seulement là où la fonction est
        // débloquée).
        unawaited(AccountSwitcher.rememberCurrent(
          fetchProfile: state.event != AuthChangeEvent.tokenRefreshed,
        ));
        // A recovery link (PKCE `?code=` flow, where the launch URL carries
        // no `type=recovery` marker for the check in main()) surfaces only
        // as this event. Show the set-a-new-password screen and ignore the
        // session it just opened.
        if (state.event == AuthChangeEvent.passwordRecovery) {
          if (mounted) setState(() => _passwordRecovery = true);
          return;
        }
        if (_passwordRecovery) return;
        final wasAuthed = _authed;
        final nowAuthed = AuthService.isAuthenticated;
        if (wasAuthed != nowAuthed) {
          if (nowAuthed) {
            _onSignedIn();
          } else {
            _onSignedOut();
          }
        } else if (nowAuthed &&
            _activeUid.isNotEmpty &&
            AuthService.currentUserId != _activeUid) {
          unawaited(_onAccountChanged());
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Le compte a pu être supprimé pendant que l'app dormait.
    if (state == AppLifecycleState.resumed && _authed && !_loading) {
      unawaited(AccountGuard.checkOnResume());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authSub?.cancel();
    AccountSwitcher.changed.removeListener(_onAccountChanged);
    // Only dispose if we actually constructed it — accessing the field
    // via the lazy getter here would force a useless construction. The port
    // is an interface; both concrete impls are ChangeNotifiers.
    final ChangeNotifier? t = _translation as ChangeNotifier?;
    t?.dispose();
    super.dispose();
  }

  /// Runs once at startup. EVERY step that touches a plugin / network
  /// is wrapped — the iOS plugin-channel cascade in 6.1.2+15 proved
  /// that an uncaught `SharedPreferences.getInstance()` throw would
  /// otherwise leave [_loading] true forever and the user staring at
  /// a near-black loading scaffold. The final `setState` flipping
  /// [_loading] off lives in a `finally` so the app boots to the
  /// login screen even when half the plugins are broken.
  Future<void> _bootstrap() async {
    var authed = false;
    var needsOnboarding = false;
    try {
      debugPrint('bootstrap: start');
      // A guest-invite deep link (`/c/<room>` on web) bypasses login
      // entirely: the visitor joins the call with no account. Detected
      // before anything else so an auth check never gates them.
      // Bounded: a never-returning resolver must not trap the boot splash.
      final invite = await GuestInviteApi.resolveFromCurrentUrl()
          .timeout(const Duration(seconds: 5), onTimeout: () => null);
      if (invite != null) {
        if (!mounted) return;
        setState(() {
          _guestInvite = invite;
          _loading = false;
        });
        return;
      }
      // Restore the UI language from local prefs so the login screen
      // renders in whatever the user picked last time on this device.
      // Fresh install (no stored profile yet): guess from the OS locale
      // instead of sitting on the hardcoded English default — the login /
      // welcome screen is the very first thing a new user sees, before
      // onboarding ever asks. AppStrings.setFromCode no-ops on a language
      // it doesn't have a map for, so an unsupported OS locale just keeps
      // the English default.
      try {
        await UiVariant.load();
        final localProfile = await UserPrefs.loadProfile()
            .timeout(const Duration(seconds: 3), onTimeout: () => null);
        if (localProfile != null && localProfile.sourceLang.isNotEmpty) {
          AppStrings.setFromCode(localProfile.sourceLang);
          if (!kIsWeb) {
            unawaited(AsrService.instance
                .ensureLanguageInstalled(localProfile.sourceLang));
            // The account language's premium voice(s): both halves of the
            // gender pair are fetched (up to 2 bundles — the only voices this
            // account downloads), so whoever calls, they already sound right.
            // Everything picked mid-call is served by the OS voice — see
            // call_screen._speakOne.
            unawaited(SpeechService.instance
                .prefetchLanguage(localProfile.sourceLang));
            unawaited(SpeechService.instance
                .ensureLanguageInstalled(localProfile.sourceLang));
          }
        } else {
          // Plusieurs langues sur le téléphone : la première que l'appli sait
          // afficher (la première seule faisait tomber en anglais quelqu'un dont
          // la langue n°1 n'existe pas ici et la n°2 est le français).
          for (final loc in PlatformDispatcher.instance.locales) {
            if (AppStrings.hasLanguage(loc.languageCode)) {
              AppStrings.setFromCode(loc.languageCode);
              break;
            }
          }
        }
      } catch (e) {
        debugPrint('loadProfile failed: $e');
      }
      authed = AuthService.isAuthenticated;
      debugPrint('bootstrap: authed=$authed');
      // A recovery link opens a session too, but it must not be treated as a
      // sign-in — no onboarding check, no presence, no shell. [_buildHome]
      // shows [NewPasswordScreen] instead.
      if (authed && !_passwordRecovery) {
        // Bound the whole authed-state load: any Supabase call inside that
        // never returns (a true hang, which try/catch can't catch) would
        // otherwise leave _loading true forever → user stuck on the splash.
        await (() async {
          needsOnboarding = await _resolveNeedsOnboarding();
          debugPrint('bootstrap: needsOnboarding=$needsOnboarding');
          if (!needsOnboarding) {
            await _hydrateAuthedSession();
          }
        })().timeout(const Duration(seconds: 8), onTimeout: () {
          debugPrint('bootstrap: authed-state load timed out — entering app');
        });
        // Compte supprimé, déconnecté à l'instant : écran de connexion.
        if (!AuthService.isAuthenticated) {
          authed = false;
          needsOnboarding = false;
          unawaited(UserPrefs.clearAccountIdentity());
        }
      }
      debugPrint('bootstrap: done');
    } catch (e, s) {
      debugPrint('bootstrap failed: $e\n$s');
    } finally {
      debugPrint('bootstrap: finally → _loading=false');
      if (mounted) {
        setState(() {
          _authed = authed;
          _activeUid = authed ? AuthService.currentUserId : '';
          _needsOnboarding = needsOnboarding;
          _loading = false;
        });
        // Only the authed RootShell waits on heavy landing content (the
        // Discover feed reports readiness itself via AppBoot). Guest join,
        // login and onboarding have nothing to load → ready immediately.
        final showsRootShell = _guestInvite == null &&
            authed &&
            !needsOnboarding &&
            !_passwordRecovery;
        if (!showsRootShell) AppBoot.markHomeReady();
      }
    }
  }

  /// Called whenever a fresh sign-in happens (login or signup
  /// confirmation). Brand-new accounts have no `profiles` row yet —
  /// that's how we know to route them through onboarding before the
  /// main shell.
  Future<void> _onSignedIn() async {
    setState(() => _loading = true);
    var needsOnboarding = false;
    try {
      await (() async {
        needsOnboarding = await _resolveNeedsOnboarding();
        if (!needsOnboarding) {
          await _hydrateAuthedSession();
        }
      })().timeout(const Duration(seconds: 8), onTimeout: () {
        debugPrint('_onSignedIn: authed-state load timed out');
      });
    } catch (e, s) {
      debugPrint('_onSignedIn failed: $e\n$s');
    }
    // A brand-new account is exactly the one with no usable profiles row yet,
    // which is what needsOnboarding means — and it reads the same whether the
    // user arrived by email, Google or Apple, so the sign-up / login split is
    // decided here rather than in each provider's own path.
    final method = AuthService.lastSignInMethod;
    if (method.isNotEmpty) {
      if (needsOnboarding) {
        Attribution.logSignUp(method);
      } else {
        Attribution.logLogin(method);
      }
    }
    if (!mounted) return;
    // Déconnecté en cours de route (compte qui n'existe plus).
    if (!AuthService.isAuthenticated) {
      _onSignedOut();
      return;
    }
    setState(() {
      _authed = true;
      _activeUid = AuthService.currentUserId;
      _needsOnboarding = needsOnboarding;
      _loading = false;
    });
  }

  /// « Changer de compte » : le compte connecté n'est plus celui affiché. On
  /// referme tout, on coupe ce qui écoutait pour l'ancien compte, puis on
  /// recharge comme après une connexion.
  Future<void> _onAccountChanged() async {
    if (!mounted) return;
    final uid = AuthService.currentUserId;
    if (uid == _activeUid) return;
    rootNavigatorKey.currentState?.popUntil((r) => r.isFirst);
    if (uid.isEmpty) {
      _onSignedOut();
      return;
    }
    _activeUid = uid;
    // L'écran d'attente : l'ancien écran principal est détruit avec ses
    // listes et ses abonnements.
    setState(() => _loading = true);
    try {
      PresenceService.stop();
      await ChatUnread.stop();
      await FriendRequestUnread.stop();
      await RevenueCat.logOut();
      await UserPrefs.clearAccountIdentity();
    } catch (e) {
      debugPrint('account change cleanup failed: $e');
    }
    if (!mounted) return;
    NavTab.select(NavTab.discover);
    await _onSignedIn();
  }

  void _onSignedOut() {
    // Compte supprimé : on referme les pages ouvertes par-dessus, sinon l'écran
    // de connexion reste caché derrière elles.
    if (AccountGuard.hasNotice) {
      rootNavigatorKey.currentState?.popUntil((r) => r.isFirst);
    }
    _activeUid = '';
    setState(() {
      _loading = false;
      _authed = false;
      _needsOnboarding = false;
    });
    // Detach from RevenueCat so the next user starts on a clean store id.
    unawaited(RevenueCat.logOut());
    // Same for the cached identity: the next account must not inherit it.
    unawaited(UserPrefs.clearAccountIdentity());
  }

  /// True when this auth user has never completed onboarding — detected
  /// by the absence of a `profiles` row (or one with no display name)
  /// on Supabase. This is the source of truth so a returning user
  /// signing in on a fresh device skips onboarding even though local
  /// prefs are empty.
  Future<bool> _resolveNeedsOnboarding() async {
    final uid = AuthService.currentUserId;
    _bootProfile = null;
    if (uid.isEmpty) return false;
    if (!isSupabaseReady) return false;
    // Le fil Discover part MAINTENANT, pendant que le profil se lit, au lieu
    // d'attendre que l'écran principal soit monté pour commencer. C'est lui que
    // l'écran de démarrage attend. Sans effet pour un compte sans profil (le
    // serveur ne lui rend rien) : son écran ne le lira pas.
    ProfileApi.prewarmDiscoverFeed(uid);
    try {
      final remote = await ProfileApi.fetchById(uid);
      // Pas de ligne : nouveau compte… ou compte supprimé.
      if (remote == null && await AccountGuard.signOutIfDeleted()) {
        return false;
      }
      final needs = remote == null || remote.displayName.trim().isEmpty;
      // Lu une fois : [_hydrateAuthedSession], appelé juste après, le reprend
      // au lieu de refaire la même requête. Seulement quand il est bien appelé
      // juste après (compte déjà installé) : un compte envoyé à l'inscription
      // ne le sera que bien plus tard, avec un profil qui aura changé.
      if (remote != null && !needs) {
        _bootProfile = (uid: uid, profile: remote);
      }
      return needs;
    } catch (_) {
      // On network failure, don't trap a returning user in onboarding —
      // assume they're set up and let them retry from the profile tab.
      return false;
    }
  }

  /// Le profil du compte tel que [_resolveNeedsOnboarding] vient de le lire.
  ///
  /// Les deux fonctions s'enchaînent au démarrage et demandaient chacune le
  /// même profil : deux allers-retours réseau identiques, bout à bout, pendant
  /// que l'écran de démarrage attendait. La première pose sa réponse ici, la
  /// seconde la prend (une seule fois : elle est effacée à la lecture, et
  /// n'est jamais reprise pour un autre compte).
  ({String uid, RemoteProfile profile})? _bootProfile;

  /// Side-effects that depend on having a current auth user: mirror the
  /// locally-stored onboarding data (display name + spoken language) up
  /// to the Supabase `profiles` row, then start the unread-count
  /// listener.
  Future<void> _hydrateAuthedSession() async {
    final uid = AuthService.currentUserId;
    if (uid.isEmpty) return;
    // EN PREMIER, avant le moindre await.
    //
    // Le battement de présence était la DERNIÈRE ligne de cette fonction, après
    // deux allers-retours réseau attendus (lecture du profil, puis upsert de la
    // langue). Il suffit qu'un seul jette — réseau capricieux au démarrage à
    // froid, ce qui arrive sur un téléphone bien plus que sur un navigateur de
    // bureau dont la session est déjà chaude — pour que l'exception remonte au
    // try/catch de l'appelant et que ces lignes-là ne s'exécutent JAMAIS. Il
    // n'y a qu'un seul point d'appel et aucune reprise : la présence est alors
    // morte pour toute la session, et l'appareil reste invisible aux autres
    // sans que rien ne le signale.
    //
    // Or elle n'a besoin de rien de tout ça : juste de l'identifiant, qu'on
    // vient de lire. Rien qui puisse échouer avant elle ne doit pouvoir
    // l'empêcher de battre.
    PresenceService.start(uid);
    // Tie store purchases to this account (no-op on web / unconfigured).
    unawaited(RevenueCat.identify(uid));
    unawaited(
      Attribution.identify(uid).whenComplete(Attribution.checkEngaged),
    );
    final profile = await UserPrefs.loadProfile();
    // The ACCOUNT (remote profile) is the source of truth for the interface
    // language: a change made on another device / the web syncs DOWN here
    // instead of this device's stale local cache clobbering it. Fetch it once
    // and reuse it for the language sync AND the returning-user path.
    RemoteProfile? remote;
    var remoteOk = false;
    final handed = _bootProfile;
    _bootProfile = null;
    try {
      remote = handed != null && handed.uid == uid
          ? handed.profile
          : await ProfileApi.fetchById(uid);
      remoteOk = true;
      // Compte Pro en base (donné à la main ou payé sur le web) : l'app doit le
      // savoir même sans achat sur ce téléphone.
      if (remote != null) {
        RevenueCat.setServerGrantedPro(remote.isPro || remote.isPlus);
      }
    } catch (e) {
      debugPrint('hydrate fetch remote profile failed: $e');
    }
    final remoteLang = remote?.language.trim() ?? '';
    // Le masquage du statut vient du COMPTE, à chaque lancement, et pas du
    // cache local qui n'était confronté à rien en dehors de l'écran Réglages.
    // Seulement sur une lecture réussie : sur un échec réseau on garde ce
    // qu'on avait, plutôt que de démasquer quelqu'un qui s'était caché.
    if (remoteOk && remote != null) {
      unawaited(AppSettings.adoptAccountHideOnline(remote.hideOnlineStatus));
    }

    if (profile != null && profile.firstName.isNotEmpty) {
      // Prefer the account's language; fall back to the local pick only when
      // the account genuinely has none yet (read OK + empty).
      final lang = remoteLang.isNotEmpty ? remoteLang : profile.sourceLang;
      if (lang.trim().isNotEmpty) {
        AppStrings.setFromCode(lang);
        if (!kIsWeb) {
          // STT reads this phone's own mic, so the model we need is the one for
          // the account's language. Downloaded once, never during a call.
          unawaited(AsrService.instance.ensureLanguageInstalled(lang));
          // Same language, its premium voice(s) — both halves of the gender
          // pair, the only voices this account downloads. A mid-call language
          // change falls back to the OS voice (call_screen._speakOne).
          unawaited(SpeechService.instance.prefetchLanguage(lang));
          unawaited(SpeechService.instance.ensureLanguageInstalled(lang));
        }
        // Keep the local cache in step so the next cold boot restores in the
        // account's language immediately (no stale-language flash).
        if (lang != profile.sourceLang) {
          await UserPrefs.setSourceLang(lang);
        }
      }
      // Le prénom et le genre suivent le COMPTE, comme la langue. Avant, le
      // cache local était renvoyé tel quel : un renommage (qui n'écrit que le
      // compte) était écrasé par l'ancien prénom au démarrage suivant. Le
      // cache ne sert plus que pour un compte qui n'a encore rien.
      final remoteName = remote?.displayName.trim() ?? '';
      final name = remoteName.isNotEmpty ? remoteName : profile.firstName;
      if (name != profile.firstName) await UserPrefs.setFirstName(name);
      final remoteGender = remote?.gender.trim() ?? '';
      // Only publish UP when we have a trustworthy read of the account. Two
      // devices can share one account, so a flaky read on THIS device must
      // never clobber the language the OTHER device just set — skip the write
      // rather than risk pushing this device's stale cache.
      if (remoteOk) {
        // PAS attendu. Cette écriture (et celle du pays, derrière) retenait
        // l'écran de démarrage le temps d'un ou deux allers-retours de plus,
        // alors que rien dans la suite ne lit son résultat : la ligne existe
        // déjà (on vient de la lire), l'app n'a pas à patienter pour la
        // réécrire. Les deux restent dans le même ordre l'une derrière l'autre.
        final gender = remoteGender.isNotEmpty ? remoteGender : profile.gender;
        final pushCountry =
            profile.country.isNotEmpty && (remote?.country.isEmpty ?? true);
        final city = remote?.city ?? '';
        unawaited(() async {
          await ProfileApi.upsertMyProfile(
            deviceId: uid,
            displayName: name,
            language: lang,
            gender: gender,
          );
          // upsertMyProfile doesn't carry country — a location picked (GPS or
          // manual) during the pre-login first-run wizard only ever reached
          // local prefs until now; push it up the moment an account exists.
          // Never clobber an existing remote value with a blank local one.
          if (pushCountry) {
            await ProfileApi.updateMyLocation(
              userId: uid,
              country: profile.country,
              city: city,
            );
          }
        }().catchError((Object e) {
          debugPrint('hydrate profile sync failed: $e');
        }));
      }
    } else if (remote != null) {
      // Returning user on a fresh device / freshly-installed app: local prefs
      // are empty but the account holds their name + language. Apply it and
      // cache everything so the next cold boot restores instantly.
      if (remoteLang.isNotEmpty) AppStrings.setFromCode(remoteLang);
      if (remote.displayName.trim().isNotEmpty) {
        await UserPrefs.completeOnboarding(
          firstName: remote.displayName,
          sourceLang: remote.language,
          targetLang: '',
          gender: remote.gender,
          country: remote.country,
        );
      }
    }
    // Belt-and-suspenders: the language-sync upsert above is skipped when the
    // remote profile read failed (offline / flaky DNS at launch), which used
    // to leave the account with an auth session but NO profiles row — every
    // later message / friend-request / call-ring then crashed on the FK
    // (23503 "key not present in table profiles"). Guarantee the row exists
    // now, insert-only so a shared account's language is never clobbered.
    unawaited(ProfileApi.ensureMyProfileRow());
    unawaited(ChatUnread.start(uid).then((_) async {
      // Les groupes : bannière + pastille aussi pour leurs messages.
      final groups = await GroupApi.fetchMine(uid);
      await ChatUnread.watchGroups(
        {for (final g in groups) g.conversationId: g.name},
        muted: {
          for (final g in groups)
            if (g.memberOf(uid)?.muted ?? false) g.conversationId,
        },
      );
    }));
    // Le guide d'accueil du compte officiel Swayco arrive dès cette ouverture :
    // sa pastille s'ajoute à celle de Messages.
    unawaited(OfficialApi.refreshBadge());
    OfficialApi.watch();
    // Apply the user's saved Settings preferences.
    final prefs = await SharedPreferences.getInstance();
    // In-app sounds: gate the CallAlert ring / dial tone.
    CallAlert.soundsEnabled =
        prefs.getBool(AppSettings.kInAppSounds) ?? true;
    // Push: only register the transport target when the user hasn't
    // turned push off in Settings. No-op on platforms where the
    // notification client is a stub (web, or native before FCM is
    // wired).
    if (prefs.getBool(AppSettings.kPush) ?? true) {
      // Boot only registers the FCM token when permission is ALREADY granted
      // — it never fires the native prompt cold. A fresh user is asked later,
      // with rationale, via the message-list priming flow ([NotifEnableFlow]),
      // so the one-shot iOS prompt isn't wasted before they understand why.
      unawaited(NotificationClient.registerIfAuthorized(uid));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      // La langue ET la variante portugaise (Brésil / Portugal) redessinent l'app.
      listenable:
          Listenable.merge([AppStrings.currentBcp47, AppStrings.ptBrazilian]),
      builder: (context, _) {
        return ValueListenableBuilder<Appearance>(
          valueListenable: AppTheme.appearance,
          builder: (context, appearance, _) => MaterialApp(
          title: 'Swayco',
          navigatorKey: rootNavigatorKey,
          debugShowCheckedModeBanner: false,
          // Clair « halo de marque » / sombre ; "Système" suit le téléphone.
          theme: SC.lightMaterial(),
          darkTheme: SC.material(classicBlack: appearance == Appearance.black),
          themeMode: AppTheme.themeModeOf(appearance),
          // Honour the device's "Larger Text" setting (good for readability)
          // but cap it at 1.3× so an extreme accessibility font size can never
          // overflow buttons / headers / labels and break the layout.
          builder: (context, child) {
            // Les couleurs de fond / texte de SC suivent le thème actif : posées
            // ICI, avant que l'arbre ne se construise.
            final isLight = Theme.of(context).brightness == Brightness.light;
            final themeChanged = SC.apply(
              Theme.of(context).brightness,
              classicBlack: appearance == Appearance.black,
            );
            // L'apparence vient de changer (réglage ou téléphone) : on
            // reconstruit tous les écrans, sinon ils gardent leurs anciennes
            // couleurs.
            if (themeChanged) {
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => AppTheme.rebuildAll(),
              );
            }
            final mq = MediaQuery.of(context);
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: isLight
                  ? SystemUiOverlayStyle.dark.copyWith(
                      statusBarColor: Colors.transparent,
                    )
                  : SystemUiOverlayStyle.light.copyWith(
                      statusBarColor: Colors.transparent,
                    ),
              child: MediaQuery(
              data: mq.copyWith(
                textScaler: mq.textScaler.clamp(maxScaleFactor: 1.3),
              ),
              // App-wide: tapping anywhere that isn't an interactive widget
              // (button, field, scrollable…) dismisses the keyboard, so no
              // screen can leave it stuck open. translucent = it only catches
              // taps that fall through, never blocks real taps.
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                child: child ?? const SizedBox.shrink(),
              ),
            ));
          },
          home: ValueListenableBuilder<bool>(
            valueListenable: AppBoot.homeReady,
            builder: (context, homeReady, _) {
              // Keep the boot splash up until the landing screen is FULLY
              // ready: past bootstrap AND its content loaded (e.g. the Discover
              // feed reports via AppBoot) — so the app appears complete, never
              // as a spinner behind the splash. Always hold at least 3s so a
              // fast load doesn't skip the animation; dismiss afterwards even
              // if the clip is still playing.
              final showSplash =
                  _loading || !homeReady || !_minSplashElapsed;
              return Stack(
                children: [
                  // The real screen is built as soon as bootstrap resolves so
                  // it can load its data *behind* the splash; pure black until
                  // then.
                  Positioned.fill(
                    child: _loading
                        ? const ColoredBox(color: Color(0xFF000000))
                        : _buildHome(),
                  ),
                  // Splash overlay — cross-fades out once everything is ready,
                  // even if the Lottie is still playing.
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 450),
                      child: showSplash
                          ? const _BootSplash(key: ValueKey('splash'))
                          : const SizedBox.shrink(key: ValueKey('home')),
                    ),
                  ),
                ],
              );
            },
          ),
        ));
      },
    );
  }

  Widget _buildHome() {
    // Password-recovery link → set a new password, then back to login.
    // Checked first: the link also opens a session, which every branch
    // below would otherwise route into the app.
    if (_passwordRecovery) {
      return NewPasswordScreen(
        onDone: () {
          if (!mounted) return;
          setState(() {
            _passwordRecovery = false;
            // NewPasswordScreen signs the recovery session out on success.
            _authed = AuthService.isAuthenticated;
          });
        },
      );
    }
    // Guest-invite link → straight to the join screen, no login.
    if (_guestInvite != null) {
      return GuestJoinScreen(
        invite: _guestInvite!,
        translation: _getTranslation(),
      );
    }
    // Login first. Onboarding only runs for brand-new accounts (no
    // Supabase profile row) — returning users go straight to the shell.
    if (!_authed) {
      return const LoginScreen();
    }
    if (_needsOnboarding) {
      return OnboardingScreen(
        onCompleted: () async {
          await _hydrateAuthedSession();
          if (!mounted) return;
          setState(() => _needsOnboarding = false);
          // Tout de suite après l'onboarding : la demande d'autorisation des
          // notifications (iPhone et Android 13+), avec son écran d'explication
          // d'abord pour ne pas gaspiller l'unique demande du système. Seulement
          // si elle n'a jamais été posée ; refusée plus tard, la bannière de la
          // liste des messages renvoie vers les réglages.
          if (!kIsWeb) {
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              try {
                if (await NotificationClient.notifStatus() != 'undetermined') {
                  return;
                }
                final ctx = rootNavigatorKey.currentContext;
                if (ctx == null || !ctx.mounted) return;
                await NotifEnableFlow.run(ctx, moment: 'onboarding');
              } catch (e) {
                debugPrint('post-onboarding notif prompt failed: $e');
              }
            });
          }
        },
      );
    }
    // Une clé par compte : rien de l'écran d'un compte ne passe à un autre.
    return RootShell(
      key: ValueKey('shell-$_activeUid'),
      translation: _getTranslation(),
    );
  }
}
