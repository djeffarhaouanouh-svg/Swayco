import 'profile_api.dart';

/// Les profils déjà lus pendant cette session, gardés en mémoire.
///
/// Sans lui, chaque écran qui montre quelqu'un redemandait son profil au
/// réseau avant de pouvoir peindre son prénom et sa photo : ouvrir un fil
/// depuis la liste — qui venait pourtant d'afficher ce même profil — laissait
/// l'en-tête vide le temps d'un aller-retour.
///
/// Un cache d'AFFICHAGE, jamais une source de vérité : celui qui s'en sert
/// peint tout de suite ce qu'il y trouve, puis relit le profil comme avant et
/// remplace. Rien de sensible à la fraîcheur ne se décide ici — la présence se
/// calcule sur `last_seen`, une date absolue, donc un profil périmé se lit
/// « hors ligne », jamais « en ligne » à tort.
abstract final class ProfileCache {
  /// Au-delà, les plus anciennement lus tombent (un Map Dart garde l'ordre
  /// d'insertion). Assez grand pour tenir un paquet Discover entier (400
  /// cartes) SANS chasser mon propre profil ni les personnes à qui j'écris.
  static const int _kMax = 1000;

  static final Map<String, RemoteProfile> _byId = {};

  /// Les ids dont on tient un profil COMPLET (lu avec toutes ses colonnes).
  /// Un instantané partiel ne doit jamais écraser un profil complet.
  static final Set<String> _full = {};

  static RemoteProfile? get(String id) => id.isEmpty ? null : _byId[id];

  /// Le même, mais seulement s'il a été lu EN ENTIER : pour qui a besoin de
  /// colonnes que l'instantané partiel n'a pas (pays rêvé, centres d'intérêt).
  static RemoteProfile? getFull(String id) =>
      _full.contains(id) ? _byId[id] : null;

  /// Range un profil lu en entier.
  static void put(RemoteProfile p) {
    if (p.id.isEmpty) return;
    _byId.remove(p.id);
    _byId[p.id] = p;
    _full.add(p.id);
    _trim();
  }

  static void putAll(Iterable<RemoteProfile> ps) {
    for (final p in ps) {
      put(p);
    }
  }

  /// Range un profil PARTIEL (l'instantané de la liste au lancement) : il ne
  /// sert que si rien de mieux n'est connu.
  static void putPartial(RemoteProfile p) {
    if (p.id.isEmpty || _full.contains(p.id)) return;
    _byId.remove(p.id);
    _byId[p.id] = p;
    _trim();
  }

  static void _trim() {
    while (_byId.length > _kMax) {
      final oldest = _byId.keys.first;
      _byId.remove(oldest);
      _full.remove(oldest);
    }
  }

  /// À la déconnexion : rien d'un compte ne doit rester pour le suivant.
  static void clear() {
    _byId.clear();
    _full.clear();
  }
}
