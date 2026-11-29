-- 0104_discover_feed_hide_email.sql
--
-- Ferme le second chemin de fuite des adresses e-mail.
--
-- APPLICABLE IMMÉDIATEMENT, sans attendre quoi que ce soit — contrairement au
-- `revoke select (email)` de 0103, qui lui exige que le parc d'applications
-- soit à jour. Voir la section « compatibilité » plus bas.
--
--
-- ── LE PROBLÈME ──────────────────────────────────────────────────────────────
--
-- `discover_feed()` est déclarée `returns setof public.profiles` : elle rend
-- donc TOUTES les colonnes de la table, dont `email` et `email_unsub_token`.
--
-- Et elle est `security definer`, c'est-à-dire qu'elle s'exécute avec les
-- droits de son propriétaire. Un privilège de colonne posé sur la table — le
-- `revoke select (email)` de 0103 — **ne la couvre donc pas**. Les deux
-- correctifs sont nécessaires, aucun ne remplace l'autre :
--
--   0103  ferme la lecture DIRECTE   : select email from profiles
--   0104  ferme la lecture par la RPC : select * from discover_feed(...)
--
-- `email_unsub_token` n'est pas un détail : c'est le jeton qui autorise un
-- désabonnement aux e-mails (`backend/server.js:2891` le compare pour valider
-- la demande). Le distribuer dans le fil Discover permettrait de désabonner
-- n'importe qui de ses notifications par courriel.
--
--
-- ── LA MÉTHODE, ET POURQUOI CELLE-LÀ ─────────────────────────────────────────
--
-- La correction « évidente » serait de passer la fonction en
-- `returns table(...)` avec les 40 colonnes utiles. Elle a été écartée :
--
--   * changer le type de retour impose un `drop function` : la fonction
--     disparaît le temps du remplacement, et le fil Discover avec elle ;
--   * il faudrait déclarer 40 types à la main. Une seule erreur de type ou
--     d'ordre casse la découverte entière, et rien ne le dirait avant
--     l'exécution.
--
-- On garde donc `returns setof public.profiles` — signature inchangée, aucun
-- `drop`, aucun type à déclarer — et on vide les deux colonnes dans le
-- résultat :
--
--   to_jsonb(ligne) - 'email' - 'email_unsub_token'   → retire les clés
--   jsonb_populate_record(null::public.profiles, …)   → reconstruit la ligne,
--                                                       clés absentes = NULL
--
-- Le coût est un aller-retour JSON **par ligne rendue**, soit au plus
-- `p_limit` lignes (50 par défaut). Il s'applique après le filtrage, le tri et
-- la coupe — jamais sur toute la table.
--
--
-- ── L'ORDRE EST PRÉSERVÉ ─────────────────────────────────────────────────────
--
-- Point le plus délicat : lire une CTE ne conserve PAS son tri. Et l'ordre
-- porte ici toute la logique produit — boostés d'abord, puis les personnes en
-- ligne, puis les vrais comptes avant les comptes IA, puis un mélange
-- aléatoire stable sur la journée.
--
-- Le tri est donc figé dans un `row_number()` calculé avec EXACTEMENT la même
-- expression, et la requête externe trie dessus. `rn` est retiré du JSON comme
-- les deux autres clés (`jsonb_populate_record` ignore de toute façon les clés
-- inconnues, mais autant être explicite).
--
--
-- ── COMPATIBILITÉ ────────────────────────────────────────────────────────────
--
-- Rien ne casse, ni maintenant ni pour les versions déjà installées :
--
--   * la signature et le type de retour sont inchangés, donc PostgREST expose
--     la même chose et aucun client n'a à changer ;
--   * un client à jour demande `select(RemoteProfile.columns)`, qui ne
--     contient pas ces colonnes : il ne voit aucune différence ;
--   * un client ancien demande tout : il reçoit les mêmes colonnes qu'avant,
--     avec `email` et `email_unsub_token` à NULL. Or rien dans l'app ne les a
--     jamais lues (`RemoteProfile.fromMap` ne les mentionne pas), donc aucun
--     écran ne change ;
--   * le backend n'est pas concerné : il lit `profiles` directement avec le
--     service role (`ai_agents.js:175`, `server.js:2891`), pas par cette
--     fonction.
--
-- Rollback : réappliquer `0094_discover_online_first.sql` tel quel.
--
-- Vérification après application :
--
--   select email, email_unsub_token
--     from public.discover_feed('<un-uuid-de-profil>'::uuid, 5);
--   -- les deux colonnes doivent être NULL sur toutes les lignes
--
--   select count(*) from public.discover_feed('<un-uuid-de-profil>'::uuid, 50);
--   -- doit rendre autant de lignes qu'avant
--
-- Puis ouvrir Discover dans l'app : mêmes personnes, même ordre.

create or replace function public.discover_feed(
  p_user_id   uuid,
  p_limit     int    default 50,
  p_languages text[] default null,
  p_countries text[] default null
)
returns setof public.profiles
language sql
security definer
set search_path = public
as $$
  with me as (
    select id, lower(coalesce(language, '')) as lang
      from public.profiles
     where id = p_user_id
     limit 1
  ),
  blocked as (
    select case when blocker = p_user_id then blocked else blocker end as peer
      from public.blocked_users
     where blocker = p_user_id or blocked = p_user_id
  ),
  matched as (
    select case
             when requester = p_user_id then addressee
             else requester
           end as peer
      from public.friendships
     where status = 'accepted'
       and (requester = p_user_id or addressee = p_user_id)
  ),
  langs as (
    select array(
             select lower(x)
               from unnest(coalesce(p_languages, '{}'::text[])) as x
              where coalesce(x, '') <> ''
           ) as list
  ),
  countries as (
    select array(
             select lower(x)
               from unnest(coalesce(p_countries, '{}'::text[])) as x
              where coalesce(x, '') <> ''
           ) as list
  ),
  -- Identique à 0094, au `row_number()` près : filtres, tri et coupe
  -- inchangés, mot pour mot.
  picked as (
    select p.*,
           row_number() over (
             order by (coalesce(p.boosted_until, '-infinity') > now()) desc,
                      (coalesce(p.hide_online_status, false) = false
                       and p.last_seen is not null
                       and p.last_seen > now() - interval '3 minutes') desc,
                      coalesce(p.is_ai, false) asc,
                      md5(p.id::text || p_user_id::text || current_date::text)
           ) as rn
      from public.profiles p
      cross join me
      cross join langs
      cross join countries
     where p.id <> p_user_id
       and coalesce(p.discover_photo_url, '') <> ''
       and p.id not in (select peer from blocked)
       and p.id not in (select peer from matched)
       and (
         cardinality(langs.list) = 0
         or lower(coalesce(p.language, '')) = any (langs.list)
       )
       and (
         cardinality(countries.list) = 0
         or lower(coalesce(p.country, '')) = any (countries.list)
       )
       and not (
         coalesce(p.hide_from_country, false) = true
         and me.lang <> ''
         and lower(coalesce(p.language, '')) = me.lang
       )
     order by (coalesce(p.boosted_until, '-infinity') > now()) desc,
              (coalesce(p.hide_online_status, false) = false
               and p.last_seen is not null
               and p.last_seen > now() - interval '3 minutes') desc,
              coalesce(p.is_ai, false) asc,
              md5(p.id::text || p_user_id::text || current_date::text)
     limit greatest(coalesce(p_limit, 50), 0)
  )
  select (
           jsonb_populate_record(
             null::public.profiles,
             to_jsonb(picked) - 'email' - 'email_unsub_token' - 'rn'
           )
         ).*
    from picked
   order by picked.rn;
$$;

-- Droits inchangés par rapport à 0094, à ceci près qu'`anon` n'en a plus
-- besoin : l'application exige un compte pour voir le fil. (0103 fait le même
-- revoke ; répété ici pour que ce fichier soit autonome.)
revoke all on function public.discover_feed(uuid, int, text[], text[]) from public;
revoke execute on function public.discover_feed(uuid, int, text[], text[]) from anon;
grant execute on function public.discover_feed(uuid, int, text[], text[])
  to authenticated;
