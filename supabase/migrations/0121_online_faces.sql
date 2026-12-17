-- 0121_online_faces.sql
--
-- Les VISAGES de la bulle « En ligne » de la rangée des pays de Discover
-- (implementation_discover_v2, 5b/5c) : quelques photos rondes qui défilent dans
-- la bulle, sans aucun nombre.
--
-- (Le fichier d'instructions l'appelle 0119 ; 0119 et 0120 existent déjà, c'est
-- donc la 0121.)
--
-- NON APPLIQUÉE par l'écriture de ce fichier. À appliquer dans l'éditeur SQL de
-- Supabase. Peut être rejouée sans risque. Tant qu'elle n'est pas appliquée,
-- l'app n'a aucun visage à montrer : la bulle n'apparaît simplement pas.
--
-- ── QUI A LE DROIT D'APPARAÎTRE ──────────────────────────────────────────────
--
-- Décidé par Djeffar (2026-12-17) : les photos de la bulle sont UNIQUEMENT celles
-- des comptes IA. Jamais la photo d'une vraie personne — elle ne sait pas qu'elle
-- sert de vitrine. TOUTE la règle de sélection est dans cette fonction : pour la
-- changer (ajouter les vrais comptes, trier autrement, changer le nombre), on
-- réécrit cette fonction, sans toucher à l'app.
--
--   - compte IA (is_ai = true) ;
--   - une photo de carte (sinon pas de visage) ;
--   - pas moi, pas les personnes bloquées (dans les deux sens), pas mes amis (le
--     fil les retire) ;
--   - dans les pays demandés, si la liste est donnée (les pays choisis dans la
--     rangée) ;
--   - du genre demandé, si on en donne un (le genre choisi avec les pays) ;
--   - PAS besoin d'être en ligne à l'instant (décidé : seuls quelques comptes IA
--     le sont à un moment donné, la bulle serait presque toujours vide). Mais
--     ceux qui le sont VRAIMENT (vus depuis moins de 180 s, soit
--     PresenceService.onlineWindow) passent en premier ;
--   - UN HOMME, UNE FEMME, UN HOMME, UNE FEMME… avec « un semblant de hasard »
--     (demandé le 2026-12-17) : au hasard dans chaque genre ; on commence tantôt
--     par un homme, tantôt par une femme ; et l'ordre est légèrement secoué, de
--     sorte que deux du même genre se suivent de temps en temps. Les comptes
--     sans genre ferment la marche ;
--   - p_limit au plus.
--
-- Elle rend (id, photo_url) : rien d'autre d'un profil.
--
-- ── VÉRIFICATION ─────────────────────────────────────────────────────────────
--
--   select * from public.online_faces();                       -- au plus 5
--   select * from public.online_faces(array['brésil'], 3);     -- du Brésil
--   -- relancée plusieurs fois : l'ordre change, avec le plus souvent H/F/H/F.

create or replace function public.online_faces(
  p_countries text[] default null,
  p_limit     int    default 5,
  p_gender    text   default ''
)
returns table (id uuid, photo_url text)
language sql
stable
security definer
set search_path = public
as $$
  with blocked as (
    select case when blocker = auth.uid() then blocked else blocker end as peer
      from public.blocked_users
     where blocker = auth.uid() or blocked = auth.uid()
  ),
  matched as (
    select case
             when requester = auth.uid() then addressee
             else requester
           end as peer
      from public.friendships
     where status = 'accepted'
       and (requester = auth.uid() or addressee = auth.uid())
  ),
  countries as (
    select array(
             select lower(x)
               from unnest(coalesce(p_countries, '{}'::text[])) as x
              where coalesce(x, '') <> ''
           ) as list
  ),
  -- Qui ouvre le défilé : tiré au sort à chaque appel.
  flip as (
    select case when random() < 0.5 then 'm' else 'f' end as first_gender
  ),
  ranked as (
    select p.id,
           p.discover_photo_url as photo_url,
           p.gender,
           -- Le rang DANS son genre : les vraiment en ligne d'abord, puis au
           -- hasard.
           row_number() over (
             partition by coalesce(p.gender, '')
             order by (coalesce(p.last_seen, '-infinity')
                       > now() - interval '180 seconds') desc,
                      random()
           ) as rk
      from public.profiles p
      cross join countries
     where auth.uid() is not null
       and p.id <> auth.uid()
       and coalesce(p.is_ai, false) = true
       and coalesce(p.discover_photo_url, '') <> ''
       and p.id not in (select peer from blocked)
       and p.id not in (select peer from matched)
       and (
         cardinality(countries.list) = 0
         or lower(coalesce(p.country, '')) = any (countries.list)
       )
       and (coalesce(p_gender, '') = '' or p.gender = p_gender)
  )
  select r.id, r.photo_url
    from ranked r
    cross join flip
   -- 1er du genre qui ouvre, 1er de l'autre, 2e, 2e… : la place est 2 × rang (+ 1
   -- pour l'autre genre). Le bruit (± 0,6) mélange un peu les voisins.
   order by r.rk * 2
            + (case r.gender
                 when flip.first_gender then 0
                 when 'm' then 1
                 when 'f' then 1
                 else 2
               end)
            + (random() - 0.5) * 1.2
   limit greatest(coalesce(p_limit, 5), 0);
$$;

revoke all on function public.online_faces(text[], int, text) from public;
revoke execute on function public.online_faces(text[], int, text) from anon;
grant execute on function public.online_faces(text[], int, text) to authenticated;
