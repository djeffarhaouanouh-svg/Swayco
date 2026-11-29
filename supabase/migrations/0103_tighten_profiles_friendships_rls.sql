-- 0103_tighten_profiles_friendships_rls.sql
--
-- ⚠️  NE PAS APPLIQUER AVANT D'AVOIR LU LA SECTION « AVANT D'APPLIQUER ».
--
-- Referme les policies ouvertes de 0002_profiles_friendships.sql, qui n'ont
-- jamais été révisées :
--
--   create policy "anon_update_profiles" on public.profiles for update using (true);
--   create policy "anon_insert_profiles" on public.profiles for insert with check (true);
--   create policy "anon_all_friendships" on public.friendships for all using (true) with check (true);
--
-- `for update using (true)` sans clause `TO` s'applique à `anon` ET à
-- `authenticated` : n'importe quel porteur de la clé publiable — laquelle est
-- compilée dans l'app, donc extractible — pouvait réécrire la ligne de
-- n'importe quel profil (nom, bio, photos, langue, pays) et créer, accepter ou
-- supprimer n'importe quelle amitié. Une amitié forcée ouvre en plus les
-- surfaces qui en dépendent (appel, messages).
--
-- 0060_protect_subscription_columns.sql avait déjà colmaté le volet argent
-- (is_pro, subscription_tier, pro_expires_at) par un trigger, en documentant
-- précisément cette faille. Ce fichier referme le reste.
--
--
-- ── CE QUE CETTE MIGRATION NE FAIT PAS ───────────────────────────────────────
--
-- 1. Elle ne touche PAS la lecture de `profiles` (`anon_read_profiles`).
--    Swayco est une application de découverte : les profils des autres DOIVENT
--    être lisibles. `ProfileApi` les lit directement
--    (`profile_api.dart:1038`, `.select().inFilter('id', ids)`), hors du
--    `discover_feed()`. Restreindre la lecture à sa propre ligne couperait
--    l'affichage des profils pairs, des avatars de conversation et des
--    demandes d'ami.
--
-- 2. Elle ne referme donc PAS l'exposition de `profiles.email`, qui reste
--    lisible par tout porteur de la clé publiable. Le correctif propre est un
--    `revoke select (email) on public.profiles from anon, authenticated` — le
--    service role n'est pas concerné, donc `ai_agents.js` (qui lit bien cette
--    colonne, lignes 175 et 187) continue de fonctionner.
--
--    MAIS un revoke de colonne casse `select=*`, et le client en fait deux :
--      * lib/services/profile_api.dart:989   `_c.from('profiles').select()`
--      * lib/services/profile_api.dart:1038  `.select().inFilter('id', ids)`
--    Il faut d'abord y passer une liste explicite de colonnes. Fait à
--    l'aveugle, l'oubli d'une colonne casse une fonctionnalité en silence.
--    C'est une étape séparée, à faire avec l'app sous les yeux.
--
--
-- ── AVANT D'APPLIQUER ────────────────────────────────────────────────────────
--
-- Les migrations de ce dépôt sont appliquées à la main dans l'éditeur SQL, et
-- certaines ne l'ont jamais été : les fichiers ne sont PAS la source de vérité
-- du schéma. Un sondage en lecture seule du 2026-11-29 a montré que le rôle
-- `anon` n'obtient AUCUNE ligne sur messages, profiles, friendships, reports ni
-- analytics_events — la base réelle est donc déjà plus stricte que 0002.
--
-- Il faut donc d'abord constater l'état réel :
--
--   select tablename, policyname, cmd, roles,
--          coalesce(qual, '—') as using_expr,
--          coalesce(with_check, '—') as check_expr
--     from pg_policies
--    where schemaname = 'public'
--      and tablename in ('profiles', 'friendships')
--    order by tablename, cmd, policyname;
--
-- Lecture du résultat :
--   * une policy `anon_update_profiles` / `anon_insert_profiles` /
--     `anon_all_friendships` avec `using_expr = true` → cette migration
--     corrige une faille réelle, l'appliquer ;
--   * ces policies absentes, et d'autres déjà restreintes à `auth.uid()` →
--     le trou est déjà fermé autrement. Comparer les expressions ci-dessous
--     avec celles en place et NE PAS écraser une règle plus fine sans
--     l'avoir comprise.
--
-- Tout est idempotent (`drop policy if exists` avant chaque `create`), donc
-- rejouable sans erreur. Rien n'est détruit : aucune donnée n'est touchée,
-- seules les règles d'accès changent.
--
-- Rollback : réappliquer les trois `create policy` de
-- 0002_profiles_friendships.sql. À n'utiliser qu'en cas de régression
-- fonctionnelle constatée, en sachant que cela réouvre la faille.
--
--
-- ── VÉRIFIÉ CÔTÉ CLIENT ──────────────────────────────────────────────────────
--
-- Chaque écriture cliente sur `profiles` porte déjà sur sa propre ligne, donc
-- `id = auth.uid()` ne change aucun comportement légitime :
--   * profile_api.dart:1302  update(patch).eq('id', userId)
--       → appelé par profile_screen.dart:765 avec `userId: _deviceId`,
--         l'identifiant du compte connecté ;
--   * profile_api.dart:1804  delete().eq('id', userId)
--       → appelé par settings_screen.dart:455 avec `uid`, le compte connecté.
-- L'identité est cohérente dans tout le projet : profiles.id == auth.uid().

-- ── profiles : écriture réservée à sa propre ligne ───────────────────────────

drop policy if exists "anon_update_profiles" on public.profiles;
drop policy if exists "profiles_update_own" on public.profiles;
create policy "profiles_update_own"
  on public.profiles for update
  to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

-- L'app crée sa ligne de profil juste après l'inscription (ensureMyProfileRow).
-- `with check` l'autorise pour soi, et pour personne d'autre.
drop policy if exists "anon_insert_profiles" on public.profiles;
drop policy if exists "profiles_insert_own" on public.profiles;
create policy "profiles_insert_own"
  on public.profiles for insert
  to authenticated
  with check (id = auth.uid());

-- Suppression de compte (App Store §5.1.1(v)). La voie principale reste la
-- RPC delete_my_account() en SECURITY DEFINER, qui efface auth.users et
-- cascade ; cette policy couvre le nettoyage direct fait juste avant par
-- ProfileApi.deleteMyProfile.
drop policy if exists "profiles_delete_own" on public.profiles;
create policy "profiles_delete_own"
  on public.profiles for delete
  to authenticated
  using (id = auth.uid());

-- ── friendships : n'agir que sur ses propres liens ───────────────────────────
--
-- `for all using (true) with check (true)` laissait fabriquer une amitié entre
-- deux tiers, s'auto-accepter comme ami de n'importe qui, ou supprimer les
-- amitiés des autres. On remplace la policy fourre-tout par une règle par
-- opération, toujours ancrée sur l'utilisateur connecté.

drop policy if exists "anon_all_friendships" on public.friendships;

-- Lecture : les liens où l'on figure. Les compteurs et listes publics passent
-- par les fonctions SECURITY DEFINER (friendship_counts,
-- friendship_accepted_peers), qui ne sont pas soumises au RLS.
drop policy if exists "friendships_select_mine" on public.friendships;
create policy "friendships_select_mine"
  on public.friendships for select
  to authenticated
  using (requester = auth.uid() or addressee = auth.uid());

-- Création : uniquement en tant que demandeur. Empêche de forger une demande
-- venant de quelqu'un d'autre.
drop policy if exists "friendships_insert_as_requester" on public.friendships;
create policy "friendships_insert_as_requester"
  on public.friendships for insert
  to authenticated
  with check (requester = auth.uid());

-- Mise à jour : accepter / refuser une demande reçue, ou modifier la sienne.
-- Les deux côtés en ont besoin (le destinataire accepte, le demandeur annule).
drop policy if exists "friendships_update_mine" on public.friendships;
create policy "friendships_update_mine"
  on public.friendships for update
  to authenticated
  using (requester = auth.uid() or addressee = auth.uid())
  with check (requester = auth.uid() or addressee = auth.uid());

-- Suppression : retirer un ami, ou reprendre un like / une demande envoyée.
drop policy if exists "friendships_delete_mine" on public.friendships;
create policy "friendships_delete_mine"
  on public.friendships for delete
  to authenticated
  using (requester = auth.uid() or addressee = auth.uid());

-- `anon` n'a aucune raison d'écrire dans ces deux tables : tout passe par un
-- compte. La lecture de `profiles` reste ouverte (voir plus haut).
revoke insert, update, delete on public.profiles from anon;
revoke insert, update, delete on public.friendships from anon;

-- ── APRÈS APPLICATION : à vérifier dans l'app ────────────────────────────────
--
-- Rejouer la requête pg_policies ci-dessus, puis, avec un compte de test :
--   1. modifier son profil (nom, bio, photo)  → doit marcher ;
--   2. ouvrir le profil d'un autre            → doit s'afficher ;
--   3. envoyer une demande d'ami              → doit marcher ;
--   4. accepter une demande reçue             → doit marcher ;
--   5. retirer un ami                         → doit marcher ;
--   6. créer un compte neuf                   → la ligne profil doit se créer.
-- Un échec sur l'un de ces points signifie que le code écrit ailleurs que sur
-- sa propre ligne : corriger le code, pas la policy.
