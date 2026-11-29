# Architecture de Swayco

État au 2026-11-29. Décrit l'implémentation réelle.

---

## 1. Les quatre livrables

Un seul dépôt, quatre choses déployées séparément :

| Composant | Où | Techno | Déploiement |
|---|---|---|---|
| App mobile + web | `lib/` — 291 fichiers Dart | Flutter **3.41.2** (contrainte dure) | App Store / Play / Railway (web) |
| Backend HTTP | `backend/` — 22 fichiers JS, dont 7 de tests | Node.js + Express | Railway, via `/Dockerfile` |
| Base de données | `supabase/migrations/` — 107 `.sql` | Supabase / PostgreSQL | **à la main**, éditeur SQL |
| Console admin | `admin/` | Next.js | séparé |

**La contrainte Flutter 3.41.2 n'est pas négociable** et elle est la source de
plusieurs pièges. `livekit_client 2.7.0` ne compile pas sur le Dart du 3.47 :
il lit `publishOptions.videoCodec` après un `await`, et la promotion non-null
ne survit plus au point de suspension. Monter la librairie touche la couche
WebRTC, donc l'audio d'appel. Voir `CLAUDE.md`.

Conséquence quotidienne : le SDK global de la machine de dev est en 3.47, donc
`flutter analyze` et `flutter run` acceptent sans broncher une API trop
récente, qui ne casse qu'au build de release. Et les deux SDK se polluent via
`build/unit_test_assets/` — voir `docs/TECHNICAL_AUDIT.md` § 5.

## 2. Couches de l'app

```
screens/   écrans, et une bonne part de la logique d'interaction
widgets/   composants réutilisables
services/  accès données + règles métier (la couche la plus dense)
swayco/    pipeline d'appel et de traduction temps réel
config/    app_config.dart — tout vient de --dart-define
theme/     swayco_theme.dart
```

Pas d'injection de dépendances, pas de gestionnaire d'état global : les
services sont des `abstract final class` à membres statiques
(`ProfileApi`, `ChatApi`, `Analytics`, `PushDispatcher`…), les écrans des
`StatefulWidget` qui les appellent.

**Est-ce la bonne architecture ?** Pour la taille du projet et une seule
personne aux commandes, oui : elle est directe, sans cérémonie, et lisible.
Elle a deux coûts réels, à connaître plutôt qu'à « corriger » par principe :

- **les statiques sont difficiles à doubler en test.** C'est pourquoi les
  184 tests Flutter (30 fichiers) portent surtout sur des widgets et des
  fonctions pures, et presque pas sur les services : tester `ChatApi`
  demanderait d'injecter le client Supabase. Contraste parlant : côté backend,
  `auth_gate.js` et `voice_transcribe.js` reçoivent leur client en paramètre,
  et c'est précisément pour ça qu'ils sont couverts. À faire service par
  service, quand on touche l'un d'eux — pas en chantier séparé.
- **des écrans trop gros.** `chat_thread_screen.dart` (261 Ko),
  `call_screen.dart` (260 Ko), `profile_screen.dart` (128 Ko) mêlent rendu,
  état et appels réseau. Ils sont au-delà de ce qu'on relit confortablement.

### Les deux fichiers hors norme

| Fichier | Taille | Faut-il le découper ? |
|---|---|---|
| `lib/services/app_strings.dart` | 1 010 Ko | **Non.** C'est une table de traduction sur 12 langues, pas de la logique. Elle est plate, et la découper par domaine multiplierait les endroits où oublier une langue. Le vrai risque est ailleurs : une clé manquante retombe **silencieusement** sur l'anglais. |
| `backend/server.js` | 145 Ko, 24 routes | **Oui, mais pas maintenant.** C'est le point de défaillance unique du produit : jetons d'appel, traduction, TTS, notifications, Stripe. Le découpage est déjà commencé (`notify.js`, `stripe.js`, `revenuecat.js`, `voice_transcribe.js`, `auth_gate.js`…) et doit continuer route par route, en profitant de chaque intervention. Un découpage en bloc, sans tests d'intégration HTTP, serait plus risqué que le statu quo. |

## 3. Dépendances critiques

Ce qui casse quoi, si on y touche :

```
call_launcher.dart ──> token_api.dart ──> POST /livekit/token ──> LiveKit
     │                                          │
     └─ roomNameFor() : le nom de salon         └─ auth_gate.js
        dérive des deux profiles.id                (appartenance au salon)

translation_api.dart ──> /translation/{text,fix,suggest,tts}
                              └─ DeepSeek (clé FIX_KEY prioritaire)

push_dispatcher.dart ──> POST /api/notify ──> notify.js ──> FCM / APNs
                              └─ auth_gate.js (blocage, plafond)

profile_api.dart ──> RPC discover_feed() ──> le fil Discover
                     RemoteProfile.columns : 40 colonnes nommées
```

**Pièges de déploiement, vérifiés :**

1. **Chaque `backend/*.js` est copié individuellement dans le `Dockerfile`**,
   sans joker. Un nouveau module sans sa ligne `COPY` passe les tests puis fait
   planter le serveur au démarrage : `/health` échoue et le web continue de
   servir une version périmée. Le job CI `dockerfile-covers-backend` attrape
   désormais l'oubli.
2. **Un fichier ignoré par git est absent des builds GitHub.** Un `xcframework`
   dans le `.gitignore` a fait basculer le pipeline d'appel sur son repli cloud
   pendant des semaines sans que rien ne le signale.
3. **Builder sans les `--dart-define`** donne une app sans Supabase, où « Sign
   in » ne répond pas. Google Play a suspendu la 6.1.7 pour cette raison.
   `scripts/verify-release.sh` relit le binaire et refuse l'artefact.

## 4. Montée en charge

Ce qui tient, et ce qui plafonne. Les seuils sont des ordres de grandeur.

### Ce qui tient

- **Pas de N+1.** Recherche des `await` de requête dans une boucle sur tout
  `lib/` : quatre résultats, tous légitimes (boucle de repli sur insertion,
  pagination explicite, téléchargement). C'est mieux que la moyenne.
- **Les index des chemins chauds existent** — `0040_hot_path_indexes.sql`
  couvre `messages(conversation_id, created_at)`,
  `messages(recipient, created_at)`, `messages(sender, created_at)`,
  `likes(liked, created_at)`, `friendships(addressee, status)`.
  **Mais rien ne prouve qu'ils sont appliqués** : le fichier porte lui-même un
  diagnostic à lancer d'abord. À vérifier :
  ```sql
  select tablename, indexname from pg_indexes
   where schemaname = 'public'
     and tablename in ('messages','likes','friendships','profiles')
   order by tablename, indexname;
  ```
- **L'analytics ne bloque jamais** : tampon mémoire plafonné à 200 événements,
  envoi par lots, jamais sur le chemin d'une action utilisateur.

### Falaise n° 1 — le globe lit toute la table des profils

`lib/services/globe_places.dart:86`

```dart
for (var from = 0; from < 100000; from += 1000) {
  final page = await ... .from('profiles').select(...).range(from, from + 999);
```

Jusqu'à **100 allers-retours de 1 000 lignes**, soit la table `profiles`
entière rapatriée sur le téléphone. Les comptes par pays viennent déjà de la
vue `country_counts` ; ce balayage sert aux comptes **par ville** et à choisir
une photo représentative, que la vue ne donne pas.

| Utilisateurs | Effet |
|---|---|
| 1 000 | un aller-retour, invisible |
| 10 000 | ~10 allers-retours, un délai perceptible |
| 100 000 | ~100 allers-retours, plusieurs mégaoctets — inutilisable en mobile |

**Correctif, non fait :** une vue ou une RPC qui rend, par pays et par ville,
le compte et une photo représentative — en une seule lecture. Le calcul est
déjà écrit en Dart aux lignes 97-120 ; il s'agit de le transposer en SQL.
Non implémenté ici parce que le globe est très travaillé visuellement et que
je ne peux pas vérifier le rendu : à faire avec l'app sous les yeux.

### Falaise n° 2 — la liste des conversations trie trop

`lib/services/chat_api.dart:912`

```dart
.from('messages').select()
.or('sender.eq.$meId,recipient.eq.$meId')
.order('created_at', ascending: false).limit(1000);
```

Lancée à **chaque ouverture de l'app**. Elle ramène jusqu'à 1 000 messages
complets — toutes colonnes — pour n'en garder que le plus récent par
conversation.

Deux coûts. Le `.or()` sur deux colonnes ne peut pas suivre un seul index :
PostgreSQL combine les deux index puis **trie tout l'ensemble** pour en prendre
les 1 000 premiers. Et `select()` rapatrie chaque corps de message.

| Messages du compte | Effet |
|---|---|
| quelques centaines | rien à signaler |
| ~10 000 | tri de 10 000 lignes à chaque ouverture |
| au-delà | le drapeau `complete` passe à `false` : des conversations **manquent** dans la liste |

Ce dernier point n'est pas qu'une lenteur, c'est une perte de fonctionnalité
déjà prévue dans le code.

**Correctif, non fait :** une RPC `latest_message_per_conversation(uid)` en
`distinct on (conversation_id)`, qui rend une ligne par conversation au lieu de
mille messages. Pas implémenté sans pouvoir l'exécuter : le `select()` doit
rendre exactement ce que lit `ChatMessage.fromMap`.

### Falaise n° 3 — `discover_feed` classe la table entière

Le `order by` de la fonction calcule
`md5(p.id || p_user_id || current_date)` sur **chaque ligne candidate** avant de
couper à `p_limit`. C'est ce qui donne un mélange aléatoire stable sur la
journée, donc c'est voulu. Mais le coût croît avec le nombre de profils
éligibles, pas avec les 50 rendus.

À 100 000 profils avec photo, chaque ouverture du fil hache 100 000 lignes.
Piste si cela devient visible : échantillonner avant de classer
(`tablesample`), ou matérialiser un paquet par utilisateur et par jour.
Rien à faire aujourd'hui.

## 5. Le temps réel

Trois mécanismes, qu'il faut ne pas confondre :

- **Realtime Supabase** (`messages`, `profiles`, `official_posts`) — abonnement
  par conversation, pour la liste et le fil de discussion.
- **LiveKit** — l'audio d'appel, plus un canal de données pour le chat tapé
  pendant l'appel.
- **Push** (FCM + APNs VoIP) — réveiller l'app fermée. Les appels iOS passent
  par CallKit + PushKit.

Le chat tapé pendant un appel passe par le canal de données LiveKit et **n'est
pas persisté** : il n'existe que dans les analytics. C'est un choix, pas un
oubli.

## 6. Ce qui n'a pas été audité `[NON FAIT]`

- **Phase 2** — duplication. Seule la recherche de N+1 a été menée. Un
  recensement des règles métier dupliquées entre `lib/services/` et
  `backend/` n'a pas été fait.
- **Phase 8** — accessibilité : tailles de texte, contrastes, labels de
  lecteur d'écran, zones tactiles. Aucune mesure. Un seul point vu au passage :
  un test vérifie une zone tactile de 44 px sur le bouton de lecture des
  vocaux, donc le sujet n'est pas ignoré dans le code.
- **Phase 9** — sauvegardes et restauration. Les sauvegardes Supabase
  dépendent du plan souscrit ; rien n'est documenté ni testé côté projet.
  **Aucune restauration n'a jamais été essayée**, ce qui veut dire qu'on ne
  sait pas si elle fonctionne.
- **AppsFlyer / AdMob** — non audités. Consigne respectée : aucun événement,
  identifiant ni convention de tracking n'a été touché.
- **Le pipeline d'appel** (`lib/swayco/`) — volontairement laissé de côté.
  `CLAUDE.md` le décrit comme fragile et figé, avec plusieurs régressions
  historiques à la clé.
- **Sessions** — expiration, révocation après suppression de compte, sessions
  concurrentes.
