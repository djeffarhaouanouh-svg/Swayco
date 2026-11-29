# Swayco — Audit technique

**Date :** 2026-11-29
**Périmètre de cette passe :** cartographie du dépôt + audit de sécurité
(Phases 1 et 4 de la mission). Les phases 2, 3, 5 à 10 ne sont **pas**
couvertes par ce document pour l'instant.

**Règle de lecture :** chaque constat porte une mention explicite
`[CONFIRMÉ]`, `[À VÉRIFIER]` ou `[NON TESTÉ]`. Rien dans ce document n'est
présenté comme vérifié si je ne l'ai pas réellement exécuté.

---

## 1. Architecture réelle

Monorepo unique contenant quatre livrables distincts :

| Composant | Emplacement | Techno |
|---|---|---|
| Application mobile + web | `lib/` (289 fichiers Dart) | Flutter 3.41.2 (contrainte, cf. `CLAUDE.md`) |
| Backend HTTP | `backend/` (23 fichiers JS) | Node.js / Express, déployé sur Railway via `/Dockerfile` |
| Base de données | `supabase/migrations/` (106 fichiers `.sql`) | Supabase / PostgreSQL |
| Console admin | `admin/` | scripts Node + pages |

Organisation de `lib/` : `config/`, `screens/`, `services/`, `swayco/`
(pipeline d'appel et de traduction), `theme/`, `widgets/`.

### Dépendances critiques identifiées

- **`lib/services/app_strings.dart` — 1 009 Ko.** Source de vérité i18n sur
  12 langues. Tout ajout de chaîne traverse ce fichier.
- **`backend/server.js` — 140 Ko, 24 routes HTTP.** Monolithe qui porte à la
  fois les jetons d'appel, la traduction, la TTS, les notifications push et
  Stripe. C'est le point de défaillance unique du produit.
- **`lib/services/call_launcher.dart`** → `token_api.dart` →
  `POST /livekit/token`. Chaîne d'établissement d'appel.
- Le pipeline d'appel (`lib/swayco/`) est documenté dans `CLAUDE.md` comme
  fragile et volontairement figé (STT Apple natif → DeepSeek → TTS iPhone).
  À ne pas toucher dans le cadre d'un audit.

### Fichiers hors architecture

La racine contient ~90 dossiers `implementation_*`, `globe_*`, `popup_*`,
etc., et une vingtaine de `build*.log`. Ce sont des livrables de design et
des artefacts, pas du code applicatif. Ils gonflent le dépôt et noient la
structure réelle, mais ne présentent aucun risque fonctionnel.

---

## 2. Gestion des secrets — état sain `[CONFIRMÉ]`

C'est le point le plus solide du projet, et il mérite d'être dit.

La racine contient des secrets réels : trois `AuthKey_*.p8` (APNs), un
`SubscriptionKey_*.p8` (App Store Connect), deux
`swayco-bfe93-firebase-adminsdk-*.json` (admin Firebase complet), un
`client_secret_*.json` (OAuth Google), `.env.local` (clés DeepSeek et FAL).

**Vérifications effectuées :**

- `git ls-files` → aucun de ces fichiers n'est suivi.
- Balayage des **1 254 chemins ayant existé dans tout l'historique**
  (`git log --all --name-only`) → aucun secret n'a jamais été commité.
- Le `.gitignore` couvre nommément chaque famille (`*.p8`,
  `*-firebase-adminsdk-*.json`, `client_secret_*.json`, `*.jks`,
  `key.properties`), avec le motif de l'exclusion en commentaire.
- `dart_defines.env` **est** suivi, et c'est correct : il ne contient que la
  clé `sb_publishable_…` et des identifiants clients Google, c'est-à-dire des
  valeurs publiques par conception.

**Conclusion : aucune rotation de clé n'est nécessaire.** Aucune clé
privilégiée n'est embarquée dans le client Flutter.

---

## 3. Vulnérabilités

### CRITIQUE-1 — Écoute d'un appel privé par un tiers non authentifié `[CONFIRMÉ]`

**Fichiers :** `backend/server.js:615` (`POST /livekit/token`),
`lib/services/call_launcher.dart:67` (`roomNameFor`),
`lib/services/token_api.dart:91`.

**Le problème.** La route qui délivre les jetons LiveKit n'effectue
**aucune vérification d'identité**. Lecture du handler (`server.js:615-667`) :
elle applique un rate-limit (`_limToken`, 600 req/min), valide la forme du
nom de salon et de l'identité, puis signe un jeton. Une signature HMAC est
exigée, mais **uniquement** pour les salons préfixés `guest-` (ligne 632).
Les salons d'appel normaux `call-*` ne sont pas couverts.

Le jeton émis porte `roomJoin: true`, `canPublish: true`,
`canSubscribe: true` (lignes 653-658), et l'`identity` est **celle fournie
par l'appelant**, sans contrôle.

**Pourquoi c'est exploitable.** Le nom de salon n'est pas un secret : il est
déterministe. `call_launcher.dart:67-74` :

```dart
static String roomNameFor(String idA, String idB) {
  final a = idA.replaceAll('-', '');
  final b = idB.replaceAll('-', '');
  final aShort = a.substring(0, a.length.clamp(0, 12));
  final bShort = b.substring(0, b.length.clamp(0, 12));
  final pair = [aShort, bShort]..sort();
  return 'call-${pair[0]}-${pair[1]}';
}
```

Le salon vaut `call-<12 hex de A>-<12 hex de B>`, trié. Les entrées sont les
`profiles.id` des deux interlocuteurs — des valeurs que tout client obtient
en retour de `discover_feed()` et dans les lignes `messages`.

**Chaîne d'exploitation :** récupérer deux `profiles.id` → calculer le nom de
salon → `POST /livekit/token` sans aucun en-tête d'authentification →
recevoir un jeton `canSubscribe` → rejoindre et écouter la conversation.
Faisable avec un simple `curl`, sans compte et sans l'application.

**Conséquences.** Écoute d'appels privés par un tiers ; usurpation
d'identité dans un appel (`identity` libre) ; consommation illimitée de
minutes LiveKit sur le compte du propriétaire.

**Je n'ai pas exécuté cette exploitation.** Rejoindre un salon reviendrait à
écouter une conversation réelle d'utilisateur. Le constat repose sur la
lecture du code des trois fichiers cités, qui suffit à l'établir.

**Correction recommandée** — et sa contrainte : `token_api.dart:91-104`
envoie `headers: const {'Content-Type': 'application/json'}`, donc **aucun
JWT**. Le correctif est double : (a) le client joint son JWT Supabase ;
(b) le backend le vérifie via le helper existant et exige que l'id de
l'appelant soit **l'une des deux moitiés du nom de salon**.

> **Contrainte de déploiement :** rendre le JWT obligatoire côté backend
> casse instantanément toutes les versions déjà installées. Il faut un
> déploiement en deux temps — backend qui accepte et journalise l'absence de
> JWT, puis exigence une fois les clients à jour.

> **⚠️ CETTE SECTION EST PÉRIMÉE — relevé `pg_policies` du 2026-11-29.**
>
> Les policies ouvertes décrites ci-dessous **ne sont pas en production**. Les
> messages privés sont correctement protégés. Mon alerte était excessive, et
> fondée sur des fichiers de migration en retard sur la base réelle.
>
> Ce qui est réellement confirmé, à la place : `profiles.email` est lisible par
> tout compte connecté, et le destinataire d'un message peut en réécrire le
> texte. Lire **`docs/SECURITY.md` § 4**, qui fait foi. La section ci-dessous
> est conservée pour garder la trace du raisonnement et de son erreur.

### CRITIQUE-2 — Policies RLS permissives dans les migrations `[INFIRMÉ EN BASE]`

**Fichiers :** `supabase/migrations/0001_messages.sql:23-31`,
`0002_profiles_friendships.sql:33-43` et `:70-71`.

Le schéma déclaré contient, et n'a jamais révisé :

```sql
create policy "anon_read_messages"   on public.messages  for select using (true);
create policy "anon_insert_messages" on public.messages  for insert with check (true);
create policy "anon_read_profiles"   on public.profiles  for select using (true);
create policy "anon_insert_profiles" on public.profiles  for insert with check (true);
create policy "anon_update_profiles" on public.profiles  for update using (true);
create policy "anon_all_friendships" on public.friendships for all using (true) with check (true);
```

`0001_messages.sql:4-5` et `:22` portent d'ailleurs leur propre TODO
(« tighten when proper auth is added »), et `0004_profile_email.sql:3-8`
documente explicitement le risque après avoir ajouté la colonne `email` :

> « Adding the email here means anyone with the anon key can scrape every
> email. »

Si ces policies sont actives, les conséquences sont : lecture de **tous les
messages privés** de la base, scraping de **tous les emails** et données
personnelles, et surtout `anon_update_profiles using (true)` qui autorise la
**modification de n'importe quel profil** par n'importe qui.

**Point important sur Postgres :** `0092_group_messages_read.sql:33` ajoute
une policy `messages_select_group_member`. Plusieurs policies SELECT
permissives se combinent en **OU**, jamais en ET. Ajouter une policy
restrictive ne restreint donc rien tant que `using (true)` subsiste.

**Pourquoi ce constat n'est pas classé CONFIRMÉ.** J'ai sondé la base de
production en lecture seule avec la clé publiable, en ne demandant que des
compteurs (aucun contenu extrait) :

| Table | Réponse |
|---|---|
| `messages` | `200`, `[]`, count `0` |
| `profiles` | `200`, `[]`, count `0` |
| `friendships` | `200`, `[]`, count `0` |
| `reports` | `200`, `[]`, count `0` |
| `analytics_events` | `200`, `[]`, count `0` |

Un refus RLS renvoie `200` avec un ensemble vide, pas une erreur. Le rôle
**`anon` n'obtient donc aucune ligne** : la base réelle est plus restrictive
que ses migrations.

**Conséquence méthodologique majeure : les fichiers de migration ne sont pas
la source de vérité du schéma.** Les migrations sont appliquées manuellement
dans l'éditeur SQL Supabase et certaines ne l'ont jamais été. Tout audit
SQL fondé sur ces fichiers seuls est donc non concluant.

**Ce qui reste à vérifier, et qui est le vrai risque :** le rôle
`authenticated` est distinct de `anon`, et une policy `using (true)` sans
clause `TO` s'applique **aussi** à lui. Le scénario dangereux pour une app
sociale n'est pas l'anonyme, c'est l'utilisateur connecté — un compte
trivial à créer — qui lirait les messages de tous les autres. Ce test
demande soit la liste réelle des policies, soit un compte de test.

### CRITIQUE-3 — Envoi de notifications push arbitraires à n'importe quel utilisateur `[CONFIRMÉ]`

**Fichier :** `backend/server.js:2462-2482` (`POST /api/notify`).

Lecture complète du handler : il n'y a **aucune vérification d'identité**.
La seule validation est `if (!recipientUid || !title)`. Tout le reste vient
du corps de la requête, sous contrôle de l'appelant :

```js
app.post('/api/notify', _limLite, async (req, res) => {
  const { recipientUid, title, body, type, data, image, ... } = req.body || {};
  if (!recipientUid || !title) return res.status(400)...
  const out = await notifyUser(recipientUid, payload);
```

Rien n'établit que l'appelant est l'expéditeur légitime, ni qu'il a le droit
d'écrire à `recipientUid`. Les `profiles.id` étant connus de tout client via
`discover_feed()`, un tiers peut adresser **n'importe quel utilisateur**.

**Conséquences.** Hameçonnage à grande échelle : la notification s'affiche
avec l'icône et le nom de Swayco, donc avec toute la crédibilité de
l'application (« Votre compte va être suspendu, confirmez ici »).
Harcèlement ciblé d'un utilisateur précis. Le champ `data` est également
libre, ce qui peut piloter la navigation interne du client — à vérifier côté
Flutter, non fait dans cette passe.

Le rate-limit `_limLite` vaut 120 req/min **par IP** : il ne limite pas
l'accès, seulement le débit depuis une adresse donnée.

Contre-exemple utile dans le même fichier : `/api/notify-official`
(ligne 2488) exige, lui, un en-tête `x-broadcast-secret`. La protection
existe donc déjà dans le projet — elle n'a simplement pas été appliquée à
`/api/notify`.

### ÉLEVÉ-1 — Routes de traduction sans authentification `[CONFIRMÉ]`

**Fichier :** `backend/server.js`.

> **Correction par rapport à ma première rédaction.** J'avais écrit que les
> routes de transcription vocale étaient ouvertes. C'est **faux** : elles
> sont protégées. Mon inventaire initial ne cherchait que les appels du
> helper `egressCallerEmail()` et avait manqué `stripeAuthUserId()`, importé
> de `stripe.js` sous un alias (`server.js:18`). Les tests backend
> (« only the sender can transcribe ») m'ont mis sur la piste.

Inventaire exact des gardes d'authentification (`server.js`) :

| Route | Garde |
|---|---|
| `/invite/create` | `stripeAuthUserId` (677) ✅ |
| `/livekit/egress/*` | `egressCallerEmail` (725, 740, 765) ✅ |
| `/messages/voice/transcribe` | `stripeAuthUserId` (2379) ✅ |
| `/profile/voice-intro/transcribe` | `stripeAuthUserId` (2404) ✅ |
| `/api/stripe/checkout` · `/portal` | `stripeAuthUserId` (2428, 2446) ✅ |
| `/api/notify-official` | `x-broadcast-secret` (2489) ✅ |
| `/api/notify-online-broadcast` | secret (2659) ✅ |
| `/internal/ai-catchup` | clé `service_role` (3261) ✅ |
| **`/livekit/token`** | **aucune** → CRITIQUE-1 |
| **`/api/notify`** | **aucune** → CRITIQUE-3 |
| **`/translation/text`** (987) | **aucune** |
| **`/translation/fix`** (1928) | **aucune** |
| **`/translation/suggest`** (1215) | **aucune** |
| **`/translation/tts`** (2133) | **aucune** |
| **`/translation/realtime/session`** (864) | **aucune** |

Les cinq routes `/translation/*` appellent DeepSeek, OpenAI ou Grok avec les
clés du propriétaire. Un tiers peut s'en servir comme passerelle de
traduction et de synthèse vocale gratuite, facturée au propriétaire. Les
rate-limits (`server.js:455-463`, 30 à 120 req/min) sont par IP : ils
limitent le débit, pas l'accès.

Gravité ÉLEVÉ et non CRITIQUE parce que l'impact est financier et
plafonné par les quotas des fournisseurs, sans fuite de données
d'utilisateurs.

### MOYEN-1 — CORS permissif `[CONFIRMÉ]`

`backend/server.js:466` → `app.use(cors())`, soit `Access-Control-Allow-Origin: *`
sur toutes les routes. Combiné aux routes non authentifiées ci-dessus,
n'importe quelle page web peut piloter l'API depuis le navigateur d'un
visiteur.

### MOYEN-2 — Numéros de migration en double `[CONFIRMÉ]`

Quatre collisions : `0030` (`notification_targets_ios_voip` /
`profile_emojis`), `0045` (`drop_missions` / `push_token_single_owner`),
`0072` (`ai_levels` / `country_counts`), `0097` (`activity_signal_signed` /
`engaged_user`).

L'ordre d'application de deux fichiers de même numéro est indéterminé. Avec
une application manuelle, c'est aussi une source d'oubli — et on a vu
ci-dessus que des migrations n'ont pas été appliquées.

---

## 4. Points positifs vérifiés

À ne pas défaire :

- **Hygiène des secrets** — section 2. Historique Git propre.
- **Chemin monétaire Boost** (`0059_boost.sql`) — correctement conçu :
  `grant_boost()` est révoquée à `public`, `anon` et `authenticated`, et
  accordée au seul `service_role` (lignes 84-86) ; `profiles.boosted_until`
  est protégée par le trigger `protect_boosted_until()` qui annule toute
  écriture hors `service_role` (lignes 19-39) ; `boost_purchases` a une clé
  primaire sur `transaction_id`, donc une redélivrance de webhook ne crédite
  pas deux fois (lignes 65-67).
- **RLS activée sur les 38 tables** créées dans les migrations.
- **`SET search_path` présent sur les 61 fonctions `SECURITY DEFINER`** —
  l'absence de cette clause est un vecteur classique d'élévation de
  privilèges ; aucune ne l'omet.
- **Tests existants** : 27 fichiers dans `test/`, 5 fichiers `*.test.js`
  côté backend. Non exécutés dans cette passe.

---

## 5. Tests et garde-fous automatiques `[EXÉCUTÉS]`

Personne n'avait lancé ces suites. Voici les résultats réels.

### Backend — sain

```
cd backend && node --test
→ tests 99 | pass 99 | fail 0 | duration 851 ms
```

Et ce ne sont pas des tests creux : ils couvrent les autorisations
(« only the sender can transcribe », « refuses an audio url outside the
sender's own folder »), les échecs fournisseurs, les doubles exécutions.
C'est cette suite qui m'a fait corriger mon constat ÉLEVÉ-1.

### Flutter — 1 échec, et un piège d'outillage

Référence réelle, avec le SDK 3.41.2 des releases :

```
flutter test  →  163 pass, 1 fail
```

**Le seul échec est un test périmé**, pas un bug produit.
`test/widget_test.dart:19-20` est un vestige de l'époque où le projet était
une démo LiveKit :

```dart
expect(find.text('Calls'), findsOneWidget);
expect(find.text('Join a room'), findsOneWidget);
```

Ces deux écrans n'existent plus. Le test ne vérifie donc plus rien
d'existant. **Conséquence réelle : `flutter test` sort en code non nul en
permanence, donc il ne sert plus de garde-fou** — impossible de distinguer
une nouvelle régression de l'échec habituel. C'est exactement le problème
que tu décris dans la mission.

À réécrire pour qu'il affirme le démarrage **actuel**, pas à supprimer.

### Le piège des deux SDK `[CONFIRMÉ par expérience]`

En plus de l'échec ci-dessus, j'ai d'abord observé 3 échecs. Les 2 autres
n'étaient pas des bugs non plus, et la cause mérite d'être documentée car
elle fera perdre du temps à chaque fois.

Observation : `night_call_dialog_test.dart` et `nav_auto_hide_test.dart`
échouaient sur 3.41.2 avec

```
Asset 'shaders/ink_sparkle.frag' manifest could not be decoded:
Unsupported runtime stages format version. Expected 1, got 2.
```

Expérience menée :

| Étape | Résultat |
|---|---|
| Les 2 tests sur 3.41.2 | **échec** (shader v2) |
| Les mêmes sur 3.47 global | **16 pass** |
| `rm -r build/unit_test_assets` puis 3.41.2 | **16 pass** |

**Cause établie :** `build/unit_test_assets/` est régénéré par le dernier SDK
qui a tourné. Le 3.47 y écrit un shader au format v2 ; le moteur 3.41.2
n'accepte que v1 et casse. Les deux SDK se polluent via le même dossier
`build/`.

Et la réciproque est vraie : sur le 3.47 global, les tests qui importent
LiveKit **ne compilent pas du tout** —
`livekit_client-2.7.0/lib/src/participant/local.dart:379` :
« Property 'videoCodec' cannot be accessed on 'VideoPublishOptions?' ».
C'est précisément l'incompatibilité que décrit `CLAUDE.md`.

**Donc aucune des deux commandes ne donne de suite verte**, et chaque SDK
casse des tests différents. À retenir : lancer les tests avec le 3.41.2,
après `rm -r build/unit_test_assets` si un 3.47 est passé entre-temps.

### Analyse statique — le code applicatif est propre

```
flutter analyze (3.41.2) → 565 issues : 531 error, 5 warning, 29 info
```

531 erreurs est alarmant au premier regard, mais la répartition change tout :

| Erreurs | Emplacement |
|---|---|
| 446 | `Three design directions for Swayco/` |
| 65 | `Three design directions for Sway/` |
| 9 | `implementation_guide_appel_anim_v1/` |
| 3 | `Cadre image drapeau intégré/` |
| 2+2+2 | `implementation_nav_masquable*/`, `tool/` |
| 2 | `splash_screen_animation.dart` (racine) |
| **0** | **`lib/`** |

**Zéro erreur dans le code de l'application.** Tout vient de dossiers de
livraison de design posés à la racine, étrangers au build.

`analysis_options.yaml:11-18` exclut bien `build/`, `android/`, `ios/`,
`web/`… mais pas ces dossiers. Résultat : `flutter analyze` est inutilisable
comme garde-fou, noyé sous 531 erreurs sans rapport avec l'app. Correctif
trivial : étendre la liste `exclude`.

### CI — aucun garde-fou `[CONFIRMÉ]`

`.github/workflows/` ne contient qu'un seul fichier, `ios-release.yml`. La
recherche de `flutter test`, `flutter analyze`, `node --test` et `npm test`
dans tous les workflows ne retourne **rien**.

Il n'existe donc aucune vérification automatique avant production. Les
99 tests backend et les 163 tests Flutter ne sont jamais exécutés par la CI.

---

## 6. Priorités

Sécurité d'abord, puis les garde-fous — parce que sans eux, aucune
correction suivante n'est vérifiable.

1. **CRITIQUE-1** — authentifier `/livekit/token` et lier l'appelant au
   salon. Déploiement en deux temps obligatoire.
2. **CRITIQUE-3** — authentifier `/api/notify`. Le plus simple des trois
   correctifs critiques : le helper `stripeAuthUserId` existe déjà, et le
   modèle du secret partagé est déjà appliqué juste en dessous, à
   `/api/notify-official`.
3. **CRITIQUE-2** — établir l'état réel des policies, pour `authenticated`
   autant que pour `anon`. Bloquant : demande un accès que je n'ai pas.
4. **ÉLEVÉ-1** — authentifier les cinq routes `/translation/*`.
5. **Garde-fous** — peu coûteux, fort effet : étendre `exclude` dans
   `analysis_options.yaml` ; réécrire `test/widget_test.dart` sur l'écran
   réel ; ajouter un workflow CI qui lance `node --test` et `flutter test`
   en 3.41.2.
6. **MOYEN-1 / MOYEN-2** — restreindre CORS, renuméroter les migrations.
7. Puis seulement : qualité du code, architecture, performance,
   accessibilité.

---

## 7. Corrections appliquées (2026-11-29)

Détail des correctifs de sécurité : `docs/SECURITY.md`.

### Sécurité

| Problème | Correctif | Fichiers |
|---|---|---|
| CRITIQUE-1 écoute d'appel | JWT client + appartenance au salon vérifiée côté serveur | `backend/auth_gate.js`, `backend/server.js`, `lib/services/token_api.dart` |
| CRITIQUE-3 notification arbitraire | identité exigée, blocage respecté, plafond par compte, expéditeur estampillé | `backend/auth_gate.js`, `backend/server.js`, `lib/services/push_dispatcher.dart`, `admin/.../verifications/actions.ts` |
| ÉLEVÉ-1 routes de traduction | JWT sur les 5 routes, par middleware à liste explicite | `backend/server.js`, `lib/services/translation_api.dart` |
| CRITIQUE-2 policies RLS | migration corrective rédigée, **non appliquée** | `supabase/migrations/0103_…sql` |

Le passage à l'authentification obligatoire est piloté par trois drapeaux
(`CALL_TOKEN_REQUIRE_AUTH`, `NOTIFY_REQUIRE_AUTH`,
`TRANSLATION_REQUIRE_AUTH`), à `0` par défaut pour ne casser aucune version
installée. **Ils ne sont pas posés** : voir `docs/SECURITY.md`.

MOYEN-1 (CORS large) : **volontairement non corrigé.** Restreindre les origines
ne protège que les navigateurs, et ce n'est pas la cible du produit. Décision
du propriétaire.

### Garde-fous

| Avant | Après |
|---|---|
| `flutter test` : 163 pass, 1 fail permanent | **165 pass, 0 fail** |
| `node --test` : 99 pass | **129 pass** (+30, module d'authentification) |
| `flutter analyze` : 565 problèmes, 531 erreurs | **14 problèmes, 0 erreur, 0 warning** |
| analyse en 145 s | **20 s** |
| aucune CI de qualité | `.github/workflows/ci.yml` |

- **Test obsolète réécrit, pas supprimé** (`test/widget_test.dart`) : il
  affirme désormais le démarrage réel — sans session on s'arrête sur
  `LoginScreen`, et `RootShell` n'est jamais monté. C'est la porte
  d'authentification qu'il garde.
- **Exclusions d'analyse** (`analysis_options.yaml`) : les dossiers de
  livraison de design, dont certains embarquent un mini-projet Flutter complet.
  `lib/` et `test/` ne sont jamais exclus.
- **Script `tool/verify_ja_openjtalk.dart` réparé** : il importait
  `ja_openjtalk_ffi.dart`, renommé `ja_reading_ffi.dart` (classe
  `JaOpenJTalk` → `JaReadingFrontend`), et ne compilait plus.
- **3 `use_build_context_synchronously` corrigés** — contexte utilisé après un
  `await`, donc risque réel de crash sur widget démonté
  (`profile_screen.dart`, `notif_enable_flow.dart`).
- **Pollution entre SDK** : la CI purge `build/unit_test_assets` et épingle le
  3.41.2 ; la cause et le remède sont documentés en section 5.
- **Nouveau job CI `dockerfile-covers-backend`** : le `Dockerfile` copie chaque
  `backend/*.js` individuellement, sans joker. Un module oublié passe les tests
  puis fait planter le serveur au démarrage. Le job attrape l'oubli.

### Migrations en double

**Non renumérotées, volontairement.** Elles sont appliquées à la main et il
n'existe aucune table de suivi : le seul lien entre la base et le dépôt est le
nom du fichier. Renommer le casserait. Vérifié objet par objet que, dans chaque
paire, les deux fichiers touchent des objets distincts — l'ordre est donc sans
conséquence. Documenté dans `supabase/README.md`.

### Deux erreurs de ma part, corrigées en cours de route

- j'ai cru `ai_voices` et `call_phrase_log` sans RLS : un double espace dans
  l'`alter table` trompait mon motif de recherche ;
- j'ai cru les routes de transcription vocale ouvertes : le helper
  d'authentification était importé sous un alias (`stripeAuthUserId`), et ce
  sont les tests backend qui m'ont détrompé.

Sur ce dépôt, un `grep` ne démontre rien.

---

## 8. Phase 7 — intégrité de l'argent `[AUDITÉE]`

Rien à corriger. Détail, parce qu'un verdict favorable sans preuve ne vaut
rien.

**Il n'y a plus de système de crédits.** `backend/stripe.js:72-74` et
`backend/tiers.js:5` le disent : les écritures d'allocation
(`credits_seconds`, `credits_reset_at`) ont été retirées, et la session de
traduction ne vérifie plus de crédits. `0052_drop_dead_voice_credits.sql`
acte la suppression en base. **Donc aucun registre à décrémenter, donc aucune
surface de double déduction, de solde négatif ou de transaction interrompue.**

Il reste des chaînes « Out of call credit » dans `app_strings.dart` : interface
morte, sans risque.

**Boost (consommable).** `0059_boost.sql` est correctement conçu :
`grant_boost()` est révoquée à `public`, `anon` et `authenticated`, accordée au
seul `service_role` ; `profiles.boosted_until` est protégée par le trigger
`protect_boosted_until()` qui annule toute écriture hors service role ;
`boost_purchases.transaction_id` est clé primaire, donc une redélivrance de
webhook ne crédite pas deux fois.

**Pro / Plus (abonnement).** `revenuecat.js:131 handlePro()` fait un UPDATE
déclaratif : chaque branche converge vers le même état final, donc
l'idempotence est structurelle et aucun registre de déduplication n'est
nécessaire. Il utilise `event.expiration_at_ms` **verbatim**, jamais un
intervalle codé en dur — un cycle de renouvellement sandbox court ne peut donc
pas gonfler une échéance de production. Un balayage
(`sweepExpiredPro`, 2 jours de grâce) rattrape un événement `EXPIRATION`
perdu, sans quoi un compte resterait Pro à vie.

**Un client ne peut pas s'offrir Pro.** `0060_protect_subscription_columns.sql`
pose un trigger qui remet `is_pro`, `subscription_tier` et `pro_expires_at` à
leur valeur d'origine pour tout écrivain qui n'est pas le service role. Les
deux webhooks sont les seuls à écrire ces colonnes, tous deux en service role,
jamais livré au client.

**Webhook RevenueCat.** `isAuthorized()` compare en temps constant
(`crypto.timingSafeEqual`, avec contrôle de longueur préalable — sans quoi
l'appel lève). La route **échoue fermé** : `isConfigured()` renvoie 503 si le
secret manque, au lieu de laisser passer. Une erreur rend 500 pour que
RevenueCat réessaie, ce qui est sûr puisque le traitement est idempotent.

**Fausse alerte écartée.** `handlePro` écrit `subscription_tier: 'plus'` en
dur, ce qui ressemble à un sous-octroi si l'on vend deux paliers. Vérifié dans
`lib/services/revenue_cat.dart:51-56` : RevenueCat n'expose **qu'un** paquet
d'abonnement (`$rc_monthly`, entitlement `pro`) plus le consommable Boost.
Ultra Plus passe par Stripe. La valeur en dur est donc correcte.

**AppsFlyer et AdMob :** non audités, et **rien n'a été touché** — aucun
événement, identifiant ni convention de tracking modifié, conformément à la
consigne.

---

## 9. Ce qui n'a pas été fait

Honnêtement, et pour ne pas laisser croire à une couverture plus large
qu'elle ne l'est.

**Aucune correction n'a été appliquée.** Le code du dépôt est inchangé. Les
seules écritures de cette passe sont ce document et la suppression du
dossier d'artefacts `build/unit_test_assets/` (régénéré automatiquement)
pendant l'expérience sur les deux SDK.

Phases de la mission non traitées :

- **Phase 2** — duplication, complexité, dépendances circulaires, code mort.
  Seule observation : `app_strings.dart` (1 009 Ko) et `server.js` (140 Ko,
  24 routes) sont hors de toute norme de maintenabilité, mais je n'ai pas
  examiné leur contenu.
- **Phase 5** — observabilité. Aucun Sentry ni équivalent repéré, mais la
  gestion d'erreurs n'a pas été auditée.
- **Phase 6** — performance et scalabilité. Non abordée.
  `0040_hot_path_indexes.sql` suggère qu'un travail d'indexation a déjà eu
  lieu ; non vérifié.
- **Phase 7 — argent : AUDITÉE, et le verdict est bon.** Voir ci-dessous.
- **Phase 8** — accessibilité. Non abordée.
- **Phase 9** — backups et restauration. Non abordée, au-delà du constat sur
  les numéros de migration en double.

Zones de code non ouvertes : `/api/notify-online-broadcast`, `admin/`,
`lib/swayco/` (pipeline d'appel, volontairement laissé de côté), les
politiques `storage.objects`, `integration_test/`, `native/`.

### Avertissement de méthode

Deux de mes premiers constats étaient faux, et les deux fois c'est
l'exécution qui a corrigé la lecture :

- j'ai cru `ai_voices` et `call_phrase_log` sans RLS — un double espace dans
  l'`alter table` trompait mon motif de recherche ;
- j'ai cru les routes de transcription vocale ouvertes — le helper
  d'authentification était importé sous un alias.

À retenir pour la suite de cette mission : sur ce dépôt, un `grep` ne
démontre rien. Seuls comptent la lecture du handler et l'exécution.
