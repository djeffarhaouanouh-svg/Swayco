-- 0120_discover_hide_dormant_mix_2h.sql
--
-- Le fil Discover : (1) on n'y montre plus les vrais comptes pas vus depuis une
-- semaine ; (2) le tirage qui choisit LES 800 candidats change toutes les deux
-- heures, au lieu d'une fois par jour.
--
-- NON APPLIQUÉE par l'écriture de ce fichier. À appliquer dans l'éditeur SQL de
-- Supabase. Peut être rejouée sans risque. REMPLACE 0117 : même signature, même
-- type de retour (aucun `drop`, aucun client à mettre à jour). Rollback :
-- réappliquer 0117_discover_feed_once_per_row.sql.
--
-- ── 1. LES COMPTES INACTIFS SORTENT DU FIL ───────────────────────────────────
--
-- Décidé le 2026-12-17 : « n'affiche plus les personnes pas connectées depuis
-- une semaine ». L'ordre était : boostés, en ligne, vrais comptes actifs, comptes
-- IA, puis — tout à la fin — les vrais comptes inactifs (rang 2). Le rang 2 est
-- retiré : un vrai compte qui n'a pas ouvert l'app depuis 7 jours n'est plus
-- rendu par la fonction.
--
-- La règle d'« actif » ne change pas (elle est écrite des deux côtés, ici et dans
-- lib/services/discover_mix.dart, et DOIT rester la même) :
--   - vu dans les 7 derniers jours, OU
--   - inscrit depuis moins de 3 jours, OU
--   - statut en ligne masqué (il n'écrit jamais last_seen : on ne peut pas savoir
--     — ne pas le traiter d'inactif).
-- Un compte IA n'est jamais inactif. Le client applique la même règle
-- (isDiscoverActive) : tant que cette migration n'est pas appliquée, c'est lui
-- qui les retire du fil.
--
-- ── 2. LE TIRAGE CHANGE TOUTES LES DEUX HEURES ───────────────────────────────
--
-- Quand il y a plus de candidats que de places (800), qui entre dans le lot est
-- décidé par un hachage de (profil, moi, DATE). Il était donc le même toute la
-- journée. Le hachage prend maintenant le numéro de la tranche de deux heures
-- (epoch / 7200) : le lot change toutes les deux heures, et chaque ouverture du
-- fil (qui remélange côté app) reste différente.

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
  -- Le rang de chacun : 0 vrai compte actif, 1 compte IA, 2 vrai compte
  -- inactif (0116). Calculé une fois ici pour que le `row_number()` et la
  -- coupe trient sur la MÊME valeur.
  ranked_all as (
    select p.*,
           case
             when coalesce(p.is_ai, false) then 1
             when coalesce(p.hide_online_status, false)
               or coalesce(p.created_at > now() - interval '3 days', false)
               or coalesce(p.last_seen > now() - interval '7 days', false)
               then 0
             else 2
           end as discover_tier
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
  ),
  -- Les vrais comptes INACTIFS (rang 2 : pas vus depuis 7 jours) ne sont plus
  -- dans le fil. Ils étaient relégués à la fin ; ils sont retirés (0120).
  ranked as (
    select * from ranked_all where discover_tier < 2
  ),
  picked as (
    select r.*,
           row_number() over (
             order by (coalesce(r.boosted_until, '-infinity') > now()) desc,
                      (coalesce(r.hide_online_status, false) = false
                       and r.last_seen is not null
                       and r.last_seen > now() - interval '3 minutes') desc,
                      r.discover_tier asc,
                      md5(r.id::text || p_user_id::text || (floor(extract(epoch from now()) / 7200))::bigint::text)
           ) as rn
      from ranked r
     order by (coalesce(r.boosted_until, '-infinity') > now()) desc,
              (coalesce(r.hide_online_status, false) = false
               and r.last_seen is not null
               and r.last_seen > now() - interval '3 minutes') desc,
              r.discover_tier asc,
              md5(r.id::text || p_user_id::text || (floor(extract(epoch from now()) / 7200))::bigint::text)
     limit greatest(coalesce(p_limit, 50), 0)
  )
  -- `discover_tier` et `rn` ne sont pas des colonnes de `profiles` : retirés du
  -- JSON avec les deux colonnes sensibles (0104).
  --
  -- La reconstruction est dans le FROM, PAS dans la liste du SELECT : écrite
  -- `( jsonb_populate_record(…) ).*`, elle était réévaluée pour chaque colonne
  -- de chaque ligne (voir l'en-tête). Ne pas la remettre là-haut.
  select prof.*
    from picked
   cross join lateral jsonb_populate_record(
           null::public.profiles,
           to_jsonb(picked) - 'email' - 'email_unsub_token' - 'rn' - 'discover_tier'
         ) as prof
   order by picked.rn;
$$;

-- Droits inchangés (0104).
revoke all on function public.discover_feed(uuid, int, text[], text[]) from public;
revoke execute on function public.discover_feed(uuid, int, text[], text[]) from anon;
grant execute on function public.discover_feed(uuid, int, text[], text[])
  to authenticated;
