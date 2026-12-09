import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/services/profile_api.dart';
import 'package:livekit_translate/services/profile_cache.dart';

/// Le cache d'affichage des profils (voir [ProfileCache]).
void main() {
  setUp(ProfileCache.clear);

  RemoteProfile profile(String id, String name, {String bio = ''}) =>
      RemoteProfile.fromMap({
        'id': id,
        'handle': name.toLowerCase(),
        'display_name': name,
        'avatar_url': 'https://example.test/$id.jpg',
        'bio': bio,
      });

  test('un profil inconnu rend null', () {
    expect(ProfileCache.get('personne'), isNull);
    expect(ProfileCache.get(''), isNull);
  });

  test('un profil rangé se relit, le plus récent gagne', () {
    ProfileCache.put(profile('a', 'Lia'));
    ProfileCache.put(profile('a', 'Lia M.'));
    expect(ProfileCache.get('a')!.displayName, 'Lia M.');
  });

  test("un instantané partiel n'écrase jamais un profil complet", () {
    ProfileCache.put(profile('a', 'Lia', bio: 'Paris'));
    ProfileCache.putPartial(profile('a', 'Lia'));
    expect(ProfileCache.get('a')!.bio, 'Paris');
  });

  test('un instantané partiel sert quand rien de mieux n\'est connu', () {
    ProfileCache.putPartial(profile('a', 'Lia'));
    expect(ProfileCache.get('a')!.displayName, 'Lia');
    // Puis le profil complet le remplace.
    ProfileCache.put(profile('a', 'Lia', bio: 'Paris'));
    expect(ProfileCache.get('a')!.bio, 'Paris');
  });

  test('clear ne laisse rien du compte précédent', () {
    ProfileCache.put(profile('a', 'Lia'));
    ProfileCache.clear();
    expect(ProfileCache.get('a'), isNull);
    // Et un partiel peut de nouveau s'y poser.
    ProfileCache.putPartial(profile('a', 'Lia'));
    expect(ProfileCache.get('a'), isNotNull);
  });

  test('plafonné : les plus anciens tombent, les derniers restent', () {
    for (var i = 0; i < 1050; i++) {
      ProfileCache.put(profile('id-$i', 'P$i'));
    }
    expect(ProfileCache.get('id-0'), isNull);
    expect(ProfileCache.get('id-1049'), isNotNull);
  });

  test('un paquet Discover entier ne chasse ni moi ni mes conversations', () {
    // Mon profil et quelqu'un à qui j'écris, lus au démarrage…
    ProfileCache.put(profile('moi', 'Moi'));
    ProfileCache.put(profile('amie', 'Lia'));
    // … puis le fil Discover range ses 400 cartes.
    ProfileCache.putAll([
      for (var i = 0; i < 400; i++) profile('carte-$i', 'C$i'),
    ]);
    expect(ProfileCache.getFull('moi'), isNotNull);
    expect(ProfileCache.getFull('amie'), isNotNull);
    expect(ProfileCache.getFull('carte-0'), isNotNull);
  });

  test('getFull ne rend qu\'un profil lu en entier', () {
    ProfileCache.putPartial(profile('a', 'Lia'));
    // L'instantané partiel se lit avec get, pas avec getFull : une page de
    // profil ne doit pas s'ouvrir à moitié vide.
    expect(ProfileCache.get('a'), isNotNull);
    expect(ProfileCache.getFull('a'), isNull);
    ProfileCache.put(profile('a', 'Lia', bio: 'Paris'));
    expect(ProfileCache.getFull('a')!.bio, 'Paris');
    // Et après un clear, il ne reste rien de « complet ».
    ProfileCache.clear();
    ProfileCache.putPartial(profile('a', 'Lia'));
    expect(ProfileCache.getFull('a'), isNull);
  });
}
