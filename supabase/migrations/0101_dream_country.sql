-- 0101_dream_country.sql
--
-- Le pays que la personne rêve de visiter (dernière question de l'inscription).
-- Texte = le même libellé que `profiles.country` ('Japon', 'Brésil'…).
--
-- À appliquer dans l'éditeur SQL de Supabase. Peut être rejoué sans risque.

alter table public.profiles
  add column if not exists dream_country text not null default '';

notify pgrst, 'reload schema';
