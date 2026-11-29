-- 0102_friendship_kind.sql
--
-- La page Activité distingue « vous a liké » (le cœur) de « vous a demandé en
-- ami » (le bouton ami). Les lignes d'avant restent des likes.
--
-- À appliquer dans l'éditeur SQL de Supabase. Peut être rejoué sans risque.

alter table public.friendships
  add column if not exists kind text not null default 'like';

notify pgrst, 'reload schema';
