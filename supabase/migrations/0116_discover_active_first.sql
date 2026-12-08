-- 0116_discover_active_first.sql
--
-- Le fil Discover : ceux qui répondent d'abord.
--
-- NON APPLIQUÉE par l'écriture de ce fichier. À appliquer dans l'éditeur SQL
-- de Supabase. Peut être rejouée sans risque.
--
--
-- ── LE PROBLÈME ──────────────────────────────────────────────────────────────
--
-- Jusqu'ici l'ordre était : boostés, en ligne, puis TOUS les vrais comptes
-- avant les comptes IA, sans regarder s'ils venaient encore. On tombait donc
-- sans cesse sur des gens qui n'ont pas ouvert l'app depuis des mois, à qui
-- écrire ne mène à rien — alors qu'un compte IA, lui, répond.
--
-- Décidé le 2026-12-08 : mieux vaut un compte IA qui répond qu'une vraie
-- personne qui ne viendra pas. Le nouvel ordre :
--
--   1. boostés
--   2. en ligne
--   3. vrais comptes ACTIFS
--   4. comptes IA
--   5. vrais comptes inactifs
--   (puis, à rang égal, le mélange du jour — inchangé)
--
--
-- ── « ACTIF », EXACTEMENT ────────────────────────────────────────────────────
--
-- La même règle que dans l'app (`isDiscoverActive`, lib/services/
-- discover_mix.dart). Les deux doivent rester d'accord : si l'une change,
-- changer l'autre.
--
--   * vu dans les 7 derniers jours (`last_seen`) ;
--   * ou inscrit depuis moins de 3 jours (la pastille « Nouveau ») ;
--   * ou statut en ligne masqué (`hide_online_status`) — l'app n'écrit alors
--     JAMAIS `last_seen` : on ne peut pas savoir, et choisir la discrétion ne
--     doit pas faire disparaître quelqu'un du fil.
--
-- Un compte sans `last_seen` qui ne masque rien n'a jamais ouvert l'app depuis
-- que la présence existe : inactif.
--
--
-- ── POURQUOI ICI AUSSI, ALORS QUE L'APP LE FAIT DÉJÀ ─────────────────────────
--
-- L'app recompose déjà le fil dans cet ordre avec ce qu'elle reçoit. Tant que
-- la base rend tous les profils d'un coup, cette migration ne change donc rien
-- de visible.
--
-- Elle compte le jour où un lot est TRONQUÉ par `p_limit` : la fonction coupe
-- après le tri. Avec l'ancien tri, un pays qui compte plus de vrais comptes que
-- la taille du lot (60 pour le pays rêvé et le sien, 50 par pays sur le globe)
-- ne laissait passer AUCUN compte IA, et remplissait le lot d'inactifs. Avec
-- celui-ci, ce sont les inactifs qui sont coupés en premier.
--
--
-- ── CE QUI NE CHANGE PAS ─────────────────────────────────────────────────────
--
-- Tout le reste est celui de 0104, mot pour mot : signature, type de retour,
-- filtres (blocages, matchs, langues, pays, « masqué à mon pays »), coupe, et
-- le retrait de `email` / `email_unsub_token` du résultat. Seule l'expression
-- de tri change — aux DEUX endroits où elle est écrite (le `row_number()` et
-- l'`order by` de la coupe), qui doivent rester identiques.
--
-- Rollback : réappliquer `0104_discover_feed_hide_email.sql` tel quel.
--
-- Vérification après application (remplacer l'uuid par un vrai compte) :
--
--   select display_name, is_ai, hide_online_status, last_seen, created_at
--     from public.discover_feed('<un-uuid-de-profil>'::uuid, 200);
--   -- dans l'ordre : en ligne, puis vrais comptes vus cette semaine (ou
--   -- masqués, ou tout juste inscrits), puis is_ai = true, puis les vrais
--   -- comptes au last_seen vieux de plus de 7 jours ou vide.
--
--   select email, email_unsub_token
--     from public.discover_feed('<un-uuid-de-profil>'::uuid, 5);
--   -- toujours NULL sur toutes les lignes (0104).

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
  -- inactif. Calculé une fois ici pour que le `row_number()` et la coupe
  -- trient sur la MÊME valeur.
  ranked as (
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
  picked as (
    select r.*,
           row_number() over (
             order by (coalesce(r.boosted_until, '-infinity') > now()) desc,
                      (coalesce(r.hide_online_status, false) = false
                       and r.last_seen is not null
                       and r.last_seen > now() - interval '3 minutes') desc,
                      r.discover_tier asc,
                      md5(r.id::text || p_user_id::text || current_date::text)
           ) as rn
      from ranked r
     order by (coalesce(r.boosted_until, '-infinity') > now()) desc,
              (coalesce(r.hide_online_status, false) = false
               and r.last_seen is not null
               and r.last_seen > now() - interval '3 minutes') desc,
              r.discover_tier asc,
              md5(r.id::text || p_user_id::text || current_date::text)
     limit greatest(coalesce(p_limit, 50), 0)
  )
  -- `discover_tier` et `rn` ne sont pas des colonnes de `profiles` : retirés du JSON
  -- avec les deux colonnes sensibles (0104).
  select (
           jsonb_populate_record(
             null::public.profiles,
             to_jsonb(picked) - 'email' - 'email_unsub_token' - 'rn' - 'discover_tier'
           )
         ).*
    from picked
   order by picked.rn;
$$;

-- Droits inchangés (0104).
revoke all on function public.discover_feed(uuid, int, text[], text[]) from public;
revoke execute on function public.discover_feed(uuid, int, text[], text[]) from anon;
grant execute on function public.discover_feed(uuid, int, text[], text[])
  to authenticated;
