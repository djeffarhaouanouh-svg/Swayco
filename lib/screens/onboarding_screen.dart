import 'dart:async';
import '../services/blank_photo.dart';
import '../widgets/failure_sheet.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../swayco/asr/asr_service.dart';
import '../services/analytics.dart';
import '../services/app_settings.dart';
import '../services/app_strings.dart';
import '../services/ui_variant.dart';
import '../services/swayco_sounds.dart';
import '../services/attribution.dart';
import '../services/auth_service.dart';
import '../services/device_id.dart';
import '../services/languages.dart';
import '../services/local_notifications.dart';
import '../services/onboarding_location.dart';
import '../services/permission_priming.dart';
import '../services/profile_api.dart';
import '../services/supabase_service.dart';
import '../services/user_prefs.dart';
import '../theme/swayco_theme.dart';
import '../widgets/glass.dart';
import '../widgets/location_picker_sheet.dart';
import '../widgets/onb_popups.dart';
import '../widgets/sway_onb_kit.dart';
import 'discover_screen.dart' show discoverCardAspect;
import 'photo_crop_screen.dart';
import 'verification_flow.dart';

/// Les pop-ups du premier lancement, dans l'ordre.
enum _Step {
  hello('hello'),
  account('account'),
  persona('persona'),
  photo('photo'),
  verification('verification'),
  success('success'),
  dream('dream_country');

  const _Step(this.analyticsName);

  final String analyticsName;
}

/// First-run flow: first name + the user's own spoken language (stored locally).
/// The remote participant's language is discovered from their LiveKit metadata
/// at call time — no manual entry needed.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onCompleted,
    this.editing = false,
  });

  final VoidCallback onCompleted;

  /// When true, opened from settings to update profile (does not flip onboarding flag off).
  final bool editing;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {

  /// Flips true the instant onboarding is actually completed — stops the
  /// "finish your profile" reminder from being (re)scheduled on the way out.
  bool _finished = false;
  final _nameCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();
  final _countryCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  String? _selectedLang;

  /// `m` / `f` / `x` or null. Asked once on the gender step right after
  /// language. Skipped entirely on subsequent runs (see [_genderAlreadySet]).
  String? _selectedGender;

  /// True after [_prefill] has read SharedPreferences. While false, the
  /// gender step is hidden from the page count so the dots / total stays
  /// stable when the answer becomes known.
  bool _prefillDone = false;

  /// Set in [_prefill] from [UserPrefs.isGenderSet]. When true the gender
  /// page is omitted from the flow ("Une fois choisi, plus s'afficher").
  bool _genderAlreadySet = false;

  /// One of `kPersonaCategories` (persona_categories.dart), or null. Asked
  /// once right after the gender step. Same "asked once" pattern as
  /// [_selectedGender] — see [_personaAlreadySet].
  String? _selectedPersonaCategory;

  /// Set in [_prefill] from [UserPrefs.isPersonaCategorySet]. When true the
  /// persona-category page is omitted from the flow, mirroring
  /// [_genderAlreadySet].
  bool _personaAlreadySet = false;

  /// True while [OnboardingLocation.detectCountry] is running, so the
  /// location step can show a spinner instead of a dead tap target.
  bool _locating = false;

  /// The cropped photo picked on the (optional) last step, kept in memory
  /// until [_finish] uploads it. Null = no photo chosen.
  Uint8List? _photoBytes;

  /// Case de l'étape photo, jamais cochée d'avance.
  bool _hideFromCountry = false;

  /// Set in [_prefill] from [UserPrefs.isPhotoSet]. When true the photo page
  /// is omitted from the flow, mirroring [_genderAlreadySet].
  bool _photoAlreadySet = false;

  /// Set in [_prefill] from [UserPrefs.isVerificationSent]. When true the
  /// verification page is omitted from the flow.
  bool _verificationAlreadySent = false;

  /// The profile-verification page closes the wizard, and only makes sense when
  /// there is a photo to compare the selfie to: one picked on the photo step, or
  /// one already on the account. A person who skipped the photo never sees it.
  bool get _showVerificationStep =>
      !_verificationAlreadySent && (_photoAlreadySet || _photoBytes != null);

  /// True while the gallery picker / cropper is open, so a double tap can't
  /// stack two pickers.
  bool _picking = false;

  /// True from the moment [_finish] passes validation until it is done —
  /// the photo upload can take a few seconds, and "Commencer" must not fire
  /// twice meanwhile.
  bool _finishing = false;

  // ── Les pop-ups du premier lancement ─────────────────────────────────────

  _Step? _step;
  final List<_Step> _history = [];

  /// Langue et genre déjà connus ; prénom et pays déjà connus.
  bool _helloKnown = false;
  bool _accountKnown = false;

  /// Le pays que la personne rêve de visiter (`dbName`).
  String? _dreamCountry;

  bool _needs(_Step s) => switch (s) {
        _Step.hello => !_helloKnown,
        _Step.account => !_accountKnown,
        _Step.persona => !_personaAlreadySet,
        _Step.photo => !_photoAlreadySet,
        _Step.verification => _showVerificationStep,
        // « Compte créé » : seulement quand une photo vient d'être ajoutée.
        _Step.success => _photoBytes != null,
        _Step.dream => true,
      };

  _Step? _following(_Step? from) {
    for (final s in _Step.values) {
      if (from != null && s.index <= from.index) continue;
      if (_needs(s)) return s;
    }
    return null;
  }

  /// La pop-up suivante, ou la fin.
  void _advance() {
    final current = _step;
    if (current == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final next = _following(current);
    if (next == null) {
      _finish();
      return;
    }
    HapticFeedback.selectionClick();
    SwaycoSounds.play(SwSound.stepNext);
    // On ne revient pas sur la vérification ni sur « compte créé ».
    if (current != _Step.verification && current != _Step.success) {
      _history.add(current);
    }
    setState(() => _step = next);
    _trackStep(next.analyticsName);
  }

  /// Retour du système : la pop-up d'avant.
  void _previous() {
    if (_history.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _step = _history.removeLast());
  }

  void _need(String key) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(AppStrings.t(key))));
  }

  /// Steps already reported to the admin dashboard, so going back and forth
  /// never counts a step twice in one session.
  final Set<String> _trackedSteps = {};

  /// Reports that a step of the first-run wizard was shown, so the admin can
  /// see where people stop. Nothing personal: just the step's name. The
  /// "edit profile" reuse of this screen is not onboarding and is not counted.
  void _trackStep(String step) {
    if (widget.editing || !_trackedSteps.add(step)) return;
    Analytics.track('onboarding_step', props: {'step': step});
  }

  @override
  void initState() {
    super.initState();
    _prefill();
    // Only the real first-run flow nags — not the "edit profile" reuse from
    // Settings.
    if (!widget.editing) WidgetsBinding.instance.addObserver(this);
  }

  /// WhatsApp-style: leave the app mid-onboarding and, 5 min later, a reminder
  /// to come back and finish. Coming back before it fires cancels it.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.editing || _finished) return;
    if (state == AppLifecycleState.paused) {
      LocalNotifications.scheduleOnboardingReminder(
        title: AppStrings.t('onb_reminder_title'),
        body: AppStrings.t('onb_reminder_body'),
      );
    } else if (state == AppLifecycleState.resumed) {
      LocalNotifications.cancelOnboardingReminder();
    }
  }

  /// Local UserPrefs first (instant), then — in editing mode — overlay with
  /// the latest Supabase row so the field reflects what other users see, not
  /// just what was last typed on this device.
  Future<void> _prefill() async {
    final snap = await UserPrefs.loadProfile();
    final genderAlready = await UserPrefs.isGenderSet();
    final personaAlready = await UserPrefs.isPersonaCategorySet();
    final locationAlready = await UserPrefs.isLocationSet();
    final photoAlready = await UserPrefs.isPhotoSet();
    final verificationSent = await UserPrefs.isVerificationSent();
    if (!mounted) return;
    if (snap != null) {
      setState(() {
        _nameCtrl.text = snap.firstName;
        if (snap.country.isNotEmpty) _countryCtrl.text = snap.country;
      });
    }
    // Brand-new social sign-in: no local profile yet, but Google/Apple handed
    // us a name. Prefill it so the user just confirms instead of retyping.
    // Never clobbers a value the user already has (only fills when blank).
    if (_nameCtrl.text.trim().isEmpty) {
      final suggested = AuthService.suggestedFirstName;
      if (suggested.isNotEmpty) {
        setState(() => _nameCtrl.text = suggested);
      }
    }
    if (snap != null) {
      setState(() {
        final stored = snap.sourceLang.trim();
        // `isOfferedLanguage`, pas `findLanguageByCode` : une langue qu'on sait
        // afficher mais qu'on ne propose plus laisserait le menu vide avec une
        // valeur invisible dessous. Elle est ignorée, la devinette OS reprend.
        if (stored.isNotEmpty && isOfferedLanguage(stored)) {
          _selectedLang = findLanguageByCode(stored)!.code;
        }
        if (snap.gender == 'm' || snap.gender == 'f' || snap.gender == 'x') {
          _selectedGender = snap.gender;
        }
        if (snap.personaCategory.isNotEmpty) {
          _selectedPersonaCategory = snap.personaCategory;
        }
      });
    }
    // Brand-new user, nothing stored: guess from the phone's own language so the
    // picker opens with the right row already checked and the step is one tap.
    // Only a pre-selection — the user can still change it, and the phone may lie
    // (plenty of French speakers run their phone in English), which is why we
    // never skip the step outright: this value becomes the language their first
    // call is transcribed in.
    if (_selectedLang == null) {
      final guess = deviceLanguageCode();
      if (guess != null) {
        _onLanguageSelected(guess);
      }
    }
    if (mounted) {
      setState(() {
        _genderAlreadySet = genderAlready;
        _personaAlreadySet = personaAlready;
        _photoAlreadySet = photoAlready;
        _verificationAlreadySent = verificationSent;
        _helloKnown =
            genderAlready && (snap?.sourceLang.trim().isNotEmpty ?? false);
        _accountKnown = locationAlready &&
            (snap?.firstName.trim().isNotEmpty ?? false);
        _prefillDone = true;
        if (!widget.editing) _step = _following(null);
      });
      final first = _step;
      if (first != null) _trackStep(first.analyticsName);
    }
    if (!widget.editing || !isSupabaseReady) return;
    try {
      final uid = await DeviceId.getOrCreate();
      final remote = await ProfileApi.fetchById(uid);
      if (!mounted || remote == null) return;
      setState(() {
        if (remote.displayName.trim().isNotEmpty) {
          _nameCtrl.text = remote.displayName;
        }
        if (remote.bio.isNotEmpty) {
          _bioCtrl.text = remote.bio;
        }
        if (remote.country.isNotEmpty) {
          _countryCtrl.text = remote.country;
        }
        if (remote.city.isNotEmpty) {
          _cityCtrl.text = remote.city;
        }
        if (remote.language.trim().isNotEmpty &&
            isOfferedLanguage(remote.language)) {
          _selectedLang = remote.language;
        }
        if (remote.personaCategory.trim().isNotEmpty) {
          _selectedPersonaCategory = remote.personaCategory.trim();
        }
      });
    } catch (_) {}
  }

  /// Flip the UI to the newly chosen language immediately, even while the
  /// user is still on the language picker, so the "Save / Get started"
  /// button label updates in real time.
  void _onLanguageSelected(String pickerCode) {
    // « pt-BR » est une ligne du sélecteur : la langue du compte reste `pt`,
    // seule l'interface (Brésil / Portugal) change.
    final code = interfaceLanguageOf(pickerCode);
    if (code == 'pt') {
      unawaited(UiVariant.setPortugueseBrazilian(pickerCode == 'pt-BR'));
    }
    AppStrings.setFromCode(code);
    setState(() => _selectedLang = code);
  }

  /// Opens the cascading country → city picker and stores the result in the
  /// (hidden) country / city controllers so [_finish] persists them.
  Future<void> _openLocationPicker() async {
    final result = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => LocationPickerSheet(
        initialCountry: _countryCtrl.text.trim(),
        initialCity: _cityCtrl.text.trim(),
        countryOnly: !widget.editing,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _countryCtrl.text = result.$1;
      _cityCtrl.text = result.$2;
    });
  }

  /// GPS auto-detect for the new onboarding location step: prime, request,
  /// resolve. Any failure (denied, no fix, unsupported country) just leaves
  /// [_countryCtrl] empty — the step's "Choisir manuellement" link (which
  /// reuses [_openLocationPicker]) is always there as a fallback, so
  /// onboarding can never get stuck on this.
  Future<void> _requestLocationAuto() async {
    if (_locating) return;
    final ok = await PermissionPriming.show(
      context,
      icon: Icons.location_on_rounded,
      title: AppStrings.t('location_prime_title'),
      body: AppStrings.t('location_prime_body'),
      confirmLabel: AppStrings.t('location_prime_enable'),
    );
    if (!ok || !mounted) return;
    setState(() => _locating = true);
    final country = await OnboardingLocation.detectCountry();
    if (!mounted) return;
    setState(() {
      _locating = false;
      if (country != null) _countryCtrl.text = country;
    });
  }

  @override
  void dispose() {
    if (!widget.editing) WidgetsBinding.instance.removeObserver(this);
    _nameCtrl.dispose();
    _bioCtrl.dispose();
    _countryCtrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(AppStrings.t('onb_need_name'))));
      return;
    }
    if (_selectedLang == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.t('onb_need_language'))),
      );
      return;
    }
    // Only enforce the gender pick on first run (when the step is actually
    // shown). In editing mode + on later sessions, [_genderAlreadySet] is
    // true and we accept whatever was saved before (or none).
    if (!widget.editing && !_genderAlreadySet && _selectedGender == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(AppStrings.t('onb_need_gender'))));
      return;
    }
    // Only enforce the persona-category pick on first run (when the step is
    // actually shown). Same rationale as the gender check above.
    if (!widget.editing &&
        !_personaAlreadySet &&
        _selectedPersonaCategory == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.t('onb_need_persona'))),
      );
      return;
    }
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      await _completeOnboarding(name);
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  /// Everything [_finish] does once the answers are validated: persist them
  /// locally, push the profile (and the photo) to the account, leave.
  Future<void> _completeOnboarding(String name) async {
    final genderToSave = _selectedGender ?? '';
    final personaCategoryToSave = _selectedPersonaCategory ?? '';
    await UserPrefs.completeOnboarding(
      firstName: name,
      sourceLang: _selectedLang!,
      // Other person's language is now discovered live from their metadata.
      targetLang: '',
      gender: genderToSave,
      personaCategory: personaCategoryToSave,
      country: _countryCtrl.text.trim(),
    );
    // Done — kill the "finish your profile" reminder (pending or not).
    _finished = true;
    HapticFeedback.mediumImpact();
    SwaycoSounds.play(SwSound.welcome);
    LocalNotifications.cancelOnboardingReminder();
    // Make the rest of the app speak the user's chosen language right away.
    AppStrings.setFromCode(_selectedLang!);
    // Only push to Supabase if we already have an auth user — otherwise
    // the FK `profiles.id REFERENCES auth.users(id)` would fail. The
    // initial onboarding runs pre-login by design; the upsert happens
    // post-signin from `main.dart::_hydrateAuthedSession`.
    if (AuthService.isAuthenticated) {
      final deviceId = await DeviceId.getOrCreate();
      await ProfileApi.upsertMyProfile(
        deviceId: deviceId,
        displayName: name,
        language: _selectedLang!,
        gender: genderToSave,
      );
      // La ligne existe (l'upsert ci-dessus) : ses compléments partent
      // ENSEMBLE. Ils s'attendaient l'un l'autre — jusqu'à quatre allers-retours
      // bout à bout derrière le bouton qui termine l'inscription — alors que
      // chacun écrit ses propres colonnes de la même ligne, sans rien lire des
      // autres. Si l'un échoue, les autres sont quand même écrits, et l'erreur
      // remonte comme avant.
      final dream = _dreamCountry;
      await Future.wait<Object?>([
        // Location comes from the editing form, or the fresh wizard's GPS /
        // manual location step — either way, persist it whenever it holds a
        // value; upsertMyProfile doesn't carry these columns.
        if (_countryCtrl.text.trim().isNotEmpty ||
            _cityCtrl.text.trim().isNotEmpty)
          ProfileApi.updateMyLocation(
            userId: deviceId,
            country: _countryCtrl.text.trim(),
            city: _cityCtrl.text.trim(),
          ),
        // Bio is only edited via this screen in editing mode (the first-run
        // welcome flow keeps the form to name + language). Persist it
        // separately because upsertMyProfile doesn't carry the bio column.
        if (widget.editing)
          ProfileApi.updateMyBio(
            userId: deviceId,
            bio: _bioCtrl.text.trim(),
          ),
        // Persona category isn't carried by upsertMyProfile either — persist
        // it separately, same shape as location/bio above.
        if (personaCategoryToSave.isNotEmpty)
          ProfileApi.updateMyCategory(
            userId: deviceId,
            category: personaCategoryToSave,
          ),
        if (dream != null)
          ProfileApi.updateMyDreamCountry(
            userId: deviceId,
            country: dream,
          ),
      ]);
      // The photo goes up last: it updates the `profiles` row the upsert
      // above just made sure exists.
      await _uploadOnboardingPhoto(deviceId);
      // Écrit seulement si cochée : une case vide ne défait rien.
      if (_hideFromCountry &&
          await ProfileApi.updateHideFromCountry(userId: deviceId, hide: true)) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(AppSettings.kHideFromCountry, true);
      }
    }
    // Start pulling the speech model the moment the language is committed, so it
    // is on disk before the first call instead of downloading during it. Fire
    // and forget: it must never hold up the end of onboarding, and the call path
    // awaits the same future if it is still in flight.
    if (!kIsWeb) {
      unawaited(AsrService.instance.ensureLanguageInstalled(_selectedLang!));
    }
    // The "activated user" signal — the account is only really usable from
    // here, so this is what a paid campaign should optimise against.
    Attribution.logOnboardingCompleted();
    if (!widget.editing) {
      Analytics.track('onboarding_done');
      // Pour compter combien cochent la case.
      Analytics.track(
        'onboarding_hide_country',
        props: {'checked': _hideFromCountry},
      );
    }
    if (!mounted) return;
    widget.onCompleted();
  }

  /// Gallery → crop to the Discover card ratio → keep the bytes in memory.
  /// Same flow as the profile's `_pickAndAddPhoto`; nothing is uploaded here
  /// ([_finish] does it, once the profile row exists).
  Future<void> _pickPhoto() async {
    if (_picking) return;
    _picking = true;
    try {
      final Uint8List bytes;
      try {
        final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          // The Discover card is portrait — keep the same resolution as the
          // profile's photo picker so the card isn't soft full-screen.
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 88,
        );
        if (file == null) return;
        bytes = await file.readAsBytes();
      } catch (e) {
        if (!mounted) return;
        showUploadFailedSheet(context, error: e, onRetry: _pickPhoto);
        return;
      }
      if (!mounted) return;
      final cropped = await PhotoCropScreen.pick(
        context,
        bytes: bytes,
        aspect: discoverCardAspect(context),
        maxEdge: 1600,
      );
      if (cropped == null || !mounted) return;
      // Dit tout de suite : à la fin de l'inscription il serait trop tard.
      final blank = await isBlankPhoto(cropped);
      if (!mounted) return;
      if (blank) {
        showUploadFailedSheet(context,
            error: const BlankPhotoException(),
            photoBytes: cropped,
            onRetry: _pickPhoto,
            onPickOther: _pickPhoto);
        return;
      }
      HapticFeedback.selectionClick();
      SwaycoSounds.play(SwSound.photoAdded);
      setState(() => _photoBytes = cropped);
    } finally {
      _picking = false;
    }
  }

  /// "Passer pour l'instant" with no photo: ask once more. Adding a photo
  /// opens the picker; skipping anyway finishes; tapping outside does nothing.
  Future<void> _skipPhoto() async {
    final choice = await showSwayPhotoSkipDialog(context);
    if (!mounted) return;
    if (choice == true) {
      await _pickPhoto();
    } else if (choice == false) {
      if (!widget.editing) Analytics.track('onboarding_photo_skipped');
      _advance();
    }
  }

  /// Send the photo picked on the photo step to the account's gallery.
  ///
  /// [ProfileApi.addProfilePhoto] appends it to `profiles.photos` and, for a
  /// first photo, makes it the Discover-card photo (`discover_photo_url`). The
  /// PDP is `avatar_url` or, while that is empty — as it is on a brand-new
  /// account — that same Discover photo (`RemoteProfile.bestAvatarUrl`), so the
  /// photo shows as the PDP everywhere without writing `avatar_url`.
  ///
  /// A failed upload never blocks the end of onboarding: the user is told, and
  /// the app's usual "add a Discover photo" nudge (it checks the account) takes
  /// over.
  Future<void> _uploadOnboardingPhoto(String deviceId) async {
    final bytes = _photoBytes;
    if (bytes == null) return;
    try {
      // The row may already hold photos (written from another device): append
      // to them rather than overwrite the gallery with a one-photo list.
      final existing = await ProfileApi.fetchById(deviceId);
      final current = existing?.photos ?? const <String>[];
      if (current.length < profilePhotosMax) {
        final isPng = bytes.length > 1 && bytes[0] == 0x89 && bytes[1] == 0x50;
        await ProfileApi.addProfilePhoto(
          deviceId: deviceId,
          bytes: bytes,
          current: current,
          contentType: isPng ? 'image/png' : 'image/jpeg',
          currentDiscover: existing?.discoverPhotoUrl ?? '',
        );
      }
      await UserPrefs.setPhotoSet();
    } catch (e) {
      debugPrint('onboarding photo upload failed: $e');
      if (!mounted) return;
      showUploadFailedSheet(context, error: e, photoBytes: bytes, onRetry: () => _uploadOnboardingPhoto(deviceId), onPickOther: _pickPhoto);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.editing) {
      // Solid near-black background to match the rest of the app (the
      // profile screen et al.), instead of the navy mesh — glass header
      // bar with the back button + title, glass inputs with cyan focus,
      // and a SC.accent "Save" pill.
      return Scaffold(
        backgroundColor: SC.dBg,
        body: SafeArea(
          child: Column(
            children: [
              // Header matching the rest of the app: a big left-aligned
              // SCText.h1 title (same font as Discover / Chat / Messages),
              // preceded by a plain back button.
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 20, 4),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.arrow_back_rounded,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        AppStrings.t('onb_profile_title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: SCText.h1,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Each field carries a cyan "+10" reward hint pinned at
                      // its top-right — same nudge style as the profile page.
                      _RewardField(
                        child: _GlassTextField(
                          controller: _nameCtrl,
                          textCapitalization: TextCapitalization.words,
                          label: AppStrings.t('onb_first_name_label'),
                          hint: AppStrings.t('onb_first_name_hint'),
                          icon: Icons.badge_outlined,
                        ),
                      ),
                      const SizedBox(height: 14),
                      _RewardField(
                        child: _GlassTextField(
                          controller: _bioCtrl,
                          textCapitalization: TextCapitalization.sentences,
                          maxLength: profileBioMaxLength,
                          minLines: 2,
                          maxLines: 3,
                          label: 'Bio',
                          hint: AppStrings.t('profile_bio_placeholder'),
                          icon: Icons.short_text,
                          alignLabelWithHint: true,
                          // Show the prompt directly (not only on focus).
                          alwaysFloatLabel: true,
                        ),
                      ),
                      const SizedBox(height: 14),
                      // Single field: tap to pick country → then city.
                      // Wider inset so the "+10" clears the chevron.
                      _RewardField(
                        child: _GlassSelectField(
                          icon: Icons.public,
                          label: AppStrings.t('onb_location_label'),
                          hint: AppStrings.t('onb_location_hint'),
                          value: [
                            _cityCtrl.text.trim(),
                            _countryCtrl.text.trim(),
                          ].where((s) => s.isNotEmpty).join(', '),
                          onTap: _openLocationPicker,
                        ),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              AppStrings.t('onb_language_picker_label'),
                              style: SCText.body.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const _RewardTag(),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _LanguageGrid(
                        selected: _selectedLang == null
                            ? null
                            : interfacePickerCode(_selectedLang!),
                        onSelect: _onLanguageSelected,
                      ),
                      const SizedBox(height: 28),
                      FilledButton(
                        onPressed: _finish,
                        style: FilledButton.styleFrom(
                          backgroundColor: SC.accent,
                          foregroundColor: SC.onAccent,
                          minimumSize: const Size.fromHeight(50),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: Text(
                          AppStrings.t('onb_save'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // While [_prefill] hasn't finished reading SharedPreferences, hold the
    // wizard with a blank scaffold. Otherwise the gender step would briefly
    // flash in before [_genderAlreadySet] resolves to true on returning
    // users. Cheap — _prefill is a single SharedPreferences read.
    if (!_prefillDone) {
      return Scaffold(
        backgroundColor: SC.dBg,
        body: SafeArea(child: SizedBox.shrink()),
      );
    }

    return _popups(context);
  }

  Widget _popups(BuildContext context) {
    final step = _step ?? _Step.dream;
    final Widget card;
    switch (step) {
      case _Step.hello:
        card = OnbCard(
          shape: OnbShape.centered,
          step: 1,
          footer: OnbButton(
            label: AppStrings.t('onb_next'),
            ready: _selectedLang != null && _selectedGender != null,
            onTap: () {
              if (_selectedLang == null) return _need('onb_need_language');
              if (_selectedGender == null) return _need('onb_need_gender');
              _advance();
            },
          ),
          child: OnbHello(
            language: _selectedLang == null
                ? null
                : interfacePickerCode(_selectedLang!),
            gender: _selectedGender,
            onLanguage: _onLanguageSelected,
            onGender: (g) => setState(() => _selectedGender = g),
          ),
        );
      case _Step.account:
        void submit() {
          if (_nameCtrl.text.trim().isEmpty) return _need('onb_need_name');
          if (_countryCtrl.text.trim().isEmpty) {
            return _need('onb_pick_country');
          }
          _advance();
        }
        card = OnbCard(
          shape: OnbShape.centered,
          step: 2,
          footer: ListenableBuilder(
            listenable: _nameCtrl,
            builder: (_, _) => OnbButton(
              label: AppStrings.t('onb_next'),
              ready: _nameCtrl.text.trim().isNotEmpty &&
                  _countryCtrl.text.trim().isNotEmpty,
              onTap: submit,
            ),
          ),
          child: OnbAccount(
            nameCtrl: _nameCtrl,
            country: _countryCtrl.text.trim(),
            locating: _locating,
            onPickCountry: _openLocationPicker,
            onLocate: _requestLocationAuto,
            onSubmit: () => FocusManager.instance.primaryFocus?.unfocus(),
          ),
        );
      case _Step.persona:
        card = OnbCard(
          shape: OnbShape.tall,
          step: 3,
          footer: OnbButton(
            label: AppStrings.t('onb_next'),
            ready: _selectedPersonaCategory != null,
            onTap: () {
              if (_selectedPersonaCategory == null) {
                return _need('onb_need_persona');
              }
              _advance();
            },
          ),
          child: OnbPersona(
            selected: _selectedPersonaCategory,
            // Retoucher le choix le décoche.
            onSelect: (c) => setState(() => _selectedPersonaCategory =
                _selectedPersonaCategory == c ? null : c),
          ),
        );
      case _Step.photo:
        final has = _photoBytes != null;
        card = OnbCard(
          shape: OnbShape.tall,
          step: 4,
          footer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: OnbButton(
                  label: AppStrings.t(has ? 'onb_next' : 'onb_add_pick'),
                  busy: _finishing,
                  onTap: has ? _advance : _pickPhoto,
                ),
              ),
              if (!has)
                TextButton(
                  onPressed: _skipPhoto,
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  child: Text(
                    AppStrings.t('onb_add_later'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          child: OnbPhoto(
            photo: _photoBytes,
            onPick: _pickPhoto,
            hideFromCountry: _hideFromCountry,
            onHideFromCountry: (v) => setState(() => _hideFromCountry = v),
          ),
        );
      case _Step.verification:
        card = OnbCard(
          shape: OnbShape.tall,
          child: VerificationFlow(
            onCard: true,
            onDone: () {},
            // Parti, ou passé : la suite, sans autre écran.
            onSent: () {
              if (_step != _Step.verification) return;
              // Envoyée : revenir en arrière ne la redemande pas.
              _verificationAlreadySent = true;
              _advance();
            },
            onSkip: _advance,
          ),
        );
      case _Step.success:
        card = OnbCard(
          shape: OnbShape.small,
          child: OnbSuccess(onOk: _advance),
        );
      case _Step.dream:
        card = OnbCard(
          shape: OnbShape.tall,
          footer: OnbButton(
            label: AppStrings.t('onb_dream_done'),
            ready: _dreamCountry != null,
            busy: _finishing,
            onTap: () {
              if (_dreamCountry == null) return _need('onb_dream_need');
              _finish();
            },
          ),
          child: OnbDream(
            selected: _dreamCountry,
            onSelect: (c) => setState(() => _dreamCountry = c),
          ),
        );
    }
    return PopScope(
      // Sur la première pop-up, le retour quitte l'application.
      canPop: _history.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _previous();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0E0E0E),
        // Le fond ne bouge pas ; la carte, elle, s'écarte du clavier.
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const OnbBackdrop(),
            Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                // Une carte qui arrive ou qui part ne se touche pas : un
                // double toucher ne saute pas une pop-up.
                transitionBuilder: (child, a) => AnimatedBuilder(
                  animation: a,
                  builder: (_, shown) => IgnorePointer(
                    ignoring: a.status != AnimationStatus.completed,
                    child: shown,
                  ),
                  child: FadeTransition(
                    opacity: a,
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.96, end: 1).animate(a),
                      child: child,
                    ),
                  ),
                ),
                child: KeyedSubtree(key: ValueKey(step), child: card),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanguageGrid extends StatelessWidget {
  const _LanguageGrid({required this.selected, required this.onSelect});

  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final value =
        (selected != null && interfaceLanguages.any((l) => l.code == selected))
        ? selected
        : null;
    final fill = SC.dMenu;
    final ink = SC.dTextPrimary;
    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: SC.dGlassBorder),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: value,
          dropdownColor: fill,
          borderRadius: BorderRadius.circular(14),
          iconEnabledColor: ink,
          hint: Text(
            AppStrings.t('onb_language_picker_label'),
            style: TextStyle(
              color: SC.dTextMuted,
              fontSize: 15,
            ),
          ),
          items: [
            for (final lang in interfaceLanguages)
              DropdownMenuItem<String>(
                value: lang.code,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(lang.flag, style: const TextStyle(fontSize: 20)),
                    const SizedBox(width: 10),
                    Text(
                      lang.label,
                      style: TextStyle(color: ink, fontSize: 15),
                    ),
                  ],
                ),
              ),
          ],
          onChanged: (code) {
            if (code != null) onSelect(code);
          },
        ),
      ),
    );
  }
}

/// Glass-styled text field matching the Swayco Midnight DA — used by
/// the "Your profile" edit form. Wraps a [TextField] so the
/// surrounding screen doesn't have to repeat the border / fill /
/// cursor configuration each time.
/// Cyan "+10" reward hint — same plain-accent style as the profile page
/// section rewards. Floated at the top-right of editor fields by [_RewardField]
/// to nudge the user to fill them.
class _RewardTag extends StatelessWidget {
  const _RewardTag();

  @override
  Widget build(BuildContext context) {
    return const Text(
      '+10',
      style: TextStyle(
        color: SC.accent,
        fontSize: 16,
        fontWeight: FontWeight.w800,
      ),
    );
  }
}

/// Wraps a field with the cyan "+10" hint sitting INSIDE the field at the
/// top-right, aligned with the field's label (label-left / +10-right). The
/// [rightInset] is widened for fields with a trailing chevron so the "+10"
/// clears it.
class _RewardField extends StatelessWidget {
  const _RewardField({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The "+10" sits OUTSIDE the field — just above its top-right corner, the
    // same as the profile page's section reward hints — instead of being
    // overlaid inside the box. Every section gets the same placement.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(right: 2, bottom: 3),
          child: Align(
            alignment: Alignment.centerRight,
            child: _RewardTag(),
          ),
        ),
        child,
      ],
    );
  }
}

class _GlassTextField extends StatelessWidget {
  const _GlassTextField({
    required this.controller,
    required this.label,
    required this.hint,
    required this.icon,
    this.textCapitalization = TextCapitalization.none,
    this.maxLength,
    this.minLines,
    this.maxLines = 1,
    this.alignLabelWithHint = false,
    this.alwaysFloatLabel = false,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final IconData icon;
  final TextCapitalization textCapitalization;
  final int? maxLength;
  final int? minLines;
  final int? maxLines;
  final bool alignLabelWithHint;

  /// Keep the label floated up so the [hint] is shown even when empty /
  /// unfocused (instead of only appearing on focus).
  final bool alwaysFloatLabel;

  @override
  Widget build(BuildContext context) {
    return TextSelectionTheme(
      data: TextSelectionThemeData(
        cursorColor: SC.accent,
        selectionColor: SC.accent.withValues(alpha: 0.35),
        selectionHandleColor: SC.accent,
      ),
      child: TextField(
        controller: controller,
        textCapitalization: textCapitalization,
        maxLength: maxLength,
        minLines: minLines,
        maxLines: maxLines,
        cursorColor: SC.accent,
        style: TextStyle(color: SC.dTextPrimary, fontSize: 15),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: SC.dTextMuted),
          floatingLabelStyle: const TextStyle(color: SC.accent),
          floatingLabelBehavior: alwaysFloatLabel
              ? FloatingLabelBehavior.always
              : FloatingLabelBehavior.auto,
          hintText: hint,
          hintStyle: TextStyle(color: SC.dTextMuted),
          prefixIcon: Icon(icon, color: SC.dTextMuted),
          filled: true,
          alignLabelWithHint: alignLabelWithHint,
          counterStyle: TextStyle(color: SC.dTextMuted),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: SC.dGlassBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: SC.dGlassBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: SC.accent, width: 1.5),
          ),
        ),
      ),
    );
  }
}

/// A read-only, tappable field styled like [_GlassTextField] — shows a label
/// + the current [value] (or [hint] when empty) and a chevron. Used for the
/// country/city location picker.
class _GlassSelectField extends StatelessWidget {
  const _GlassSelectField({
    required this.icon,
    required this.label,
    required this.hint,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String hint;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasValue = value.trim().isNotEmpty;
    return Material(
      color: SC.dMenu,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: SC.dGlassBorder),
          ),
          child: Row(
            children: [
              Icon(icon, color: SC.dTextMuted),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: hasValue ? SC.accent : SC.dTextMuted,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasValue ? value : hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: hasValue ? SC.dTextPrimary : SC.dTextMuted,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                color: SC.dTextMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
