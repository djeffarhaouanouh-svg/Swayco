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
/// Accepter / ✕, « Claire vous a liké. 5 h » avec un cœur rouge (liker en
/// retour), ou « Ami » quand c'est fait.
class ActivityRow extends StatelessWidget {
  const ActivityRow({
    super.key,
    required this.item,
    required this.onOpenProfile,
    required this.onAccept,
    required this.onReject,
    this.leaving = false,
    this.opened = 0,
  });

  /// Change à chaque ouverture de la page : le cœur rejoue son rebond.
  final int opened;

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
                width: 34,
                height: 34,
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
      action = _LikeBack(trigger: opened, onTap: onAccept);
    }

    return AnimatedOpacity(
      opacity: leaving ? 0 : 1,
      duration: const Duration(milliseconds: 200),
      child: InkWell(
        onTap: onOpenProfile,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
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
                      color: SC.textPrimary, fontSize: 13.5, height: 1.35),
                ),
              ),
              const SizedBox(width: 12),
              action,
            ],
          ),
        ),
      ),
    );
  }
}

/// Le rond au cœur rouge : il rebondit (0 → 1,35 → 0,9 → 1,12 → 1) un quart
/// de seconde après l'ouverture de la page.
class _LikeBack extends StatefulWidget {
  const _LikeBack({required this.trigger, required this.onTap});

  final int trigger;
  final VoidCallback onTap;

  @override
  State<_LikeBack> createState() => _LikeBackState();
}

class _LikeBackState extends State<_LikeBack>
    with SingleTickerProviderStateMixin {
  // 250 ms d'attente puis 700 ms de rebond.
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(0), weight: 250),
    TweenSequenceItem(tween: Tween(begin: 0, end: 1.35), weight: 315),
    TweenSequenceItem(tween: Tween(begin: 1.35, end: 0.9), weight: 140),
    TweenSequenceItem(tween: Tween(begin: 0.9, end: 1.12), weight: 105),
    TweenSequenceItem(tween: Tween(begin: 1.12, end: 1), weight: 140),
  ]).animate(_c);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _play();
  }

  @override
  void didUpdateWidget(_LikeBack old) {
    super.didUpdateWidget(old);
    if (old.trigger != widget.trigger) _play();
  }

  void _play() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: AppStrings.t('activity_like'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: SC.textPrimary.withValues(alpha: 0.12),
            border: Border.all(color: SC.textPrimary.withValues(alpha: 0.25)),
          ),
          child: ScaleTransition(
            scale: _scale,
            child: const Icon(Icons.favorite_rounded,
                size: 22, color: Color(0xFFFF3B4E)),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    this.filled = false,
    this.muted = false,
    this.onTap,
  });

  final String label;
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
        height: 34,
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
        child: Center(
          widthFactor: 1,
          child: Text(
            label,
            style: TextStyle(
                color: ink, fontSize: 13, fontWeight: FontWeight.w800),
          ),
        ),
      ),
    );
  }
}
