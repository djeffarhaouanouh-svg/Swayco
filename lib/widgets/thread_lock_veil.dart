import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../services/app_strings.dart';
import '../theme/swayco_theme.dart';

/// Le voile d'une conversation sous cadenas : tout est flouté, il reste le
/// retour et « Ouvrir ce message ».
class ThreadLockVeil extends StatelessWidget {
  const ThreadLockVeil({super.key, required this.onOpen});

  /// Null : on vérifie encore, il n'y a que le flou.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: ColoredBox(
              color: const Color(0x66040A1E),
              child: SafeArea(
                child: Stack(
                  children: [
                    Positioned(
                      top: 4,
                      left: 4,
                      child: BackButton(
                        color: Colors.white,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                    if (onOpen != null)
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: const BoxDecoration(
                              color: SC.accent,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.lock_rounded,
                                size: 30, color: SC.onAccent),
                          ),
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: onOpen,
                            style: FilledButton.styleFrom(
                              backgroundColor: SC.accent,
                              foregroundColor: SC.onAccent,
                              minimumSize: const Size(220, 52),
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              AppStrings.t('msg_lock_open'),
                              style: const TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w800),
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
    );
  }
}
