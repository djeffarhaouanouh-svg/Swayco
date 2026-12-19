# Swayco — consignes projet

## Flutter 3.47.1 — le verrou du 3.41.2 est levé

**Un seul SDK partout : le 3.47.1 global.** Plus de worktree épinglé, plus de
double version, plus de divergence entre ce qu'on analyse et ce qu'on publie.

### Ce qui bloquait, et comment c'est réglé

`livekit_client 2.7.0` ne compilait pas sur Dart 3.13 : il lisait
`publishOptions.videoCodec` après un `await`, et la promotion non-null ne
survit plus au point de suspension. **`livekit_client 2.14.0` corrige cela**
(il exige Dart ≥ 3.10), avec `flutter_webrtc 1.6.3`.

Une seule rupture d'API à la migration, dans `lib/services/audio_controller.dart` :
le callback global `onConfigureNativeAudio` a disparu au profit de
`AudioManager.instance.setAudioSessionOptions`.

**Attention si tu y touches.** En mode *automatique*, la 2.14 construit
elle-même la configuration Apple et **ignore** celle qu'on lui passe : poser
des options fait basculer LiveKit en mode *manuel*, où il ne gère plus la
session Apple tout seul. C'est assumé, parce que `mixWithOthers` est
indispensable — sans lui la session audio de LiveKit écrase celle de
l'AppDelegate et **la voix de traduction est muette sur iPhone**. Le fichier
porte une `ignore_for_file: experimental_member_use` : cette API est publiée
comme expérimentale et peut encore bouger.

### Ce que la montée a révélé

Le 3.47 a des lints que le 3.41.2 n'avait pas, et deux ont trouvé de vrais
défauts : `block_api.dart` et `friendship_api.dart` rendaient une `Future`
sans `await` à l'intérieur d'un `try`, donc **le `catch` ne rattrapait rien**
et un échec réseau remontait au lieu de rendre une liste vide.

Ne pas se laisser avoir, en revanche, par le lint `valid_regexps` sur
`chat_thread_screen.dart` : la regex emoji est **valide**, vérifiée par
exécution (emojis, drapeaux, familles ZWJ, teints). L'analyseur ne connaît
simplement pas `\p{Extended_Pictographic}`.

### Comment vérifier avant de pousser

```bash
flutter analyze
flutter test
```

Le SDK global suffit désormais pour les deux. Référence actuelle :
**0 erreur, 0 warning, 315 tests verts** (et `npm test` dans `backend/` :
147 verts).

`onReorder` sur `ReorderableListView` est maintenant déprécié au profit de
`onReorderItem` — l'inverse exact de la contrainte d'avant. Pas urgent, ça
fonctionne encore.

## Ne jamais builder sans la configuration client

Google Play a suspendu la 6.1.7 : l'AAB avait été compilé sans les
`--dart-define`, donc sans Supabase. L'app démarrait, et « Sign in » ne
répondait pas.

Les valeurs vivent dans `dart_defines.env` (une seule source de vérité,
identifiants publics, pas des secrets). Builder avec :

```bash
flutter build appbundle --release --dart-define-from-file=dart_defines.env
```

Ou plus simplement `.\build-release.ps1`, qui prend le bon Flutter, passe
les defines et vérifie l'artefact produit.

`scripts/verify-release.sh` relit le binaire compilé (`libapp.so` d'un
`.aab`, `App.framework/App` d'un `.ipa`/`.app`) et refuse un artefact dont
la configuration a disparu. Le workflow iOS l'exécute avant toute signature.

## Performance : afficher d'abord, relire ensuite

Refonte du 2026-12-08. Le principe partout : **peindre tout de suite ce qu'on
sait déjà, relire le réseau comme avant, remplacer.** Aucun de ces caches n'est
une source de vérité ; tout ce qui se *décide* (cadenas, « lu », blocage) se
décide toujours sur la lecture réseau.

- **Images : `cachedImage(url)`, jamais `Image.network(url)`.**
  `Image.network` ne garde rien sur l'appareil : chaque photo était
  retéléchargée à chaque lancement. `lib/services/cached_image.dart` écrit le
  fichier au premier passage (dossier temporaire, 200 Mo max, 7 jours) et ne
  fait rien de plus sur le web. Pour une petite image, passer `decodeWidth`
  (`decodeWidthFor(context, taille)`) : une photo de 1600 px dans un rond de
  44 points n'a pas à occuper 10 Mo décodée. Un `precacheImage` doit utiliser
  le **même** fournisseur que le widget, sinon il remplit un cache que
  personne ne lit.
- **Profils : `ProfileCache`** (mémoire). Rempli tout seul par
  `ProfileApi.fetchById` / `fetchByIds`. Un écran qui montre quelqu'un le lit
  de façon synchrone dans `initState`, puis relit le profil.
- **Fils : `ThreadCache`** (mémoire + 40 derniers messages de 20 fils sur
  l'appareil, rangés par compte). `ChatThreadScreen._seedFromMemory` pose le
  fil avant la première image ; `_applyRows` est **le seul endroit** où une
  lecture réseau remplace la liste (flux temps réel, lecture directe et
  sondages y passent tous).
- **Ouverture d'un fil** : toutes les lectures partent en même temps dans
  `_bootstrap` (étape 1), messages compris (`_startLive`). Ne pas remettre un
  `await` réseau devant `_startLive()`.
- **Sondage de secours du fil** : il relit la *fin* (30 messages,
  `mergeMessageTail`), la fenêtre entière seulement toutes les 32 s. Ne pas le
  remettre à 1000 messages toutes les 4 s.
- **Envoi d'un texte** : bulle posée tout de suite (`_outbox`, atténuée),
  remplacée par le vrai message dans `_applyRows`. `_messages` ne contient
  jamais que ce que le serveur a dit.
- **Traductions gardées : bornées par FIL, pas par date.** `TranslationCache`
  ne garde que celles des 40 fils ouverts le plus récemment (les préférences
  sont relues en entier à chaque démarrage : sans borne, elles ne faisaient
  que grossir). Ne pas les faire expirer par ancienneté des messages : la
  traduction est automatique à l'ouverture, donc une traduction jetée est une
  traduction repayée — et une bulle qui rebascule — à chaque visite.
- **Mesure** : `PerfTrace` envoie `perf_thread_open` dans `analytics_events`
  (`latency_ms` = délai avant les premiers messages, `props.source` =
  `memory` / `disk` / `network`). C'est le chiffre à suivre. **Une ouverture
  sur dix seulement** est envoyée (`props.sample` = 10), pour ne pas grossir
  la table ; les centiles n'en souffrent pas.
- **Backend** : `backend/translate_cache.js` garde en mémoire les réponses de
  `/translation/text` (clé = hachage du prompt exact). Nouveau fichier, donc
  **sa ligne `COPY` dans le `Dockerfile`** — elle y est.

### Étendu à toute l'app (2026-12-09)

La même règle, plus une seconde : **ce qui ne dépend de rien part en même
temps.** Presque tout le temps perdu venait de lectures indépendantes faites
l'une derrière l'autre (60 à 120 ms chacune, mesuré ; 3 à 4 fois plus sur un
réseau mobile).

- **Démarrage (`lib/main.dart`)** : Supabase, Firebase, RevenueCat, les
  réglages et les shaders partent ensemble ; AdMob n'est plus attendu. Le
  profil du compte est lu **une** fois (`_bootProfile` passe la réponse de
  `_resolveNeedsOnboarding` à `_hydrateAuthedSession`), et l'écriture du profil
  ne retient plus l'écran de démarrage. Ce qui dépend de Supabase reste rangé
  **après** lui.
- **Discover** : `ProfileApi.prewarmDiscoverFeed` lance le fil pendant la
  vérification du compte ; le premier `fetchDiscoverFeed` sans filtre le
  reprend (une fois, s'il a rendu quelqu'un, et s'il a moins de 20 s). Mon
  profil vient de `ProfileCache.getFull` (il ne sert qu'à classer), les amis à
  retirer sont lus en même temps que le fil.
- **`discover_feed` en SQL — ne jamais écrire `( f(x) ).*`.** PostgreSQL
  réévalue `f` pour **chaque colonne** : la fonction mettait 2,8 s pour 800
  lignes (48 colonnes), contre 0,2 s pour les lire dans la table. La
  reconstruction de la ligne va dans le `FROM` (`cross join lateral … as
  prof`, puis `prof.*`). Migration `0117`, qui **remplace `0116`**.
- **Profil** : `ProfileScreen._seedFromCache` peint tout de suite un profil
  déjà lu **en entier** (`getFull`, jamais un instantané partiel). Les boutons
  de relation (ami, demande, blocage) attendent `_relationReady` : leur place
  est gardée, ils ne se devinent pas. Plus d'indicateur à chaque relecture.
- **Blocages** : `BlockApi.fetchHiddenPeerIds(moi)` pour cacher quelqu'un (ids
  seulement, deux lectures en parallèle, mutualisées quand plusieurs écrans les
  demandent au même instant). `fetchMyBlockedProfiles` est réservé à l'écran
  qui **affiche** les bloqués. Aucun cache : un blocage se décide sur le
  réseau.
- **Liste des messages** : le cadenas, les groupes et le compte officiel
  partent avec la première vague (`_loadLock`, `_loadGroupsAndOfficial`), plus
  après elle.
- **Traduction** : `tryFetchTextTranslation` rend `null` quand ça a **échoué**.
  Un texte rendu inchangé (émoji, « ok ») est une vraie réponse : pas de
  nouvel essai, et `TranslationCache.noteUnchanged` évite de le redemander de
  la session — **en mémoire seulement**, pour qu'une erreur du moteur ne fige
  pas une phrase pour toujours. Le serveur marque `fallback: true` quand le
  moteur n'a rien rendu.
- **Un appel entrant ne dépend plus d'une lecture de profil** : cache, sinon
  2 s au plus et jamais d'exception (`root_shell._handleIncomingCall`). Avant,
  une lecture ratée faisait perdre l'appel.

### États d'une page : trois composants, pas des copies

- **Rien à montrer** : `PageLoader` (`lib/widgets/page_loader.dart`).
- **Le chargement a échoué** : `LoadFailedView(onRetry:, titleKey:)`. Jamais un
  texte d'exception, jamais sans bouton pour réessayer.
- **On sait déjà quelque chose** : on le peint (`ProfileCache`, `ThreadCache`,
  `ChatListCache`) et on relit.

Deux règles qui vont avec : une relecture **en arrière-plan** qui échoue ne
remplace jamais ce qui est affiché par un écran d'erreur, et une lecture
**réussie** efface l'erreur d'avant (les pages Messages et Demandes restaient
bloquées sur leur erreur après un seul accroc réseau).

## Discover : ceux qui répondent d'abord

Décidé le 2026-12-08 : **mieux vaut un compte IA qui répond qu'une vraie
personne qui ne vient plus.** L'ordre n'est plus « les vrais comptes avant
les IA » mais :

1. boostés, 2. vrais comptes **actifs**, 3. comptes IA. **Les vrais comptes
inactifs ne sont plus montrés du tout** (décidé le 2026-12-17 : « n'affiche
plus les personnes pas connectées depuis une semaine » ; ils étaient d'abord
relégués à la fin du fil).

« Actif » (`isDiscoverActive`, `lib/services/discover_mix.dart`) : vu dans les
7 derniers jours, **ou** inscrit depuis moins de 3 jours, **ou** statut en
ligne masqué. Ce dernier cas n'est pas une faveur : qui masque son statut
n'écrit jamais `last_seen` (`ProfileApi.touchLastSeen`), donc on ne peut pas
savoir — ne pas le traiter d'inactif.

La même règle est écrite en SQL dans `discover_feed`
(`supabase/migrations/0120_discover_hide_dormant_mix_2h.sql`, qui reprend et
remplace `0117`, elle-même héritière de `0116`). **Les deux doivent rester
d'accord** : changer le seuil d'un côté, c'est le changer de l'autre.

Le reste du mélange : toujours un tirage au sort, jamais un ordre fixe. Il est
refait **à chaque ouverture et toutes les deux heures** (si l'app reste
ouverte), pour les cartes — la tranche de deux heures entre dans le hachage de
`discover_feed` — comme pour l'ordre des bulles pays.

## i18n

Toute chaîne visible par l'utilisateur va dans **les 12 maps** de
`lib/services/app_strings.dart` (fr en es it pt nl ar ru zh ko de ja), pas
seulement fr/en. Une clé manquante retombe silencieusement sur l'anglais.

## Pipeline d'appel : natif Apple + DeepSeek + voix de l'iPhone

**C'est l'architecture voulue, sur iPhone :**

1. **STT** : reconnaissance vocale native d'Apple (`SFSpeechRecognizer`), sur le téléphone.
2. **Traduction** : DeepSeek (`/translation/fix`).
3. **TTS** : voix native de l'iPhone (`flutter_tts`, événements `tts=local`).

**Ni Whisper, ni Grok sur iOS.** Ils ont été écartés, plusieurs fois, volontairement.
Si « grok stt » apparaît dans les logs du serveur pendant un appel iPhone, ce n'est
PAS le fonctionnement normal : le code est tombé sur son repli cloud
(`_startFallback` dans `lib/swayco/sway_local_mic_streamer_io.dart`). C'est un bug à
corriger à la cause, pas un comportement à accepter.

**Piège connu (build iOS GitHub), corrigé le 2026-10-16 :** le détecteur de voix s'appuie sur
sherpa-onnx. Son `xcframework` était ignoré par git, donc absent des builds GitHub (depuis le
20 août, fin de MacinCloud) : le repli cloud se déclenchait alors que tout marchait en local.
Il est maintenant **versionné** dans `native/sherpa_onnx_ios_patched/ios/sherpa_onnx.xcframework`
(tranche iPhone `ios-arm64` seulement, 24 Mo). Ne pas le remettre dans le `.gitignore`.
Copie complète (avec simulateur) sauvegardée hors dépôt ; `setup.sh` la régénère.

**Observabilité :** `DebugOverlay.log` est muet en release. Les lignes de choix du moteur STT
(`stt engine…`, `stt fallback…`, `stt VAD…`) partent vers `analytics_events`, événement
`stt_debug`, sans aucune phrase dite.

**Texte des appels gardé 7 jours (2026-12-19)** : table `call_phrase_log`, pour tout le
monde, activé par défaut. Condition : la personne a vu la ligne `call_text_notice`
(page « Reconnaissance vocale » ou petite feuille, une fois par compte) et ne l'a pas
coupé dans Réglages > Confidentialité. `CallTextLog.flag` part avec chaque phrase ; la
règle serveur est `phraseLogUid` (`backend/fix_rules.js`). Ne jamais garder sans cette
ligne, ni allonger la durée sans changer aussi `legal-site/privacy.html`.
