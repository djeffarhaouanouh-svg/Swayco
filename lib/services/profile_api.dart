import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'blank_photo.dart';
import 'account_guard.dart';
import 'auth_service.dart';
import 'discover_mix.dart';
import 'debug_overlay.dart';
import 'looking_for.dart';
import 'presence_service.dart' show PresenceService;
import 'profile_cache.dart';
import 'app_settings.dart';
import 'supabase_service.dart';
import 'user_prefs.dart';

class RemoteProfile {
  const RemoteProfile({
    required this.id,
    required this.handle,
    required this.displayName,
    required this.language,
    required this.avatarColor,
    required this.avatarUrl,
    this.discoverPhotoUrl = '',
    this.photos = const [],
    this.bio = '',
    this.emojis = const [],
    this.interests = const [],
    this.country = '',
    this.city = '',
    this.gender = '',
    this.hideOnlineStatus = false,
    this.hideFromCountry = false,
    this.emailNotifications = true,
    this.isPro = false,
    this.subscriptionTier = 'free',
    this.proExpiresAt,
    this.lastSeen,
    this.nameChangedAt,
    this.boostedUntil,
    this.isAi = false,
    this.isVerified = false,
    this.createdAt,
    this.voiceIntroUrl = '',
    this.voiceIntroDurationMs = 0,
    this.voiceIntroTranscript = '',
    this.voiceIntroLang = '',
    this.age,
    this.heightCm,
    this.job = '',
    this.zodiac = '',
    this.lookingFor = '',
    this.personaCategory = '',
    this.nationality = '',
    this.originMother = '',
    this.originFather = '',
    this.dreamCountry = '',
  });

  final String id;
  final String handle;
  final String displayName;
  final String language;
  final String avatarColor;
  final String avatarUrl;

  /// Public URL of the larger photo shown when this profile appears in
  /// someone else's Discover card stack. Optional — empty falls back to
  /// [avatarUrl] (or the placeholder beyond that). Mirror of [photos]`[0]`.
  final String discoverPhotoUrl;

  /// Ordered photo gallery shown in the "Tes photos" section. Each element is
  /// a public URL. `photos[0]` drives the Discover-card photo
  /// ([discoverPhotoUrl], kept in sync by [ProfileApi.addProfilePhoto] /
  /// [removeProfilePhoto]). The PDP / [avatarUrl] is now independent — set
  /// separately via [ProfileApi.uploadAvatar].
  final List<String> photos;

  /// Photo to show when [avatarUrl] is unset or dead: the Discover photo, then
  /// the first gallery photo. Pass to `ProfileAvatar(fallbackUrl:)` so a peer
  /// with photos but no dedicated PDP still shows a face everywhere.
  String get fallbackPhotoUrl => discoverPhotoUrl.isNotEmpty
      ? discoverPhotoUrl
      : (photos.isNotEmpty ? photos.first : '');

  /// Single best URL to show for this person: the dedicated PDP if set,
  /// otherwise the Discover photo. For call sites that take one plain string
  /// (no `ProfileAvatar(fallbackUrl:)` retry-on-error) — e.g. the in-call
  /// chat bubbles.
  String get bestAvatarUrl =>
      avatarUrl.isNotEmpty ? avatarUrl : fallbackPhotoUrl;

  /// Free-form short tagline shown on the user's own profile and on their
  /// Discover card. Capped at [profileBioMaxLength] characters.
  final String bio;

  /// A short, expressive list of emojis the user picks to decorate their
  /// profile (rendered as tiles in the "Emojis" section). Each element is
  /// one grapheme/emoji; capped at [profileEmojisMax] client-side.
  ///
  /// Legacy: superseded by [interests] in the UI; kept for back-compat.
  final List<String> emojis;

  /// Predefined "centres d'intérêt" tags the user picked (e.g. "K-pop",
  /// "Football"), rendered as colour-coded chips in the "Centres d'intérêt"
  /// section. Capped at [profileInterestsMax] client-side.
  final List<String> interests;

  /// Free-text country + city entered in the profile editor (e.g. "France" /
  /// "Paris"). Shown together in small text under the name on the Discover
  /// card. Either may be empty.
  final String country;
  final String city;

  /// The optional facts a person chooses to share — they fill the info panel
  /// that the Discover card pulls up, under the bio. Any of them may be unset
  /// (null / empty), in which case its row simply isn't rendered.
  final int? age;
  final int? heightCm;
  final String job;
  final String zodiac;
  final String lookingFor;

  /// The single "what defines you most" identity picked at onboarding — one
  /// of `kPersonaCategories` (persona_categories.dart), stored as its French
  /// label. Distinct from the multi-select [interests] tags: this one drives
  /// the single chip on the Discover card and a same-category bonus in the
  /// Discover scoring. Empty for profiles onboarded before this field
  /// existed.
  final String personaCategory;

  /// ISO-3166 alpha-2 (lowercase) codes: nationality, and the origins of the
  /// mother and the father. Empty when not shared (`profiles.nationality`,
  /// `origin_mother`, `origin_father` - migration 0067).
  final String nationality;
  final String originMother;
  final String originFather;

  /// Le pays rêvé (`profiles.dream_country`, migration 0101) : il mène le début
  /// du fil Discover.
  final String dreamCountry;

  /// Self-declared grammatical gender. One of:
  ///   'm' — masculine
  ///   'f' — feminine
  ///   'x' — non-binary / unspecified
  ///   ''  — not provided
  /// Used by the contextual chat translator so gendered languages
  /// (FR/ES/IT/AR/HE/…) produce the correct agreement. Not exposed in
  /// the profile editor yet; column lives in the DB so the wiring is
  /// ready when we surface it.
  final String gender;

  /// When true, other clients should not show this user as online or render
  /// their "last seen" timestamp. Source of truth lives on the server so it
  /// can't be bypassed by a tampered client.
  final bool hideOnlineStatus;

  /// Opt-in to re-engagement emails (backend/email.js). Source of truth lives
  /// on the server (`profiles.email_notifications`) since the backend decides
  /// whether to email; the Settings toggle and the unsubscribe link both write
  /// it. Defaults to true.
  final bool emailNotifications;

  /// When true, this profile is hidden from the Discover feed for
  /// users whose [language] matches theirs (used as a country proxy
  /// because the schema has no `country` column). Client-side filter
  /// + server column for defense-in-depth.
  final bool hideFromCountry;

  /// Subscription state. `true` while the user has an active Premium
  /// entitlement (validated against the store IAP receipt server-side, later).
  final bool isPro;

  /// Raw tier string: `'free' | 'plus' | 'pro' | 'ultra'`. Drives client-side
  /// paywall / upgrade hints. The backend re-validates the tier on paid
  /// endpoints.
  final String subscriptionTier;

  bool get isPlus =>
      subscriptionTier == 'plus' || subscriptionTier == 'ultra_plus';

  /// True for the new top tier "Ultra Plus" (was historically "pro" /
  /// "ultra" — both have been collapsed into this single tier).
  bool get isUltraPlus => subscriptionTier == 'ultra_plus';

  /// Legacy alias kept so chat_thread_screen / other call sites that
  /// still read `isUltra` keep compiling during the rename. Same
  /// semantics as [isUltraPlus] now that Ultra/Pro merged.
  bool get isUltra => isUltraPlus;

  /// When the current Premium period ends. Null on free tier.
  final DateTime? proExpiresAt;

  /// Last time this user's app was foregrounded (presence heartbeat).
  /// Null when unknown. Whether it is surfaced as "online" is gated by
  /// [hideOnlineStatus] on the client.
  final DateTime? lastSeen;

  /// When the user last changed their [displayName]. Null on legacy rows and
  /// before the first change. Drives the 14-day rename cooldown
  /// ([profileNameChangeCooldown]) enforced client-side for UX and by a DB
  /// trigger (migration 0044) as the real, un-bypassable guard.
  final DateTime? nameChangedAt;

  /// End of the current paid Boost (migration 0059). Written only by the
  /// backend's RevenueCat webhook; a DB trigger ignores client writes.
  final DateTime? boostedUntil;

  /// Compte piloté par l'IA (profiles.is_ai). Jamais affiché : sert seulement au
  /// classement de Discover, qui favorise les VRAIS comptes.
  final bool isAi;

  /// Profil vérifié par l'équipe (selfie avec un geste, migration 0077) : c'est
  /// ce qui donne la pastille « Vérifié ». Écrit seulement par l'admin ; un
  /// trigger ignore toute écriture d'un client.
  final bool isVerified;

  /// Présentation vocale (migration 0098) : adresse, durée, ce qui est dit
  /// (écrit par le serveur) et sa langue. Tant qu'elle existe, elle s'affiche à
  /// la place de la bio.
  final String voiceIntroUrl;
  final int voiceIntroDurationMs;
  final String voiceIntroTranscript;
  final String voiceIntroLang;

  bool get hasVoiceIntro => voiceIntroUrl.trim().isNotEmpty;

  /// Date d'inscription.
  final DateTime? createdAt;

  /// Inscrit depuis moins de 3 jours : la pastille « Nouveau » du fil.
  bool get isNewcomer {
    final since = createdAt;
    return since != null &&
        DateTime.now().difference(since) < const Duration(days: 3);
  }

  bool get isBoosted {
    final until = boostedUntil;
    return until != null && until.isAfter(DateTime.now());
  }


  /// Backwards-compat shim — the rest of the UI still reads `firstName` /
  /// `sourceLang`. Same data, different schema names.
  String get firstName => displayName;
  String get sourceLang => language;

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    final s = v.toString();
    if (s.isEmpty) return null;
    return DateTime.tryParse(s)?.toLocal();
  }

  /// Null-safe int: an absent / blank / bogus column stays null (the row it
  /// would fill just doesn't render).
  static int? _parseIntOrNull(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim());
  }

  /// Les colonnes de `profiles` que [RemoteProfile.fromMap] lit réellement.
  ///
  /// Pourquoi une liste explicite plutôt qu'un `select()` qui prend tout :
  /// `profiles` contient une colonne `email`, et la policy réelle de la base
  /// est `profiles_select_authed … using (true)` pour le rôle
  /// `authenticated`. Tout compte connecté pouvait donc moissonner l'adresse
  /// e-mail de tous les utilisateurs. Le correctif côté base est
  /// `revoke select (email) on profiles from authenticated`
  /// (migration 0103), mais un revoke de colonne fait échouer `select=*` :
  /// il faut donc demander les colonnes nommément.
  ///
  /// `email` n'y figure pas, et aucune fonctionnalité ne la perd : ce
  /// constructeur ne l'a jamais lue. Le backend, lui, continue d'y accéder
  /// par le service role, que les privilèges de colonne n'affectent pas
  /// (`backend/ai_agents.js`).
  ///
  /// **À tenir à jour** : ajouter une colonne à ce constructeur sans l'ajouter
  /// ici la ferait arriver nulle, en silence. Les deux listes vont ensemble.
  ///
  /// **`emojis` et `display_name_changed_at` sont volontairement ABSENTES.**
  /// Vérifié contre la base réelle (requête directe à `/rest/v1/profiles`,
  /// 2026-11-29) : leurs migrations (`0030_profile_emojis.sql`,
  /// `0044_display_name_change_cooldown.sql`) n'ont jamais été appliquées en
  /// production — encore un cas où les fichiers de migration ne décrivent pas
  /// le vrai schéma (voir `supabase/README.md`). Un `select=*` nu les
  /// ignorait en silence ; une liste nommée qui les cite fait échouer TOUTE
  /// la requête en 400, ce qui a cassé Discover en production le temps de ce
  /// correctif. `fromMap` gère déjà leur absence (liste vide / date nulle),
  /// donc rien ne change côté app. Les réajouter ici seulement après avoir
  /// confirmé qu'elles existent en base.
  static const String columns =
      'id, handle, display_name, language, avatar_color, avatar_url, '
      'discover_photo_url, photos, bio, interests, country, city, '
      'age, height_cm, job, zodiac, looking_for, persona_category, '
      'nationality, origin_mother, origin_father, dream_country, gender, '
      'hide_online_status, hide_from_country, email_notifications, is_pro, '
      'subscription_tier, pro_expires_at, last_seen, '
      'boosted_until, is_ai, is_verified, created_at, voice_intro_url, '
      'voice_intro_duration_ms, voice_intro_transcript, voice_intro_lang';

  factory RemoteProfile.fromMap(Map<String, dynamic> m) => RemoteProfile(
    id: m['id']?.toString() ?? '',
    handle: m['handle']?.toString() ?? '',
    displayName: m['display_name']?.toString() ?? '',
    language: m['language']?.toString() ?? '',
    avatarColor: m['avatar_color']?.toString() ?? '',
    avatarUrl: m['avatar_url']?.toString() ?? '',
    discoverPhotoUrl: m['discover_photo_url']?.toString() ?? '',
    photos: () {
      final raw = m['photos'];
      if (raw is List) {
        return raw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
      return const <String>[];
    }(),
    bio: m['bio']?.toString() ?? '',
    emojis: () {
      final raw = m['emojis'];
      if (raw is List) {
        return raw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
      return const <String>[];
    }(),
    interests: () {
      final raw = m['interests'];
      if (raw is List) {
        return raw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
      return const <String>[];
    }(),
    country: m['country']?.toString() ?? '',
    city: m['city']?.toString() ?? '',
    age: _parseIntOrNull(m['age']),
    heightCm: _parseIntOrNull(m['height_cm']),
    job: m['job']?.toString() ?? '',
    zodiac: m['zodiac']?.toString() ?? '',
    lookingFor: m['looking_for']?.toString() ?? '',
    personaCategory: m['persona_category']?.toString() ?? '',
    nationality: m['nationality']?.toString() ?? '',
    originMother: m['origin_mother']?.toString() ?? '',
    originFather: m['origin_father']?.toString() ?? '',
    dreamCountry: m['dream_country']?.toString() ?? '',
    gender: () {
      final g = m['gender']?.toString().trim() ?? '';
      return (g == 'm' || g == 'f' || g == 'x') ? g : '';
    }(),
    hideOnlineStatus: m['hide_online_status'] == true,
    hideFromCountry: m['hide_from_country'] == true,
    // Default ON: a null/absent column (legacy row) means "not opted out".
    emailNotifications: m['email_notifications'] != false,
    isPro: m['is_pro'] == true,
    subscriptionTier: () {
      final t = m['subscription_tier']?.toString().trim().toLowerCase() ?? '';
      // Soft-migrate any rows that still carry the old 'pro' /
      // 'ultra' values (in case the DB migration lags the deploy)
      // so the UI doesn't crash on a stale row.
      if (t == 'pro' || t == 'ultra') return 'ultra_plus';
      return (t == 'plus' || t == 'ultra_plus') ? t : 'free';
    }(),
    proExpiresAt: _parseDate(m['pro_expires_at']),
    lastSeen: _parseDate(m['last_seen']),
    nameChangedAt: _parseDate(m['display_name_changed_at']),
    boostedUntil: _parseDate(m['boosted_until']),
    isAi: m['is_ai'] == true,
    isVerified: m['is_verified'] == true,
    createdAt: _parseDate(m['created_at']),
    voiceIntroUrl: m['voice_intro_url']?.toString() ?? '',
    voiceIntroDurationMs: _parseIntOrNull(m['voice_intro_duration_ms']) ?? 0,
    voiceIntroTranscript: m['voice_intro_transcript']?.toString() ?? '',
    voiceIntroLang: m['voice_intro_lang']?.toString() ?? '',
  );

  /// Returns a copy with the given fields overridden. Used by the few call
  /// sites that mutate a single attribute (bio / emojis save) and need a
  /// fresh immutable instance without re-listing every field — which
  /// previously dropped attributes like `subscriptionTier` on rebuild.
  RemoteProfile copyWith({
    String? handle,
    String? displayName,
    String? language,
    String? avatarColor,
    String? avatarUrl,
    String? discoverPhotoUrl,
    List<String>? photos,
    String? bio,
    List<String>? emojis,
    List<String>? interests,
    String? country,
    String? city,
    int? age,
    int? heightCm,
    String? job,
    String? zodiac,
    String? lookingFor,
    String? personaCategory,
    String? nationality,
    String? originMother,
    String? originFather,
    String? gender,
    bool? hideOnlineStatus,
    bool? hideFromCountry,
    bool? emailNotifications,
    bool? isPro,
    String? subscriptionTier,
    DateTime? proExpiresAt,
    DateTime? lastSeen,
    DateTime? nameChangedAt,
  }) => RemoteProfile(
    id: id,
    handle: handle ?? this.handle,
    displayName: displayName ?? this.displayName,
    language: language ?? this.language,
    avatarColor: avatarColor ?? this.avatarColor,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    discoverPhotoUrl: discoverPhotoUrl ?? this.discoverPhotoUrl,
    photos: photos ?? this.photos,
    bio: bio ?? this.bio,
    emojis: emojis ?? this.emojis,
    interests: interests ?? this.interests,
    country: country ?? this.country,
    age: age ?? this.age,
    heightCm: heightCm ?? this.heightCm,
    job: job ?? this.job,
    zodiac: zodiac ?? this.zodiac,
    lookingFor: lookingFor ?? this.lookingFor,
    personaCategory: personaCategory ?? this.personaCategory,
    nationality: nationality ?? this.nationality,
    originMother: originMother ?? this.originMother,
    originFather: originFather ?? this.originFather,
    dreamCountry: dreamCountry,
    city: city ?? this.city,
    gender: gender ?? this.gender,
    hideOnlineStatus: hideOnlineStatus ?? this.hideOnlineStatus,
    hideFromCountry: hideFromCountry ?? this.hideFromCountry,
    emailNotifications: emailNotifications ?? this.emailNotifications,
    isPro: isPro ?? this.isPro,
    subscriptionTier: subscriptionTier ?? this.subscriptionTier,
    proExpiresAt: proExpiresAt ?? this.proExpiresAt,
    lastSeen: lastSeen ?? this.lastSeen,
    nameChangedAt: nameChangedAt ?? this.nameChangedAt,
    boostedUntil: boostedUntil,
    isAi: isAi,
    isVerified: isVerified,
    createdAt: createdAt,
    voiceIntroUrl: voiceIntroUrl,
    voiceIntroDurationMs: voiceIntroDurationMs,
    voiceIntroTranscript: voiceIntroTranscript,
    voiceIntroLang: voiceIntroLang,
  );
}

/// Maximum number of characters allowed in a profile bio. Enforced on the
/// client; the DB column should also have a `length(bio) <= 80` check.
const int profileBioMaxLength = 80;

/// Maximum number of characters allowed in a display name. Matches the
/// clamp applied when deriving the handle in [ProfileApi.deriveHandle].
const int profileNameMaxLength = 24;

/// How long a user must wait between display-name ("prénom") changes, the way
/// social networks throttle handle/name churn to curb impersonation. Enforced
/// client-side ([_saveName] in profile_screen) for UX and by a DB trigger
/// (migration 0044) as the real guard. Mirrored in the SQL `interval '14 days'`.
const Duration profileNameChangeCooldown = Duration(days: 14);

/// Maximum number of emojis a user can pin to their profile. Kept small so
/// the "Emojis" section stays a single tidy row across phone widths.
const int profileEmojisMax = 5;

/// Maximum number of photos in a user's gallery ("Tes photos" section).
const int profilePhotosMax = 6;

/// Maximum number of "centres d'intérêt" tags a user can pin to their
/// profile. The full taxonomy of selectable tags lives in `interests.dart`.
const int profileInterestsMax = 6;

/// Supabase `profiles` table. Mirror of the local UserPrefs profile so that
/// other users can discover each other by display name.
/// Result of the most recent [ProfileApi.upsertMyProfile] call. Surfaced in
/// the Profile screen so users can see whether their row actually reached
/// Supabase, and what the failure was if it did not.
class ProfileSyncStatus {
  ProfileSyncStatus({required this.attemptedAt, required this.ok, this.error});
  final DateTime attemptedAt;
  final bool ok;
  final String? error;
}

abstract final class ProfileApi {
  static SupabaseClient get _c => Supabase.instance.client;

  /// Most recent upsert outcome — null before the first attempt.
  static ProfileSyncStatus? lastSync;

  /// Build a deterministic handle from the user's display name + device id
  /// so it stays stable across edits but is unique per install.
  ///
  /// The cut uses the SANITIZED length: cutting at the raw name's length threw
  /// a RangeError for any name holding an accent, a space, a hyphen or a
  /// non-Latin script (« Zoé », « Jean-Marc », さくら…), which the upsert
  /// swallowed — the account finished onboarding with no `profiles` row.
  @visibleForTesting
  static String deriveHandle(String displayName, String deviceId) {
    final cleaned = displayName.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '',
    );
    final sanitized = cleaned.substring(0, cleaned.length.clamp(0, 24));
    final suffix = deviceId.replaceAll('-', '').substring(0, 6);
    final base = sanitized.isEmpty ? 'user' : sanitized;
    return '$base-$suffix';
  }

  /// Deterministic accent color for the avatar circle when there is no
  /// uploaded photo. Returns a 7-char `#RRGGBB`.
  static String _deriveAvatarColor(String seed) {
    const palette = <String>[
      '#00A884',
      '#128C7E',
      '#075E54',
      '#34B7F1',
      '#1F6FEB',
      '#7B61FF',
      '#A855F7',
      '#EC4899',
      '#F97316',
      '#EAB308',
      '#22C55E',
      '#14B8A6',
    ];
    if (seed.isEmpty) return palette[0];
    var hash = 0;
    for (final c in seed.codeUnits) {
      hash = (hash * 31 + c) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }

  /// Write-through: insert or update my profile row keyed by [deviceId].
  /// Safe to call repeatedly — uses upsert on the primary key. Records the
  /// outcome in [lastSync] so the Profile screen can surface failures.
  /// [insertOnly] → create the row ONLY if it's absent, never touching an
  /// existing one (`ignoreDuplicates`). Use it for the "guarantee a profile
  /// row exists so FKs resolve" self-heal: it's safe on a shared account
  /// (two devices, one profile) because it can't clobber a language / name
  /// the OTHER device set — it simply no-ops when the row already exists.
  static Future<void> upsertMyProfile({
    required String deviceId,
    required String displayName,
    required String language,
    String gender = '',
    bool insertOnly = false,
  }) async {
    final now = DateTime.now();
    if (!isSupabaseReady) {
      lastSync = ProfileSyncStatus(
        attemptedAt: now,
        ok: false,
        error:
            'Supabase client not initialized (missing SUPABASE_URL / '
            'SUPABASE_PUBLISHABLE_KEY at build time).',
      );
      debugPrint('ProfileApi.upsertMyProfile: Supabase not ready, skipping');
      return;
    }
    if (deviceId.isEmpty || displayName.isEmpty) {
      lastSync = ProfileSyncStatus(
        attemptedAt: now,
        ok: false,
        error: 'Empty deviceId or displayName.',
      );
      return;
    }
    try {
      final row = <String, dynamic>{
        'id': deviceId,
        'handle': deriveHandle(displayName, deviceId),
        'display_name': displayName,
        'language': language,
        'avatar_color': _deriveAvatarColor(displayName + deviceId),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      // Only write `gender` when explicitly provided so re-running the
      // upsert (e.g. on a language change) can't clobber a value picked
      // earlier in onboarding with an empty string.
      final g = gender.trim();
      if (g == 'm' || g == 'f' || g == 'x') {
        row['gender'] = g;
      }
      await _c
          .from('profiles')
          .upsert(row, onConflict: 'id', ignoreDuplicates: insertOnly);
      lastSync = ProfileSyncStatus(attemptedAt: now, ok: true);
    } catch (e) {
      lastSync = ProfileSyncStatus(
        attemptedAt: now,
        ok: false,
        error: e.toString(),
      );
      debugPrint('ProfileApi.upsertMyProfile failed: $e');
    }
  }

  /// Whether this launch already guaranteed the caller's `profiles` row.
  static bool _profileRowEnsured = false;

  /// Oublie la garantie « ma ligne existe » : le prochain
  /// [ensureMyProfileRow] la recrée vraiment (cas où la base dit qu'elle manque).
  static void forgetEnsuredProfileRow() => _profileRowEnsured = false;

  /// Guarantee the signed-in user has a `profiles` row before any action
  /// that FK-references it (send a message, friend request, ring a call).
  ///
  /// This is the self-heal for the "insert violates messages_sender_fkey /
  /// friendships_requester_fkey — key not present in profiles" crash: the
  /// boot-time profile sync can be skipped when the remote read failed
  /// (flaky DNS / offline at launch), leaving the account with an auth
  /// session but no profiles row. Every send site calls this first so the
  /// FK target always exists.
  ///
  /// - insert-only (never clobbers a row the other device wrote — shared
  ///   account safe),
  /// - cached per launch so it costs at most one round-trip per session,
  /// - no-op when Supabase is down, unauthenticated, or local prefs have no
  ///   name yet (an empty display_name would violate the NOT NULL column).
  static Future<void> ensureMyProfileRow() async {
    if (_profileRowEnsured) return;
    if (!isSupabaseReady || !AuthService.isAuthenticated) return;
    final uid = AuthService.currentUserId;
    if (uid.isEmpty) return;
    final local = await UserPrefs.loadProfile();
    var name = local?.firstName.trim() ?? '';
    if (name.isEmpty) {
      // Pas de prénom en cache local (inscription interrompue, cache effacé…) :
      // on ne laisse PAS le compte sans ligne `profiles` — sans elle, un
      // « Match », un message ou un appel plante sur la clé étrangère. Un
      // prénom d'attente tiré de l'adresse e-mail suffit à créer la ligne ;
      // il est insert-only, donc remplacé dès que la personne renseigne le sien.
      final meta = AuthService.currentUser?.userMetadata;
      final fromMeta = ((meta?['full_name'] ?? meta?['name'] ?? '') as Object)
          .toString()
          .trim();
      final mail = AuthService.currentEmail;
      final fromMail = mail.contains('@') ? mail.split('@').first : '';
      final base = fromMeta.isNotEmpty
          ? fromMeta
          : fromMail.replaceAll(RegExp(r'[^A-Za-zÀ-ÿ]'), ' ').trim();
      name = base.isEmpty
          ? 'Swayco'
          : base.split(' ').first[0].toUpperCase() +
              base.split(' ').first.substring(1);
    }
    await upsertMyProfile(
      deviceId: uid,
      displayName: name,
      language: local?.sourceLang.trim() ?? '',
      gender: local?.gender ?? '',
      insertOnly: true,
    );
    // Only latch success — a failed write (network blip) should retry on the
    // next action instead of staying silently un-healed for the session.
    if (lastSync?.ok == true) {
      _profileRowEnsured = true;
    } else if ((lastSync?.error ?? '').contains('23503')) {
      // La base refuse de recréer ma ligne : le compte n'existe peut-être plus.
      await AccountGuard.signOutIfDeleted();
    }
  }

  /// Envoie le selfie de vérification : dépôt dans le bucket PRIVÉ
  /// `verification-selfies` (dossier = mon id), puis une ligne `pending` dans
  /// `profile_verifications` (migration 0077). Le selfie ne devient jamais une
  /// photo du profil, et l'app ne le relit jamais.
  ///
  /// Renvoie `false` quand une demande est déjà en attente (rien n'est
  /// envoyé). Jette si la session manque ou si l'envoi échoue, pour que
  /// l'appelant montre la vraie erreur.
  static Future<bool> submitVerification({
    required Uint8List bytes,
    required String gesture,
    String contentType = 'image/jpeg',
  }) async {
    if (!isSupabaseReady) {
      throw StateError('Supabase non configuré');
    }
    final uid = AuthService.currentUserId;
    if (!AuthService.isAuthenticated || uid.isEmpty) {
      throw StateError('Non connecté');
    }
    if (bytes.isEmpty) throw ArgumentError('image vide');

    // Une seule demande en attente : on le vérifie AVANT d'envoyer le fichier,
    // pour ne pas laisser un selfie orphelin dans le bucket.
    final pending = await _c
        .from('profile_verifications')
        .select('id')
        .eq('user_id', uid)
        .eq('status', 'pending')
        .limit(1);
    if ((pending as List).isNotEmpty) return false;

    final ext = contentType.endsWith('png') ? 'png' : 'jpg';
    final path = '$uid/${DateTime.now().millisecondsSinceEpoch}.$ext';
    await _c.storage
        .from('verification-selfies')
        .uploadBinary(path, bytes, fileOptions: FileOptions(contentType: contentType));
    try {
      await _c.from('profile_verifications').insert({
        'user_id': uid,
        'gesture': gesture,
        'selfie_path': path,
      });
    } on PostgrestException catch (e) {
      // 23505 : une autre demande est passée entre-temps (index unique).
      if (e.code == '23505') return false;
      rethrow;
    }
    return true;
  }

  /// Une demande de vérification attend-elle la décision de l'équipe ? Faux
  /// après un refus : la personne peut alors en refaire une.
  static Future<bool> hasPendingVerification() async {
    final uid = AuthService.currentUserId;
    if (!isSupabaseReady || uid.isEmpty) return false;
    final rows = await _c
        .from('profile_verifications')
        .select('id')
        .eq('user_id', uid)
        .eq('status', 'pending')
        .limit(1);
    return (rows as List).isNotEmpty;
  }

  /// Upload [bytes] as the user's avatar to Supabase Storage and write the
  /// resulting public URL back into `profiles.avatar_url`. Throws on failure
  /// so the caller can surface the real error (bucket missing, RLS, etc.).
  static Future<String> uploadAvatar({
    required String deviceId,
    required Uint8List bytes,
    String contentType = 'image/jpeg',
  }) async {
    if (!isSupabaseReady) {
      throw StateError('Supabase non configuré');
    }
    if (deviceId.isEmpty) throw ArgumentError('deviceId vide');
    if (bytes.isEmpty) throw ArgumentError('image vide');
    await ensureRealPhoto(bytes);

    final ext = contentType.endsWith('png') ? 'png' : 'jpg';
    final path = '$deviceId.$ext';
    await _c.storage
        .from('avatars')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: contentType,
            cacheControl: '3600',
          ),
        );
    final baseUrl = _c.storage.from('avatars').getPublicUrl(path);
    final urlWithBuster = '$baseUrl?v=${DateTime.now().millisecondsSinceEpoch}';
    await _c
        .from('profiles')
        .update({
          'avatar_url': urlWithBuster,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', deviceId);
    return urlWithBuster;
  }

  /// Remove the dedicated PDP: clear `avatar_url` (the app then falls back to
  /// the Discover photo, then initials) and best-effort delete the file. The
  /// gallery / Discover photo are untouched.
  static Future<void> clearAvatar(String deviceId) async {
    if (!isSupabaseReady || deviceId.isEmpty) return;
    await _c
        .from('profiles')
        .update({
          'avatar_url': '',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', deviceId);
    try {
      await _c.storage
          .from('avatars')
          .remove(['$deviceId.jpg', '$deviceId.png']);
    } catch (_) {/* orphan file, few KB — ignore */}
  }

  /// Upload [bytes] as the user's Discover-card photo. Same `avatars` bucket
  /// as the avatar (RLS already configured) but stored under a `discover/`
  /// prefix so the two photos can have different sizes / aspect ratios
  /// without colliding. Returns the cache-busted public URL.
  static Future<String> uploadDiscoverPhoto({
    required String deviceId,
    required Uint8List bytes,
    String contentType = 'image/jpeg',
  }) async {
    if (!isSupabaseReady) {
      throw StateError('Supabase non configuré');
    }
    if (deviceId.isEmpty) throw ArgumentError('deviceId vide');
    if (bytes.isEmpty) throw ArgumentError('image vide');
    await ensureRealPhoto(bytes);

    final ext = contentType.endsWith('png') ? 'png' : 'jpg';
    final path = 'discover/$deviceId.$ext';
    await _c.storage
        .from('avatars')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: contentType,
            cacheControl: '3600',
          ),
        );
    final baseUrl = _c.storage.from('avatars').getPublicUrl(path);
    final urlWithBuster = '$baseUrl?v=${DateTime.now().millisecondsSinceEpoch}';
    await _c
        .from('profiles')
        .update({
          'discover_photo_url': urlWithBuster,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', deviceId);
    return urlWithBuster;
  }

  /// Append [bytes] as a new photo in the user's gallery ("Tes photos").
  /// Each upload gets a unique storage path so the gallery can hold several
  /// distinct files. `photos[0]` still drives the Discover-card photo
  /// (`discover_photo_url`), but the PDP / avatar is independent now — set
  /// separately via [uploadAvatar] — so this never touches `avatar_url`.
  ///
  /// [current] is the gallery as the client currently knows it; the new URL
  /// is appended (capped at [profilePhotosMax]) and the full new list is
  /// persisted and returned for an optimistic update.
  static Future<List<String>> addProfilePhoto({
    required String deviceId,
    required Uint8List bytes,
    required List<String> current,
    String contentType = 'image/jpeg',
    String currentDiscover = '',
  }) async {
    if (!isSupabaseReady) {
      throw StateError('Supabase non configuré');
    }
    if (deviceId.isEmpty) throw ArgumentError('deviceId vide');
    if (bytes.isEmpty) throw ArgumentError('image vide');
    await ensureRealPhoto(bytes);
    if (current.length >= profilePhotosMax) {
      throw StateError('Galerie pleine ($profilePhotosMax photos max)');
    }

    final ext = contentType.endsWith('png') ? 'png' : 'jpg';
    // Unique path per photo (timestamp) under a per-user folder so several
    // photos coexist instead of overwriting a single fixed key.
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final path = 'discover/$deviceId/$stamp.$ext';
    await _c.storage
        .from('avatars')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: contentType,
            cacheControl: '3600',
          ),
        );
    final url = _c.storage.from('avatars').getPublicUrl(path);
    final next = [...current, url].take(profilePhotosMax).toList();
    // Preserve the user's CHOSEN Discover photo if it's still in the gallery;
    // otherwise the first photo drives the card (e.g. the first-ever upload).
    // The PDP / avatar is an independent picture (via [uploadAvatar]), so this
    // never touches `avatar_url`.
    final stripped = currentDiscover.split('?').first;
    final discover = (currentDiscover.isNotEmpty &&
            next.any((p) => p.split('?').first == stripped))
        ? next.firstWhere((p) => p.split('?').first == stripped)
        : next.first;
    await _c
        .from('profiles')
        .update({
          'photos': next,
          'discover_photo_url': discover,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', deviceId);
    return next;
  }

  /// Remove [url] from the user's gallery. Re-syncs `discover_photo_url` to
  /// the new `photos[0]` (or empties it when the gallery becomes empty) —
  /// the independent PDP (`avatar_url`) is left untouched — best-effort
  /// deletes the underlying storage object, and, when the gallery is now
  /// empty, drops received likes (earned on a Discover card that no longer
  /// has a photo). Returns the new gallery list.
  static Future<List<String>> removeProfilePhoto({
    required String deviceId,
    required String url,
    required List<String> current,
    String currentDiscover = '',
  }) async {
    if (!isSupabaseReady) {
      throw StateError('Supabase non configuré');
    }
    if (deviceId.isEmpty) throw ArgumentError('deviceId vide');
    final next = current.where((p) => p != url).toList(growable: false);
    // Keep the user's CHOSEN Discover photo if it survived the delete;
    // otherwise fall back to the first remaining photo (or empty). The PDP
    // (avatar_url) is independent and left untouched.
    final stripped = currentDiscover.split('?').first;
    final String discover;
    if (currentDiscover.isNotEmpty &&
        next.any((p) => p.split('?').first == stripped)) {
      discover = next.firstWhere((p) => p.split('?').first == stripped);
    } else {
      discover = next.isEmpty ? '' : next.first;
    }
    await _c
        .from('profiles')
        .update({
          'photos': next,
          'discover_photo_url': discover,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', deviceId);
    // Best-effort storage cleanup: the public URL is
    // ".../object/public/avatars/<path>" — strip the prefix to recover the
    // storage key. A failure here is at worst a few KB of orphaned bytes.
    try {
      final marker = '/avatars/';
      final i = url.indexOf(marker);
      if (i != -1) {
        final key = url.substring(i + marker.length).split('?').first;
        await _c.storage.from('avatars').remove([key]);
      }
    } catch (e) {
      debugPrint('ProfileApi.removeProfilePhoto: storage cleanup failed: $e');
    }
    // Likes belong to a specific photo now — drop the ones earned on the
    // photo just removed so they vanish with it (a reposted photo gets a new
    // URL, hence a fresh start). Goes through the SECURITY DEFINER RPC because
    // table RLS only lets the *liker* delete a row.
    try {
      await _c.rpc(
        'delete_my_received_likes_for_photo',
        params: {'p_photo': url},
      );
    } catch (e) {
      debugPrint('ProfileApi.removeProfilePhoto: photo likes cleanup failed: $e');
    }
    // Belt-and-braces: when the gallery is now empty, wipe any stragglers.
    if (next.isEmpty) {
      try {
        await _c.rpc('delete_my_received_likes');
      } catch (e) {
        debugPrint('ProfileApi.removeProfilePhoto: likes cleanup failed: $e');
      }
    }
    return next;
  }

  /// Réécrit l'ORDRE de la galerie ([photos] est la liste complète, déjà dans
  /// son nouvel ordre). Aucune photo n'est ajoutée ni retirée ici.
  ///
  /// `discover_photo_url` suit la première photo : depuis que la carte Discover
  /// déroule toute la galerie, le rang EST le choix — laisser le pointeur sur
  /// une photo que l'utilisateur vient de reléguer en dernier ferait ouvrir la
  /// carte sur elle.
  static Future<void> reorderProfilePhotos({
    required String deviceId,
    required List<String> photos,
  }) async {
    if (!isSupabaseReady) {
      throw StateError('Supabase non configuré');
    }
    if (deviceId.isEmpty) throw ArgumentError('deviceId vide');
    await _c
        .from('profiles')
        .update({
          'photos': photos,
          'discover_photo_url': photos.isEmpty ? '' : photos.first,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', deviceId);
  }

  /// Case-insensitive substring search across display name AND handle.
  /// Excludes my own profile.
  ///
  /// "@" prefix narrows the search to handles only — same UX convention
  /// as Twitter / Instagram. Without the prefix, both columns are
  /// matched in a single OR query so the user can type either a real
  /// name or a handle without thinking about which.
  static Future<List<RemoteProfile>> searchProfiles({
    required String query,
    required String myDeviceId,
    int limit = 30,
  }) async {
    var q = query.trim();
    if (q.isEmpty) return const [];
    // `@john` → search handle only; `@` alone is a no-op.
    final handleOnly = q.startsWith('@');
    if (handleOnly) {
      q = q.substring(1).trim();
      if (q.isEmpty) return const [];
    }
    // PostgREST escapes commas inside `or` clause arguments — strip
    // them defensively so a stray comma in user input doesn't blow up
    // the query parser.
    final safe = q.replaceAll(',', ' ');
    // Avant : « contient » + tri alphabétique + limite 30. Pour « Lia », les 30
    // premiers étaient Adelia, Amelia, Camelia, Cecilia… (153 noms contiennent
    // « lia ») : Lia, en « L », n'apparaissait jamais. Maintenant on cherche
    // d'abord ce qui COMMENCE par la saisie, puis ce qui la contient, et on
    // classe : nom exact, puis vrais utilisateurs, puis le reste.
    Future<List<Map<String, dynamic>>> run(String pattern) async {
      final builder = _c.from('profiles').select(RemoteProfile.columns);
      final filtered = handleOnly
          ? builder.ilike('handle', pattern)
          : builder.or('display_name.ilike.$pattern,handle.ilike.$pattern');
      final rows = await filtered
          .neq('id', myDeviceId)
          .order('display_name', ascending: true)
          .limit(60);
      return (rows as List)
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList(growable: false);
    }

    final byId = <String, Map<String, dynamic>>{};
    for (final r in await run('$safe%')) {
      byId[r['id'].toString()] = r;
    }
    if (byId.length < 60) {
      for (final r in await run('%$safe%')) {
        byId.putIfAbsent(r['id'].toString(), () => r);
      }
    }

    final lower = safe.toLowerCase();
    int score(Map<String, dynamic> r) {
      final name = (r['display_name'] ?? '').toString().toLowerCase();
      final handle = (r['handle'] ?? '').toString().toLowerCase();
      final human = r['is_ai'] != true;
      if (name == lower || handle == lower) return human ? 0 : 1;
      final prefix = name.startsWith(lower) || handle.startsWith(lower);
      if (prefix) return human ? 2 : 3;
      return human ? 4 : 5;
    }

    final list = byId.values.toList()
      ..sort((a, b) {
        final s = score(a).compareTo(score(b));
        if (s != 0) return s;
        return (a['display_name'] ?? '')
            .toString()
            .toLowerCase()
            .compareTo((b['display_name'] ?? '').toString().toLowerCase());
      });
    return list.take(limit).map(RemoteProfile.fromMap).toList(growable: false);
  }

  /// Bulk fetch by ids (used to resolve friendship rows into people).
  static Future<List<RemoteProfile>> fetchByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final rows = await _c
        .from('profiles')
        .select(RemoteProfile.columns)
        .inFilter('id', ids);
    final out = (rows as List)
        .map((r) => RemoteProfile.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList(growable: false);
    // Chaque profil lu sert au prochain écran qui montre la même personne.
    ProfileCache.putAll(out);
    return out;
  }

  /// Les lectures de [fetchById] en cours, par id.
  ///
  /// Ouvrir un fil demandait MON profil deux fois au même instant (l'écran,
  /// puis le cadenas des messages) : deux requêtes identiques, deux réponses
  /// identiques. Tant qu'une lecture est en vol, la suivante attend la même.
  /// Rien n'est gardé une fois la réponse arrivée : la fraîcheur ne change pas.
  static final Map<String, Future<RemoteProfile?>> _inFlightById = {};

  /// Fetch a single profile by id, or null if no row exists.
  static Future<RemoteProfile?> fetchById(String id) {
    if (!isSupabaseReady || id.isEmpty) return Future.value();
    final pending = _inFlightById[id];
    if (pending != null) return pending;
    final f = _fetchById(id);
    _inFlightById[id] = f;
    // Succès comme échec : la place est libérée, l'appelant reçoit le sien.
    f.then((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_inFlightById[id], f)) _inFlightById.remove(id);
    });
    return f;
  }

  static Future<RemoteProfile?> _fetchById(String id) async {
    // Bounded: an unbounded await here left the iOS CallKit "Accept" path
    // (resolveMyIdentity → fetchById) hanging forever when networking was
    // still coming back up right after a cold launch from a killed app.
    final row = await _c
        .from('profiles')
        .select(RemoteProfile.columns)
        .eq('id', id)
        .maybeSingle()
        .timeout(const Duration(seconds: 10));
    if (row == null) return null;
    final p = RemoteProfile.fromMap(Map<String, dynamic>.from(row));
    ProfileCache.put(p);
    return p;
  }

  /// Persist the user's display name (the "prénom"). Trims to
  /// [profileNameMaxLength]; ignores a blank value (a profile must keep a
  /// name). Only `display_name` is written — the `@handle` is a stable,
  /// unique slug and is intentionally left untouched. Returns the saved
  /// value for optimistic updates, or null on failure / empty input.
  static Future<String?> updateMyName({
    required String userId,
    required String name,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return null;
    var trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length > profileNameMaxLength) {
      trimmed = trimmed.substring(0, profileNameMaxLength);
    }
    try {
      await _c
          .from('profiles')
          .update({
            'display_name': trimmed,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return trimmed;
    } catch (e) {
      debugPrint('ProfileApi.updateMyName failed: $e');
      return null;
    }
  }

  /// Persist the user's short tagline. Trims to [profileBioMaxLength] so a
  /// client without the right TextField max can't push an oversize string.
  /// Returns the saved value (the trimmed input) for optimistic updates.
  static Future<String?> updateMyBio({
    required String userId,
    required String bio,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return null;
    final trimmed = bio.length > profileBioMaxLength
        ? bio.substring(0, profileBioMaxLength)
        : bio;
    try {
      await _c
          .from('profiles')
          .update({
            'bio': trimmed,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return trimmed;
    } catch (e) {
      debugPrint('ProfileApi.updateMyBio failed: $e');
      return null;
    }
  }

  /// Persist the user's chosen profile emojis. Trims blanks and caps at
  /// [profileEmojisMax] so a client without the right limit can't push an
  /// oversize list. Returns the saved list (for optimistic updates), or null
  /// on failure.
  static Future<List<String>?> updateMyEmojis({
    required String userId,
    required List<String> emojis,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return null;
    final cleaned = emojis
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(profileEmojisMax)
        .toList(growable: false);
    try {
      await _c
          .from('profiles')
          .update({
            'emojis': cleaned,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return cleaned;
    } catch (e) {
      debugPrint('ProfileApi.updateMyEmojis failed: $e');
      return null;
    }
  }

  /// Persist the user's free-text country + city (profile editor). Trims both;
  /// stores empty strings when blank. Returns true on success.
  static Future<bool> updateMyLocation({
    required String userId,
    required String country,
    required String city,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return false;
    String cap(String s) => s.trim().length > 60 ? s.trim().substring(0, 60) : s.trim();
    try {
      await _c
          .from('profiles')
          .update({
            'country': cap(country),
            'city': cap(city),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return true;
    } catch (e) {
      debugPrint('ProfileApi.updateMyLocation failed: $e');
      return false;
    }
  }

  /// Persist the user's chosen "centres d'intérêt". Trims blanks, dedupes and
  /// caps at [profileInterestsMax] so a client without the right limit can't
  /// push an oversize list. Returns the saved list (for optimistic updates),
  /// or null on failure.
  static Future<List<String>?> updateMyInterests({
    required String userId,
    required List<String> interests,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return null;
    final seen = <String>{};
    final cleaned = <String>[];
    for (final raw in interests) {
      final v = raw.trim();
      if (v.isEmpty || !seen.add(v)) continue;
      cleaned.add(v);
      if (cleaned.length >= profileInterestsMax) break;
    }
    try {
      await _c
          .from('profiles')
          .update({
            'interests': cleaned,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return cleaned;
    } catch (e) {
      debugPrint('ProfileApi.updateMyInterests failed: $e');
      return null;
    }
  }

  /// Le pays que la personne rêve de visiter (libellé de `profiles.country`),
  /// migration 0101. Un échec est ignoré : l'inscription ne s'arrête jamais là.
  static Future<void> updateMyDreamCountry({
    required String userId,
    required String country,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return;
    try {
      await _c.from('profiles').update({
        'dream_country': country.trim(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', userId);
    } catch (e) {
      debugPrint('ProfileApi.updateMyDreamCountry failed: $e');
    }
  }

  /// Save the single "what defines you most" persona category (one of
  /// `kPersonaCategories`, persona_categories.dart) — picked once at
  /// onboarding, editable later from the profile. Returns the saved value on
  /// success, null on failure.
  static Future<String?> updateMyCategory({
    required String userId,
    required String category,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return null;
    final cleaned = category.trim();
    try {
      await _c
          .from('profiles')
          .update({
            'persona_category': cleaned,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return cleaned;
    } catch (e) {
      debugPrint('ProfileApi.updateMyCategory failed: $e');
      return null;
    }
  }

  /// Toggle the privacy bit that hides this user's online presence from
  /// other clients. Returns true on success so the caller can keep the
  /// optimistic UI in sync if the request failed.
  static Future<bool> updateHideOnlineStatus({
    required String userId,
    required bool hide,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return false;
    try {
      await _c
          .from('profiles')
          .update({
            'hide_online_status': hide,
            // Masque = on n'affiche plus de derniere presence du tout : meme
            // un client qui ne lirait pas le drapeau ne verrait personne.
            if (hide) 'last_seen': null,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return true;
    } catch (e) {
      debugPrint('ProfileApi.updateHideOnlineStatus failed: $e');
      return false;
    }
  }

  /// Persist one of the optional "personal info" facts shown in the Discover
  /// info panel. Pass only the field being edited; the others are left alone.
  /// An empty string / null CLEARS the column (the row stops rendering), which
  /// is why every parameter is nullable and explicitly checked.
  static Future<bool> updatePersonalInfo({
    required String userId,
    Object? age = unset,
    Object? heightCm = unset,
    Object? job = unset,
    Object? zodiac = unset,
    Object? lookingFor = unset,
    Object? personaCategory = unset,
    Object? nationality = unset,
    Object? originMother = unset,
    Object? originFather = unset,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return false;
    final patch = <String, dynamic>{};
    if (!identical(age, unset)) patch['age'] = age;
    if (!identical(heightCm, unset)) patch['height_cm'] = heightCm;
    if (!identical(job, unset)) patch['job'] = job;
    if (!identical(zodiac, unset)) patch['zodiac'] = zodiac;
    if (!identical(lookingFor, unset)) patch['looking_for'] = lookingFor;
    if (!identical(personaCategory, unset)) {
      patch['persona_category'] = personaCategory;
    }
    if (!identical(nationality, unset)) patch['nationality'] = nationality;
    if (!identical(originMother, unset)) patch['origin_mother'] = originMother;
    if (!identical(originFather, unset)) patch['origin_father'] = originFather;
    if (patch.isEmpty) return true;
    try {
      patch['updated_at'] = DateTime.now().toUtc().toIso8601String();
      await _c.from('profiles').update(patch).eq('id', userId);
      return true;
    } catch (e) {
      debugPrint('ProfileApi.updatePersonalInfo failed: $e');
      return false;
    }
  }

  /// Sentinel telling [updatePersonalInfo] "this field wasn't passed" — null
  /// means "clear it", so it can't double as the absent marker.
  static const Object unset = Object();

  /// Persist the "send me re-engagement emails" toggle. The backend reads
  /// `profiles.email_notifications` before sending any email, so this is the
  /// source of truth (mirrors the one-click unsubscribe link). Returns true on
  /// success so the caller can revert optimistic UI on failure.
  /// Mirror the device's call-mute for [peerId] to the account row so the
  /// BACKEND can honour it (iOS CallKit rings from the VoIP push, which only
  /// the server can suppress). Best-effort — the local mute already silences
  /// web / Android in-app, this just extends it to the push.
  static Future<void> setCallMuted({
    required String myId,
    required String peerId,
    required bool muted,
  }) async {
    if (!isSupabaseReady || myId.isEmpty || peerId.isEmpty) return;
    try {
      final row = await _c
          .from('profiles')
          .select('muted_call_peers')
          .eq('id', myId)
          .maybeSingle();
      final current = <String>{
        ...?(row?['muted_call_peers'] as List?)?.map((e) => e.toString()),
      };
      if (muted) {
        current.add(peerId);
      } else {
        current.remove(peerId);
      }
      await _c
          .from('profiles')
          .update({'muted_call_peers': current.toList()})
          .eq('id', myId);
    } catch (e) {
      debugPrint('ProfileApi.setCallMuted failed: $e');
    }
  }

  static Future<bool> updateEmailNotifications({
    required String userId,
    required bool enabled,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return false;
    try {
      await _c
          .from('profiles')
          .update({
            'email_notifications': enabled,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return true;
    } catch (e) {
      debugPrint('ProfileApi.updateEmailNotifications failed: $e');
      return false;
    }
  }

  /// Persist the "hide me from people who speak my language" toggle.
  /// We use `language` as a country proxy (no dedicated country
  /// column). Discover excludes matching profiles client-side too,
  /// but the server column is the source of truth so the rule stays
  /// honoured if RLS lets others query the row directly.
  static Future<bool> updateHideFromCountry({
    required String userId,
    required bool hide,
  }) async {
    if (!isSupabaseReady || userId.isEmpty) return false;
    try {
      await _c
          .from('profiles')
          .update({
            'hide_from_country': hide,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
      return true;
    } catch (e) {
      debugPrint('ProfileApi.updateHideFromCountry failed: $e');
      return false;
    }
  }

  /// Presence heartbeat — bump the caller's `last_seen` to now. Other
  /// clients read it to show an online indicator (gated by
  /// `hide_online_status`). Best-effort: a missing `last_seen` column
  /// (migration 0018 not applied yet) just no-ops via the catch.
  static Future<void> touchLastSeen(String userId) async {
    if (!isSupabaseReady || userId.isEmpty) return;
    // Statut masque : on ne publie JAMAIS de presence (pas seulement le
    // drapeau : la colonne reste vide, donc personne ne peut me voir en ligne).
    if (AppSettings.hideOnlineLocal.value) return;
    try {
      await _c
          .from('profiles')
          .update({'last_seen': DateTime.now().toUtc().toIso8601String()})
          .eq('id', userId);
    } catch (e) {
      // À l'écran, pas seulement dans la console : sur un téléphone en release
      // il n'y a pas de console, et c'est précisément là que ça échouait. Un
      // appareil qui n'écrit pas son `last_seen` reste invisible aux autres
      // sans qu'aucun écran ne le dise — il n'y a rien à voir, et c'est ça le
      // problème.
      DebugOverlay.log('presence: touch FAILED $e');
      debugPrint('ProfileApi.touchLastSeen failed: $e');
    }
  }

  /// Drop the user's Discover photo: clear the column on profiles, wipe
  /// every "like" row pointing at this user (the likes were earned on
  /// the photo that's now gone), AND remove both common file extensions
  /// from storage so a re-upload of the opposite extension doesn't leave
  /// the old one orphaned. Storage cleanup failures are swallowed —
  /// they're at worst a few KB of orphan files.
  static Future<void> deleteMyDiscoverPhoto(String userId) async {
    if (!isSupabaseReady || userId.isEmpty) return;
    try {
      // The single photo doubles as the avatar (PDP), so clearing it must
      // wipe both columns — otherwise the deleted photo would linger as the
      // user's avatar everywhere else in the app.
      await _c
          .from('profiles')
          .update({
            'discover_photo_url': '',
            'avatar_url': '',
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', userId);
    } catch (e) {
      debugPrint('ProfileApi.deleteMyDiscoverPhoto: DB update failed: $e');
      rethrow;
    }
    // Wipe likes received: they were given for a photo that no longer
    // exists. Counter on the profile resets to 0 immediately.
    try {
      await _c.from('likes').delete().eq('liked', userId);
    } catch (e) {
      debugPrint('ProfileApi.deleteMyDiscoverPhoto: likes cleanup failed: $e');
    }
    try {
      await _c.storage.from('avatars').remove([
        'discover/$userId.jpg',
        'discover/$userId.png',
      ]);
    } catch (e) {
      debugPrint(
        'ProfileApi.deleteMyDiscoverPhoto: storage cleanup failed: $e',
      );
    }
  }

  /// Random source used by [_scoreDiscoverCandidate] to jitter ties so
  /// the deck doesn't feel deterministic between refreshes.
  static final Random _feedRng = Random();

  /// Score a Discover candidate from the local user's point of view.
  /// Higher is "show me sooner". Components, all additive:
  ///
  /// • Same persona category ("what defines you most") — +30 flat, the
  ///   strongest single "who you are" signal.
  /// • Shared interests — up to 4 common tags at +15 each, since a common
  ///   tag is an instant conversation opener even across a language
  ///   barrier.
  /// • Same "looking for" intent — +25 flat when both sides picked the
  ///   same answer.
  /// • Activity recency (gated on the peer not hiding their online
  ///   status). A peer active in the last 5 min beats a week-old one —
  ///   capped at +30 (was +60): "online now" tracks local daytime hours,
  ///   so left unchecked it silently favours same-timezone (and so
  ///   same-region) peers over the cross-culture discovery the app is
  ///   for. Halved so it can no longer outweigh the cross-country bonus
  ///   below on its own.
  /// • Fetch-order bonus — the DB returns rows pre-sorted by
  ///   `updated_at desc`, so the position in that returned list is a
  ///   free proxy for "recently changed profile".
  /// • Cross-country bonus — a peer from a different country is the
  ///   clearest "somewhere else" signal there is, stronger than language
  ///   alone (e.g. Belgium vs. France share French but not a country).
  ///   Sized to beat the online bonus above by itself, so a foreign
  ///   profile who isn't online right now still outranks a domestic one
  ///   who is.
  /// • Cross-language bonus — Swayco is a translation app, so a peer
  ///   who speaks a different language is more interesting by default.
  ///   Stacks with the cross-country bonus (different country AND
  ///   language is the most "elsewhere" a match can be).
  /// • Popularity bonus — log-scaled count of received likes so
  ///   already-loved profiles drift to the top of the deck without one
  ///   mega-popular account locking the #1 slot forever.
  /// • Bio bonus — completed profiles look more inviting on a card.
  /// • Random jitter (0..80) : les cartes se rebattent à chaque ouverture.
  ///
  /// Pure function over the candidate + the local user's context —
  /// keeping the ranking client-side means we don't need a custom
  /// Supabase RPC for ordering.
  static double _scoreDiscoverCandidate(
    RemoteProfile p,
    int positionInFetch,
    String myLang,
    String myCountry,
    int receivedLikes,
    Set<String> myInterests,
    String myLookingFor,
    String myPersonaCategory,
  ) {
    double s = 0;

    // Same persona category ("what defines you most", e.g. both "Sportif")
    // — one flat bonus, the strongest single "who you are" signal, on par
    // with the same-intent bonus below.
    if (myPersonaCategory.isNotEmpty &&
        p.personaCategory.trim() == myPersonaCategory) {
      s += 30;
    }

    // Shared interests: a common tag is a ready-made conversation opener
    // even across a language barrier, so it outweighs the recency bonus.
    // Capped at 4 tags so a maxed-out profile doesn't dwarf everything else.
    if (myInterests.isNotEmpty && p.interests.isNotEmpty) {
      final shared = p.interests.toSet().intersection(myInterests).length;
      if (shared > 0) s += (shared > 4 ? 4 : shared) * 15;
    }

    // Same "looking for" intent (e.g. both want friendship, or both want a
    // relationship) — a soft ranking bonus, never a filter, so nobody is
    // ever hidden purely because their intent differs.
    if (myLookingFor.isNotEmpty &&
        normalizeLookingFor(p.lookingFor) == myLookingFor) {
      s += 25;
    }

    final ls = p.lastSeen;
    if (ls != null && !p.hideOnlineStatus) {
      final mins = DateTime.now().difference(ls).inMinutes;
      if (mins <= 5) {
        s += 30;
      } else if (mins <= 60) {
        s += 20;
      } else if (mins <= 60 * 24) {
        s += 12;
      } else if (mins <= 60 * 24 * 7) {
        s += 5;
      }
    }

    // (L'ancien bonus de « position dans le lot » est retiré : le lot sortait de
    // la base trié par date, donc il récompensait l'ordre d'inscription.)

    final theirCountry = p.country.trim().toLowerCase();
    if (myCountry.isNotEmpty &&
        theirCountry.isNotEmpty &&
        theirCountry != myCountry) {
      s += 35;
    }

    final theirLang = p.language.trim().toLowerCase();
    if (myLang.isNotEmpty && theirLang.isNotEmpty && theirLang != myLang) {
      s += 30;
    }

    // Popularity boost: log10(likes + 1) * 18 → caps around +36 for
    // 100+ likes, ~+18 for 10 likes, ~+5 for 1 like, 0 for none. The
    // log scale prevents one viral account from flattening the deck.
    if (receivedLikes > 0) {
      s += log(receivedLikes + 1) / ln10 * 18;
    }

    if (p.bio.trim().isNotEmpty) s += 8;

    // Du hasard assez fort pour mélanger des profils de même profil, au lieu de
    // les laisser dans l'ordre où ils sont arrivés.
    s += _feedRng.nextDouble() * 80;
    return s;
  }

  /// Ceux à qui j'ai déjà écrit : les remontrer dans Discover ne sert à rien,
  /// leur conversation est dans Messages. Qui m'a écrit sans que je réponde
  /// reste dans le fil. Une lecture ratée ne cache personne de plus.
  static Future<Set<String>> _discoverMessagedPeerIds(String myId) async {
    final out = <String>{};
    try {
      // Par pages de 1000 (le plafond de PostgREST), les plus récents d'abord.
      for (var page = 0; page < 5; page++) {
        final rows = await _c
            .from('messages')
            .select('recipient')
            .eq('sender', myId)
            .order('created_at', ascending: false)
            .range(page * 1000, page * 1000 + 999) as List;
        for (final row in rows) {
          final peer = (row as Map)['recipient']?.toString() ?? '';
          if (peer.isNotEmpty) out.add(peer);
        }
        if (rows.length < 1000) break;
      }
    } catch (e) {
      debugPrint('ProfileApi._discoverMessagedPeerIds failed: $e');
    }
    return out;
  }

  /// Peer ids Discover should hide even if the SQL RPC is still on an
  /// older migration: accepted matches only. Pending likes stay visible so
  /// Restart still has a deck after a full pass.
  static Future<Set<String>> _discoverSkipPeerIds(String myId) async {
    try {
      final rows = await _c
          .from('friendships')
          .select('requester, addressee, status')
          .or('requester.eq.$myId,addressee.eq.$myId');
      final out = <String>{};
      for (final row in rows) {
        final m = Map<String, dynamic>.from(row as Map);
        if (m['status']?.toString() != 'accepted') continue;
        final requester = m['requester']?.toString() ?? '';
        final addressee = m['addressee']?.toString() ?? '';
        final peer = requester == myId ? addressee : requester;
        if (peer.isNotEmpty) out.add(peer);
      }
      return out;
    } catch (e) {
      debugPrint('ProfileApi._discoverSkipPeerIds failed: $e');
      return const <String>{};
    }
  }

  /// People to surface on the Discover stack. Backed by the
  /// `discover_feed` SECURITY DEFINER RPC (migrations 0026 / 0050) which
  /// applies every privacy filter in SQL:
  ///   • caller excluded
  ///   • profiles without a discover photo excluded
  ///   • blocks (both directions) excluded
  ///   • accepted matches excluded (unmatch brings them back; pending
  ///     likes stay so Restart can replay the deck)
  ///   • peers with hide_from_country=true AND a matching language
  ///     excluded — opt-out can't be bypassed by a tampered client
  ///     because the rows never leave the database.
  /// [countries] filters to peers whose actual `profiles.country` is one of
  /// the given values (the globe picker) — independent of [languages], which
  /// exists separately for the language-based privacy heuristic above.
  ///
  /// The composite scoring lives client-side: it carries a random
  /// jitter between refreshes and only affects display order, so
  /// keeping it here doesn't weaken any privacy guarantee.
  /// Vrai quand le DERNIER chargement du flux a ÉCHOUÉ (réseau, serveur), par
  /// opposition à « il n'y a personne » : l'écran « Impossible de charger les
  /// profils » ne doit pas dire qu'il n'y a plus de monde.
  static bool lastDiscoverFeedFailed = false;

  /// Le fil demandé en avance par [prewarmDiscoverFeed], pour qui, et quand.
  static ({String myId, DateTime at, Future<List<RemoteProfile>> feed})?
      _prewarmedFeed;

  /// Au-delà, un fil demandé en avance n'est plus repris : il a été tiré pour
  /// une ouverture qui n'a pas eu lieu.
  static const Duration _kPrewarmMaxAge = Duration(seconds: 20);

  /// Demande le fil Discover (sans filtre) AVANT que son écran existe.
  ///
  /// Au démarrage, l'écran principal n'est monté qu'une fois le compte
  /// vérifié : le fil ne commençait donc à se charger qu'après, et c'est lui
  /// que l'écran de démarrage attend. Lancé ici, il se charge pendant la
  /// vérification. Le premier [fetchDiscoverFeed] sans filtre du même compte
  /// le reprend — une seule fois, et seulement s'il a rendu quelqu'un : un fil
  /// vide ou raté est simplement redemandé comme avant.
  static void prewarmDiscoverFeed(String myId) {
    if (!isSupabaseReady || myId.isEmpty) return;
    _prewarmedFeed = (
      myId: myId,
      at: DateTime.now(),
      feed: _fetchDiscoverFeed(myId: myId),
    );
  }

  static Future<List<RemoteProfile>> fetchDiscoverFeed({
    required String myId,
    int limit = kDiscoverDeckSize,
    List<String>? languages,
    List<String>? countries,
    // Le sexe choisi avec les pays (`m` / `f`), vide : mixte.
    String onlyGender = '',
    // Seulement les personnes EN LIGNE (bulle ⚡ de la rangée des pays).
    bool onlineOnly = false,
  }) async {
    final warm = _prewarmedFeed;
    _prewarmedFeed = null;
    final plain = limit == kDiscoverDeckSize &&
        (languages ?? const []).isEmpty &&
        (countries ?? const []).isEmpty &&
        onlyGender.isEmpty &&
        !onlineOnly;
    if (plain &&
        warm != null &&
        warm.myId == myId &&
        DateTime.now().difference(warm.at) < _kPrewarmMaxAge) {
      final feed = await warm.feed;
      if (feed.isNotEmpty) return feed;
    }
    return _fetchDiscoverFeed(
      myId: myId,
      limit: limit,
      languages: languages,
      countries: countries,
      onlyGender: onlyGender,
      onlineOnly: onlineOnly,
    );
  }

  /// Les photos de la bulle « En ligne » de la rangée des pays : quelques comptes
  /// IA en ligne en ce moment (`online_faces()`, migration 0121 — c'est elle qui
  /// décide QUI peut y figurer : seulement des IA), dans les [countries] choisis
  /// et du genre [gender] si on en donne un. Liste vide si personne, si la
  /// fonction n'existe pas encore ou si la lecture a échoué : la bulle disparaît.
  static Future<List<String>> fetchOnlineFaces({
    List<String>? countries,
    String gender = '',
    int limit = 5,
  }) async {
    if (!isSupabaseReady) return const [];
    try {
      final r = await _c.rpc('online_faces', params: {
        if (countries != null && countries.isNotEmpty) 'p_countries': countries,
        'p_limit': limit,
        if (gender.isNotEmpty) 'p_gender': gender,
      }).timeout(const Duration(seconds: 8));
      if (r is! List) return const [];
      return [
        for (final row in r)
          if (row is Map && (row['photo_url'] as String? ?? '').isNotEmpty)
            row['photo_url'] as String,
      ];
    } catch (e) {
      debugPrint('ProfileApi.fetchOnlineFaces failed: $e');
      return const [];
    }
  }

  static Future<List<RemoteProfile>> _fetchDiscoverFeed({
    required String myId,
    int limit = kDiscoverDeckSize,
    List<String>? languages,
    List<String>? countries,
    String onlyGender = '',
    bool onlineOnly = false,
  }) async {
    lastDiscoverFeedFailed = false;
    if (!isSupabaseReady || myId.isEmpty) return const [];
    try {
      final langs = (languages ?? const <String>[])
          .map((l) => l.trim().toLowerCase())
          .where((l) => l.isNotEmpty)
          .toSet()
          .toList();
      final countryList = (countries ?? const <String>[])
          .map((c) => c.trim().toLowerCase())
          .where((c) => c.isNotEmpty)
          .toSet()
          .toList();
      // Sans filtre : on demande un lot PLUS GRAND ([kDiscoverFetchSize]), dans
      // lequel [mixDiscoverDeck] compose les [limit] cartes.
      final unfiltered = countryList.isEmpty && langs.isEmpty && !onlineOnly;
      // Les amis à retirer du fil : demandés MAINTENANT, en même temps que le
      // fil, et plus après lui (un aller-retour de moins, bout à bout).
      final skipIdsF = _discoverSkipPeerIds(myId);
      final messagedF = _discoverMessagedPeerIds(myId);
      // Mon profil ne sert ici qu'à CLASSER (pays rêvé, pays, intérêts) : celui
      // déjà lu pendant cette session suffit, sans attendre le réseau. Il est
      // relu en arrière-plan pour la prochaine fois.
      RemoteProfile? meRow = ProfileCache.getFull(myId);
      if (meRow != null) {
        unawaited(fetchById(myId).then((_) {}, onError: (_) {}));
      } else {
        try {
          meRow = await fetchById(myId);
        } catch (_) {}
      }
      final fetchLimit =
          unfiltered ? max(limit * 2, kDiscoverFetchSize) : limit;
      // `.select(...)` sur une RPC est appliqué par PostgREST au résultat de la
      // fonction, côté serveur : seules ces colonnes quittent la base.
      // `discover_feed` retourne `setof public.profiles`, donc TOUTES les
      // colonnes, `email` comprise. La restreindre ici évite de promener les
      // adresses e-mail de 50 profils à chaque ouverture du fil.
      //
      // Ce n'est PAS la fermeture complète de la fuite : la fonction étant
      // SECURITY DEFINER, qui appelle la RPC sans `select` reçoit encore tout.
      // Le correctif de fond est côté base (voir migration 0103, section
      // « discover_feed »).
      // En ligne : la MÊME règle que la pastille ([isPeerOnline] : fenêtre de
      // [PresenceService.onlineWindow], statut non masqué), appliquée côté
      // serveur au résultat de la fonction, avec tous ses autres filtres
      // (blocages, amis, pays, langue…). La fonction classe déjà les gens en
      // ligne en premier : la coupe ne les perd pas.
      final onlineCutoff = DateTime.now()
          .toUtc()
          .subtract(PresenceService.onlineWindow)
          .toIso8601String();
      Future<dynamic> feedRows(int count, List<String> only) {
        var q = _c.rpc(
          'discover_feed',
          params: {
            'p_user_id': myId,
            'p_limit': count,
            if (langs.isNotEmpty) 'p_languages': langs,
            if (only.isNotEmpty) 'p_countries': only,
          },
        );
        if (onlineOnly) {
          q = q.gt('last_seen', onlineCutoff).eq('hide_online_status', false);
        }
        return q.select(RemoteProfile.columns);
      }
      // Le lot général est tiré au hasard : pour être sûr d'avoir des personnes
      // du pays rêvé et du sien, on les demande à part. Un échec ici ne bloque
      // pas le fil.
      final nearby = <String>{
        if (unfiltered)
          for (final c in [meRow?.dreamCountry, meRow?.country])
            if (c != null && c.trim().isNotEmpty) c.trim().toLowerCase(),
      };
      final extras = Future.wait([
        for (final c in nearby)
          feedRows(kDiscoverCountryPoolSize, [c])
              .then<List<dynamic>>((r) => r is List ? r : const [])
              .catchError((Object _) => const <dynamic>[]),
      ]);
      // Plusieurs pays : un lot par pays, sinon le plus peuplé prend toute la
      // place et il n'y a plus rien à alterner.
      final perCountry = countryList.length > 1 && countryList.length <= 8;
      final dynamic result = perCountry
          ? [
              for (final rows in await Future.wait([
                for (final c in countryList)
                  feedRows(max(50, fetchLimit ~/ countryList.length), [c]),
              ]))
                ...(rows as List),
            ]
          : await feedRows(fetchLimit, countryList);
      if (result is! List) {
        lastDiscoverFeedFailed = true;
        return const [];
      }

      // Client-side belt: hide matches / my pending likes even if the
      // DB hasn't applied migration 0050 yet. Queried inline (not via
      // FriendshipApi) to avoid a circular import with friendship_api.dart.
      final skipIds = {...await skipIdsF, ...await messagedF};

      final ids = <String>{};
      final candidates = [...result, for (final rows in await extras) ...rows]
          .map(
            (r) => RemoteProfile.fromMap(Map<String, dynamic>.from(r as Map)),
          )
          .where((p) =>
              p.id.isNotEmpty && !skipIds.contains(p.id) && ids.add(p.id))
          .toList(growable: false);
      if (candidates.isEmpty) return const [];

      // Look up my language, country, interests and intent for the
      // client-side scoring (cross-language bonus, cross-country bonus,
      // shared-interest bonus, same-intent bonus). The peer privacy filter
      // that depends on language already ran server-side in the RPC, so we
      // no longer need it for correctness here — just for ranking.
      String myLang = '';
      String myCountry = '';
      Set<String> myInterests = const {};
      String myLookingFor = '';
      String myPersonaCategory = '';
      try {
        final me = meRow;
        myLang = me?.language.trim().toLowerCase() ?? '';
        myCountry = me?.country.trim().toLowerCase() ?? '';
        myInterests = me?.interests.toSet() ?? const {};
        myLookingFor = normalizeLookingFor(me?.lookingFor ?? '');
        myPersonaCategory = me?.personaCategory.trim() ?? '';
      } catch (_) {}

      // Les likes de photos n'existent plus : pas de bonus de popularite.
      const Map<String, int> likeCounts = {};

      // Score each candidate up front so the random jitter in
      // [_scoreDiscoverCandidate] is computed once per row and the
      // sort comparator stays stable.
      final scored = <(RemoteProfile, double)>[
        for (var i = 0; i < candidates.length; i++)
          (
            candidates[i],
            _scoreDiscoverCandidate(
              candidates[i],
              i,
              myLang,
              myCountry,
              likeCounts[candidates[i].id] ?? 0,
              myInterests,
              myLookingFor,
              myPersonaCategory,
            ),
          ),
      ];
      var recentTops = const <String>[];
      try {
        recentTops = await UserPrefs.loadDiscoverRecentTops();
      } catch (_) {}
      // Des pays choisis : leur propre ordre ([mixCountryDeck]), tout le lot.
      final deck = countryList.isNotEmpty
          ? mixCountryDeck(
              scored,
              myGender: meRow?.gender ?? '',
              onlyGender: onlyGender,
              recentTops: recentTops,
            )
          : mixDiscoverDeck(
              scored,
              recentTops: recentTops.toSet(),
              limit: unfiltered ? limit : scored.length,
              myGender: meRow?.gender ?? '',
              myCountry: meRow?.country ?? '',
              dreamCountry: meRow?.dreamCountry ?? '',
            );
      if ((unfiltered || countryList.isNotEmpty) && deck.isNotEmpty) {
        unawaited(UserPrefs.addDiscoverRecentTop(deck.first.id));
      }
      // Le fil lit chaque profil en entier : ouvrir l'un d'eux depuis une carte
      // n'a plus à attendre le réseau pour afficher sa page. Seulement les
      // cartes du paquet (pas tout le lot tiré), pour ne pas chasser du cache
      // les personnes à qui j'écris.
      ProfileCache.putAll(deck);
      return deck;
    } catch (e) {
      debugPrint('ProfileApi.fetchDiscoverFeed failed: $e');
      lastDiscoverFeedFailed = true;
      return const [];
    }
  }

  /// Quelques profils à montrer derrière l'inscription : le compte n'a pas
  /// encore de ligne `profiles`, que `discover_feed` exige. Sa langue n'est pas
  /// encore connue : toute personne masquée à certaines langues est écartée.
  static Future<List<RemoteProfile>> fetchBackdropProfiles({
    required String myId,
    int limit = 6,
  }) async {
    if (!isSupabaseReady) return const [];
    final rows = await _c
        .from('profiles')
        .select(RemoteProfile.columns)
        .neq('id', myId)
        .neq('discover_photo_url', '')
        .eq('is_ai', false)
        .not('hide_from_country', 'is', true)
        .order('last_seen', ascending: false, nullsFirst: false)
        .limit(limit);
    return (rows as List)
        .map((r) => RemoteProfile.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList(growable: false);
  }

  /// Permanently remove the caller's profile row and any friendships they
  /// participate in. The Supabase auth.users record is **not** deleted —
  /// that requires a server-side admin call. Calling code should sign the
  /// user out right after; the next sign-in will route them through
  /// onboarding because their profile row is gone.
  static Future<void> deleteMyProfile(String userId) async {
    if (!isSupabaseReady || userId.isEmpty) return;
    try {
      await _c
          .from('friendships')
          .delete()
          .or('requester.eq.$userId,addressee.eq.$userId');
    } catch (e) {
      debugPrint('ProfileApi.deleteMyProfile: friendships cleanup failed: $e');
    }
    await _c.from('profiles').delete().eq('id', userId);
  }
}


/// Taille du paquet Discover, la même pour tous : aucune limite par jour.
const int kDiscoverDeckSize = 400;

/// Taille MINIMALE du lot demandé à la base pour un Discover SANS filtre ; on
/// demande en fait le double du paquet voulu (400 cartes → 800), pour que le
/// mélange ait le choix.
const int kDiscoverFetchSize = 100;

/// Lot demandé en plus pour le pays rêvé, et pour son propre pays.
const int kDiscoverCountryPoolSize = 60;
