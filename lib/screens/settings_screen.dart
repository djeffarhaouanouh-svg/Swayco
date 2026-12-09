import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/analytics.dart';
import '../services/app_theme.dart';
import '../services/app_settings.dart';
import '../services/account_switcher.dart';
import '../services/app_strings.dart';
import '../services/voice_intro_api.dart';
import 'saved_profiles_screen.dart';
import '../widgets/account_switcher_sheet.dart';
import 'forgot_password_screen.dart';
import '../services/ui_variant.dart';
import '../services/presence_service.dart';
import '../services/swayco_sounds.dart';
import '../services/auth_service.dart';
import '../services/block_api.dart';
import '../services/device_id.dart';
import '../services/ios_callkit.dart';
import '../services/languages.dart';
import '../services/notification_client.dart';
import '../services/profile_api.dart';
import '../services/profile_cache.dart';
import '../services/revenue_cat.dart';
import '../services/supabase_service.dart';
import '../services/user_prefs.dart';
import '../theme/swayco_theme.dart';
import '../widgets/page_loader.dart';
import '../widgets/settings_hero.dart';
import '../widgets/location_picker_sheet.dart';
import '../widgets/wheel_picker_sheet.dart';
import '../widgets/mesh_background.dart';
import '../widgets/profile_avatar.dart';
import '../widgets/swayco_dialog.dart';
import '../widgets/swayco_popups_extra.dart';
import 'paywall_screen.dart';
import 'verification_flow.dart';
import '../services/friendly_error.dart';

/// Hosts every secondary account-level action that doesn't belong on the
/// main profile view: account management, notification toggles, privacy,
/// language & translation prefs, subscription, help/legal. Keeps the
/// Profile tab focused on identity (avatar / bio / stats).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  // Toggle preferences are stored in SharedPreferences. Keys are namespaced
  // so they don't collide with the existing UserPrefs keys.
  static const _kPush = AppSettings.kPush;
  static const _kHideOnline = AppSettings.kHideOnline;
  static const _kHideFromCountry = AppSettings.kHideFromCountry;

  bool _busy = false;
  bool _canSwitchAccount = false;
  bool _push = true;
  bool _emailNotifs = true;
  bool _hideOnline = false;
  bool _hideFromCountry = false;
  // My profile — used to render the translation-credits card (moved here
  // from the profile screen).
  RemoteProfile? _profile;

  /// A verification selfie is waiting for the team's decision.
  bool _verifPending = false;

  // '' means "not chosen yet" — calls fall back to the interface language
  // (see UserPrefs.loadCallSpokenLang / resolveSpokenLanguage).
  String _callLang = '';

  /// « Ne plus me demander » coché dans le pop-up de langue avant l'appel.
  bool _callLangDontAsk = false;
  String get _callLangLabel {
    if (_callLang.isEmpty) return AppStrings.t('settings_call_lang_default');
    return findCallLanguageByCode(_callLang)?.label ?? _callLang.toUpperCase();
  }

  String get _email => AuthService.currentEmail;
  // Real version + build, loaded from package_info_plus in initState.
  String _appVersion = '—';

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _loadVersion();
    AccountSwitcher.available().then((ok) {
      if (mounted && ok) setState(() => _canSwitchAccount = true);
    });
    UserPrefs.loadCallSpokenLang().then((saved) {
      if (mounted) {
        setState(() {
          _callLang = saved.lang;
          _callLangDontAsk = saved.dontAsk;
        });
      }
    });
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _appVersion = '${info.version} (${info.buildNumber})');
    } catch (_) {
      // Leave the placeholder if the platform channel is unavailable.
    }
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    // Mon profil est déjà en mémoire dans presque tous les cas : la page se
    // peint avec lui tout de suite, la lecture ci-dessous le confirme.
    final known = ProfileCache.getFull(AuthService.currentUserId);
    setState(() {
      _push = p.getBool(_kPush) ?? true;
      // Local cache used for instant render — DB value below overrides.
      _hideOnline = p.getBool(_kHideOnline) ?? false;
      _hideFromCountry = p.getBool(_kHideFromCountry) ?? false;
      if (known != null && _profile == null) {
        _profile = known;
        _emailNotifs = known.emailNotifications;
      }
    });
    // Pull the canonical hide_online_status from Supabase so what's on
    // screen matches what other clients see.
    if (isSupabaseReady) {
      // La vérification en attente part en même temps que le profil, au lieu
      // d'attendre sa réponse. Séparée : une table absente (migration 0077 pas
      // encore appliquée) ne doit rien casser d'autre dans les réglages.
      final pendingF = ProfileApi.hasPendingVerification()
          .then<bool?>((v) => v, onError: (_) => null);
      try {
        final uid = await DeviceId.getOrCreate();
        final remote = await ProfileApi.fetchById(uid);
        if (!mounted || remote == null) return;
        setState(() {
          _profile = remote;
          _emailNotifs = remote.emailNotifications;
        });
        if (remote.hideOnlineStatus != _hideOnline) {
          setState(() => _hideOnline = remote.hideOnlineStatus);
          // Le notifier AUSSI, pas seulement le disque : c'est lui que les
          // écrans consultent pour peindre les pastilles. Sans ça, la
          // réconciliation ne prenait effet qu'au lancement suivant.
          await AppSettings.adoptAccountHideOnline(remote.hideOnlineStatus);
        }
      } catch (_) {}
      final pending = await pendingF;
      if (pending != null && mounted) setState(() => _verifPending = pending);
    }
  }

  /// La vérification du profil : un selfie avec un geste, relu par l'équipe.
  Future<void> _openVerification() async {
    final sent = await VerificationScreen.open(context);
    if (sent == true && mounted) setState(() => _verifPending = true);
  }

  /// Trois états : vérifié (rien à faire), en attente de décision, ou pas
  /// encore demandé — seul celui-là ouvre le parcours. Un refus remet la
  /// ligne dans ce dernier état : la personne peut réessayer.
  Widget _verificationRow() {
    if (_profile?.isVerified ?? false) {
      return _SettingsRow(
        icon: Icons.verified_rounded,
        label: AppStrings.t('seal_verified'),
      );
    }
    if (_verifPending) {
      return _SettingsRow(
        icon: Icons.hourglass_top_rounded,
        label: AppStrings.t('verif_settings_row'),
        trailing: _SubtleText(AppStrings.t('verif_pending')),
      );
    }
    return _SettingsRow(
      icon: Icons.verified_outlined,
      label: AppStrings.t('verif_settings_row'),
      onTap: _openVerification,
    );
  }

  Future<void> _setHideOnline(bool value) async {
    setState(() => _hideOnline = value);
    await _saveBool(_kHideOnline, value);
    // Push the new value into the live in-memory notifier so every
    // screen rendering presence (chat list, chat thread, own profile)
    // hides peers' online dots immediately — the rule is reciprocal:
    // if I'm hiding from the network I don't see anyone else either.
    AppSettings.hideOnlineLocal.value = value;
    final uid = await DeviceId.getOrCreate();
    final ok = await ProfileApi.updateHideOnlineStatus(
      userId: uid,
      hide: value,
    );
    if (!ok && mounted) {
      // Roll back the optimistic UI if the DB write failed.
      setState(() => _hideOnline = !value);
      await _saveBool(_kHideOnline, !value);
      AppSettings.hideOnlineLocal.value = !value;
      _toast(AppStrings.t('settings_save_failed'));
    } else if (!value) {
      // Statut reaffiche : on reparait tout de suite.
      PresenceService.touchNow();
    }
  }

  /// Toggle re-engagement emails. Source of truth is the remote profile column
  /// the backend reads, so this writes straight to Supabase (optimistic, with
  /// rollback on failure).
  Future<void> _setEmailNotifs(bool value) async {
    setState(() => _emailNotifs = value);
    final uid = await DeviceId.getOrCreate();
    final ok = await ProfileApi.updateEmailNotifications(
      userId: uid,
      enabled: value,
    );
    if (!ok && mounted) {
      setState(() => _emailNotifs = !value);
      _toast(AppStrings.t('settings_save_failed'));
    }
  }

  Future<void> _setHideFromCountry(bool value) async {
    setState(() => _hideFromCountry = value);
    await _saveBool(_kHideFromCountry, value);
    final uid = await DeviceId.getOrCreate();
    final ok = await ProfileApi.updateHideFromCountry(userId: uid, hide: value);
    if (!ok && mounted) {
      setState(() => _hideFromCountry = !value);
      await _saveBool(_kHideFromCountry, !value);
      _toast(AppStrings.t('settings_save_failed'));
    }
  }

  Future<void> _saveBool(String key, bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(key, value);
  }

  /// Register or drop the push transport target when the user flips the
  /// Push toggle. No-op on platforms where the notification client is a
  /// stub (web, or native before FCM is wired).
  Future<void> _applyPushPref(bool enabled) async {
    final uid = await DeviceId.getOrCreate();
    if (enabled) {
      await NotificationClient.register(uid);
    } else {
      await NotificationClient.unregister(uid);
    }
  }

  // ───── Actions ─────────────────────────────────────────────────────────

  /// Same rename rule as the inline editor on the Profile tab: once every
  /// [profileNameChangeCooldown] (the DB trigger from migration 0044 is the
  /// real guard — this is just the friendly front door that says how long
  /// is left instead of a generic failed save).
  Future<void> _editName() async {
    final uid = await DeviceId.getOrCreate();
    if (uid.isEmpty || !mounted) return;
    final current = _profile?.displayName ?? '';
    final changedAt = _profile?.nameChangedAt;
    if (changedAt != null) {
      final elapsed = DateTime.now().difference(changedAt);
      if (elapsed < profileNameChangeCooldown) {
        final remaining = profileNameChangeCooldown - elapsed;
        final daysLeft = (remaining.inDays + 1)
            .clamp(1, profileNameChangeCooldown.inDays);
        _toast(AppStrings.t('name_change_cooldown', args: {'days': '$daysLeft'}));
        return;
      }
    }
    final ctrl = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => SwaycoTextPromptDialog(
        title: AppStrings.t('settings_first_name'),
        controller: ctrl,
        maxLength: profileNameMaxLength,
      ),
    );
    ctrl.dispose();
    if (result == null || !mounted) return;
    final trimmed = result.trim();
    if (trimmed.isEmpty || trimmed == current) return;
    setState(() => _busy = true);
    final saved = await ProfileApi.updateMyName(userId: uid, name: trimmed);
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved == null) {
      _toast(AppStrings.t('save_failed'));
      return;
    }
    await UserPrefs.setFirstName(saved);
    if (!mounted) return;
    setState(() => _profile = _profile?.copyWith(
          displayName: saved,
          nameChangedAt: DateTime.now(),
        ));
  }

  /// "Paris, France", "France" (GPS only yields a country) or "—".
  String get _locationLabel {
    final label = [
      _profile?.city.trim() ?? '',
      _profile?.country.trim() ?? '',
    ].where((s) => s.isNotEmpty).join(', ');
    return label.isEmpty ? '—' : label;
  }

  Future<void> _editLocation() async {
    final uid = await DeviceId.getOrCreate();
    if (uid.isEmpty || !mounted) return;
    final result = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => LocationPickerSheet(
        initialCountry: _profile?.country ?? '',
        initialCity: _profile?.city ?? '',
        showDetect: true,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    final ok = await ProfileApi.updateMyLocation(
      userId: uid,
      country: result.$1,
      city: result.$2,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      _toast(AppStrings.t('save_failed'));
      return;
    }
    setState(
      () => _profile = _profile?.copyWith(country: result.$1, city: result.$2),
    );
  }

  Future<void> _changePassword() async {
    if (_email.isEmpty) {
      _toast(AppStrings.t('settings_email_not_found'));
      return;
    }
    final ok = await _confirm(
      title: AppStrings.t('settings_change_password'),
      body: AppStrings.t('settings_change_pwd_body', args: {'email': _email}),
      confirmLabel: AppStrings.t('settings_change_pwd_confirm'),
      destructive: false,
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await AuthService.resetPassword(_email);
      if (!mounted) return;
      // Le code arrive par e-mail : on ouvre tout de suite l'écran
      // où le saisir (le lien de l'e-mail ne marche que sur le web).
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) =>
              ForgotPasswordScreen(initialEmail: _email, alreadySent: true),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    final ok = await _confirm(
      title: AppStrings.t('profile_signout_confirm_title'),
      body: AppStrings.t('profile_signout_confirm_body'),
      confirmLabel: AppStrings.t('profile_signout'),
      destructive: false,
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      // Push targets are per-DEVICE. Leaving them behind means this handset
      // keeps ringing for the account we're leaving — including for calls
      // placed from this very phone by the next account signed in here.
      final uid = await DeviceId.getOrCreate();
      await NotificationClient.unregister(uid);
      await IosCallKit.unregisterToken(uid);
      HapticFeedback.mediumImpact();
      SwaycoSounds.play(SwSound.signOut);
      // D'autres comptes gardés sur ce téléphone : on passe au suivant au
      // lieu d'afficher l'écran de connexion.
      if (await AccountSwitcher.leaveCurrentForAnother()) return;
      await AuthService.signOut();
      // AuthService.signOut() flips the ROOT widget's _authed flag, which
      // makes it build the login screen — but that only changes what the
      // BOTTOM route of the stack shows. This screen was pushed on top of
      // it, so without popping back explicitly the user stayed stranded on
      // Settings (or wherever they came from) instead of landing on login.
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Les raisons proposées : clé envoyée aux statistiques (jamais le texte, qui
  /// change selon la langue) + texte affiché. La 1re, neutre, est celle qui est
  /// sélectionnée par défaut : valider sans toucher la roue ne biaise rien.
  static const List<(String, String)> _leaveReasons = [
    ('skip', 'leave_why_skip'),
    ('no_replies', 'leave_why_no_replies'),
    ('fake_profiles', 'leave_why_fake'),
    ('translation', 'leave_why_translation'),
    ('other_app', 'leave_why_other_app'),
    ('ads', 'leave_why_ads'),
    ('just_testing', 'leave_why_testing'),
    ('other', 'leave_why_other'),
  ];

  /// La clé de la raison choisie, ou `none` si la feuille a été fermée.
  Future<String> _askLeaveReason() async {
    final i = await showWheelPicker(
      context: context,
      title: AppStrings.t('leave_why_title'),
      emoji: '👋',
      labels: [for (final r in _leaveReasons) AppStrings.t(r.$2)],
    );
    return i == null ? 'none' : _leaveReasons[i].$1;
  }

  Future<void> _deleteAccount() async {
    final ok = await _confirm(
      title: AppStrings.t('settings_delete_title'),
      body: AppStrings.t('settings_delete_body'),
      confirmLabel: AppStrings.t('settings_delete_confirm'),
      destructive: true,
    );
    if (ok != true) return;
    // « Pourquoi tu pars ? » — une seule question, avant d'effacer : après, le
    // compte (et l'identité des statistiques) n'existe plus. Fermer la feuille
    // = ne pas répondre ; la suppression se fait dans tous les cas.
    final reason = await _askLeaveReason();
    if (!mounted) return;
    Analytics.track('account_deleted', props: {'reason': reason});
    await Analytics.flush().timeout(const Duration(seconds: 5), onTimeout: () {});
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final uid = await DeviceId.getOrCreate();
      // 1. Drop the user's push targets so the FCM token / web push
      //    subscription doesn't outlive the account.
      await NotificationClient.unregister(uid);
      await IosCallKit.unregisterToken(uid);
      // Les fichiers audio ne suivent pas la suppression de la ligne.
      await VoiceIntroApi.removeAllFiles();
      // 2. Wipe the legacy local profile copy.
      await ProfileApi.deleteMyProfile(uid);
      // 3. Server-side wipe via the SECURITY DEFINER RPC: deletes the
      //    row in auth.users and cascades to every public.* table that
      //    references it. Required by App Store §5.1.1(v) +
      //    Play Store UGC rules — partial deletes (just the profile)
      //    aren't acceptable.
      if (isSupabaseReady) {
        await Supabase.instance.client.rpc('delete_my_account');
      }
      // 4. Sign out locally, then actually pop back to the login screen
      //    (see _signOut — the auth listener alone only changes what the
      //    bottom route shows, it doesn't pop this pushed one).
      HapticFeedback.mediumImpact();
      SwaycoSounds.play(SwSound.signOut);
      if (await AccountSwitcher.leaveCurrentForAnother()) return;
      await AuthService.signOut();
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Interface-language picker — la même roulette que la taille : une liste
  /// à format imposé, drapeau + nom dans la langue elle-même.
  Future<void> _openLanguagePicker() async {
    final current = interfacePickerCode(AppStrings.currentBcp47.value);
    final langs = interfaceLanguages;
    final start = langs.indexWhere((l) => l.code == current);
    final picked = await showWheelPicker(
      context: context,
      title: AppStrings.t('settings_lang_interface'),
      emoji: '🌍',
      labels: [for (final l in langs) '${l.flag}  ${l.label}'],
      initialIndex: start < 0 ? 0 : start,
    );
    if (picked == null) return;
    final code = langs[picked].code;
    if (code != current) await _setInterfaceLanguage(code);
  }

  /// Apply + persist the chosen UI language. The app's locale follows the
  /// profile's `language`, so we set it live, cache it locally and push it to
  /// Supabase so it sticks across cold boots.
  Future<void> _setInterfaceLanguage(String pickerCode) async {
    // « pt-BR » = ligne du sélecteur : le compte reste en `pt`, seule
    // l'interface (Brésil / Portugal) change.
    final code = interfaceLanguageOf(pickerCode);
    if (code == 'pt') {
      await UiVariant.setPortugueseBrazilian(pickerCode == 'pt-BR');
    }
    AppStrings.setFromCode(code);
    await UserPrefs.setSourceLang(code);
    final profile = _profile;
    if (profile != null &&
        profile.displayName.trim().isNotEmpty &&
        AuthService.isAuthenticated) {
      final uid = await DeviceId.getOrCreate();
      await ProfileApi.upsertMyProfile(
        deviceId: uid,
        displayName: profile.displayName,
        language: code,
        gender: profile.gender,
      );
    }
    if (!mounted) return;
    setState(() => _profile = _profile?.copyWith(language: code));
  }

  /// Distinct from the interface language: what you speak/get transcribed
  /// as ON A CALL (UserPrefs.keyCallSpokenLang). Local-only — someone can
  /// run calls in a language without rewriting their account. Previously
  /// only settable mid-call; this is the same UserPrefs field, just
  /// reachable before the first call too.
  Future<void> _openCallLanguagePicker() async {
    final saved = await UserPrefs.loadCallSpokenLang();
    if (!mounted) return;
    final current =
        saved.lang.isNotEmpty ? saved.lang : AppStrings.currentBcp47.value;
    final langs = callLanguages;
    final start = langs.indexWhere((l) => l.code == callLanguageCode(current));
    final picked = await showWheelPicker(
      context: context,
      title: AppStrings.t('settings_section_call_lang'),
      emoji: '🗣️',
      labels: [for (final l in langs) '${l.flag}  ${l.label}'],
      initialIndex: start < 0 ? 0 : start,
    );
    if (picked == null || !mounted) return;
    final code = langs[picked].code;
    await UserPrefs.saveCallSpokenLang(code, dontAsk: saved.dontAsk);
    if (mounted) setState(() => _callLang = code);
  }

  void _openSavedProfiles() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const SavedProfilesScreen()),
    );
  }

  void _openBlockedUsers() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const _BlockedUsersScreen()),
    );
  }

  void _openHelp() => _openExternal('https://www.swayco.fr/help');
  void _contactSupport() => _openExternal('mailto:support@swayco.fr');
  void _openTerms() => _openExternal('https://www.swayco.fr/terms');
  void _openPrivacy() => _openExternal('https://www.swayco.fr/privacy');

  /// Try to open [url] in the device browser (or mail client for
  /// `mailto:` URLs). Falls back to a toast if the device can't handle
  /// the URI — never crashes.
  Future<void> _openExternal(String url) async {
    final uri = Uri.parse(url);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      _toast(url);
    }
  }

  // ───── Helpers ─────────────────────────────────────────────────────────

  Future<bool?> _confirm({
    required String title,
    required String body,
    required String confirmLabel,
    required bool destructive,
  }) {
    return showSwaycoConfirm(
      context: context,
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      destructive: destructive,
    );
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: SC.menu,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ───── Build ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SC.bg,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: SC.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        // Le retour : le rond de verre où l'engrenage du profil vient se poser
        // (même place que le retour du profil : 14 du bord, 44 de diamètre).
        leadingWidth: 72,
        leading: Navigator.of(context).canPop()
            ? Padding(
                padding: const EdgeInsets.only(left: 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SettingsBackButton(
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
              )
            : null,
        title: Text(AppStrings.t('settings_title'), style: SCText.h3),
      ),
      body: MeshBackground(
        child: SafeArea(
          child: AbsorbPointer(
            absorbing: _busy,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _SectionHeader(label: AppStrings.t('settings_section_lang')),
                _SettingsCard(
                  children: [
                    _SettingsRow(
                      icon: Icons.language,
                      label: AppStrings.t('settings_lang_interface'),
                      trailing: _SubtleText(
                        interfaceLanguageLabel(AppStrings.currentBcp47.value),
                      ),
                      onTap: _openLanguagePicker,
                    ),
                  ],
                ),

                _SectionHeader(
                  label: AppStrings.t('settings_section_appearance'),
                ),
                const _SettingsCard(children: [_AppearanceRow()]),

                _SectionHeader(
                  label: AppStrings.t('settings_section_call_lang'),
                ),
                _SettingsCard(
                  children: [
                    _SettingsRow(
                      icon: Icons.call_outlined,
                      label: AppStrings.t('call_language'),
                      trailing: _SubtleText(_callLangLabel),
                      onTap: _openCallLanguagePicker,
                    ),
                    // Le pop-up « Quelle langue vas-tu parler ? » : décoché par
                    // « Ne plus me demander », on le réactive ici.
                    _SettingsToggleRow(
                      icon: Icons.record_voice_over_outlined,
                      label: AppStrings.t('settings_call_lang_ask'),
                      value: !_callLangDontAsk,
                      onChanged: (v) async {
                        setState(() => _callLangDontAsk = !v);
                        final saved = await UserPrefs.loadCallSpokenLang();
                        await UserPrefs.saveCallSpokenLang(
                          saved.lang,
                          dontAsk: !v,
                        );
                      },
                    ),
                  ],
                ),

                _SectionHeader(label: AppStrings.t('settings_section_account')),
                _SettingsCard(
                  children: [
                    // « Changer de compte » : seulement là où la fonction est
                    // débloquée (le téléphone d'Iasmim).
                    if (_canSwitchAccount)
                      _SettingsRow(
                        icon: Icons.swap_horiz_rounded,
                        label: AppStrings.t('switch_account'),
                        trailing: _SubtleText(
                          _profile?.displayName.trim().isNotEmpty ?? false
                              ? _profile!.displayName.trim()
                              : '—',
                        ),
                        onTap: () => showAccountSwitcher(context),
                      ),
                    _SettingsRow(
                      icon: Icons.alternate_email,
                      label: AppStrings.t('settings_email'),
                      trailing: _SubtleText(_email.isEmpty ? '—' : _email),
                    ),
                    _SettingsRow(
                      icon: Icons.badge_outlined,
                      label: AppStrings.t('settings_first_name'),
                      trailing: _SubtleText(
                        _profile?.displayName.trim().isNotEmpty ?? false
                            ? _profile!.displayName.trim()
                            : '—',
                      ),
                      onTap: _editName,
                    ),
                    _SettingsRow(
                      icon: Icons.location_on_outlined,
                      label: AppStrings.t('onb_location_label'),
                      trailing: _SubtleText(_locationLabel),
                      onTap: _editLocation,
                    ),
                    _verificationRow(),
                    _SettingsRow(
                      icon: Icons.lock_reset,
                      label: AppStrings.t('settings_change_password'),
                      onTap: _changePassword,
                    ),
                  ],
                ),

                _SectionHeader(
                  label: AppStrings.t('settings_section_subscription'),
                ),
                _SettingsCard(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: RevenueCat.proActive,
                      builder: (_, active, _) => _SettingsRow(
                        icon: Icons.workspace_premium_outlined,
                        label: AppStrings.t('my_subscription_section'),
                        trailing: active
                            ? Icon(
                                Icons.check_circle_rounded,
                                color: SC.accentFg,
                                size: 20,
                              )
                            : null,
                        onTap: () => showPaywallSheet(context, source: 'settings'),
                      ),
                    ),
                  ],
                ),

                // Les profils mis de côté.
                const SizedBox(height: 14),
                _SettingsCard(
                  children: [
                    _SettingsRow(
                      icon: Icons.bookmark_border_rounded,
                      label: AppStrings.t('saved_profiles_title'),
                      onTap: _openSavedProfiles,
                    ),
                  ],
                ),

                _SectionHeader(
                  label: AppStrings.t('settings_section_notifications'),
                ),
                _SettingsCard(
                  children: [
                    _SettingsToggleRow(
                      icon: Icons.notifications_active_outlined,
                      label: AppStrings.t('settings_push'),
                      value: _push,
                      onChanged: (v) {
                        setState(() => _push = v);
                        _saveBool(_kPush, v);
                        _applyPushPref(v);
                      },
                    ),
                    _SettingsToggleRow(
                      icon: Icons.volume_up_outlined,
                      label: AppStrings.t('settings_app_sounds'),
                      value: SwaycoSounds.enabled,
                      onChanged: (v) {
                        setState(() {});
                        SwaycoSounds.setEnabled(v);
                      },
                    ),
                    _SettingsToggleRow(
                      icon: Icons.alternate_email,
                      label: AppStrings.t('settings_email_notifs'),
                      value: _emailNotifs,
                      onChanged: _setEmailNotifs,
                    ),
                  ],
                ),

                _SectionHeader(label: AppStrings.t('settings_section_privacy')),
                _SettingsCard(
                  children: [
                    _SettingsRow(
                      icon: Icons.block,
                      label: AppStrings.t('settings_blocked'),
                      onTap: _openBlockedUsers,
                    ),
                    _SettingsToggleRow(
                      icon: Icons.visibility_off_outlined,
                      label: AppStrings.t('settings_hide_online'),
                      value: _hideOnline,
                      onChanged: _setHideOnline,
                    ),
                    _SettingsToggleRow(
                      icon: Icons.public_off_outlined,
                      label: AppStrings.t('settings_hide_from_country'),
                      value: _hideFromCountry,
                      onChanged: _setHideFromCountry,
                    ),
                  ],
                ),

                _SectionHeader(label: AppStrings.t('settings_section_help')),
                _SettingsCard(
                  children: [
                    _SettingsRow(
                      icon: Icons.help_outline,
                      label: AppStrings.t('settings_help_faq'),
                      onTap: _openHelp,
                    ),
                    _SettingsRow(
                      icon: Icons.mail_outline,
                      label: AppStrings.t('settings_contact'),
                      onTap: _contactSupport,
                    ),
                    _SettingsRow(
                      icon: Icons.gavel_outlined,
                      label: AppStrings.t('settings_terms'),
                      onTap: _openTerms,
                    ),
                    _SettingsRow(
                      icon: Icons.privacy_tip_outlined,
                      label: AppStrings.t('settings_privacy'),
                      onTap: _openPrivacy,
                    ),
                    _SettingsRow(
                      icon: Icons.info_outline,
                      label: AppStrings.t('settings_version'),
                      trailing: _SubtleText(_appVersion),
                    ),
                  ],
                ),

                // Destructive actions — kept at the very bottom, each its
                // own section so the two aren't mistaken for one group.
                _SectionHeader(label: AppStrings.t('settings_section_signout')),
                _SettingsCard(
                  children: [
                    _SettingsRow(
                      icon: Icons.logout,
                      label: AppStrings.t('profile_signout'),
                      color: const Color(0xFFE53935),
                      onTap: _signOut,
                    ),
                  ],
                ),

                _SectionHeader(
                  label: AppStrings.t('settings_section_delete_account'),
                ),
                _SettingsCard(
                  children: [
                    _SettingsRow(
                      icon: Icons.delete_forever,
                      label: AppStrings.t('settings_delete_account'),
                      color: const Color(0xFFE53935),
                      onTap: _deleteAccount,
                    ),
                  ],
                ),

                if (_busy) ...[
                  const SizedBox(height: 20),
                  Center(
                    child: CircularProgressIndicator(color: SC.accentFg),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ───── Section header / cards / rows ────────────────────────────────────

/// « Apparence » : l'utilisateur choisit — Système, Clair, Sombre (noir bleuté
/// + halo) ou Noir (l'ancien noir classique). Mémorisé sur l'appareil ; le
/// changement est immédiat.
class _AppearanceRow extends StatelessWidget {
  const _AppearanceRow();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Appearance>(
      valueListenable: AppTheme.appearance,
      builder: (context, current, _) {
        Widget seg(Appearance a, String label) {
          final on = current == a;
          return Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => AppTheme.set(a),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 2),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on
                      ? (SC.light ? SC.brandBlueDeep : SC.accent)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: on
                          ? (SC.light ? Colors.white : SC.onAccent)
                          : SC.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.brightness_6_outlined, size: 22, color: SC.textPrimary),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: SC.glass,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: SC.glassBorder),
                  ),
                  child: Row(
                    children: [
                      seg(Appearance.system, AppStrings.t('appearance_system')),
                      seg(Appearance.light, AppStrings.t('appearance_light')),
                      seg(Appearance.dark, AppStrings.t('appearance_dark')),
                      seg(Appearance.black, AppStrings.t('appearance_black')),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          color: SC.textMuted,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final divided = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      divided.add(children[i]);
      if (i != children.length - 1) {
        divided.add(
          Divider(
            height: 1,
            thickness: 1,
            indent: 52,
            color: SC.glassBorder,
          ),
        );
      }
    }
    return Container(
      decoration: BoxDecoration(
        color: SC.glassStrong,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: SC.glassBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: divided),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.label,
    this.color,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Color? color;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? SC.textPrimary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 22, color: fg),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (trailing != null) ...[trailing!, const SizedBox(width: 8)],
            if (onTap != null && trailing == null)
              Icon(Icons.chevron_right, color: SC.textMuted, size: 22)
            else if (onTap != null)
              Icon(Icons.chevron_right, color: SC.textMuted, size: 22),
          ],
        ),
      ),
    );
  }
}

class _SettingsToggleRow extends StatelessWidget {
  const _SettingsToggleRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 22, color: SC.textPrimary),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: SC.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Switch(
              value: value,
              onChanged: onChanged,
              activeThumbColor: Colors.white,
              // Clair : piste bleue (le jaune sur blanc ne se voit pas).
              activeTrackColor: SC.light ? SC.brandBlueDeep : SC.accent,
            ),
          ],
        ),
      ),
    );
  }
}

class _SubtleText extends StatelessWidget {
  const _SubtleText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: SC.textMuted, fontSize: 13),
    );
  }
}

// ───── Blocked-users sub-screen ─────────────────────────────────────────

class _BlockedUsersScreen extends StatefulWidget {
  const _BlockedUsersScreen();

  @override
  State<_BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends State<_BlockedUsersScreen> {
  bool _loading = true;
  String _myId = '';
  List<RemoteProfile> _blocked = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final uid = await DeviceId.getOrCreate();
    final list = await BlockApi.fetchMyBlockedProfiles(uid);
    if (!mounted) return;
    setState(() {
      _myId = uid;
      _blocked = list;
      _loading = false;
    });
  }

  Future<void> _unblock(RemoteProfile p) async {
    final ok = await showSwaycoConfirm(
      context: context,
      title: AppStrings.t(
        'blocked_unblock_title_q',
        args: {'name': p.displayName},
      ),
      body: AppStrings.t('blocked_unblock_body'),
      confirmLabel: AppStrings.t('blocked_unblock_confirm'),
      destructive: false,
    );
    if (ok != true) return;
    try {
      await BlockApi.unblock(blockerId: _myId, blockedId: p.id);
      if (!mounted) return;
      setState(() => _blocked = _blocked.where((b) => b.id != p.id).toList());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SC.bg,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: SC.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        title: Text(AppStrings.t('blocked_title'), style: SCText.h3),
      ),
      body: MeshBackground(
        child: _loading
            ? const PageLoader()
            : _blocked.isEmpty
            ? const _BlockedEmptyState()
            : RefreshIndicator(
                color: SC.accentFg,
                backgroundColor: SC.menu,
                onRefresh: _load,
                child: ListView.separated(
                  // extendBodyBehindAppBar puts the body (and this list) at
                  // y=0, behind the status bar + transparent AppBar. Without
                  // this inset the first row renders under the clock and the
                  // "Débloquer" button lands in the status-bar/notch area —
                  // so the tap never reaches it.
                  padding: EdgeInsets.fromLTRB(
                    16,
                    MediaQuery.paddingOf(context).top + kToolbarHeight + 12,
                    16,
                    24,
                  ),
                  itemCount: _blocked.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final p = _blocked[i];
                    return Container(
                      decoration: BoxDecoration(
                        color: SC.glassStrong,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: SC.glassBorder),
                      ),
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      child: Row(
                        children: [
                          ProfileAvatar(
                            displayName: p.displayName,
                            avatarUrl: p.avatarUrl,
                            size: 40,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  p.displayName.isEmpty ? '—' : p.displayName,
                                  style: TextStyle(
                                    color: SC.textPrimary,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (p.handle.isNotEmpty)
                                  Text(
                                    '@${p.handle}',
                                    style: TextStyle(
                                      color: SC.textMuted,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => _unblock(p),
                            child: Text(
                              AppStrings.t('unblock'),
                              style: TextStyle(color: SC.accentFg),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }
}

class _BlockedEmptyState extends StatelessWidget {
  const _BlockedEmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.block, size: 56, color: SC.textMuted),
            const SizedBox(height: 14),
            Text(
              AppStrings.t('blocked_empty_title'),
              style: TextStyle(
                color: SC.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              AppStrings.t('blocked_empty_body'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: SC.textMuted,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
