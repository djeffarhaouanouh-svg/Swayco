# Sécurité de Swayco

État au 2026-11-29. Ce document décrit l'implémentation réelle, pas une
intention. Chaque affirmation est marquée `[VÉRIFIÉ]`, `[À VÉRIFIER]` ou
`[NON FAIT]`.

---

## 1. Modèle de confiance

Trois identités interviennent, et la confusion entre les deux premières est à
l'origine de la plupart des failles trouvées :

| Identité | Ce qu'elle prouve | Où elle vit |
|---|---|---|
| **Clé publiable** (`sb_publishable_…`) | *rien* | compilée dans l'app et le bundle web, extractible |
| **JWT utilisateur** | un compte précis | session Supabase du client |
| **Clé service role** | le backend | Railway uniquement, jamais livrée |

**La clé publiable n'est pas un secret.** Elle est dans `dart_defines.env`, au
dépôt, et c'est correct : elle est faite pour être publiée. Mais il en découle
qu'une protection qui repose sur sa seule détention ne protège de rien.

Corollaire : **un contrôle fait dans Flutter n'est pas une protection.** Le
client est sous le contrôle de l'utilisateur. Toute règle qui compte doit être
dans une policy RLS ou dans le backend.

---

## 2. Gestion des secrets `[VÉRIFIÉ]`

La racine du dépôt contient des secrets réels : trois `AuthKey_*.p8` (APNs),
`SubscriptionKey_*.p8` (App Store Connect), deux
`swayco-bfe93-firebase-adminsdk-*.json` (admin Firebase complet),
`client_secret_*.json` (OAuth Google), `.env.local` (clés DeepSeek et FAL).

**Aucun n'est suivi par Git, et aucun ne l'a jamais été.** Vérifié en balayant
les 1 254 chemins ayant existé dans tout l'historique
(`git log --all --name-only`). Le `.gitignore` couvre chaque famille nommément,
avec le motif de l'exclusion en commentaire.

**Aucune rotation n'est nécessaire.** Aucune clé privilégiée n'est embarquée
dans le client.

À ne pas défaire : les motifs `*.p8`, `*-firebase-adminsdk-*.json`,
`client_secret_*.json`, `*.jks`, `key.properties` du `.gitignore`.

---

## 3. Authentification des routes backend

### L'état avant

Le helper de vérification JWT existait (`server.js:159`, `stripe.js:86`, tous
deux via `sb.auth.getUser(token)` — la bonne méthode, côté serveur) mais ne
couvrait que huit routes. Trois routes sensibles partaient sans aucun contrôle
d'identité.

### Ce qui a été corrigé `[VÉRIFIÉ]`

Module : `backend/auth_gate.js`, 30 tests dans `backend/auth_gate.test.js`.

#### `POST /livekit/token` — écoute d'appel privé

Le nom de salon n'est pas un secret. `CallLauncher.roomNameFor()
(lib/services/call_launcher.dart:67)` le dérive des deux `profiles.id` :

```
call-<12 hex de A>-<12 hex de B>   (trié)
```

Or les `profiles.id` sont distribués à tout client par `discover_feed()`. La
chaîne d'exploitation était donc : deux ids → nom du salon → `POST
/livekit/token` sans en-tête → jeton `canSubscribe` → écoute de la
conversation. Faisable au `curl`, sans compte et sans l'application.
L'`identity` étant libre, l'usurpation l'était aussi.

Correctif, en deux volets :
1. le client joint son JWT (`lib/services/token_api.dart`) ;
2. le backend exige que l'appelant soit **l'une des deux moitiés du nom de
   salon** (`roomBindsToUid`). Ce contrôle s'applique **dès qu'une identité est
   connue**, même en mode tolérant : un client à jour est donc déjà protégé.

Les salons `guest-*` gardent leur signature HMAC, puisque par conception ils
n'ont pas de compte.

#### `POST /api/notify` — notification arbitraire

Seule validation d'origine : `recipientUid` et `title` non vides. Tout le reste
venait du corps. Une notification s'affichant sous l'icône et le nom de Swayco,
le hameçonnage était très crédible (« Votre compte va être suspendu… »).

Correctif, quatre couches :
1. **identité exigée** — JWT utilisateur, ou secret `x-broadcast-secret` pour
   la console admin, qui agit au nom de l'équipe et n'a pas de session ;
2. **blocage respecté** — `notifyAllowed()` refuse si le destinataire a bloqué
   l'expéditeur. Le blocage tient donc aussi sur l'API, pas seulement dans
   l'écran qui masque le bouton ;
3. **plafond par compte** — 30/min par uid vérifié, en plus du plafond par IP
   qui ne gênait pas un attaquant changeant d'adresse ;
4. **expéditeur estampillé** — `data.senderUid` est écrasé par l'uid vérifié,
   donc une notification est attribuable et un client ne peut pas se faire
   passer pour un autre dans la charge utile.

Les longueurs sont bornées (titre 120, corps 400). Le texte reste fourni par le
client : les 12 langues sont traduites dans `app_strings.dart` et le serveur ne
saurait pas les reconstruire. **Limite assumée :** un utilisateur authentifié
peut encore écrire un texte de son choix à un inconnu non bloquant — c'est
indissociable du produit (like, demande d'ami, premier message). Ce qui a
changé, c'est que l'acte est authentifié, attribuable et plafonné.

#### Les cinq routes `/translation/*`

`text`, `suggest`, `fix`, `tts`, `realtime/session` dépensent les clés
DeepSeek, OpenAI et Grok. Sans contrôle, elles servaient de passerelle de
traduction et de synthèse vocale gratuite, facturée au propriétaire.

Correctif : le client joint son JWT (`lib/services/translation_api.dart`,
helper `_jsonAuthHeaders`), le backend le vérifie par un middleware sur une
**liste explicite de chemins**.

> La liste est explicite et non un préfixe `/translation` à cause de
> `/translation/realtime/calls` : cette route porte le secret éphémère
> d'OpenAI dans son en-tête `Authorization`, pas un JWT Supabase. La soumettre
> au contrôle la casserait.

### Le passage à l'obligatoire

Toutes les versions **déjà installées** appellent ces routes sans jeton. Exiger
l'authentification d'un coup les casserait toutes. D'où trois drapeaux :

| Variable | `0` (défaut) | `1` |
|---|---|---|
| `CALL_TOKEN_REQUIRE_AUTH` | toléré + journalisé | 401 |
| `NOTIFY_REQUIRE_AUTH` | toléré + journalisé | 401 |
| `TRANSLATION_REQUIRE_AUTH` | toléré + journalisé | 401 |

Un jeton **présent mais invalide** est refusé dans les deux cas : tolérer
l'absence de jeton n'est pas tolérer une signature fausse.

**Marche à suivre :** déployer → laisser le parc se mettre à jour → surveiller
la disparition des lignes `[auth-gate] … appel sans jeton (toléré)` dans les
logs Railway → poser les trois drapeaux à `1`.

**`[NON FAIT]` — les drapeaux ne sont pas posés.** La faille d'écoute reste
donc ouverte pour un attaquant qui n'envoie aucun jeton, jusqu'à ce qu'ils le
soient. C'est le prix de la compatibilité, et c'est une décision à prendre
sciemment.

### Inventaire des gardes `[VÉRIFIÉ]`

| Route | Garde |
|---|---|
| `/invite/create` | JWT |
| `/livekit/egress/*` | JWT + email autorisé |
| `/livekit/token` | JWT + appartenance au salon · drapeau |
| `/messages/voice/transcribe` | JWT + propriété du fichier |
| `/profile/voice-intro/transcribe` | JWT + propriété du fichier |
| `/api/stripe/checkout` · `/portal` | JWT |
| `/api/stripe/webhook` | signature Stripe |
| `/api/revenuecat/webhook` | `Authorization` en temps constant |
| `/api/notify` | JWT ou secret · blocage · plafond · drapeau |
| `/api/notify-official` | `x-broadcast-secret` |
| `/api/notify-online-broadcast` | secret |
| `/internal/ai-catchup` | clé service role |
| `/translation/{text,suggest,fix,tts,realtime/session}` | JWT · drapeau |
| `/translation/realtime/calls` | secret éphémère OpenAI |
| `/health`, `/api`, `/invite/resolve` | aucune — public par conception |

---

## 4. Base de données

### RLS `[VÉRIFIÉ sur les fichiers]`

Les 38 tables créées dans `supabase/migrations/` ont `enable row level
security`. Les 61 fonctions `SECURITY DEFINER` ont toutes `set search_path` —
son absence est un vecteur classique d'élévation de privilèges, et aucune ne
l'omet.

Chemin de l'argent, correctement conçu :
- `grant_boost()` est révoquée à `public`, `anon` et `authenticated`, accordée
  au seul `service_role` (`0059_boost.sql:84-86`) ;
- `profiles.boosted_until` et `is_pro` / `subscription_tier` /
  `pro_expires_at` sont protégées par des triggers qui annulent toute écriture
  hors `service_role` (`0059`, `0060`) — un client ne peut pas s'octroyer Pro ;
- `boost_purchases.transaction_id` est clé primaire, donc une redélivrance de
  webhook ne crédite pas deux fois.

### État réel des policies `[VÉRIFIÉ en base, 2026-11-29]`

Relevé par `pg_policies` sur la base de production.

**Correction d'une alerte excessive de ma première passe.** J'avais signalé,
d'après `0001_messages.sql`, un risque de lecture de **tous les messages
privés** (`anon_read_messages … using (true)`). **Cette policy n'est pas en
production.** Les messages sont correctement protégés :

```
messages  SELECT  (sender = auth.uid()) OR (recipient = auth.uid())
          SELECT  is_group_conversation_member(conversation_id)
          INSERT  sender = auth.uid()
          DELETE  sender = auth.uid()
friendships       tout ancré sur requester / addressee = auth.uid()
profiles  INSERT  id = auth.uid()
          UPDATE  id = auth.uid()
```

Les policies ouvertes de `0001` / `0002` ont été remplacées par des règles
correctes qui n'ont jamais été reversées dans `supabase/migrations/`. **Les
fichiers de migration ne sont pas la source de vérité du schéma** — c'est la
leçon principale de cette passe. Voir `supabase/README.md`.

### CONFIRMÉ — `profiles.email` moissonnable par tout compte connecté

```
profiles  SELECT  {authenticated}  using (true)
```

La lecture de `profiles` est ouverte à tout utilisateur connecté, sans
restriction de ligne **ni de colonne**. C'est nécessaire — une app de
découverte doit montrer les profils des autres — mais la table porte une
colonne `email` ajoutée par `0004_profile_email.sql` pour le seul confort de
l'éditeur Supabase. Ce fichier prévenait lui-même du risque. Un compte étant
trivial à créer, `select email from profiles` rend l'adresse de toute la base.

Le RLS agit sur les lignes, pas sur les colonnes : l'outil adapté est le
privilège de colonne.

**Côté app, fait `[VÉRIFIÉ]` :** les quatre `select()` nus de
`profile_api.dart` sont remplacés par `select(RemoteProfile.columns)`, une
liste explicite de 40 colonnes **sans `email`** — nécessaire car un revoke de
colonne fait échouer `select=*`. Aucune fonctionnalité ne perd quoi que ce
soit : `RemoteProfile.fromMap` n'a jamais lu `email`. Gardé par
`test/profile_columns_test.dart` (5 tests). Le backend garde l'accès par le
service role, que les privilèges de colonne n'affectent pas.

**Côté base, `[NON FAIT]` :** le `revoke select (email)` est dans
`0103_tighten_profiles_friendships_rls.sql`, **non appliquée**. La fuite reste
ouverte jusque-là.

#### Le second chemin : `discover_feed` — corrigé par `0104`

`discover_feed()` est `security definer` et déclare
`returns setof public.profiles` — soit **toutes** les colonnes. Une fonction
`security definer` s'exécutant avec les droits de son propriétaire, **le
revoke de colonne de `0103` ne la couvre pas**. Les deux correctifs sont
nécessaires, aucun ne remplace l'autre.

Deux colonnes fuyaient par là, pas une :

- `email` ;
- **`email_unsub_token`** — le jeton qui autorise un désabonnement aux
  e-mails (`backend/server.js:2891` le compare pour valider la demande). Le
  distribuer dans le fil permettait de désabonner n'importe qui.

`0104_discover_feed_hide_email.sql` les vide dans le résultat :

```sql
jsonb_populate_record(null::public.profiles,
                      to_jsonb(picked) - 'email' - 'email_unsub_token' - 'rn')
```

**Méthode choisie, et pourquoi.** Passer la fonction à un
`returns table(...)` de 40 colonnes aurait imposé un `drop function` — la
fonction disparaît le temps du remplacement, et le fil Discover avec elle —
et 40 types à déclarer à la main, où une seule erreur casse la découverte
sans rien dire avant l'exécution. Ici la signature et le type de retour ne
bougent pas : pas de `drop`, aucun type à déclarer, aucun client à changer.

Le tri porte toute la logique produit (boostés, puis en ligne, puis humains
avant IA, puis mélange stable sur la journée) et lire une CTE ne le conserve
pas : il est figé dans un `row_number()` calculé avec exactement la même
expression.

**Applicable immédiatement**, contrairement au revoke de `0103` : un client
ancien reçoit les mêmes colonnes qu'avant, avec ces deux-là à NULL — et rien
dans l'app ne les a jamais lues.

La version en production a été relevée par `pg_get_functiondef` le
2026-11-29 : elle est **identique** à `0094_discover_online_first.sql`, ce qui
rend la réécriture sûre. Rollback : réappliquer `0094` tel quel.

### CONFIRMÉ — le destinataire peut réécrire un message reçu

```
messages  UPDATE  {authenticated}  using (recipient = auth.uid())   with_check ABSENT
```

En PostgreSQL, un UPDATE sans `with check` réutilise `using` comme contrôle de
la ligne écrite. Le destinataire peut donc modifier une ligne qu'il a reçue
pourvu qu'il en reste le destinataire — **`body` compris**. Il peut réécrire ce
que l'autre a dit.

Correctif dans `0103` : un trigger `protect_message_body()` qui, hors service
role et hors auteur, restaure `body`, `sender`, `recipient` et `created_at`.
L'expéditeur garde son droit d'édition.

Vérifié avant d'écrire le trigger : les seules écritures sur `body` sont
l'édition (`chat_api.dart:851`) et la suppression douce (`:876`), toutes deux
par l'auteur. Réactions et accusés de lecture passent par d'autres tables.

### Policies redondantes

Chaque opération porte deux ou trois policies équivalentes
(`requester = auth.uid()` et `auth.uid() = requester`), vestiges de passes
successives. Ce n'est pas cosmétique : **plusieurs policies permissives se
combinent en OU**, donc resserrer l'une ne resserre rien et l'oubli d'une
seule rouvre la porte en silence. `0103` n'en garde qu'une par opération.

Deux policies de `messages` visent le rôle `public` au lieu de
`authenticated` — inoffensif (`auth.uid()` est NULL pour `anon`, donc
`sender = NULL` n'est jamais vrai) mais corrigé par clarté.

---

## 5. Ce qui n'a pas été audité `[NON FAIT]`

- Politiques `storage.objects` (photos, vocaux, intros vocales) — seules
  `0022`, `0052` et `0081` ont été aperçues, non analysées.
- `/api/notify-online-broadcast`, `admin/` au-delà de l'appel notify.
- Pipeline d'appel et de traduction (`lib/swayco/`) — laissé de côté
  volontairement, `CLAUDE.md` le décrit comme fragile et figé.
- Gestion des sessions : expiration, révocation après suppression de compte,
  sessions concurrentes.
- Injection SQL côté backend : les accès passent par le client Supabase
  (requêtes paramétrées), mais aucune revue exhaustive n'a été faite.

---

## 6. Si une clé fuite

1. **Firebase admin JSON** — révoquer la clé dans la console Google Cloud
   (IAM → comptes de service), en générer une neuve, la poser dans Railway.
   Donne un accès admin complet au projet : à traiter en urgence.
2. **APNs `AuthKey_*.p8`** — révoquer dans Apple Developer (Keys), en créer
   une, la téléverser dans la console Firebase.
3. **Clé service role Supabase** — la régénérer dans le tableau de bord
   Supabase (API), la poser dans Railway **et** dans `admin/.env.local`.
   Ignore le RLS : urgence maximale.
4. **Clés fournisseurs** (DeepSeek, OpenAI, Grok, FAL) — révoquer chez le
   fournisseur, remplacer dans Railway.
5. **Clé publiable** — rien à faire, elle est publique par conception.
