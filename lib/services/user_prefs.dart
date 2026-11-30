import 'package:shared_preferences/shared_preferences.dart';

/// Local profile + onboarding flags (no server yet).
abstract final class UserPrefs {
  static const String keyOnboardingDone = 'onboarding_done';
  static const String keyFirstName = 'profile_first_name';
  static const String keySourceLang = 'profile_source_lang';
  static const String keyTargetLang = 'profile_target_lang';
  /// Self-declared grammatical gender — `m` / `f` / `x` (neutral).
  /// Asked once during onboarding right after the language step and never
  /// shown again. Empty when not yet provided.
  static const String keyGender = 'profile_gender';
  /// The single "what defines you most" persona category (one of
  /// `kPersonaCategories`, persona_categories.dart). Asked once during
  /// onboarding right after gender and never shown again — same "asked
  /// once, editable later from the profile" pattern as [keyGender]. Empty
  /// when not yet provided.
  static const String keyPersonaCategory = 'profile_persona_category';
  /// GPS-detected (or manually picked) country label, matching
  /// `locations.dart`'s `kCountries`. Asked once during onboarding right
  /// after language — same "asked once" pattern as [keyGender]. Cached here
  /// (not just pushed to Supabase) so a value picked before sign-in survives
  /// to [ProfileApi.updateMyLocation] once auth completes — see
  /// `main.dart::_hydrateAuthedSession`. Empty when not yet provided.
  static const String keyCountry = 'profile_country';
  /// True once a profile photo was uploaded from the onboarding photo step.
  /// Asked once, like [keyGender]: the step is skipped on later runs. The
  /// photo itself lives on the account (`profiles.photos`), not here.
  static const String keyPhotoSet = 'profile_photo_set';
  /// True once a verification selfie was sent (onboarding last step). Asked
  /// once, like [keyPhotoSet]; the request itself lives on the account
  /// (`profile_verifications`).
  static const String keyVerificationSent = 'profile_verification_sent';
  static const String keyTranslatedVolume = 'audio_translated_volume';
  static const String keyOriginalVolume = 'audio_original_volume';
  static const String keyDuckingEnabled = 'audio_ducking_enabled';
  static const String keySpeakerOn = 'audio_speaker_on';
  // One-shot coach-marks: the post-onboarding "add a Discover photo"
  // nudge, and the first-time hint shown on the Profile tab.
  static const String keyOnboardingTipsSeen = 'onboarding_tips_seen';
  static const String keyProfileTipSeen = 'profile_tip_seen';
  // One-shot "glisse pour choisir" coach overlay: shown the very first time
  // the user lands on Discover, right after onboarding.
  static const String keySwipeCoachSeen = 'swipe_coach_seen';


  /// Discover feed cursor: the profile id of the card the user was last
  /// parked on. Written on every page change so closing + reopening the app
  /// resumes on that person instead of snapping back to the top of the feed.
  /// We store the id (not a numeric index) so it stays correct even when the
  /// feed comes back in a different order next launch. Empty = start at the top.
  static const String keyDiscoverCursor = 'discover_cursor_profile_id';

  /// Qui je veux rencontrer sur Discover : `homme`, `femme` ou `mixte` (défaut).
  static const String keyDiscoverGender = 'discover_gender';

  static Future<String> loadDiscoverGender() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(keyDiscoverGender) ?? 'mixte';
  }

  static Future<void> saveDiscoverGender(String value) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(keyDiscoverGender, value);
  }
  /// Calendar day (`yyyy-MM-dd`, local) the user finished the Discover deck.
  /// Cleared on a new day so the feed can start again tomorrow.
  static const String keyDiscoverDoneDay = 'discover_done_day';

  /// Profile ids of today's Discover deck — kept so "Recommencer" can replay
  /// even when the live feed is empty (everyone already liked / matched).
  static const String keyDiscoverDeckIds = 'discover_deck_ids';
  static const String keyDiscoverDeckDay = 'discover_deck_day';

  static Future<String> loadDiscoverCursor() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(keyDiscoverCursor) ?? '';
  }

  static Future<void> saveDiscoverCursor(String profileId) async {
    final p = await SharedPreferences.getInstance();
    final id = profileId.trim();
    if (id.isEmpty) {
      await p.remove(keyDiscoverCursor);
    } else {
      await p.setString(keyDiscoverCursor, id);
    }
  }

  static String _todayKey() {
    final n = DateTime.now();
    final m = n.month.toString().padLeft(2, '0');
    final d = n.day.toString().padLeft(2, '0');
    return '${n.year}-$m-$d';
  }

  /// True when the Discover deck was exhausted earlier today.
  static Future<bool> loadDiscoverDoneToday() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(keyDiscoverDoneDay) == _todayKey();
  }

  static Future<void> markDiscoverDoneToday() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(keyDiscoverDoneDay, _todayKey());
  }

  static Future<void> clearDiscoverDone() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(keyDiscoverDoneDay);
  }

  static const String keyDiscoverRecentTops = 'discover_recent_tops';

  /// Les premières cartes des dernières ouvertures : on ne les remet pas en tête.
  static Future<List<String>> loadDiscoverRecentTops() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(keyDiscoverRecentTops) ?? const [];
  }

  static Future<void> addDiscoverRecentTop(String id) async {
    if (id.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    final ids = [
      id,
      ...(p.getStringList(keyDiscoverRecentTops) ?? const <String>[])
          .where((other) => other != id),
    ];
    await p.setStringList(keyDiscoverRecentTops, ids.take(15).toList());
  }

  static Future<void> saveDiscoverDeck(List<String> ids) async {
    final p = await SharedPreferences.getInstance();
    final clean = [
      for (final id in ids)
        if (id.trim().isNotEmpty) id.trim(),
    ];
    if (clean.isEmpty) {
      await p.remove(keyDiscoverDeckIds);
      await p.remove(keyDiscoverDeckDay);
      return;
    }
    await p.setStringList(keyDiscoverDeckIds, clean);
    await p.setString(keyDiscoverDeckDay, _todayKey());
  }

  /// Today's cached Discover deck ids, or empty when none / another day.
  static Future<List<String>> loadDiscoverDeckToday() async {
    final p = await SharedPreferences.getInstance();
    if (p.getString(keyDiscoverDeckDay) != _todayKey()) return const [];
    return p.getStringList(keyDiscoverDeckIds) ?? const [];
  }


  static Future<bool> isOnboardingDone() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(keyOnboardingDone) ?? false;
  }

  static Future<void> completeOnboarding({
    required String firstName,
    required String sourceLang,
    required String targetLang,
    String gender = '',
    String personaCategory = '',
    String country = '',
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(keyOnboardingDone, true);
    await p.setString(keyFirstName, firstName.trim());
    await p.setString(keySourceLang, sourceLang.trim());
    await p.setString(keyTargetLang, targetLang.trim());
    final g = gender.trim();
    if (g == 'm' || g == 'f' || g == 'x') {
      await p.setString(keyGender, g);
    }
    final pc = personaCategory.trim();
    if (pc.isNotEmpty) {
      await p.setString(keyPersonaCategory, pc);
    }
    final c = country.trim();
    if (c.isNotEmpty) {
      await p.setString(keyCountry, c);
    }
  }

  /// Update just the user's spoken/interface language (drives the app
  /// locale). Used by the Settings language picker without touching the
  /// other onboarding fields.
  static Future<void> setSourceLang(String code) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(keySourceLang, code.trim());
  }

  /// On sign-out: forget who the previous account was (name, gender, persona,
  /// country). Otherwise a new account created on this device inherits them
  /// — onboarding prefilled them and skipped their steps — which is how
  /// every test account ended up named after the first one. The language is
  /// kept: it's the device's, and the login screen renders in it.
  static Future<void> clearAccountIdentity() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(keyFirstName);
    await p.remove(keyGender);
    await p.remove(keyPersonaCategory);
    await p.remove(keyCountry);
    await p.remove(keyPhotoSet);
    await p.remove(keyVerificationSent);
  }

  /// Keep the cached first name in step with the account (rename, or a
  /// rename made on another device synced down at boot).
  static Future<void> setFirstName(String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(keyFirstName, n);
  }

  static Future<ProfileSnapshot?> loadProfile() async {
    final p = await SharedPreferences.getInstance();
    final name = p.getString(keyFirstName);
    if (name == null || name.isEmpty) return null;
    final g = (p.getString(keyGender) ?? '').trim();
    return ProfileSnapshot(
      firstName: name,
      sourceLang: p.getString(keySourceLang) ?? '',
      targetLang: p.getString(keyTargetLang) ?? '',
      gender: (g == 'm' || g == 'f' || g == 'x') ? g : '',
      personaCategory: (p.getString(keyPersonaCategory) ?? '').trim(),
      country: (p.getString(keyCountry) ?? '').trim(),
    );
  }

  /// True once the user picked their gender at least once. The onboarding
  /// step is skipped on subsequent runs so it never re-prompts.
  static Future<bool> isGenderSet() async {
    final p = await SharedPreferences.getInstance();
    final g = (p.getString(keyGender) ?? '').trim();
    return g == 'm' || g == 'f' || g == 'x';
  }

  /// True once the user's country is known (GPS-detected or manually
  /// picked) at least once. Mirrors [isGenderSet] — the onboarding step is
  /// skipped on subsequent runs so it never re-prompts.
  static Future<bool> isLocationSet() async {
    final p = await SharedPreferences.getInstance();
    return (p.getString(keyCountry) ?? '').trim().isNotEmpty;
  }

  /// True once the user picked a persona category at least once. Mirrors
  /// [isGenderSet] — the onboarding step is skipped on subsequent runs.
  static Future<bool> isPersonaCategorySet() async {
    final p = await SharedPreferences.getInstance();
    return (p.getString(keyPersonaCategory) ?? '').trim().isNotEmpty;
  }

  /// True once the onboarding photo step uploaded a photo. Mirrors
  /// [isGenderSet] — the step is skipped on subsequent runs.
  static Future<bool> isPhotoSet() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(keyPhotoSet) ?? false;
  }

  static Future<void> setPhotoSet() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(keyPhotoSet, true);
  }

  /// True once a verification selfie was sent. The onboarding step is skipped
  /// on later runs, so it never asks twice.
  static Future<bool> isVerificationSent() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(keyVerificationSent) ?? false;
  }

  static Future<void> setVerificationSent() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(keyVerificationSent, true);
  }

  /// Clears onboarding flag so the welcome flow shows again (e.g. from
  /// settings). Also clears the coach-mark flags so the photo nudges
  /// replay alongside the fresh onboarding.
  static Future<void> resetOnboarding() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(keyOnboardingDone);
    await p.remove(keyOnboardingTipsSeen);
    await p.remove(keyProfileTipSeen);
    await p.remove(keySwipeCoachSeen);
    await p.remove(keyScrollCoachSeen);
  }

  static const String keyScrollCoachSeen = 'scroll_coach_seen';

  /// Le coach « fais défiler » du fil Discover a-t-il déjà été montré ?
  static Future<bool> isScrollCoachSeen() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(keyScrollCoachSeen) ?? false;
  }

  static Future<void> markScrollCoachSeen() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(keyScrollCoachSeen, true);
  }

  /// Whether the "glisse pour choisir" Discover coach has already played.
  static Future<bool> isSwipeCoachSeen() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(keySwipeCoachSeen) ?? false;
  }

  static Future<void> markSwipeCoachSeen() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(keySwipeCoachSeen, true);
  }

  /// Whether the two post-onboarding "add a Discover photo" popups have
  /// already been shown.
  static Future<bool> isOnboardingTipsSeen() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(keyOnboardingTipsSeen) ?? false;
  }

  static Future<void> markOnboardingTipsSeen() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(keyOnboardingTipsSeen, true);
  }

  /// Whether the first-visit hint on the Profile tab has been shown.
  static Future<bool> isProfileTipSeen() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(keyProfileTipSeen) ?? false;
  }

  static Future<void> markProfileTipSeen() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(keyProfileTipSeen, true);
  }

  /// The language the user last said they would SPEAK on a call, and whether
  /// they asked not to be prompted again.
  ///
  /// Deliberately separate from [keySourceLang] (the account/profile language):
  /// the profile says what someone speaks in general, this says what they chose
  /// for calls. Someone registered in French may run their calls in Japanese
  /// without rewriting their profile.
  static const String keyCallSpokenLang = 'call_spoken_lang';
  static const String keyCallSpokenLangDontAsk = 'call_spoken_lang_dont_ask';

  /// ('', false) until the user has answered the gate once.
  static Future<({String lang, bool dontAsk})> loadCallSpokenLang() async {
    final p = await SharedPreferences.getInstance();
    return (
      lang: p.getString(keyCallSpokenLang)?.trim() ?? '',
      dontAsk: p.getBool(keyCallSpokenLangDontAsk) ?? false,
    );
  }

  /// The language is remembered even when [dontAsk] is false — it then serves
  /// as the pre-selection next time, which beats falling back to the profile.
  static Future<void> saveCallSpokenLang(String lang, {required bool dontAsk}) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(keyCallSpokenLang, lang);
    await p.setBool(keyCallSpokenLangDontAsk, dontAsk);
  }

  /// Re-arms the gate — for a "ask me again before each call" setting.
  static Future<void> clearCallSpokenLangDontAsk() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(keyCallSpokenLangDontAsk, false);
  }


  static Future<AudioPrefs> loadAudio() async {
    final p = await SharedPreferences.getInstance();
    return AudioPrefs(
      // Mêmes valeurs de départ que AudioController : tout au maximum, haut-parleur
      // (et chaque appel les remet de toute façon, voir AudioController.bind).
      translatedVolume: p.getDouble(keyTranslatedVolume) ?? 0.9,
      originalVolume: p.getDouble(keyOriginalVolume) ?? 0.9,
      duckingEnabled: p.getBool(keyDuckingEnabled) ?? true,
      speakerOn: p.getBool(keySpeakerOn) ?? false,
    );
  }

  static Future<void> saveAudio(AudioPrefs prefs) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(keyTranslatedVolume, prefs.translatedVolume);
    await p.setDouble(keyOriginalVolume, prefs.originalVolume);
    await p.setBool(keyDuckingEnabled, prefs.duckingEnabled);
    await p.setBool(keySpeakerOn, prefs.speakerOn);
  }
}

class AudioPrefs {
  const AudioPrefs({
    required this.translatedVolume,
    required this.originalVolume,
    required this.duckingEnabled,
    required this.speakerOn,
  });

  final double translatedVolume;
  final double originalVolume;
  final bool duckingEnabled;
  final bool speakerOn;

  AudioPrefs copyWith({
    double? translatedVolume,
    double? originalVolume,
    bool? duckingEnabled,
    bool? speakerOn,
  }) =>
      AudioPrefs(
        translatedVolume: translatedVolume ?? this.translatedVolume,
        originalVolume: originalVolume ?? this.originalVolume,
        duckingEnabled: duckingEnabled ?? this.duckingEnabled,
        speakerOn: speakerOn ?? this.speakerOn,
      );
}

class ProfileSnapshot {
  const ProfileSnapshot({
    required this.firstName,
    required this.sourceLang,
    required this.targetLang,
    this.gender = '',
    this.personaCategory = '',
    this.country = '',
  });

  final String firstName;
  final String sourceLang;
  final String targetLang;

  /// `m` / `f` / `x` / `''` — see [UserPrefs.keyGender].
  final String gender;

  /// A `kPersonaCategories` label, or `''` — see [UserPrefs.keyPersonaCategory].
  final String personaCategory;

  /// A `locations.dart` country label, or `''` — see [UserPrefs.keyCountry].
  final String country;
}
