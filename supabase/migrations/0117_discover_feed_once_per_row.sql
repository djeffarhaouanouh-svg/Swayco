-- 0117_discover_feed_once_per_row.sql
--
-- Le fil Discover : dix fois plus rapide, sans changer une seule ligne rendue.
--
-- NON APPLIQUÉE par l'écriture de ce fichier. À appliquer dans l'éditeur SQL
-- de Supabase. Peut être rejouée sans risque.
--
-- REMPLACE 0116 : cette fonction contient déjà l'ordre « ceux qui répondent
-- d'abord » de 0116. Appliquer 0117 seule suffit ; appliquer 0116 puis 0117
-- donne le même résultat.
--
--
-- ── LE PROBLÈME, MESURÉ ──────────────────────────────────────────────────────
--
-- Mesuré le 2026-12-09 contre la base de production (3 398 profils), le même
-- compte, trois passes chacune :
--
--   discover_feed, 800 lignes, toutes les colonnes   ≈ 3 000 ms   1 026 Ko
--   discover_feed, 800 lignes, `id` seulement        ≈ 2 800 ms      36 Ko
--   discover_feed,  60 lignes, toutes les colonnes   ≈   350 ms      74 Ko
--   table profiles, 800 lignes, toutes les colonnes  ≈   200 ms   1 006 Ko
--
-- Lire 800 profils entiers dans la table prend 0,2 s. Les demander à la
-- fonction en prend 3 — et presque autant quand on ne garde que l'`id`. Ce
-- n'est donc ni le réseau ni le poids de la réponse : c'est la fonction, et son
-- coût grandit avec le nombre de lignes rendues (≈ 3,5 ms par ligne).
--
-- L'app demande 800 lignes à chaque ouverture du fil, et l'écran de démarrage
-- attend ce fil : c'est la plus grosse attente de tout le lancement.
--
--
-- ── LA CAUSE ─────────────────────────────────────────────────────────────────
--
-- La dernière ligne de la fonction, depuis 0104 :
--
--   select ( jsonb_populate_record(null::public.profiles, to_jsonb(picked) - …) ).*
--     from picked
--
-- En PostgreSQL, `( f(x) ).*` n'appelle pas `f` une fois par ligne : l'étoile
-- est développée en `(f(x)).col1, (f(x)).col2, …`, et `f` est réévaluée POUR
-- CHAQUE COLONNE. La table `profiles` en a 48 (comptées le 2026-12-09) : chaque
-- ligne rendue était donc convertie en JSON, amputée de ses clés et
-- reconstruite 48 fois au lieu d'une — 38 400 fois pour un fil de 800 lignes,
-- ce qui redonne bien les ≈ 3,5 ms par ligne mesurées.
--
-- 0104 annonçait « un aller-retour JSON par ligne rendue, soit au plus 50
-- lignes ». Les deux hypothèses étaient fausses : c'est un aller-retour par
-- ligne ET par colonne, et le fil demande 800 lignes.
--
--
-- ── LA CORRECTION ────────────────────────────────────────────────────────────
--
-- La même reconstruction, placée dans le FROM :
--
--   from picked
--  cross join lateral jsonb_populate_record(null::public.profiles, …) as prof
--
-- Une fonction dans le FROM est évaluée une fois par ligne, et rend ses
-- colonnes telles quelles (`prof.*`). Rien d'autre ne bouge.
--
--
-- ── CE QUI NE CHANGE PAS ─────────────────────────────────────────────────────
--
-- Tout : signature, type de retour (`setof public.profiles`, donc aucun `drop`
-- et aucun client à mettre à jour), filtres (blocages, matchs, langues, pays,
-- « masqué à mon pays »), ordre (celui de 0116), coupe, et le retrait de
-- `email` / `email_unsub_token` du résultat (0104). Les lignes rendues sont les
-- mêmes, dans le même ordre, avec les mêmes valeurs.
--
-- Rollback : réappliquer `0116_discover_active_first.sql` (ou `0104` pour
-- revenir aussi à l'ancien ordre).
--
--
-- ── VÉRIFICATION ─────────────────────────────────────────────────────────────
--
-- AVANT d'appliquer, noter le temps (remplacer l'uuid par un vrai compte) :
--
--   explain analyze
--   select count(*) from public.discover_feed('<un-uuid-de-profil>'::uuid, 800);
--   -- « Execution Time » : de l'ordre de 2 500 à 3 000 ms
--
-- APRÈS :
--
--   explain analyze
--   select count(*) from public.discover_feed('<un-uuid-de-profil>'::uuid, 800);
--   -- attendu : quelques dizaines à quelques centaines de ms
--
--   select count(*) from public.discover_feed('<un-uuid-de-profil>'::uuid, 800);
--   -- le même nombre de lignes qu'avant
--
--   select email, email_unsub_token
--     from public.discover_feed('<un-uuid-de-profil>'::uuid, 5);
--   -- toujours NULL sur toutes les lignes (0104)
--
--   select display_name, is_ai, hide_online_status, last_seen, created_at
--     from public.discover_feed('<un-uuid-de-profil>'::uuid, 200);
--   -- dans l'ordre de 0116 : boostés, en ligne, vrais comptes actifs, comptes
--   -- IA, puis vrais comptes inactifs
--
-- Puis ouvrir Discover dans l'app : mêmes personnes, le fil arrive bien plus
-- vite.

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
