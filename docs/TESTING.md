# Tests

État au 2026-11-29 : **184 tests Flutter + 129 tests backend, tous verts.**

---

## 1. Lancer les tests

### Backend — simple

```bash
cd backend
node --test
```

129 tests, moins d'une seconde. Aucun secret, aucun réseau : les clients
Supabase et les fournisseurs sont injectés en double.

### Flutter — un seul SDK

```bash
flutter test
```

Le projet tourne désormais entièrement en **3.47.1** : machine de dev, CI et
builds de release. Plus de worktree épinglé.

> **Historique, utile si tu retombes dessus sur une vieille branche.** Le
> projet était bloqué en 3.41.2 parce que `livekit_client 2.7.0` ne compilait
> pas sur Dart 3.13. Les deux SDK coexistaient donc, et se polluaient par
> `build/unit_test_assets/`, régénéré par le dernier qui avait tourné : le
> 3.47 y plaçait un shader au format v2 que le moteur 3.41.2 refusait
> (« Unsupported runtime stages format version. Expected 1, got 2 »), et des
> tests sans rapport échouaient. `livekit_client 2.14.0` a levé le blocage ;
> le piège a disparu avec le second SDK.
>
> Si un `flutter test` échoue un jour sur un shader, le remède reste
> `rm -rf build/unit_test_assets`.

### Tests d'intégration (sur appareil)

```powershell
.\test-all.ps1                                 # boot + connexion
.\test-all.ps1 -Email you@x.com -Password pw   # + parcours authentifiés
```

Ils ont besoin d'un émulateur ou d'un téléphone branché, et lisent `.env` pour
en faire des `--dart-define` (l'app ne lit aucune configuration au runtime).
Sans identifiants de test, la suite authentifiée **est sautée** et le run reste
vert — à savoir, pour ne pas croire qu'elle a passé.

## 2. Ce qui est couvert

### Backend — la couverture est bonne

| Fichier | Ce qu'il garde |
|---|---|
| `auth_gate.test.js` | 30 tests : appartenance au salon d'appel, mode tolérant / strict, jeton invalide refusé même en mode tolérant, respect du blocage, plafond par expéditeur |
| `voice_transcribe.test.js` | propriété du fichier, refus d'une URL hors du dossier de l'expéditeur, non-répétition, repli entre fournisseurs |
| `revenuecat.test.js` | entitlements, idempotence, sandbox vs production |
| `ai_agents.test.js` | le plus gros fichier de tests du projet |
| `engagement.test.js`, `notify_hold.test.js`, `notify_anonymous.test.js` | notifications différées et anonymes |

Ce ne sont pas des tests de façade : ils vérifient les **autorisations** et les
conséquences métier. C'est `voice_transcribe.test.js` (« only the sender can
transcribe ») qui m'a fait corriger une conclusion fausse pendant l'audit — je
croyais la route ouverte.

**Pourquoi le backend est mieux testé que l'app :** ses modules reçoivent leur
client en paramètre (`transcribeVoiceMessage({ sb, uid, … })`,
`resolveCaller(req, { sb })`). C'est la seule raison. Rien d'autre ne les rend
plus testables.

### Flutter — 30 fichiers, surtout des widgets

Bien couvert : les composants d'interface (navigation auto-masquée, bulles,
réactions, vocaux, carte Discover), les fonctions pures (formats de nombres,
pays, variantes de portugais), et depuis cette passe :

| Fichier | Ce qu'il garde |
|---|---|
| `widget_test.dart` | **le démarrage** : sans session on s'arrête sur `LoginScreen`, `RootShell` n'est jamais monté. La porte d'authentification. |
| `profile_columns_test.dart` | `email` ne revient jamais dans les colonnes demandées, et les colonnes indispensables y sont |
| `error_reporter_test.dart` | aucune donnée privée dans un rapport d'erreur, déduplication du flot |

### La vraie lacune `[NON FAIT]`

**Les services de `lib/services/` sont presque sans tests.** `ProfileApi`,
`ChatApi`, `FriendshipApi` sont des classes à membres statiques qui appellent
`Supabase.instance.client` directement : il n'y a pas de point d'injection.

Ce n'est pas un oubli de paresse, c'est une conséquence de l'architecture
(voir `docs/ARCHITECTURE.md` § 2). La correction est de faire passer le client
en paramètre, service par service, **au moment où on touche l'un d'eux** — un
chantier séparé « on rend tout testable » coûterait cher et casserait du code
qui marche.

Zones à risque sans filet, par ordre de gravité :

1. **l'envoi de message** (`ChatApi.send`) — repli sur colonnes optionnelles,
   auto-réparation de la ligne `profiles` ;
2. **le fil Discover** (`ProfileApi.discoverFeed`) — mélange, plafonds,
   exclusions ;
3. **le cycle de l'appel** (`CallLauncher`, `IncomingCallApi`) — le plus
   fragile du projet, et le moins testable (WebRTC, CallKit, audio).

## 3. Écrire un test ici

**Les noms de tests sont en français**, comme le reste des commentaires
récents. Ils décrivent un comportement attendu, pas une fonction :
« sans session, le démarrage s'arrête sur la connexion », pas
« test \_buildHome ».

**Viser le comportement, pas les textes.** Le test de démarrage affirmait
`find.text('Calls')`. L'écran a été renommé, le test est resté rouge pendant
des mois, et une suite rouge en permanence ne signale plus rien. Préférer
`find.byType(LoginScreen)` : insensible à l'i18n et aux retouches de libellé.

**Un correctif vient avec son test de régression.** Il doit échouer avant, et
passer après. Exemple de cette passe : `profile_columns_test.dart` tombe si
`email` revient dans la liste des colonnes — c'est-à-dire si la fuite
d'adresses se réouvre.

**Ne jamais désactiver un test qui échoue.** S'il est périmé, le réécrire sur
le comportement actuel (ce qui a été fait pour `widget_test.dart`). S'il a
raison, corriger le code.

**Le piège du minuteur.** `main.dart` impose un splash de 3 s par un
`Future.delayed`. `pumpAndSettle()` ne l'épuise pas, et le test échoue en fin
de parcours sur « A Timer is still pending ». Il faut avancer le temps :

```dart
await tester.pumpWidget(const LiveKitTranslateApp());
await tester.pump(const Duration(seconds: 4));
await tester.pumpAndSettle();
```

## 4. Ce qu'aucun test ne couvre `[NON FAIT]`

Honnêtement, parce que croire le contraire est pire que de le savoir :

- **Les policies RLS.** `supabase/tests/` ne contient qu'un fichier,
  `0097_engaged_user.test.mjs`, qui teste une fonction précise — aucune policy
  n'est couverte, et rien ne tourne en CI. Surtout : les règles réelles de la
  base ne sont pas celles des fichiers de migration, donc un test écrit d'après
  les fichiers ne prouverait rien. Seule une requête `pg_policies` dit la
  vérité (voir `supabase/README.md`).
- **Le pipeline d'appel de bout en bout.** Un appel réel dans les deux sens,
  avec traduction, ne se teste qu'à la main, sur deux téléphones.
- **Les achats.** Aucun achat réel n'a été déclenché. `revenuecat.test.js`
  teste le traitement d'un webhook, pas le parcours de paiement.
- **Les notifications push.** Leur arrivée dépend de la configuration APNs /
  FCM, pas du code.
- **Le rendu visuel.** Aucun test de capture d'écran.
