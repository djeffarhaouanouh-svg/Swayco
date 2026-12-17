-- 0119_online_count.sql
--
-- Le nombre de personnes EN LIGNE en ce moment : la capsule verte sous la bulle
-- ⚡ de la rangée des pays, dans Discover (implementation_discover_v2, 5c).
--
-- NON APPLIQUÉE par l'écriture de ce fichier. À appliquer dans l'éditeur SQL de
-- Supabase. Peut être rejouée sans risque. Tant qu'elle n'est pas appliquée,
-- l'app masque simplement la capsule (la bulle et son filtre marchent quand
-- même : le filtre n'a pas besoin de cette fonction).
--
-- ── CE QU'ELLE COMPTE ────────────────────────────────────────────────────────
--
-- Les mêmes conditions que le fil Discover filtré « en ligne » (voir
-- 0117_discover_feed_once_per_row.sql et ProfileApi.fetchDiscoverFeed), pour
-- que le nombre affiché soit celui qu'on trouve en touchant la bulle :
--
--   - en ligne = vu depuis moins de 180 secondes (`last_seen`) ET statut non
--     masqué. 180 s = deux battements de 90 s = PresenceService.onlineWindow
--     côté app (et PAS les 5 minutes de la 0041, qui sert la notification
--     « 5 Japonaises en ligne »). Si la fenêtre change dans l'app, elle change
--     ici aussi ;
--   - pas moi, pas les personnes bloquées (dans les deux sens), pas mes amis
--     (ils sont retirés du fil) ;
--   - une photo de carte (sinon pas de carte dans le fil) ;
--   - pas ceux qui se masquent à ma langue (`hide_from_country`).
--
-- Elle rend UN entier : aucune ligne de profil n'est exposée.
--
-- ── VÉRIFICATION ─────────────────────────────────────────────────────────────
--
--   select public.online_count();   -- connecté en tant qu'un utilisateur
--   -- le même nombre que le fil Discover filtré « en ligne », à la minute près

create or replace function public.online_count()
returns integer
language sql
stable
security definer
set search_path = public
as $$
  with me as (
    select id, lower(coalesce(language, '')) as lang
      from public.profiles
     where id = auth.uid()
     limit 1
  ),
  blocked as (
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
  )
  select count(*)::int
    from public.profiles p
    left join me on true
   where auth.uid() is not null
     and p.id <> auth.uid()
     and p.last_seen > now() - interval '180 seconds'
     and coalesce(p.hide_online_status, false) = false
     and coalesce(p.discover_photo_url, '') <> ''
     and p.id not in (select peer from blocked)
     and p.id not in (select peer from matched)
     and not (
       coalesce(p.hide_from_country, false) = true
       and coalesce(me.lang, '') <> ''
       and lower(coalesce(p.language, '')) = me.lang
     );
$$;

revoke all on function public.online_count() from public;
revoke execute on function public.online_count() from anon;
grant execute on function public.online_count() to authenticated;
