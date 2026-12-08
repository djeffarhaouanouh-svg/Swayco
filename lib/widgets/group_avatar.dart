import 'package:flutter/material.dart';

import '../services/cached_image.dart';
import '../services/profile_api.dart';
import '../theme/swayco_theme.dart';
import 'profile_avatar.dart' show avatarFallbackColor;

/// La photo d'un groupe (handoff messages_groupes_quiz, A6) : automatique, une
/// mosaïque des photos de profil des 4 premiers membres. Pas de choix manuel.
class GroupAvatar extends StatelessWidget {
  const GroupAvatar({
    super.key,
    required this.members,
    this.size = 52,
    this.photoUrl = '',
    this.ring = true,
  });

  /// Une seule personne Pro / Plus : l'anneau jaune des profils populaires, autour
  /// de la photo seule. Faux pour le poser soi-même (évite la récursion).
  final bool ring;

  /// Les profils des membres, dans l'ordre : seuls les 4 premiers comptent.
  final List<RemoteProfile> members;
  final double size;

  /// La photo choisie pour le groupe : si elle est là, elle remplace la
  /// mosaïque.
  final String photoUrl;

  @override
  Widget build(BuildContext context) {
    final shown = members.take(4).toList();
    if (ring &&
        photoUrl.isEmpty &&
        shown.length == 1 &&
        (shown[0].isPro || shown[0].isPlus)) {
      final ringW = size * 0.05;
      final gapW = size * 0.04;
      return Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(gapW),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: SC.bg,
          border: Border.all(color: const Color(0xFFF4FF1F), width: ringW),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFF4FF1F).withValues(alpha: 0.16),
              blurRadius: size * 0.16,
            ),
          ],
        ),
        child: GroupAvatar(
          members: shown,
          size: size - 2 * (ringW + gapW),
          ring: false,
        ),
      );
    }
    if (photoUrl.isNotEmpty) {
      return SizedBox(
        width: size,
        height: size,
        child: ClipOval(
          child: Image(
            image: cachedImage(
              photoUrl,
              decodeWidth: decodeWidthFor(context, size),
            ),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            // Photo morte : retour à la mosaïque.
            errorBuilder: (_, _, _) => GroupAvatar(members: members, size: size),
          ),
        ),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: ClipOval(
        child: ColoredBox(
          color: SC.menu,
          child: switch (shown.length) {
            0 => Icon(Icons.groups_rounded, color: SC.textMuted, size: size * 0.55),
            1 => _tile(shown[0]),
            2 => Row(children: [
                Expanded(child: _tile(shown[0])),
                const SizedBox(width: 1),
                Expanded(child: _tile(shown[1])),
              ]),
            3 => Row(children: [
                Expanded(child: _tile(shown[0])),
                const SizedBox(width: 1),
                Expanded(
                  child: Column(children: [
                    Expanded(child: _tile(shown[1])),
                    const SizedBox(height: 1),
                    Expanded(child: _tile(shown[2])),
                  ]),
                ),
              ]),
            _ => Column(children: [
                Expanded(
                  child: Row(children: [
                    Expanded(child: _tile(shown[0])),
                    const SizedBox(width: 1),
                    Expanded(child: _tile(shown[1])),
                  ]),
                ),
                const SizedBox(height: 1),
                Expanded(
                  child: Row(children: [
                    Expanded(child: _tile(shown[2])),
                    const SizedBox(width: 1),
                    Expanded(child: _tile(shown[3])),
                  ]),
                ),
              ]),
          },
        ),
      ),
    );
  }

  Widget _tile(RemoteProfile p) {
    final url = p.bestAvatarUrl;
    final initial = p.displayName.trim().isEmpty
        ? '?'
        : p.displayName.trim().characters.first.toUpperCase();
    // Une couleur par défaut propre au prénom + la lettre (jamais un gris vide).
    final fallback = ColoredBox(
      color: avatarFallbackColor(p.displayName),
      child: Center(
        child: Text(
          initial,
          style: TextStyle(
            color: Colors.white,
            fontSize: size * 0.28,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
    if (url.isEmpty) return fallback;
    return Image(
      // Une tuile fait au plus la taille du rond : même largeur de décodage.
      image: cachedImage(url, decodeWidth: (size * 3).ceil()),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
