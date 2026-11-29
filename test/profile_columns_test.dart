import 'package:flutter_test/flutter_test.dart';

import 'package:livekit_translate/services/profile_api.dart';

/// Garde la liste de colonnes qui empêche la fuite des e-mails.
///
/// Contexte : la policy réelle de la base est
/// `profiles_select_authed … using (true)` pour le rôle `authenticated`, et la
/// table porte une colonne `email`. Tout compte connecté pouvait donc
/// moissonner l'adresse de toute la base. Le correctif est un
/// `revoke select (email)` côté base (migration 0103) — mais un revoke de
/// colonne fait échouer `select=*`, donc le client doit nommer ses colonnes.
///
/// Ces tests tiennent les deux bouts : `email` absente, et la liste
/// exploitable. Un `select()` nu qui reviendrait dans `profile_api.dart`
/// casserait l'app contre la base corrigée ; ici on protège au moins la
/// constante qui le remplace.
void main() {
  List<String> cols() => RemoteProfile.columns
      .split(',')
      .map((c) => c.trim())
      .where((c) => c.isNotEmpty)
      .toList(growable: false);

  test('la liste ne demande PAS email', () {
    // Le test qui compte. S'il tombe, la fuite est réouverte.
    expect(
      cols(),
      isNot(contains('email')),
      reason: 'email est lisible par tout compte connecté : ne jamais la '
          'demander, et ne jamais revenir à un select() nu',
    );
  });

  test('emojis et display_name_changed_at restent absentes', () {
    // Incident réel, 2026-11-29 : ces deux colonnes figuraient dans la liste,
    // leurs migrations existent au dépôt, mais n'ont JAMAIS été appliquées en
    // production. Un select() nu les ignorait en silence ; une liste nommée
    // qui les cite fait échouer TOUTE la requête en 400 — Discover entier est
    // tombé en production le temps du correctif.
    //
    // Un test local ne peut jamais garantir qu'une colonne existe en base
    // réelle : les migrations de ce dépôt ne sont pas la source de vérité
    // (voir supabase/README.md). Ce test documente le piège plutôt que de
    // prétendre le résoudre. Avant de réintroduire l'une de ces colonnes,
    // vérifier contre la base réelle :
    //   curl ".../rest/v1/profiles?select=emojis&limit=0" -H "apikey: ..."
    for (final pending in ['emojis', 'display_name_changed_at']) {
      expect(
        cols(),
        isNot(contains(pending)),
        reason: '$pending : vérifier qu\'elle existe en base AVANT de la '
            'réajouter (migration non appliquée au 2026-11-29)',
      );
    }
  });

  test('aucune colonne sensible ne se glisse dans la liste', () {
    // `email_notifications` est un booléen de préférence, pas une adresse :
    // il a sa place. On vise les colonnes qui porteraient une donnée
    // d'identification directe.
    for (final banned in ['email', 'phone', 'password', 'email_unsub_token']) {
      expect(cols(), isNot(contains(banned)), reason: '$banned n\'a rien à faire ici');
    }
  });

  test('la liste est exploitable telle quelle par PostgREST', () {
    final list = cols();
    expect(list, isNotEmpty);
    // Pas de doublon : PostgREST ne s'en plaint pas, mais c'est le signe d'une
    // fusion mal faite.
    expect(list.toSet().length, list.length, reason: 'colonne en double');
    // Noms de colonnes Postgres : minuscules, chiffres, underscores.
    for (final c in list) {
      expect(
        RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(c),
        isTrue,
        reason: '"$c" n\'est pas un nom de colonne valide',
      );
    }
  });

  test('les colonnes dont l\'app ne peut pas se passer sont présentes', () {
    // Un oubli ici ne lèverait pas d'exception : le champ arriverait nul et la
    // fonctionnalité disparaîtrait en silence. D'où cette liste minimale.
    const essential = [
      'id', 'handle', 'display_name', 'language',
      'avatar_url', 'discover_photo_url', 'photos',
      'is_pro', 'subscription_tier',   // paywall
      'is_ai', 'is_verified',          // badges et filtrage du fil
      'country', 'gender',             // Discover
      'hide_online_status', 'last_seen', // présence
    ];
    for (final c in essential) {
      expect(cols(), contains(c), reason: '$c manque : fonctionnalité muette');
    }
  });

  test('fromMap lit bien les colonnes annoncées', () {
    // Preuve que la liste et le constructeur parlent de la même chose : on
    // fabrique une ligne à partir de la liste et on vérifie que les valeurs
    // ressortent, au lieu d'être ignorées.
    final row = <String, dynamic>{
      for (final c in cols()) c: null,
      'id': 'abc-123',
      'handle': 'lia-7f21',
      'display_name': 'Lia',
      'language': 'fr',
      'is_pro': true,
      'photos': <String>['https://example.test/1.jpg'],
    };
    final p = RemoteProfile.fromMap(row);
    expect(p.id, 'abc-123');
    expect(p.handle, 'lia-7f21');
    expect(p.displayName, 'Lia');
    expect(p.language, 'fr');
    expect(p.isPro, isTrue);
    expect(p.photos, hasLength(1));
  });
}
