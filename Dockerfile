# --- Flutter Web (release) ---
# Pinned to the release Flutter (see CLAUDE.md, FLUTTER_VERSION in
# ios-release.yml). `stable` moves on: from Flutter 3.47 / Dart 3.13 on,
# livekit_client 2.7.0 no longer compiles, the web build fails here and Railway
# keeps serving the previous bundle.
FROM ghcr.io/cirruslabs/flutter:3.41.2 AS flutter-build

WORKDIR /app
COPY pubspec.yaml pubspec.lock ./
# pubspec.yaml carries `path:` overrides for the patched sherpa_onnx iOS/macOS
# plugins. `pub get` resolves them even for a web build, so the directories have
# to be present or it fails with "could not find package sherpa_onnx_ios".
COPY native ./native
RUN flutter pub get

COPY analysis_options.yaml ./
COPY lib ./lib
COPY web ./web
COPY assets ./assets
COPY dart_defines.env ./dart_defines.env

# Bake client config from dart_defines.env — never Railway ARG + `${VAR:-}`
# inside RUN. That interpolation turns `https://….supabase.co` into
# `https://….supabase.cO` and leaves TOKEN_API_BASE empty.
RUN flutter config --no-analytics \
  && flutter build web --release --dart-define-from-file=dart_defines.env

# --- Node: API + static web ---
# Miroir ECR : Docker Hub renvoie 429 sur les builders partages.
FROM public.ecr.aws/docker/library/node:22-alpine AS runtime

WORKDIR /app
ENV NODE_ENV=production

COPY backend/package.json backend/package-lock.json ./
RUN npm ci --omit=dev

COPY backend/server.js ./server.js
COPY backend/notify.js ./notify.js
COPY backend/apns_voip.js ./apns_voip.js
COPY backend/stripe.js ./stripe.js
COPY backend/revenuecat.js ./revenuecat.js
# LiveKit Egress (dev-only call recording) — required by server.js (require('./egress')).
COPY backend/egress.js ./egress.js
COPY backend/analytics.js ./analytics.js
COPY backend/tiers.js ./tiers.js
# Online "X en ligne" broadcast tables — required by server.js (require('./nationalities')).
COPY backend/nationalities.js ./nationalities.js
# Re-engagement emails — required by notify.js (require('./email')).
COPY backend/email.js ./email.js
# Notifications d'engagement planifiees — required by server.js (require('./engagement')).
COPY backend/engagement.js ./engagement.js
# L'hôtesse d'accueil — required by server.js (require('./hostess')).
COPY backend/hostess.js ./hostess.js
# Comptes IA (file d'actions, repondeur) — required by server.js (require('./ai_agents')).
COPY backend/ai_agents.js ./ai_agents.js
# Présence des comptes IA (toujours quelques-uns en ligne) — required by
# server.js (require('./ai_presence')). Sans cette ligne le serveur plante au démarrage.
COPY backend/ai_presence.js ./ai_presence.js
# Transcription des vocaux du chat — required by server.js (require('./voice_transcribe')).
COPY backend/voice_transcribe.js ./voice_transcribe.js
COPY backend/auth_gate.js ./auth_gate.js
COPY backend/upstream_gate.js ./upstream_gate.js
COPY backend/fix_rules.js ./fix_rules.js
# Cache mémoire des réponses de /translation/text — required by server.js
# (require('./translate_cache')). Sans cette ligne le serveur plante au démarrage.
COPY backend/translate_cache.js ./translate_cache.js
COPY --from=flutter-build /app/build/web ./web
# Static legal site (Terms / Privacy / Help) — served by server.js at
# /terms, /privacy, /help, /legal alongside the Flutter web bundle.
COPY legal-site ./legal-site
# Landing page, served by server.js at /bienvenue (a new folder needs its own
# COPY line: nothing is copied by wildcard here).
COPY landing ./landing

EXPOSE 8080
ENV PORT=8080

CMD ["node", "server.js"]
