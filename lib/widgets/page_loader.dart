import 'package:flutter/material.dart';

import '../theme/swayco_theme.dart';

/// Ce qu'on montre quand une page n'a VRAIMENT rien à montrer.
///
/// À n'utiliser que dans ce cas. Une page qui sait déjà quelque chose (un
/// profil en mémoire, la dernière liste vue) le peint d'abord et relit
/// ensuite — voir `ProfileCache`, `ThreadCache`, `ChatListCache`. Et un
/// chargement qui a échoué se dit avec `LoadFailedView`, pas avec un
/// indicateur qui tourne.
///
/// Trois formes, parce qu'un indicateur qui tourne ne dit rien de ce qui
/// arrive :
///
///   PageLoader.rows()    une liste de gens — rond d'avatar et deux lignes.
///                        Demandes, profils enregistrés, vues, bloqués.
///   PageLoader.profile() un profil — la photo en fond et le panneau qui
///                        monte, aux bonnes places.
///   PageLoader()         l'indicateur, pour ce qui n'a pas de forme connue.
///
/// Quand on connaît la forme de ce qui arrive, on la dessine en gris : la
/// page ne saute pas au moment où les vraies données se posent, et l'attente
/// paraît plus courte parce qu'elle est déjà habitée. L'indicateur reste le
/// bon choix pour une ACTION en cours (un bouton qui soumet, une vidéo qui
/// se remplit) : là, il n'y a pas de forme à annoncer.
class PageLoader extends StatelessWidget {
  const PageLoader({super.key}) : _shape = _Shape.spinner, _count = 0;

  /// Une liste de gens : rond d'avatar, un nom, une ligne dessous.
  const PageLoader.rows({super.key, int count = 0})
      : _shape = _Shape.rows,
        _count = count;

  /// Un profil : la photo en fond, puis le panneau.
  const PageLoader.profile({super.key}) : _shape = _Shape.profile, _count = 0;

  final _Shape _shape;
  final int _count;

  @override
  Widget build(BuildContext context) => switch (_shape) {
        _Shape.spinner =>
          Center(child: CircularProgressIndicator(color: SC.accentFg)),
        _Shape.rows => _Rows(count: _count),
        _Shape.profile => const _Profile(),
      };
}

enum _Shape { spinner, rows, profile }

/// Un bloc gris qui respire. Le battement est volontairement lent et faible :
/// il dit « ça arrive » sans attirer l'œil. Il s'arrête tout seul si
/// l'appareil demande moins d'animations (Réduire les animations).
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 12,
    this.radius = 6,
    this.circle = false,
  });

  final double? width;
  final double height;
  final double radius;
  final bool circle;

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Respecte « Réduire les animations » : le bloc reste alors posé, sans
    // battement, ce qui remplit toujours son rôle d'annonce de la forme.
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = SC.light
        ? const Color(0xFF04123A)
        : const Color(0xFFFFFFFF);
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) {
        final a = (SC.light ? 0.05 : 0.07) + 0.04 * _c.value;
        return Container(
          width: widget.circle ? widget.height : widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: base.withValues(alpha: a),
            shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
            borderRadius:
                widget.circle ? null : BorderRadius.circular(widget.radius),
          ),
        );
      },
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows({required this.count});

  /// 0 = autant de lignes qu'il en tient dans la hauteur disponible. Un
  /// nombre fixe laissait la moitié basse de l'écran vide sur un grand
  /// téléphone, ce qui se lit comme une page cassée et pas comme une page
  /// qui charge.
  final int count;

  static const _rowHeight = 48.0 + 20.0; // avatar + marges verticales

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final n = count > 0
            ? count
            : c.maxHeight.isFinite
                ? (c.maxHeight / _rowHeight).ceil()
                : 8;
        return ListView.builder(
          // Rien à faire défiler : c'est un décor, pas une liste.
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          itemCount: n,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                const SkeletonBox(height: 48, circle: true),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Des largeurs inégales : une colonne parfaitement
                      // droite se lit comme un tableau, pas comme des gens.
                      SkeletonBox(width: 124 + (i.isEven ? 38 : 0), height: 13),
                      const SizedBox(height: 8),
                      SkeletonBox(width: 92 + (i.isOdd ? 46 : 0), height: 11),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Profile extends StatelessWidget {
  const _Profile();

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Column(
      children: [
        // La photo : elle occupe le haut, comme sur le vrai profil.
        Expanded(
          flex: 5,
          child: Padding(
            padding: EdgeInsets.only(top: top + 56, left: 14, right: 14),
            child: const SkeletonBox(height: double.infinity, radius: 24),
          ),
        ),
        // Le panneau qui monte. Il est REMPLI : sur le vrai profil cette
        // zone porte la bio et les centres d'intérêt, donc un grand vide
        // entre le nom et les boutons se lirait comme une page cassée.
        Expanded(
          flex: 4,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonBox(width: 182, height: 26),
                const SizedBox(height: 16),
                const SkeletonBox(width: 132, height: 12),
                const SizedBox(height: 10),
                const SkeletonBox(width: 208, height: 12),
                const SizedBox(height: 10),
                const SkeletonBox(width: 166, height: 12),
                const SizedBox(height: 20),
                // Les puces de centres d'intérêt.
                Row(
                  children: const [
                    SkeletonBox(width: 78, height: 30, radius: 15),
                    SizedBox(width: 8),
                    SkeletonBox(width: 104, height: 30, radius: 15),
                    SizedBox(width: 8),
                    SkeletonBox(width: 62, height: 30, radius: 15),
                  ],
                ),
                const Spacer(),
                Row(
                  children: const [
                    Expanded(child: SkeletonBox(height: 46, radius: 23)),
                    SizedBox(width: 12),
                    Expanded(child: SkeletonBox(height: 46, radius: 23)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
