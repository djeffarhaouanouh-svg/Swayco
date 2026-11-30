# Discover : pays fixes, une carte par écran (v1)

Fichiers : `lib/screens/discover_screen.dart`, `lib/widgets/discover_feed.dart`. Maquette : `reference/Swayco Discover Fil Propre 8c.dc.html` (390 × 844, barre levée et baissée).

## Problème (capture du 30/11)
La carte (362 × 449) est plus petite que la place disponible : à chaque arrêt, le bas de la carte précédente (boutons Message / ami / cœur) reste visible sous les bulles pays. Trop d'informations en haut.

## Règle
1. Les bulles pays et le filtre sont FIXES : aucune animation, aucun rangement au défilement.
2. La carte est agrandie pour occuper toute la place entre les pays et la barre du bas. Centrée à chaque arrêt avec 14 de marge, elle repousse la carte du dessus hors du champ.
3. La carte garde la même taille que la barre du bas soit levée ou baissée. Seule la barre se cache.

## discover_screen.dart
- Supprimer `_collapsed`, `_setCollapsed` et leurs usages (`_onScrollMoved`, `_onComposing`, `_loadFeed`, `_backToTop`).
- `_onScrollMoved` ne garde que la barre du bas :
```dart
if (y <= m.maxScrollExtent) {
  if (y > 40 && delta > 2 && m.maxScrollExtent > 200) { NavChrome.hideAuto(); }
  else if (y < 20 || delta < -2) { NavChrome.show(); }
}
NavChrome.showAfter(const Duration(seconds: 7));
```
- `build` : `final listTop = rowTop + _CountryRow.height;` et `const filterSize = 60.0;`. Les trois `AnimatedPositioned` (liste, pays, filtre) deviennent des `Positioned` ; pays : plus d'`IgnorePointer` ni d'`AnimatedOpacity` ; filtre : `top: rowTop + 6, left: 16`.
- `_FilterButton` : retirer `collapsed` et `AnimatedSize`, icône 30 px.
- `maxCardHeight` : la zone libre moins les marges et le débord des boutons :
```dart
final zone = MediaQuery.sizeOf(context).height
    - (rowTop + _CountryRow.height)      // sous les pays
    - (bottomSpace - 24);                // barre du bas (≈ 102)
maxCardHeight: zone - 2 * 14 - 27,       // 14 de marge de chaque côté, 27 = moitié des boutons
```
iPhone 844 : zone 568, carte 513. iPhone SE (667, pas de zone de sécurité) : headTop 24, rowTop 67, listTop 147, barre du bas 591 → 651 ; zone 444, carte 389 (≥ 380, donc le plancher ne coupe rien).

## discover_feed.dart
- Ne plus plafonner la carte à la hauteur naturelle 4:5 : remplacer
  `min(natural, widget.maxCardHeight)` par `widget.maxCardHeight` (garder `max(_kMinCardHeight, …)`). La photo se recadre (BoxFit.cover, alignement visage déjà en place).
- `_kTopPad = 14` (au lieu de 8) pour que la marge soit la même en haut et en bas.
- `FeedSnap` : vérifier que l'arrêt centre le bloc carte + boutons dans la zone (topPad 14, bottomInset = bottomSpace - 24). Il doit rester 14 au-dessus et 14 au-dessous, jamais plus : sinon un bout de carte réapparaît.

## Résultat attendu
- Sous les pays : uniquement la carte courante.
- Barre levée : la carte suivante est cachée derrière la barre. Barre baissée : seul un bord estompé de la carte suivante dépasse.
- iPhone SE : carte 347 × 389, même comportement. Sous 380 de zone (écrans plus petits que le SE), le plancher _kMinCardHeight = 380 s'applique et la carte suivante peut réapparaître d'un bord.

## À tester
iPhone 390 × 844, iPhone SE, Android avec encoche, clavier ouvert (la couche d'écriture n'est pas touchée).
