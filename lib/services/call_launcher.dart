import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../screens/call_screen.dart';
import '../swayco/realtime_translation_port.dart';
import '../widgets/night_call_dialog.dart';
import '../widgets/profile_avatar.dart' show profileFlagIso;
import '../widgets/spoken_language_gate.dart';
import 'analytics.dart';
import 'peer_local_time.dart';
import 'call_alert.dart';
import 'call_audio.dart';
import 'call_text_log.dart';
import 'app_strings.dart';
import 'device_id.dart';
import 'last_interaction.dart';
import 'chat_api.dart';
import 'friendship_api.dart';
import 'incoming_call_api.dart';
import 'profile_api.dart';
import 'supabase_service.dart';
import 'token_api.dart';
import 'user_prefs.dart';
import 'friendly_error.dart';

/// Single entry point that any screen can call to dial a friend. Wraps the
/// "derive deterministic room id from both device ids + mint LiveKit token
/// + push CallScreen" sequence so we don't duplicate it across the Chat
/// list, chat thread header, etc.
abstract final class CallLauncher {
  static String _newIdentity() {
    final r = Random();
    return 'u${DateTime.now().millisecondsSinceEpoch}${r.nextInt(999999)}';
  }

  /// The caller's identity for an outgoing call or guest invite: display
  /// name + spoken language, both needed for the translation route. Read
  /// local prefs first (instant, works offline) then fill any gap from the
  /// canonical Supabase profile row — the boot-time hydration in main.dart
  /// usually beats us to it, but this guarantees no call-site ever refuses
  /// an action just because local prefs were empty (fresh build install,
  /// hydration still in flight, or a prior network blip). Empty fields mean
  /// the profile is genuinely incomplete everywhere.
  ///
  /// Single source of truth — every screen that needs the caller's name +
  /// language MUST go through here instead of reading [UserPrefs.loadProfile]
  /// directly, so the local→remote fallback never has to be re-implemented
  /// (and drift) per call-site.
  static Future<MyCallIdentity> resolveMyIdentity() async {
    final local = await UserPrefs.loadProfile();
    var name = local?.firstName.trim() ?? '';
    var sourceLang = local?.sourceLang.trim() ?? '';
    if ((name.isEmpty || sourceLang.isEmpty) && isSupabaseReady) {
      final myId = await DeviceId.getOrCreate();
      final remote = await ProfileApi.fetchById(myId);
      if (remote != null) {
        if (name.isEmpty) name = remote.displayName.trim();
        if (sourceLang.isEmpty) sourceLang = remote.language.trim();
      }
    }
    return MyCallIdentity(name: name, sourceLang: sourceLang);
  }

  /// Deterministic LiveKit room name derived from both device ids. Sorted
  /// pair → both peers compute the same room. Trimmed to fit the backend's
  /// 3-64 char regex.
  static String roomNameFor(String idA, String idB) {
    final a = idA.replaceAll('-', '');
    final b = idB.replaceAll('-', '');
    final aShort = a.substring(0, a.length.clamp(0, 12));
    final bShort = b.substring(0, b.length.clamp(0, 12));
    final pair = [aShort, bShort]..sort();
    return 'call-${pair[0]}-${pair[1]}';
  }

  /// Returns true if the call was launched, false otherwise (missing profile,
  /// network error, etc.). Shows a snackbar on failure when [context] is
  /// still mounted.
  /// Lock so a double-tap on a call button (or two call entry points firing
  /// at once) can't start two calls / create two ring rows. Held until the
  /// call screen pops, then reset in the finally below.
  static bool _starting = false;

  /// The peer I am calling right now (from the moment the ring goes out until
  /// my call screen closes), else null.
  ///
  /// Two people who call each other at the same instant both land in the SAME
  /// LiveKit room ([roomNameFor] is symmetric) — but each also receives the
  /// other's ring. Answering it opened a second call screen and a second Room
  /// on the same phone (seen 2026-12-03: doubled call_started, a crash in the
  /// LiveKit connect path). root_shell swallows a ring from this peer instead:
  /// the call we are already in IS the call with them.
  static String? outgoingPeer;

  static Future<bool> startCall(
    BuildContext context, {
    required String peerDeviceId,
    required RealtimeTranslationPort translation,
    bool startWithCamera = true,
    // « Envoyer un message » au pop-up de nuit : mène à l'écriture.
    VoidCallback? onWriteInstead,
  }) async {
    // AVANT le moindre `await`, sans quoi ça ne sert à rien : le navigateur
    // n'ouvre ses sorties audio que depuis un geste de l'utilisateur, et le
    // geste est fini dès la première suspension.
    //
    // Seul CELUI QUI DÉCROCHE armait — l'écran d'appel entrant, et l'écran
    // Join. Celui qui APPELAIT depuis une conversation, jamais : sur le web,
    // son `speechSynthesis` restait verrouillé pour tout l'appel. `speak()` ne
    // jouait alors rien ET n'émettait aucun événement, donc chaque traduction
    // mourait sur le garde-fou. D'où deux téléphones, le même code, et un seul
    // qui parle.
    //
    // Posé ici et pas dans chaque bouton : c'est le passage obligé de tout
    // appel sortant, et un point d'entrée de plus ne pourra pas l'oublier. Sans
    // effet sur le natif, où les deux fonctions sont vides.
    armCallAudio();
    armSpeechSynthesis();
    if (_starting) return false;
    _starting = true;
    try {
      final myId = await DeviceId.getOrCreate();
      // Appeler quelqu'un, c'est lui parler : sa ligne doit remonter en tête
      // de la liste Messages, même si aucun message n'est échangé.
      unawaited(LastInteraction.touch(peerDeviceId));

      // Sécurité : on n'appelle que quelqu'un qui est mon ami (demande
      // acceptée) ou qui m'a déjà écrit au moins une fois. L'amitié compte
      // depuis le 2026-12-18 : « j'ai accepté sa demande et je ne pouvais pas
      // l'appeler ».
      final ids = [myId, peerDeviceId]..sort();
      // Le profil de la personne (pour l'heure qu'il est chez elle) part EN
      // MÊME TEMPS que la vérification ci-dessous, au lieu d'attendre sa
      // réponse : un aller-retour de moins entre le bouton et la sonnerie. Il
      // n'est lu que si l'appel est permis ; une lecture ratée vaut « heure
      // inconnue », comme avant.
      final peerF = ProfileApi.fetchById(peerDeviceId)
          .then<RemoteProfile?>((p) => p, onError: (_) => null);
      final checks = await Future.wait([
        ChatApi.hasMessage('dm-${ids[0]}-${ids[1]}', from: peerDeviceId),
        FriendshipApi.areFriends(myId, peerDeviceId),
      ]);
      if (!checks.contains(true)) {
        if (!context.mounted) return false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppStrings.t(checks.contains(null)
                ? 'login_err_network'
                : 'call_needs_reply')),
          ),
        );
        return false;
      }

      // Il fait nuit chez la personne appelée (22 h – 8 h) : on le dit avant
      // de la réveiller. Heure inconnue ou lecture ratée : l'appel part.
      final peer = await peerF;
      final clock = peer == null
          ? null
          : resolvePeerLocalTime(city: peer.city, country: peer.country);
      if (peer != null && clock != null && isNightHour(clock.local.hour)) {
        if (!context.mounted) return false;
        final choice = await showNightCallDialog(
          context,
          name: peer.displayName,
          place: peer.city.trim().isNotEmpty
              ? peer.city.trim()
              : peer.country.trim(),
          hhmm: clock.hhmm,
          countryIso: profileFlagIso(
              country: peer.country, language: peer.language),
        );
        Analytics.track('night_call_prompt', props: {'choice': choice.name});
        if (choice == NightCallChoice.message) onWriteInstead?.call();
        if (choice != NightCallChoice.call) return false;
      }

      final me = await resolveMyIdentity();
      final myName = me.name;
      if (!context.mounted) return false;
      // Which language will actually be spoken: « Quelle langue vas-tu
      // parler ? » (présélection = la langue du compte), sauf « Ne plus me
      // demander » ; aucune langue du tout = le warning orange d'abord. Rien ne
      // part (ni jeton, ni sonnerie) tant qu'elle n'est pas choisie. Resolved
      // BEFORE the token is minted on purpose: the token carries it into the
      // LiveKit metadata, which is what tells the peer's app what to translate
      // FROM.
      final spokenLang =
          await chooseCallLanguage(context, account: me.sourceLang);
      if (spokenLang == null || !context.mounted) return false;
      // Une seule fois, avant que ça sonne : le texte des phrases est gardé.
      await CallTextLog.showNoticeIfNeeded(context);
      if (!context.mounted) return false;

      final room = roomNameFor(myId, peerDeviceId);
      outgoingPeer = peerDeviceId;
      final token = await fetchLiveKitToken(
        roomName: room,
        identity: _newIdentity(),
        displayName: myName,
        sourceLang: spokenLang,
      );
      // Fire a "ring" row so the callee's open tab gets a realtime push
      // to show the incoming-call modal. If this fails (RLS, FK, …) the
      // peer would be silently not-notified — surface a snackbar so the
      // caller knows their call isn't being announced.
      final ring = await IncomingCallApi.ring(
        callerId: myId,
        calleeId: peerDeviceId,
        roomName: token.roomName,
      );
      if (!context.mounted) return false;
      if (ring.error != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppStrings.t('login_err_generic')),
            duration: const Duration(seconds: 6),
          ),
        );
      }
      final ringId = ring.id;
      // Web-only outgoing dial tone — stops when CallScreen sees the
      // first remote join (callee picked up) or when CallScreen pops.
      CallAlert.startDialing();
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CallScreen(
            wsUrl: token.url,
            jwt: token.token,
            roomName: token.roomName,
            displayName: myName,
            mySourceLang: spokenLang,
            translation: translation,
            isCaller: true,
            startWithCamera: startWithCamera,
            // Lets the waiting screen close itself the moment the callee
            // declines, instead of ringing into an empty room.
            outgoingCallId: ringId,
            // For the "call ended" summary card (peer PDP + flag).
            peerId: peerDeviceId,
          ),
        ),
      );
      // Defensive: in case CallScreen never saw a remote (declined /
      // unanswered), make sure the dial tone is silenced.
      CallAlert.stop();
      // Hangup / leave call → record the call's duration in-place so the
      // row survives as history (used to be a DELETE).
      if (ringId != null) {
        await IncomingCallApi.endCall(callId: ringId);
      }
      return true;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        );
      }
      return false;
    } finally {
      _starting = false;
      outgoingPeer = null;
    }
  }
}

/// The caller's resolved name + spoken language for an outgoing call or
/// guest invite. Produced by [CallLauncher.resolveMyIdentity]. Empty fields
/// mean the profile is incomplete on both local prefs and Supabase.
class MyCallIdentity {
  const MyCallIdentity({required this.name, required this.sourceLang});

  final String name;
  final String sourceLang;

  /// True once both fields are present — the minimum to route translation.
  bool get isComplete => name.isNotEmpty && sourceLang.isNotEmpty;
}
