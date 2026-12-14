import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'pressable.dart';
import 'viewport_trigger.dart';

/// La vignette d'une vidéo dans une bulle du chat : sa première image et un
/// bouton lecture. Elle n'ouvre rien elle-même — le fil lui met son geste
/// (toucher = lire, appui long = réactions), comme pour une photo.
///
/// La vidéo est préparée muette et laissée à l'arrêt, seulement pour les bulles
/// affichées. Tant que l'image n'est pas là (ou si le fichier ne se lit pas sur
/// cet appareil), la tuile sombre reste.
class ChatVideoTile extends StatefulWidget {
  const ChatVideoTile({super.key, required this.url});

  final String url;

  @override
  State<ChatVideoTile> createState() => _ChatVideoTileState();
}

class _ChatVideoTileState extends State<ChatVideoTile> {
  VideoPlayerController? _ctrl;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ChatVideoTile old) {
    super.didUpdateWidget(old);
    if (old.url == widget.url) return;
    _ctrl?.dispose();
    _ready = false;
    _load();
  }

  Future<void> _load() async {
    final c = VideoPlayerController.networkUrl(
      Uri.parse(widget.url),
      // Une vignette ne coupe pas la musique de la personne.
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _ctrl = c;
    try {
      await c.initialize();
      await c.setVolume(0);
      // Un saut d'une milliseconde : sans lui, certains téléphones laissent
      // l'image noire.
      await c.seekTo(const Duration(milliseconds: 1));
      if (mounted && _ctrl == c) setState(() => _ready = true);
    } catch (e) {
      debugPrint('ChatVideoTile: pas de première image ($e)');
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  /// La taille de la bulle : celle de la tuile sombre en attendant, puis aux
  /// proportions de la vidéo (220 de large et 280 de haut au plus, comme une
  /// photo).
  Size get _size {
    final ratio = _ready ? _ctrl!.value.aspectRatio : 0.0;
    if (ratio <= 0) return const Size(200, 140);
    var width = 220.0;
    var height = width / ratio;
    if (height > 280) {
      height = 280;
      width = math.max(140, height * ratio);
    }
    return Size(width, math.max(110, height));
  }

  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    final size = _size;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: size.width,
        height: size.height,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1B2250), Color(0xFF0B0E22)],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_ready && c != null && !c.value.size.isEmpty)
              FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: c.value.size.width,
                  height: c.value.size.height,
                  child: VideoPlayer(c),
                ),
              ),
            Center(
              child: Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.4),
                  border: Border.all(color: Colors.white70, width: 1.5),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 34,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ouvre la vidéo [url] en plein écran et la lance.
Future<void> showChatVideo(BuildContext context, String url) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _ChatVideoScreen(url: url),
    ),
  );
}

class _ChatVideoScreen extends StatefulWidget {
  const _ChatVideoScreen({required this.url});

  final String url;

  @override
  State<_ChatVideoScreen> createState() => _ChatVideoScreenState();
}

class _ChatVideoScreenState extends State<_ChatVideoScreen> {
  late final VideoPlayerController _ctrl;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _ctrl = VideoPlayerController.networkUrl(
      Uri.parse(widget.url),
      // En plein écran, la vidéo prend le son pour elle (les vignettes, non).
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
    );
    _ctrl.addListener(_onTick);
    _ctrl.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      _ctrl.play();
    }).catchError((Object _) {
      if (mounted) setState(() => _failed = true);
    });
  }

  void _onTick() {
    // Rafraîchit le bouton lecture / pause quand la vidéo se termine.
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onTick);
    _ctrl.dispose();
    super.dispose();
  }

  void _toggle() {
    if (!_ready) return;
    if (_ctrl.value.isPlaying) {
      _ctrl.pause();
    } else {
      // Finie : on repart du début.
      if (_ctrl.value.position >= _ctrl.value.duration) {
        _ctrl.seekTo(Duration.zero);
      }
      _ctrl.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final playing = _ready && _ctrl.value.isPlaying;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_failed)
              const Center(
                child: Icon(
                  Icons.error_outline_rounded,
                  color: Colors.white54,
                  size: 48,
                ),
              )
            else if (!_ready)
              const Center(
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2,
                ),
              )
            else
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggle,
                child: Center(
                  child: AspectRatio(
                    aspectRatio: _ctrl.value.aspectRatio,
                    child: VideoPlayer(_ctrl),
                  ),
                ),
              ),
            // Le bouton lecture réapparaît quand la vidéo est en pause.
            if (_ready && !playing)
              IgnorePointer(
                child: Center(
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.45),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 48,
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 8,
              left: 8,
              child: IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
            if (_ready)
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: VideoProgressIndicator(
                  _ctrl,
                  allowScrubbing: true,
                  colors: const VideoProgressColors(
                    playedColor: Colors.white,
                    bufferedColor: Colors.white30,
                    backgroundColor: Colors.white12,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Une vidéo qui se LIT DANS la carte (le guide), sans ouvrir de fenêtre : sa
/// première image et un bouton lecture ; un toucher la lance sur place, un
/// second la met en pause. Arrivée au bout, le bouton revient. Si le fichier ne
/// vient pas (réseau, absent), la tuile sombre reste, sans erreur.
class VideoPreviewTile extends StatefulWidget {
  const VideoPreviewTile({super.key, required this.url});

  final String url;

  @override
  State<VideoPreviewTile> createState() => _VideoPreviewTileState();
}

class _VideoPreviewTileState extends State<VideoPreviewTile> {
  VideoPlayerController? _ctrl;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _ctrl = c;
    c.addListener(_onTick);
    c.initialize().then((_) async {
      if (!mounted) return;
      // Elle démarre TOUTE SEULE, en boucle, sans le son : c'est la seule façon
      // que le navigateur accepte (un son non demandé est bloqué). Le haut-parleur
      // en haut à droite le rend.
      await c.setVolume(0);
      await c.setLooping(true);
      setState(() => _ready = true);
      // Elle ne part que si la personne est déjà arrivée dessus.
      if (_inView) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (mounted && !_userPaused) await c.play();
      }
    }).catchError((Object _) {
      if (mounted) setState(() => _failed = true);
    });
  }

  bool _muted = true;
  bool _inView = false;

  /// La personne l'a arrêtée elle-même : on ne la relance plus toute seule.
  bool _userPaused = false;

  /// Le bouton pause AU MILIEU, comme sur toutes les vidéos : il apparaît au
  /// toucher pendant la lecture, puis s'efface seul.
  bool _showPause = false;
  Timer? _pauseTimer;

  /// La personne vient de passer sur la vidéo : elle démarre (une fois prête),
  /// après un court instant.
  void _onInView() {
    _inView = true;
    final c = _ctrl;
    if (_ready && c != null && !c.value.isPlaying) {
      Future<void>.delayed(const Duration(milliseconds: 500), () {
        if (mounted && !_userPaused && !c.value.isPlaying) c.play();
      });
    }
  }
  void _toggleSound() {
    final c = _ctrl;
    if (c == null || !_ready) return;
    setState(() => _muted = !_muted);
    c.setVolume(_muted ? 0 : 1);
  }

  void _onTick() {
    // Rafraîchit le bouton (lecture / pause / fin).
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pauseTimer?.cancel();
    _ctrl?.removeListener(_onTick);
    _ctrl?.dispose();
    super.dispose();
  }

  /// Un toucher sur l'image : à l'arrêt il lance ; en lecture il montre (ou
  /// cache) le bouton pause du milieu.
  void _toggle() {
    final c = _ctrl;
    if (c == null || !_ready) return;
    if (c.value.isPlaying) {
      _pauseTimer?.cancel();
      setState(() => _showPause = !_showPause);
      if (_showPause) {
        _pauseTimer = Timer(const Duration(milliseconds: 2500), () {
          if (mounted) setState(() => _showPause = false);
        });
      }
      return;
    }
    _userPaused = false;
    c.play();
  }

  /// Le bouton pause du milieu.
  void _pause() {
    final c = _ctrl;
    if (c == null) return;
    _userPaused = true;
    _pauseTimer?.cancel();
    setState(() => _showPause = false);
    c.pause();
  }

  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    final playing = _ready && (c?.value.isPlaying ?? false);
    final ratio = (_ready && c != null && c.value.aspectRatio > 0)
        ? c.value.aspectRatio
        : 16 / 10;
    return OnVisible(
      onVisible: _onInView,
      child: GestureDetector(
      onTap: _toggle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: AspectRatio(
          aspectRatio: ratio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF1B2250), Color(0xFF0B0E22)],
                  ),
                ),
              ),
              if (_ready && c != null) VideoPlayer(c),
              // Le bouton du MILIEU : lecture à l'arrêt ; pause au toucher en
              // lecture (puis il s'efface).
              if (playing && _showPause)
                Center(
                  child: Pressable(
                    onTap: _pause,
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.black.withValues(alpha: 0.45),
                        border: Border.all(color: Colors.white70, width: 1.5),
                      ),
                      child: const Icon(Icons.pause_rounded,
                          color: Colors.white, size: 34),
                    ),
                  ),
                ),
              if (!playing && !_failed)
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.45),
                      border: Border.all(color: Colors.white70, width: 1.5),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 36,
                    ),
                  ),
                ),
              // Le son : coupé au départ, un toucher le rend.
              if (_ready)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Pressable(
                    onTap: _toggleSound,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _muted
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                ),
              // Un filet de progression en bas, pendant la lecture.
              if (_ready && c != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: VideoProgressIndicator(
                    c,
                    allowScrubbing: false,
                    padding: EdgeInsets.zero,
                    colors: const VideoProgressColors(
                      playedColor: Colors.white,
                      bufferedColor: Colors.white24,
                      backgroundColor: Colors.white12,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}