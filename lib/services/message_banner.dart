import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/swayco_theme.dart';
import '../widgets/profile_avatar.dart';
import 'app_navigator.dart';
import 'app_strings.dart';
import 'notification_router.dart';
import 'open_thread.dart';
import 'profile_api.dart';
import 'supabase_service.dart';

class MessageBannerIntent {
  const MessageBannerIntent({
    required this.conversationId,
    required this.peerId,
    required this.senderName,
    required this.preview,
    this.groupName = '',
  });

  /// Groupe : son nom (la notification touchée ouvre le groupe, titré ainsi).
  final String groupName;

  final String conversationId;

  /// Vide : on ne montre pas qui écrit (premier message flouté).
  final String peerId;
  final String senderName;

  /// « t'a envoyé un message », jamais le texte du message.
  final String preview;
}

/// La bannière en verre d'un nouveau message pendant que l'app est ouverte
/// (maquette « 1b »). Une seule à la fois : la dernière remplace la précédente.
///
/// Tapping it feeds [NotificationRouter] with the same shape a tapped push
/// notification would — reusing the already-wired "open this conversation"
/// path in `RootShell` instead of a second, parallel one.
abstract final class MessageBanner {
  static OverlayEntry? _entry;

  static void offer(MessageBannerIntent intent) {
    if (intent.conversationId.isEmpty) return;
    // Already reading this exact thread — the message is already visible
    // live in the list; a banner on top of it would just be noise.
    if (OpenThread.conversationId.value == intent.conversationId) return;
    final overlay = rootNavigatorKey.currentState?.overlay;
    if (overlay == null) return;
    _dismiss();
    // Hors du builder, sinon la bannière redescend à chaque rafraîchissement.
    final key = UniqueKey();
    final entry = OverlayEntry(
      builder: (context) => MessageBannerView(
        key: key,
        intent: intent,
        onTap: () {
          _dismiss();
          NotificationRouter.submit({
            'type': 'message',
            'conversationId': intent.conversationId,
            'senderId': intent.peerId,
            if (intent.groupName.isNotEmpty) 'groupName': intent.groupName,
          });
        },
        onDismiss: _dismiss,
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    unawaited(HapticFeedback.mediumImpact());
    // Si j'ouvre CETTE conversation alors que la bannière est affichée, elle
    // part tout de suite : le message est déjà sous mes yeux dans le fil.
    _shownFor = intent.conversationId;
    if (!_watching) {
      _watching = true;
      OpenThread.conversationId.addListener(_onThreadChanged);
    }
  }

  static String _shownFor = '';
  static bool _watching = false;

  static void _onThreadChanged() {
    if (_entry != null &&
        _shownFor.isNotEmpty &&
        OpenThread.conversationId.value == _shownFor) {
      _dismiss();
    }
  }

  static void _dismiss() {
    _entry?.remove();
    _entry = null;
    _shownFor = '';
  }
}

@visibleForTesting
class MessageBannerView extends StatefulWidget {
  const MessageBannerView({
    super.key,
    required this.intent,
    required this.onTap,
    required this.onDismiss,
  });

  final MessageBannerIntent intent;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  State<MessageBannerView> createState() => _MessageBannerViewState();
}

class _MessageBannerViewState extends State<MessageBannerView>
    with TickerProviderStateMixin {
  static const _move = Duration(milliseconds: 550);

  late final _in = AnimationController(vsync: this, duration: _move);
  late final _out = AnimationController(vsync: this, duration: _move);
  late final _wiggle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  );

  Timer? _hold;
  Timer? _shake;
  RemoteProfile? _peer;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPeer());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final still = MediaQuery.disableAnimationsOf(context);
    if (still) {
      _in.value = 1;
    } else {
      _in.forward();
      _shake = Timer(const Duration(milliseconds: 800), _wiggle.forward);
    }
    // 3 s posée, puis elle remonte.
    _hold = Timer(_move + const Duration(seconds: 3), () async {
      if (!still) await _out.forward().orCancel.catchError((_) {});
      if (mounted) widget.onDismiss();
    });
  }

  Future<void> _loadPeer() async {
    final id = widget.intent.peerId;
    if (id.isEmpty || !isSupabaseReady) return;
    try {
      final p = await ProfileApi.fetchById(id);
      if (mounted && p != null) setState(() => _peer = p);
    } catch (e) {
      debugPrint('banner profile failed: $e');
    }
  }

  @override
  void dispose() {
    _hold?.cancel();
    _shake?.cancel();
    _in.dispose();
    _out.dispose();
    _wiggle.dispose();
    super.dispose();
  }

  /// 0 → posée. La descente, puis un petit rebond.
  double _offsetY(double hidden) {
    if (_out.value > 0) return -hidden * Curves.easeIn.transform(_out.value);
    final t = _in.value;
    if (t < 0.6) return -hidden * (1 - Curves.easeOut.transform(t / 0.6));
    return -6 * math.sin((t - 0.6) / 0.4 * math.pi);
  }

  double _angle() {
    const stops = [0.0, -14.0, 12.0, -8.0, 0.0];
    final x = _wiggle.value * (stops.length - 1);
    final i = x.floor().clamp(0, stops.length - 2);
    return (stops[i] + (stops[i + 1] - stops[i]) * (x - i)) * math.pi / 180;
  }

  @override
  Widget build(BuildContext context) {
    final intent = widget.intent;
    final top = MediaQuery.paddingOf(context).top;
    final name = intent.senderName.isEmpty
        ? AppStrings.t('push_new_message')
        : intent.senderName;
    const radius = BorderRadius.all(Radius.circular(24));
    return Positioned(
      top: top + 8,
      left: 12,
      right: 12,
      child: AnimatedBuilder(
        animation: Listenable.merge([_in, _out]),
        builder: (context, child) => Transform.translate(
          offset: Offset(0, _offsetY(top + 130)),
          child: child,
        ),
        child: GestureDetector(
          // La bannière passe DEVANT tout et prend le tap sur toute sa surface.
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -200) widget.onDismiss();
          },
          child: Material(
            type: MaterialType.transparency,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                borderRadius: radius,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x80000000),
                    blurRadius: 44,
                    offset: Offset(0, 18),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: SC.blurRegular, sigmaY: SC.blurRegular),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xB8141E3C),
                      borderRadius: radius,
                      border: Border.all(color: const Color(0x40FFFFFF)),
                    ),
                    child: Row(
                      children: [
                        _avatar(name),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFFF5F7FF),
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    AppStrings.t('banner_now'),
                                    style: const TextStyle(
                                      color: Color(0xA6F5F7FF),
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                intent.preview,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xD9F5F7FF),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  height: 1.35,
                                ),
                              ),
                            ],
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
      ),
    );
  }

  /// La photo (ou l'initiale) et la petite bulle qui vibre.
  Widget _avatar(String name) {
    final p = _peer;
    return SizedBox(
      width: 52,
      height: 52,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xCCFFFFFF), width: 2),
            ),
            padding: const EdgeInsets.all(2),
            child: ProfileAvatar(
              displayName: widget.intent.peerId.isEmpty ? '?' : name,
              avatarUrl: p?.avatarUrl,
              fallbackUrl: p?.fallbackPhotoUrl,
              size: 48,
            ),
          ),
          Positioned(
            right: -6,
            bottom: -4,
            child: AnimatedBuilder(
              animation: _wiggle,
              builder: (context, child) =>
                  Transform.rotate(angle: _angle(), child: child),
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF1F5EFF),
                      Color(0xFF2B7FFF),
                      Color(0xFF18DDEA),
                    ],
                  ),
                  border: Border.all(color: const Color(0xFF14203C), width: 2),
                ),
                child: const Icon(Icons.chat_bubble_rounded,
                    size: 13, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
