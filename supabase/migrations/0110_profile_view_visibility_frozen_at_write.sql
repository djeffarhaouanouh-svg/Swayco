-- 0110_profile_view_visibility_frozen_at_write.sql
--
-- La 0109 rendait une visite visible pour toujours dès qu'elle avait eu lieu
-- (bon : Alice ne peut plus effacer sa trace en coupant après coup). Mais elle
-- relisait toujours le réglage ACTUEL du visité pour les vieilles lignes, donc
-- Bob qui réactive après avoir été coupé un moment récupère aussi tout ce qui
-- s'est accumulé pendant qu'il était OFF. Décidé : non — désactiver, même
-- temporairement, perd pour de bon ce qui se passe pendant que c'est coupé ;
-- réactiver ne rapatrie rien de cette période-là. Tant pis.
--
-- On fige donc la visibilité au moment de l'ÉCRITURE de la ligne (une colonne,
-- plus une relecture en direct à chaque fois) : `visible_to_viewed` vaut
-- l'état de l'historique du VISITÉ au moment précis où la ligne est créée ou
-- retouchée (un deuxième passage le même jour), jamais recalculé après.
--
--   - Visité ON au moment de la visite  -> visible_to_viewed = true, pour
--     toujours, quoi que le visité fasse de son réglage ensuite (0109, gardé).
--   - Visité OFF au moment de la visite -> visible_to_viewed = false, pour
--     toujours : la réactivation ne le fait pas réapparaître.
--
-- Le réglage du VISITEUR continue de gater l'écriture elle-même (policy
-- "profile views own insert"/"own update", 0100, inchangée) : rien n'est créé
-- tant que le visiteur est coupé, indépendamment de tout ceci.
--
-- Demande la 0099, la 0100 et la 0109. À appliquer dans l'éditeur SQL de
-- Supabase. Peut être rejoué sans risque.

alter table public.profile_views
  add column if not exists visible_to_viewed boolean not null default true;

-- security definer : la ligne est écrite par le VISITEUR (auth.uid() =
-- viewer_id), qui n'a normalement pas le droit de lire les réglages du
-- VISITÉ (RLS de profile_view_settings = user_id = auth.uid()). Sans ça,
-- "not exists (...)" ne verrait jamais la ligne du visité et figerait
-- toujours true, même quand le visité est OFF.
create or replace function public.profile_views_stamp()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.viewed_at := now();
  if tg_op = 'INSERT' then
    new.day := (now() at time zone 'utc')::date;
  else
    new.day := old.day;
    new.viewed_id := old.viewed_id;
    new.viewer_id := old.viewer_id;
  end if;
  new.visible_to_viewed := not exists (
    select 1 from public.profile_view_settings s
    where s.user_id = new.viewed_id and not s.history
  );
  return new;
end;
$$;

drop policy if exists "profile views read" on public.profile_views;
create policy "profile views read"
  on public.profile_views for select to authenticated
  using (
    viewer_id = auth.uid()
    or (viewed_id = auth.uid() and visible_to_viewed)
  );

notify pgrst, 'reload schema';
