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
**0 erreur, 0 warning, 184 tests verts.**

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
