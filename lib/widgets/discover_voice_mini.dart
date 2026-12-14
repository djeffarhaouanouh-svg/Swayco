import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/app_strings.dart';
import '../theme/swayco_theme.dart';
import '../services/profile_api.dart';
import 'translated_profile_text.dart';
import 'voice_intro_player.dart';

const Color _kInk = Color(0xFF04123A);

/// Les douze barres au repos.
const List<double> _kBars = [6, 10, 14, 8, 12, 16, 9, 13, 7, 11, 15, 8];

/// Le mini lecteur de la carte Discover (maquette 6a), à la place des pastilles
/// d'intérêts : lecture, ondes, durée. La transcription, traduite, ne se montre
/// que pendant que l'audio joue. Blanc sur la photo dans les deux thèmes.
class DiscoverVoiceMini extends StatelessWidget {
  const DiscoverVoiceMini({super.key, required this.profile});

  final RemoteProfile profile;

  @override
  Widget build(BuildContext context) {
    final name = profile.displayName.trim().isEmpty
        ? AppStrings.t('profile_anonymous')
        : profile.displayName.trim();
    return VoiceIntroPlayer(
      url: profile.voiceIntroUrl,
      durationMs: profile.voiceIntroDurationMs,
      builder: (context, state, toggle) {
        final total = state.total;
        final time = '${total.inMinutes}:'
            '${(total.inSeconds % 60).toString().padLeft(2, '0')}';
        final transcript = profile.voiceIntroTranscript.trim();
        final still = MediaQuery.disableAnimationsOf(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              label: AppStrings.t('voice_intro_listen_to',
                  args: {'name': name}),
              // Le toucher du lecteur ne va pas à la carte.
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: toggle,
                // 44 de haut au toucher pour une pilule de 30.
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: _Glass(
                    radius: BorderRadius.circular(99),
                    color: const Color(0x24FFFFFF),
                    border: const Color(0x42FFFFFF),
                    child: SizedBox(
                      height: 28,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4, right: 11),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 22,
                              height: 22,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white,
                              ),
                              child: state.loading
                                  ? const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: _kInk),
                                    )
                                  : Icon(
                                      state.playing
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      size: 16,
                                      color: _kInk,
                                    ),
                            ),
                            const SizedBox(width: 8),
                            _Bars(moving: state.playing && !still),
                            const SizedBox(width: 8),
                            Text(
                              time,
                              style: GoogleFonts.ibmPlexMono(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // La bulle s'ouvre sous le lecteur ; le bloc d'infos remonte.
            _Grow(
              still: still,
              child: AnimatedSwitcher(
                duration:
                    still ? Duration.zero : const Duration(milliseconds: 160),
                reverseDuration:
                    still ? Duration.zero : const Duration(milliseconds: 140),
                layoutBuilder: (current, previous) => Stack(
                  children: [...previous, ?current],
                ),
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: AnimatedBuilder(
                    animation: a,
                    builder: (_, shown) => Transform.translate(
                      offset: Offset(0, -6 * (1 - a.value)),
                      child: shown,
                    ),
                    child: child,
                  ),
                ),
                child: state.playing && transcript.isNotEmpty
                    ? IgnorePointer(
                        key: const ValueKey('voice-transcript'),
                        child: _Glass(
                          radius: const BorderRadius.only(
                            topLeft: Radius.circular(6),
                            topRight: Radius.circular(16),
                            bottomLeft: Radius.circular(16),
                            bottomRight: Radius.circular(16),
                          ),
                          color: const Color(0x8C0A0C18),
                          border: const Color(0x33FFFFFF),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 9),
                            child: TranslatedProfileText(
                              text: transcript,
                              profileId: profile.id,
                              // L'adresse change à chaque enregistrement : pas
                              // de traduction périmée en cache.
                              field: 'voice-${profile.voiceIntroUrl.hashCode}',
                              fromLang: profile.voiceIntroLang.isNotEmpty
                                  ? profile.voiceIntroLang
                                  : profile.language,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// La hauteur suit la bulle en 180 ms ; sans animations, tout de suite (une
/// durée nulle fait planter AnimatedSize).
class _Grow extends StatelessWidget {
  const _Grow({required this.still, required this.child});

  final bool still;
  final Widget child;

  @override
  Widget build(BuildContext context) => still
      ? child
      : AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topLeft,
          curve: Curves.easeOut,
          child: child,
        );
}

class _Glass extends StatelessWidget {
  const _Glass({
    required this.radius,
    required this.color,
    required this.border,
    required this.child,
  });

  final BorderRadius radius;
  final Color color;
  final Color border;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: SC.blurThin, sigmaY: SC.blurThin),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: radius,
            border: Border.all(color: border),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Les ondes : immobiles au repos ; pendant l'écoute chacune se tasse et
/// remonte (0,6 → 1), 60 ms après sa voisine, en boucle de 700 ms.
class _Bars extends StatefulWidget {
  const _Bars({required this.moving});

  final bool moving;

  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  @override
  void initState() {
    super.initState();
    if (widget.moving) _c.repeat();
  }

  @override
  void didUpdateWidget(_Bars old) {
    super.didUpdateWidget(old);
    if (widget.moving == old.moving) return;
    if (widget.moving) {
      _c.repeat();
    } else {
      _c
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 16,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < _kBars.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              Container(
                width: 2,
                height: _kBars[i] *
                    (widget.moving
                        ? 0.8 +
                            0.2 *
                                math.cos(2 *
                                    math.pi *
                                    (_c.value - i * 60 / 700))
                        : 1),
                decoration: BoxDecoration(
                  color: const Color(0xD9FFFFFF),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
