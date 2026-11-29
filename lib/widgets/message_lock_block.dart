import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../services/app_strings.dart';
import '../services/profile_api.dart';
import '../theme/swayco_theme.dart';
import 'popup_kit.dart' show popupDisplay;
import 'profile_avatar.dart';

/// Le bloc de déblocage posé au-dessus de la barre du bas, sur la page
/// Messages : « 3 personnes t'ont écrit », leurs visages floutés, « Tout
/// débloquer » (Pro) et « Regarder une pub pour en lire un ».
class MessageLockBlock extends StatelessWidget {
  const MessageLockBlock({
    super.key,
    required this.senders,
    required this.onUnlockAll,
    required this.onWatchAd,
  });

  /// Les expéditeurs sous cadenas, les plus récents d'abord.
  final List<RemoteProfile> senders;
  final VoidCallback onUnlockAll;
  final VoidCallback onWatchAd;

  /// La place que la liste laisse en bas pour ne pas passer dessous.
  static const double reservedHeight = 204;

  static const double _face = 34;

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final ink = light ? const Color(0xFF04123A) : const Color(0xFFF5F7FF);
    final ring = light ? Colors.white : const Color(0xFF0E1222);
    final faces = senders.take(3).toList();
    final n = senders.length;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
              color: Color(0x73000000), blurRadius: 40, offset: Offset(0, 18)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: light ? const Color(0xE6FFFFFF) : const Color(0xDB0E1222),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: ink.withValues(alpha: 0.2)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (faces.isNotEmpty) ...[
                      SizedBox(
                        width: _face + (faces.length - 1) * (_face - 10),
                        height: _face,
                        child: Stack(
                          children: [
                            for (var i = 0; i < faces.length; i++)
                              Positioned(
                                left: i * (_face - 10),
                                child: Container(
                                  width: _face,
                                  height: _face,
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                      color: ring, shape: BoxShape.circle),
                                  child: ClipOval(
                                    child: ImageFiltered(
                                      imageFilter: ImageFilter.blur(
                                          sigmaX: 2, sigmaY: 2),
                                      child: ProfileAvatar(
                                        displayName: '',
                                        avatarUrl: faces[i].avatarUrl,
                                        fallbackUrl: faces[i].fallbackPhotoUrl,
                                        size: _face - 4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            n == 1
                                ? AppStrings.t('msg_lock_block_title_one')
                                : AppStrings.t('msg_lock_block_title',
                                    args: {'n': '$n'}),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: popupDisplay(
                              fontSize: 15,
                              letterSpacing: -0.3,
                              color: ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            AppStrings.t('msg_lock_block_sub'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ink.withValues(alpha: 0.75),
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                _Button(
                  height: 46,
                  color: SC.accent,
                  onTap: onUnlockAll,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.lock_open_rounded,
                          size: 20, color: SC.onAccent),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          AppStrings.t('msg_lock_block_all'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: popupDisplay(
                              fontSize: 15, color: SC.onAccent),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 9),
                _Button(
                  height: 40,
                  color: ink.withValues(alpha: 0.12),
                  border: ink.withValues(alpha: 0.25),
                  onTap: onWatchAd,
                  child: Text(
                    AppStrings.t('msg_lock_block_ad'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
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

class _Button extends StatelessWidget {
  const _Button({
    required this.height,
    required this.color,
    required this.onTap,
    required this.child,
    this.border,
  });

  final double height;
  final Color color;
  final Color? border;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: height,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(999),
            border: border == null ? null : Border.all(color: border!),
          ),
          child: child,
        ),
      ),
    );
  }
}
