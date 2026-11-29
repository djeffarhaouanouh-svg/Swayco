# Déploiement

État au 2026-11-29.

---

## 1. Les quatre cibles

| Quoi | Comment | Déclenché par |
|---|---|---|
| **Backend + web** | Railway, build du `/Dockerfile` | un push sur `main` |
| **iOS / TestFlight** | GitHub Actions, `ios-release.yml` | **manuel**, onglet Actions |
| **Android / Play** | en local, `.\build-release.ps1` | à la main |
| **Base de données** | éditeur SQL Supabase, copier-coller | à la main |

Il n'y a **aucun déploiement automatique en production** autre que Railway sur
`main`. C'est voulu.

## 2. Avant tout build : la liste qui a déjà coûté cher

Chacun de ces points correspond à un incident réel.

### Les `--dart-define` ne sont pas optionnels

L'app ne lit **aucune** configuration au runtime : tout vient de
`--dart-define` au moment du build (`lib/config/app_config.dart`). Un build
sans eux donne une application qui démarre et dont « Sign in » ne répond pas,
parce que Supabase n'est pas configuré.

**Google Play a suspendu la 6.1.7 pour exactement ça.**

```bash
flutter build appbundle --release --dart-define-from-file=dart_defines.env
```

ou `.\build-release.ps1`, qui prend le bon SDK, passe les defines et vérifie
l'artefact. `scripts/verify-release.sh` relit le binaire compilé (`libapp.so`
d'un `.aab`, `App.framework/App` d'un `.ipa`) et **refuse** un artefact dont la
configuration a disparu. Le workflow iOS l'exécute avant toute signature.

### Un fichier ignoré par git est absent du build GitHub

Le détecteur de voix s'appuie sur un `xcframework` sherpa-onnx. Il était dans
le `.gitignore` : présent en local, **absent des builds GitHub**. Le pipeline
d'appel basculait donc sur son repli cloud pendant des semaines sans que rien
ne le signale. Il est maintenant versionné dans
`native/sherpa_onnx_ios_patched/`. **Ne pas le remettre dans le `.gitignore`.**

Règle générale : si un build local marche et que le build CI échoue
bizarrement, la première question est « ce fichier est-il suivi par git ? ».

### Le SDK 3.41.2, jamais le 3.47

`flutter analyze` et `flutter run` de la machine utilisent le 3.47 global et
acceptent sans broncher une API trop récente. Elle ne casse qu'au build de
release, c'est-à-dire au pire moment. Un cas réel : `onReorderItem` sur
`ReorderableListView` (Flutter ≥ 3.47) a fait échouer Android **et** iOS en
pleine release.

Vérifier avant de pousser :

```bash
../flutter-3.41.2/bin/flutter analyze lib/le_fichier_touche.dart
```

### Chaque module backend a besoin de sa ligne `COPY`

Le `Dockerfile` copie les fichiers de `backend/` **un par un**, sans joker. Un
nouveau module sans sa ligne passe les tests, puis le serveur plante au
démarrage : `/health` échoue, Railway garde l'ancien conteneur et le web
continue de servir une version périmée — un symptôme déroutant, parce que rien
n'a l'air cassé.

Le job CI `dockerfile-covers-backend` attrape l'oubli désormais. Il reste à
ajouter la ligne à la main.

### `pubspec.lock` ne verrouille pas pour le SDK des releases

Constaté pendant l'audit : le `pubspec.lock` du dépôt a été écrit par le
**3.47**, alors que les releases se construisent en **3.41.2**. À chaque
`flutter test` ou `flutter build` avec le 3.41.2, le fichier est **re-résolu** —
il ajoute `flutter_secure_storage` et rétrograde un paquet de `0.7.2` à
`0.6.7`. Vérifié en le restaurant trois fois de suite : il se modifie chaque
fois.

Conséquence : **le verrou ne verrouille rien pour la cible qui compte.** Les
builds de release et la CI partent d'une résolution faite sur place, pas de
celle du dépôt. Deux builds à deux dates peuvent donc embarquer des versions
différentes sans qu'aucun commit ne le montre, et une résolution qui échouerait
un jour casserait la CI sans qu'un seul fichier n'ait changé.

Ce n'est pas corrigé ici, parce que régénérer le lock avec le 3.41.2 change les
versions réellement embarquées — donc potentiellement l'audio d'appel, qui est
la partie la plus fragile du projet. À faire à froid, sur une branche, avec un
appel testé dans les deux sens, comme la montée de `livekit_client`.

En attendant : **ne pas commiter les modifications de `pubspec.lock`** qui
apparaissent après un run en 3.41.2. Ce sont du bruit d'outillage, pas une
décision.

### Le numéro de build

Ne pas incrémenter `+build` pour un APK de test local. Ne le faire que pour un
envoi au store. La version marketing ne bouge que si le train de pré-production
de la version courante est fermé chez Apple.

## 3. Mise en production du durcissement d'authentification

Trois drapeaux attendent dans Railway (voir `docs/SECURITY.md`) :

```
CALL_TOKEN_REQUIRE_AUTH=0
NOTIFY_REQUIRE_AUTH=0
TRANSLATION_REQUIRE_AUTH=0
```

À `0`, un appel sans jeton est traité **et journalisé**. Les poser à `1` avant
que le parc soit à jour casserait les appels, les notifications et la
traduction sur **toutes les versions déjà installées**.

La séquence :

1. déployer le backend (le push sur `main` suffit) ;
2. publier une version de l'app qui joint le JWT (déjà au dépôt) ;
3. surveiller les logs Railway : les lignes
   `[auth-gate] <route>: appel sans jeton (toléré)` doivent se raréfier ;
4. quand elles ont pratiquement disparu, poser les trois drapeaux à `1` ;
5. vérifier qu'un appel, une notification et une traduction fonctionnent
   toujours.

Rollback : repasser les drapeaux à `0`. Effet immédiat, pas de redéploiement.

## 4. Migrations de base de données

**Appliquées à la main, dans l'éditeur SQL Supabase.** Pas de
`supabase db push`, pas de table de suivi, pas de CI. Donc :

- **les fichiers ne sont pas la source de vérité du schéma** — certains n'ont
  jamais été appliqués, et des règles ont été changées directement dans
  l'éditeur sans être reversées au dépôt ;
- avant toute conclusion sur une permission, interroger la base. Les requêtes
  de constat sont dans `supabase/README.md`.

Règles :

- jamais de migration destructive sur la base distante ;
- jamais de suppression de colonne ou de table sans avoir cherché tous ses
  usages dans `lib/`, `backend/` **et** `admin/`. Le service role ignore le
  RLS, donc une colonne « inutilisée côté app » peut être lue par le backend —
  c'est le cas de `profiles.email`, lue par `backend/ai_agents.js:175` ;
- tout fichier doit être rejouable (`if not exists`,
  `drop policy if exists` avant `create policy`,
  `create or replace function`).

### En attente, avec un ordre obligatoire

`0103_tighten_profiles_friendships_rls.sql` contient un
`revoke select (email) on profiles`. **Ce revoke fait échouer tout `select=*`,
et les versions d'app déjà installées en font un.** L'appliquer avant que le
parc soit à jour casse le chargement des profils — donc Discover, les avatars
et les demandes d'ami — pour tous les utilisateurs actuels.

L'ordre : publier l'app qui nomme ses colonnes → laisser le parc se mettre à
jour → **seulement alors** appliquer. Les autres sections du fichier (trigger
sur le corps des messages, policies redondantes) ne dépendent d'aucune version
du client et peuvent être appliquées tout de suite, séparément.

## 5. Sauvegardes et restauration

### Ce qui existe `[CONSTATÉ le 2026-11-29]`

Relevé dans la console Supabase, Database → Backups :

| | |
|---|---|
| Fréquence | **quotidienne**, « around midnight of your project's region » |
| Historique | **7 jours** (du 22 au 28 novembre au moment du constat) |
| Type | `PHYSICAL`, restaurable à tout moment |
| Point in time | onglet présent — **à vérifier**, c'est généralement une option payante |
| **Restore to new project** | **disponible (BETA)** |

Ce dernier point change tout pour le test de restauration : plus besoin de
créer un projet à la main et d'y importer un dump. Supabase le fait.

**Perte de données maximale en cas d'incident : jusqu'à 24 h**, puisque la
sauvegarde est quotidienne. C'est le chiffre à avoir en tête — pas « on a des
sauvegardes » mais « on peut perdre une journée ».

### Le vrai trou : les fichiers ne sont PAS sauvegardés `[CONFIRMÉ]`

La même page l'écrit noir sur blanc :

> « Storage objects are not included. Database backups do not include objects
> stored via the Storage API, as the database only includes metadata about
> these objects. Restoring an old backup does not restore objects that have
> been deleted since then. »

Les sauvegardes couvrent les **tables**, pas les **fichiers**. Or quatre
buckets portent du contenu irremplaçable :

| Bucket | Contenu |
|---|---|
| `avatars` | photos de profil |
| `voice-messages` | messages vocaux |
| `voice-intros` | présentations audio des profils |
| `verification-selfies` | selfies de vérification |

Pour une application sociale, c'est la moitié du produit. Une base restaurée
sans eux ne contiendrait que des **liens morts** : chaque profil sans photo,
chaque vocal injouable.

**Rien ne les sauvegarde aujourd'hui.** C'est le risque le plus sérieux qui
reste sur ce projet.

### Le filet : `scripts/backup-export.mjs`

Il couvre exactement ce trou.

```powershell
$env:SUPABASE_URL = "https://rhxenzcdnfvpgjjefztx.supabase.co"
$env:SUPABASE_SERVICE_ROLE_KEY = "<Settings -> API -> service_role>"

node scripts/backup-export.mjs              # tables + INVENTAIRE des fichiers
node scripts/backup-export.mjs --storage    # + téléchargement des fichiers
node scripts/backup-export.mjs --storage --no-tables   # fichiers seuls
```

Sans `--storage`, il compte les fichiers et leur poids par bucket **sans rien
télécharger** : on sait ce que représente le transfert avant de le lancer.
Avec, il les écrit dans `<sortie>/storage/<bucket>/…`.

Il écrit un `_manifest.json` qui compte tout **et liste ce qui n'est pas
dedans**, pour que quiconque retrouve ce dossier dans deux ans sache ce qui
manque.

Deux garde-fous, **vérifiés par exécution** :

- il **refuse la clé publiable**. Avec elle le RLS s'appliquerait et l'export
  serait silencieusement vide — le pire des cas, puisqu'on croirait être
  couvert ;
- il **sort en code non nul** dès qu'une table ou un fichier manque. Un export
  partiel qui se croit complet est plus dangereux qu'un export absent.

> **Limite d'honnêteté :** seuls les garde-fous ont été exécutés. Le
> téléchargement effectif n'a **jamais tourné contre le vrai projet** — je n'ai
> pas la clé service role. Le premier lancement est à faire en regardant la
> sortie, et à comparer avec le nombre de fichiers annoncé par l'inventaire.

Ce qu'il ne couvre toujours pas : `auth.users` (les comptes de connexion,
inaccessibles par l'API REST) et le schéma. **Tes utilisateurs ne pourraient
pas se reconnecter à partir de cette seule copie.** C'est un filet, pas un
parachute.

### Le test de restauration `[NON FAIT]`

Toujours pas fait, et c'est toujours la seule façon de savoir si tout cela
fonctionne. Avec « Restore to new project », c'est maintenant une affaire de
quelques clics :

1. Database → Backups → **Restore to new project** sur une date ;
2. dans le projet créé, lancer :
   ```sql
   select (select count(*) from public.profiles) as profils,
          (select count(*) from public.messages) as messages,
          (select max(created_at) from public.messages) as dernier_message;
   ```
3. comparer avec la production (le 2026-11-29 : **3 360 profils, 7 470
   messages**) ;
4. noter ici le temps réel et l'écart constaté.

**Ne jamais restaurer vers le projet de production : une restauration
écrase.**

### Le filet en attendant : `scripts/backup-export.mjs`

Un export complet des tables de `public` vers des fichiers JSON que l'on garde
soi-même, hors de Supabase :

```powershell
$env:SUPABASE_URL = "https://rhxenzcdnfvpgjjefztx.supabase.co"
$env:SUPABASE_SERVICE_ROLE_KEY = "<Settings -> API -> service_role>"
node scripts/backup-export.mjs
```

Il lit par l'API REST avec la clé service role : aucun mot de passe de base
n'est nécessaire, et le RLS est contourné donc toutes les lignes sortent. Il
écrit un `_manifest.json` qui compte les lignes par table **et liste ce qui
n'est pas dedans**, pour que quiconque retrouve ce dossier dans deux ans sache
ce qui manque.

Deux garde-fous, vérifiés :

- il **refuse la clé publiable**. Avec elle, le RLS s'appliquerait et l'export
  serait silencieusement vide ou partiel — le pire des cas pour une
  sauvegarde, puisqu'on croirait en avoir une ;
- il **sort en code non nul** si une table échoue. Un export partiel qui se
  croit complet est plus dangereux qu'un export absent.

**Ce n'est pas une stratégie de sauvegarde**, et il ne faut pas le prendre pour
telle. Il n'exporte ni `auth.users` (les comptes eux-mêmes — l'API REST n'y
donne pas accès), ni le Storage (photos, vocaux), ni le schéma. C'est un filet
contre la perte totale des données applicatives, rien de plus.

## 6. Après un déploiement

- `GET /health` du backend → doit répondre. S'il échoue, chercher d'abord un
  `require()` sans ligne `COPY`.
- Ouvrir l'app : si le premier écran reste blanc, chercher un `app_error` avec
  `source = 'zone'` dans `analytics_events` (voir `docs/ERROR_HANDLING.md`).
- Un appel réel dans les deux sens, avec traduction. Rien ne remplace ce test :
  ni les tests unitaires, ni la CI ne couvrent le pipeline d'appel.
