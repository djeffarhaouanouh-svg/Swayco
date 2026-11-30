import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
// La configuration de session audio de livekit_client 2.14 est publiée comme
// `@experimental` : l'API peut bouger d'une version à l'autre. On l'assume en
// connaissance de cause, parce qu'il n'existe aucune autre façon d'imposer
// `mixWithOthers` sur iOS — sans lui la voix de traduction est muette pendant
// un appel. Ce `ignore_for_file` est donc volontairement étroit : ce fichier
// est le seul du projet à toucher cette API, et c'est ici qu'il faudra
// repasser si une future version la renomme.
//
// (Les deux `implementation_imports` d'avant — native_audio.dart et
// audio_management.dart — ont disparu avec le callback global
// `onConfigureNativeAudio` qu'ils servaient : tout est désormais exporté par
// le barrel public.)
// ignore_for_file: experimental_member_use
import 'package:livekit_client/livekit_client.dart';

import '../swayco/realtime_translation_port.dart';
import 'debug_overlay.dart';
import 'livekit_web_audio.dart';
import 'user_prefs.dart';

/// Possible audio output destinations as seen from the call screen.
/// On mobile, headset / Bluetooth are auto-routed by the OS — we only
/// surface them here for the visual indicator.
enum AudioRoute { speaker, earpiece, wiredHeadset, bluetooth }

/// Owns the per-call audio settings: translated-audio volume, ducking of
/// the original remote audio while the translation is hot, speakerphone
/// route, and a periodic mic VU sample. Persists user-controllable bits
/// to [UserPrefs] so they carry across calls.
class AudioController extends ChangeNotifier {
  AudioController({
    required RealtimeTranslationPort translation,
  }) : _translation = translation;

  final RealtimeTranslationPort _translation;
  Room? _room;

  /// Volume de la voix d'origine tant que personne n'a bougé le curseur : aux
  /// trois quarts, pour qu'elle reste présente sans couvrir la traduction.
  static const double kStartOriginalVolume = 0.9;

  /// Et la traduction à moitié : elle passe par-dessus la voix, donc elle n'a
  /// pas besoin d'être aussi forte pour s'entendre. Réglable en appel, et le
  /// réglage tient d'un appel à l'autre.
  static const double kStartTranslatedVolume = 0.9;

  // Un appel démarre sur le HAUT-PARLEUR (voir [bind]).
  AudioPrefs _prefs = const AudioPrefs(
    translatedVolume: kStartTranslatedVolume,
    originalVolume: kStartOriginalVolume,
    duckingEnabled: true,
    speakerOn: true,
  );

  AudioRoute _route = AudioRoute.speaker;
  double _micLevel = 0;
  bool _isDucking = false;
  Timer? _duckRelease;
  Timer? _micTimer;
  StreamSubscription<List<MediaDevice>>? _deviceSub;
  EventsListener<RoomEvent>? _roomListener;
  Timer? _reapplyTimer;
  bool _bound = false;

  /// Translated-audio volume in [0, 1]. User-controllable.
  double get translatedVolume => _prefs.translatedVolume;

  /// Original (LiveKit) remote-audio volume in [0, 1]. User-controllable.
  /// When ducking is engaged this baseline is multiplied by [_duckedLevel].
  double get originalVolume => _prefs.originalVolume;

  /// Whether the original (LiveKit) remote audio is auto-lowered while
  /// the translated audio is actually playing back.
  bool get duckingEnabled => _prefs.duckingEnabled;

  /// Whether the loudspeaker is routed (vs. earpiece). Ignored on
  /// desktop / web — only meaningful on iOS / Android.
  bool get speakerOn => _prefs.speakerOn;

  /// Current effective output route. On mobile, the OS auto-switches to
  /// wired headset / Bluetooth when one is connected — we surface that
  /// for UI but don't try to override it.
  AudioRoute get route => _route;

  /// Local microphone level in [0, 1], sampled periodically. Useful as
  /// a tiny VU-meter so the user can confirm they are captured.
  double get micLevel => _micLevel;

  /// Whether ducking is currently dampening the original audio.
  bool get isDucking => _isDucking;

  /// Wire up to a connected room. Loads persisted prefs, applies them
  /// to LiveKit + translation port, and starts the listeners that
  /// drive ducking + VU-meter + route detection.
  /// [video] : un appel visio démarre sur le haut-parleur, un appel normal sur
  /// l'écouteur.
  Future<void> bind(Room room, {bool video = false}) async {
    _room = room;
    // ⚠️ iOS : NE PLUS TOUCHER À LA SESSION AUDIO NATIVE. Historique complet,
    // à lire avant de retenter quoi que ce soit ici :
    //
    //   1. livekit_client 2.7.0 forçait `mixWithOthers` sur iOS via le
    //      callback global `onConfigureNativeAudio`, pour que la voix de
    //      traduction ne soit pas coupée par la session audio de LiveKit.
    //   2. La 2.14 a supprimé ce callback. Le remplacement documenté,
    //      `AudioManager.setAudioSessionOptions`, fait basculer LiveKit en
    //      mode MANUEL — la doc du SDK le dit noir sur blanc : « LiveKit
    //      stops managing the session from room, connect, and engine
    //      lifecycle, and the app owns it from here. » Posé dans `bind()`
    //      avec une config `playAndRecord` + `mixWithOthers`, testé le
    //      2026-11-29 : RÉGRESSION BIEN PLUS GRAVE que celle qu'on voulait
    //      corriger — plus personne ne s'entendait dans AUCUN sens (ni la
    //      voix brute, ni la traduction), alors que la réception seule
    //      fonctionnait. Cause probable : passer en mode manuel retire à
    //      LiveKit l'activation automatique de la session au bon moment
    //      (connexion, démarrage du moteur), et rien ici ne la refait à sa
    //      place.
    //   3. Revert : plus aucun appel à `setAudioSessionOptions` sur iOS.
    //      LiveKit reste en mode AUTOMATIQUE, son comportement d'origine de
    //      la 2.14 (`ResolvedAudioSessionPolicy.appleConfiguration`, sans
    //      `mixWithOthers` — elle ignore toute config qu'on lui donne tant
    //      qu'on reste en automatique). Conséquence ACCEPTÉE : la voix de
    //      traduction peut redevenir muette sur iPhone, comme avant que la
    //      correction 2.7.0 n'existe. C'est un mal connu et ancien, pas une
    //      régression nouvelle — préférable à des appels qui ne marchent
    //      plus du tout.
    //
    // Pour y revenir un jour : il faudra reproduire ce que l'automatique
    // fait tout seul (activer/désactiver la session au bon moment du cycle
    // de vie de la salle), pas seulement poser la config une fois dans
    // `bind()`. À faire sur un vrai appareil, jamais à l'aveugle (voir
    // CLAUDE.md, « Call audio: don't tinker »).
    //
    // ── Android : ne pas accaparer le focus audio ────────────────────────
    //
    // RÉGRESSION RÉELLE constatée le 2026-11-29 : la 2.14 prend
    // automatiquement le focus audio Android en continu pendant l'appel
    // (`AndroidAudioSessionConfiguration.communication` par défaut porte
    // `manageAudioFocus: true`, `focusMode: gain` — lu dans
    // audio_session.dart du SDK). Fonctionnalité NOUVELLE de la 2.14
    // (changelog : « Automatically configure audio mode for Android ») ;
    // 2.7.0 ne gérait pas le focus audio Android tout seul. Conséquence : le
    // message de traduction arrivait bien (le canal de données n'est pas
    // concerné par le focus audio), mais AUCUN son n'en sortait — le moteur
    // de synthèse vocale Android (flutter_tts, sur son propre flux) ne
    // pouvait plus jamais obtenir le focus pour parler.
    //
    // Contrairement à iOS ci-dessus, poser cette config pour Android N'A PAS
    // montré la même casse lors du test qui a révélé le problème ci-dessus
    // (seul le texte sans audio manquait, pas l'appel entier) — gardé pour
    // cette seule plateforme, pas pour iOS.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // Cette API @experimental peut échouer silencieusement sur certains
      // appareils/versions ; sans ce log, un échec ici est indiscernable
      // d'un TTS qui ne sort tout simplement pas pour une autre raison.
      try {
        await AudioManager.instance.setAudioSessionOptions(
          AudioSessionOptions.communication(
            android: AndroidAudioSessionConfiguration.communication.copyWith(
              manageAudioFocus: const ValueOrAbsent.value(false),
            ),
          ),
        );
        DebugOverlay.log('audio: manageAudioFocus=false posé (Android)');
      } catch (e) {
        DebugOverlay.log('audio: setAudioSessionOptions a échoué: $e');
      }
    }
    _prefs = await UserPrefs.loadAudio();
    // Chaque appel démarre pareil : TOUS les volumes au maximum, quoi qu'on ait
    // réglé à l'appel d'avant (décision produit : on entend tout de suite, sans
    // chercher les curseurs). La route démarre sur le HAUT-PARLEUR, toujours
    // (décision produit : on pose le téléphone et on parle). Un temps, elle
    // démarrait sur l'écouteur parce que la voix de la traduction ne jouait plus
    // sur iPhone en haut-parleur ; c'est réglé depuis par la relance de la voix
    // au démarrage et à chaque changement de route (`_reprimeDeviceTts` dans
    // l'écran d'appel). On peut passer à l'écouteur d'un tap pendant l'appel ;
    // ça ne tient que pour celui-là. Un casque ou un Bluetooth branché garde la
    // main sur la route (voir [_applySpeaker]).
    _prefs = _prefs.copyWith(
      translatedVolume: kStartTranslatedVolume,
      originalVolume: kStartOriginalVolume,
      speakerOn: true,
    );

    await _applySpeaker(_prefs.speakerOn);
    await _applyTranslatedVolume(_prefs.translatedVolume);
    await _applyOriginalVolume(_prefs.originalVolume);
    _refreshRouteFromDevices();

    // The apply above lands in the void when the call has only just connected:
    // on web LiveKit has not created the remote <audio> element yet, so setting
    // its volume/mute reaches nothing, and the element is later born at full
    // volume — the "I muted the original but it still plays at the start of the
    // call" bug. Re-apply whenever a remote audio track attaches, plus once more
    // a beat later because the DOM element is created just after the event.
    _roomListener = room.createListener()
      ..on<TrackSubscribedEvent>((e) {
        if (e.track is! RemoteAudioTrack) return;
        _reapplyOriginalVolume();
        _reapplyTimer?.cancel();
        _reapplyTimer =
            Timer(const Duration(milliseconds: 500), _reapplyOriginalVolume);
      });

    _deviceSub = Hardware.instance.onDeviceChange.stream.listen((_) {
      // Re-apply the speaker pref through `_applySpeaker` so that a
      // headset plugged in mid-call instantly takes over from the
      // loudspeaker (and unplugging falls back to the user's pref).
      unawaited(_applySpeaker(_prefs.speakerOn));
      _refreshRouteFromDevices();
    });
    _micTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      _sampleMicLevel();
    });
    _bound = true;
    notifyListeners();
  }

  /// Detach without persisting (prefs are saved on each setter).
  @override
  void dispose() {
    _bound = false;
    _duckRelease?.cancel();
    _reapplyTimer?.cancel();
    unawaited(_roomListener?.dispose());
    _roomListener = null;
    _micTimer?.cancel();
    unawaited(_deviceSub?.cancel());
    _deviceSub = null;
    _room = null;
    super.dispose();
  }

  Future<void> setTranslatedVolume(double v) async {
    final clamped = v.clamp(0.0, 1.0);
    if ((clamped - _prefs.translatedVolume).abs() < 1e-3) return;
    _prefs = _prefs.copyWith(translatedVolume: clamped);
    await _applyTranslatedVolume(clamped);
    notifyListeners();
    unawaited(UserPrefs.saveAudio(_prefs));
  }

  Future<void> setOriginalVolume(double v) async {
    final clamped = v.clamp(0.0, 1.0);
    if ((clamped - _prefs.originalVolume).abs() < 1e-3) return;
    _prefs = _prefs.copyWith(originalVolume: clamped);
    // If ducking is currently engaged, the active level depends on it.
    final live = _isDucking ? clamped * _duckedLevel : clamped;
    await _applyOriginalVolume(live);
    notifyListeners();
    unawaited(UserPrefs.saveAudio(_prefs));
  }

  Future<void> setDuckingEnabled(bool enabled) async {
    if (enabled == _prefs.duckingEnabled) return;
    _prefs = _prefs.copyWith(duckingEnabled: enabled);
    if (!enabled && _isDucking) {
      _isDucking = false;
      _duckRelease?.cancel();
      await _applyOriginalVolume(_prefs.originalVolume);
    }
    notifyListeners();
    unawaited(UserPrefs.saveAudio(_prefs));
  }

  Future<void> setSpeakerOn(bool on) async {
    if (on == _prefs.speakerOn) return;
    _prefs = _prefs.copyWith(speakerOn: on);
    await _applySpeaker(on);
    _refreshRouteFromDevices();
    notifyListeners();
    unawaited(UserPrefs.saveAudio(_prefs));
  }

  /// Called by the call screen whenever the translated audio starts or
  /// stops playing. Dampens the original remote audio for that window,
  /// with a small release delay so the short gaps between translated
  /// sentences don't make the volume flap.
  void onTranslationSpeaking(bool speaking) {
    if (!_bound) return;
    if (!_prefs.duckingEnabled) return;
    if (speaking) {
      _duckRelease?.cancel();
      if (!_isDucking) {
        _isDucking = true;
        unawaited(_applyOriginalVolume(_prefs.originalVolume * _duckedLevel));
        notifyListeners();
      }
    } else {
      _duckRelease?.cancel();
      _duckRelease = Timer(_duckReleaseDelay, () {
        if (!_bound) return;
        _isDucking = false;
        unawaited(_applyOriginalVolume(_prefs.originalVolume));
        notifyListeners();
      });
    }
  }

  /// Re-push the current original-volume / duck state onto the remote track(s).
  /// Called when a track attaches after [bind]'s initial apply — see there.
  void _reapplyOriginalVolume() {
    if (!_bound) return;
    final live = _isDucking
        ? _prefs.originalVolume * _duckedLevel
        : _prefs.originalVolume;
    unawaited(_applyOriginalVolume(live));
  }

  // While the translation is speaking, the original remote voice drops to this
  // much of its level, and is restored [_duckReleaseDelay] after.
  //
  // Back to 5% — "never to zero, the real voice is the point of the product".
  // It was zero for a while, on the argument that a trace of the original
  // bleeding under the translation is cognitive load and reads as an artefact
  // rather than as presence. What that argument missed is how long the mute
  // now lasts: since translations stopped cutting each other off, a burst of
  // three plays end to end and zero holds the real voice under water for the
  // whole run. It stops sounding like a choice and starts sounding like the
  // call dropped. 25% was tried before 5% and was genuinely two voices at once.
  //
  // Same on web and native: livekit_client shares one flutter_webrtc engine, so
  // both remote tracks play through one audio session and the duck is driven by
  // Helper.setVolume on the original track.
  static const double _duckedLevel = 0.05;
  // How long the duck holds after the translation stops, so the gaps between
  // two translated sentences don't make the volume flap. 1400 ms kept the real
  // voice under water well after the translation was over.
  static const Duration _duckReleaseDelay = Duration(milliseconds: 700);

  Future<void> _applyTranslatedVolume(double v) async {
    try {
      await _translation.setTranslatedAudioVolume(v);
    } catch (e) {
      debugPrint('AudioController: setTranslatedAudioVolume failed: $e');
    }
  }

  Future<void> _applyOriginalVolume(double v) async {
    // On web, LiveKit plays remote audio through its own hidden <audio>
    // elements, which rtc.Helper.setVolume cannot reach (it only sets a
    // bogus track constraint). Drive those DOM elements directly instead —
    // otherwise the original voice never ducks and bleeds through the
    // translation.
    if (kIsWeb) {
      applyLiveKitRemoteVolumeWeb(v);
      return;
    }
    final room = _room;
    if (room == null) return;
    for (final p in room.remoteParticipants.values) {
      for (final pub in p.audioTrackPublications) {
        final t = pub.track;
        if (t is! RemoteAudioTrack) continue;
        try {
          await rtc.Helper.setVolume(v, t.mediaStreamTrack);
        } catch (e) {
          debugPrint('AudioController: setVolume on remote audio failed: $e');
        }
      }
    }
  }

  /// Apply the wanted speakerphone state, but **never** override the
  /// OS when a wired headset or Bluetooth headset is currently plugged
  /// in — users plug in headphones to use them, period. YouTube /
  /// FaceTime / WhatsApp all behave this way; calling
  /// setSpeakerphoneOn(true) here would silently route the audio out
  /// the loudspeaker even with AirPods in.
  Future<void> _applySpeaker(bool wantedSpeaker) async {
    try {
      final hasHeadset = await _hasHeadsetConnected();
      // If a headset is connected, force speaker off so the OS routes
      // to the headset. Otherwise honour the user's preference.
      final effective = hasHeadset ? false : wantedSpeaker;
      await Hardware.instance.setSpeakerphoneOn(effective);
    } catch (e) {
      debugPrint('AudioController: setSpeakerphoneOn failed: $e');
    }
  }

  Future<bool> _hasHeadsetConnected() async {
    try {
      final outs = await Hardware.instance.audioOutputs();
      for (final d in outs) {
        final l = d.label.toLowerCase();
        if (l.contains('bluetooth') ||
            l.contains('bt ') ||
            l.contains('airpods') ||
            l.contains('a2dp') ||
            l.contains('hands-free') ||
            l.contains('headset') ||
            l.contains('headphone') ||
            l.contains('earphone') ||
            l.contains('wired')) {
          return true;
        }
      }
    } catch (_) {
      // audioOutputs() not supported (older Android, web). Fall back
      // to "no headset known" so the user's pref still applies.
    }
    return false;
  }

  /// Best-effort: scan the output device list (when the platform
  /// exposes it) to detect a wired / Bluetooth headset. On mobile,
  /// the OS auto-routes — we just reflect that in the UI.
  Future<void> _refreshRouteFromDevices() async {
    AudioRoute next = _prefs.speakerOn ? AudioRoute.speaker : AudioRoute.earpiece;
    try {
      final outs = await Hardware.instance.audioOutputs();
      for (final d in outs) {
        final label = d.label.toLowerCase();
        if (label.contains('bluetooth') || label.contains('bt ') ||
            label.contains('airpods') || label.contains('a2dp') ||
            label.contains('hands-free')) {
          next = AudioRoute.bluetooth;
          break;
        }
        if (label.contains('headset') || label.contains('headphone') ||
            label.contains('earphone') || label.contains('wired')) {
          next = AudioRoute.wiredHeadset;
          break;
        }
      }
    } catch (_) {
      // enumerateDevices not supported on this platform — keep the
      // speaker/earpiece value derived from the preference.
    }
    if (next != _route) {
      _route = next;
      notifyListeners();
    }
  }

  Future<void> _sampleMicLevel() async {
    final room = _room;
    if (room == null) {
      if (_micLevel != 0) {
        _micLevel = 0;
        notifyListeners();
      }
      return;
    }
    final lp = room.localParticipant;
    if (lp == null) return;
    final level = lp.audioLevel;
    final smoothed = math.max(level, _micLevel * 0.7);
    if ((smoothed - _micLevel).abs() > 0.01) {
      _micLevel = smoothed;
      notifyListeners();
    }
  }
}
