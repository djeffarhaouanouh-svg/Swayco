# Erreurs et observabilité

État au 2026-11-29.

---

## 1. Le problème de départ

`main.dart` posait bien trois filets globaux — `runZonedGuarded`,
`FlutterError.onError`, `PlatformDispatcher.instance.onError` — mais les trois
ne faisaient qu'un `debugPrint`.

**`debugPrint` ne fait rien en release.** En production, toute erreur non
rattrapée disparaissait donc sans laisser de trace. Le commentaire d'origine
l'admettait : « it's the only thing we have left ». C'est exactement la
situation où une app dysfonctionne sans que son propriétaire le sache.

Aucun outil de crash reporting n'est installé — vérifié dans `pubspec.yaml` :
ni Sentry, ni Crashlytics, ni équivalent.

## 2. Ce qui est en place `[VÉRIFIÉ]`

`lib/services/error_reporter.dart`, 14 tests dans
`test/error_reporter_test.dart`.

Les trois filets appellent désormais `ErrorReporter`, qui émet un événement
`app_error` dans le pipeline d'analytics existant :

```
ErrorReporter → Analytics.track('app_error')
              → POST /api/events        (backend/analytics.js)
              → public.analytics_events (migration 0017, RLS verrouillée)
              → console admin
```

| Source | Ce qu'elle attrape |
|---|---|
| `flutter` | erreurs du framework (build, layout, paint) |
| `platform` | erreurs remontées par la plateforme — marquées fatales |
| `zone` | tout ce qui échappe aux deux autres, notamment une exception asynchrone au démarrage : le cas de l'écran blanc sans trace |

Champs envoyés : `source`, `type`, `signature`, `message`, `stack`,
`occurrence`, `fatal`, et `context` quand il y en a.

### Pourquoi pas Sentry

Le pipeline d'événements existait déjà, alimentait déjà la console admin, et
n'exigeait ni dépendance supplémentaire, ni compte externe, ni SDK de plus au
démarrage. Le point d'entrée est centralisé dans `ErrorReporter` : si le volume
justifie un jour un outil dédié, c'est le seul fichier à changer.

### Deux pièges traités

Sans eux, la remontée aurait fait plus de mal que de bien.

**Le flot.** Une exception levée dans un `build()` se relève à chaque frame,
~60 fois par seconde. Envoyée telle quelle, elle saturerait le tampon
d'analytics (plafonné à 200 événements, les plus anciens tombent) et chasserait
tous les vrais événements. D'où la déduplication : une signature est envoyée au
plus **3 fois par session**, puis seulement comptée. Savoir qu'une erreur s'est
produite trois fois suffit à la diagnostiquer ; deux mille fois n'apprend rien
de plus. Un plafond de 50 signatures distinctes borne aussi la mémoire.

La signature combine le type de l'erreur et **la première ligne de pile de
notre code** (pas celle du framework) : deux occurrences du même bug au même
endroit se regroupent, même si le message varie.

**La vie privée.** Un message d'exception peut contenir le texte d'un message,
une adresse e-mail, un jeton. `ErrorReporter.redact()` masque, volontairement
sans nuance : jetons `Bearer`, adresses e-mail, JWT, toute suite opaque de
40 caractères ou plus, et les UUID — qui ne sont pas des secrets mais
identifient des personnes.

En cas de doute, on efface. Un message amputé reste diagnosticable ; une
adresse partie dans une table d'analytics, non. Les tests vérifient aussi que
le **texte utile survit** : `TimeoutException … livekit/token timed out` passe
intact.

**Jamais de données privées dans les logs** reste la règle : ni corps de
message, ni mot de passe, ni jeton, ni donnée personnelle. `app_error` ne
transporte que type, signature, pile et message expurgé.

### Une contrainte à ne pas oublier

`backend/analytics.js:110` jette **la totalité** des `props` si leur JSON
dépasse 4000 caractères — sans erreur et sans trace. On obtiendrait une ligne
`app_error` vide de tout détail. D'où les bornes : message 300 caractères,
pile 1200, six lignes au plus.

## 3. Comment s'en servir

Dans la console admin, sur `analytics_events`, filtrer `event = 'app_error'`.

- `signature` regroupe les occurrences d'un même bug : c'est la colonne à
  grouper pour classer par fréquence.
- `fatal = true` → l'app était probablement inutilisable à cet instant.
- `source = 'zone'` au démarrage → un échec de boot, le plus grave : l'écran
  est blanc et l'utilisateur ne peut rien faire.
- `occurrence` dit combien de fois la signature avait déjà été vue **dans cette
  session** avant celle-ci.

Requête de tri par fréquence :

```sql
select props->>'signature' as signature,
       props->>'type'      as type,
       count(*)            as sessions,
       max(created_at)     as derniere
  from public.analytics_events
 where event = 'app_error'
   and created_at > now() - interval '7 days'
 group by 1, 2
 order by sessions desc
 limit 30;
```

## 4. Ce qui mérite une alerte

Aucune alerte automatique n'existe — il n'y a pas d'outil pour les porter. Les
seuils ci-dessous sont à surveiller à la main, ou à câbler le jour où un outil
arrive :

| Signal | Pourquoi c'est grave |
|---|---|
| un `app_error` `source = 'zone'` qui apparaît après un déploiement | échec de démarrage : l'app ne s'ouvre plus |
| une signature nouvelle qui grimpe en quelques heures | régression fraîchement déployée |
| `[auth-gate]` qui persiste des semaines après la mise à jour | des clients anciens restent, les drapeaux d'authentification ne peuvent pas être posés |
| `/health` du backend qui échoue | un `require()` sans ligne `COPY` dans le `Dockerfile` — le job CI `dockerfile-covers-backend` attrape le cas en amont |
| un 502 sur `/translation/fix` | plus de traduction pendant les appels |

## 5. Ce qui n'est PAS fait `[NON FAIT]`

- **Aucune alerte opérationnelle.** Rien ne prévient : il faut regarder la
  console. C'est le principal manque restant.
- **Le backend n'a pas d'identifiant de corrélation.** Les erreurs partent dans
  `console.error` (visibles dans les logs Railway) sans identifiant partagé
  avec la requête du client, donc relier une erreur serveur à l'erreur app
  correspondante se fait à la main, par horodatage.
- **Le reste du code n'a pas été audité** pour les `catch` qui avalent une
  erreur sans trace. Les trois filets globaux attrapent ce qui n'est pas
  rattrapé ; ils ne voient rien d'un `catch (_) {}` local. Un recensement reste
  à faire.
- **Rien n'est vérifié en production.** `ErrorReporter` est testé unitairement
  (14 tests) mais aucune ligne `app_error` n'a encore été observée dans
  `analytics_events` : il faut un déploiement pour le confirmer. **Ne pas
  considérer la remontée comme opérationnelle avant d'avoir vu une vraie
  ligne.**
