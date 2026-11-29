import 'package:flutter/material.dart';

import '../services/app_strings.dart';
import '../services/friendship_api.dart';
import '../theme/swayco_theme.dart';
import 'profile_avatar.dart';

/// « 5 min », « 2 h », « 3 j » depuis [at].
String activityAge(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final d = (now ?? DateTime.now().toUtc()).difference(at);
  if (d.inMinutes < 60) {
    return AppStrings.t('time_m',
        args: {'n': '${d.inMinutes < 1 ? 1 : d.inMinutes}'});
  }
  if (d.inHours < 24) {
    return AppStrings.t('time_h', args: {'n': '${d.inHours}'});
  }
  return AppStrings.t('time_d', args: {'n': '${d.inDays}'});
}

/// Une ligne de la page Activité : « Aiko vous a demandé en ami. 2 h » avec
/// Accepter / ✕, « Claire vous a liké. 5 h » avec « Liker », ou « Ami » quand
/// c'est fait.
class ActivityRow extends StatelessWidget {
  const ActivityRow({
    super.key,
    required this.item,
    required this.onOpenProfile,
    required this.onAccept,
    required this.onReject,
    this.leaving = false,
  });

  final IncomingFriendRequest item;
  final bool leaving;
  final VoidCallback onOpenProfile;

  /// Accepter la demande, ou liker en retour.
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final p = item.requester;
    final f = item.friendship;
    final name = (p?.displayName.trim().isNotEmpty ?? false)
        ? p!.displayName.trim()
        : AppStrings.t('chat_no_name');
    final accepted = f.status == 'accepted';

    final Widget action;
    if (accepted) {
      action = _Pill(label: AppStrings.t('activity_friend'), muted: true);
    } else if (f.isFriendRequest) {
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Pill(
            label: AppStrings.t('activity_accept'),
            filled: true,
            onTap: onAccept,
          ),
          const SizedBox(width: 6),
          Semantics(
            button: true,
            label: AppStrings.t('cancel'),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onReject,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: SC.textPrimary.withValues(alpha: 0.08),
                  border: Border.all(
                      color: SC.textPrimary.withValues(alpha: 0.2)),
                ),
                child: Icon(Icons.close_rounded,
                    size: 18, color: SC.textPrimary),
              ),
            ),
          ),
        ],
      );
    } else {
      action = _Pill(
        label: AppStrings.t('activity_like'),
        icon: Icons.favorite_border_rounded,
        onTap: onAccept,
      );
    }

    return AnimatedOpacity(
      opacity: leaving ? 0 : 1,
      duration: const Duration(milliseconds: 200),
      child: InkWell(
        onTap: onOpenProfile,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 9, 16, 9),
          child: Row(
            children: [
              ProfileAvatar(
                displayName: name,
                avatarUrl: p?.avatarUrl,
                fallbackUrl: p?.fallbackPhotoUrl,
                size: 50,
                popular: (p?.isPro ?? false) || (p?.isPlus ?? false),
                flagIso: profileFlagIso(
                  country: p?.country ?? '',
                  language: p?.language ?? '',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      TextSpan(
                        text: ' ${AppStrings.t(f.isFriendRequest ? 'activity_asked' : 'activity_liked')} ',
                      ),
                      TextSpan(
                        text: activityAge(f.createdAt),
                        style: TextStyle(color: SC.textMuted),
                      ),
                    ],
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: SC.textPrimary, fontSize: 14, height: 1.3),
                ),
              ),
              const SizedBox(width: 10),
              action,
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    this.icon,
    this.filled = false,
    this.muted = false,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool filled;
  final bool muted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ink = filled
        ? Colors.white
        : SC.textPrimary.withValues(alpha: muted ? 0.45 : 1);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          gradient: filled
              ? const LinearGradient(colors: [SC.brandBlue, SC.brandCyan])
              : null,
          color: filled || muted
              ? null
              : SC.textPrimary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(999),
          border: filled
              ? null
              : Border.all(
                  color: SC.textPrimary.withValues(alpha: muted ? 0.14 : 0.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: ink),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                  color: ink, fontSize: 13, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}
