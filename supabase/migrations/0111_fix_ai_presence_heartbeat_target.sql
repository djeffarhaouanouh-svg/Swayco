-- 0111_fix_ai_presence_heartbeat_target.sql
--
-- La 0107 ciblait `handle like 'seed\_%'` : les 18 profils de test créés par
-- seed_test_profiles.mjs. Ils ont depuis été supprimés (--delete), donc le
-- job pg_cron tourne toutes les 5 min pour mettre à jour... zéro ligne. C'est
-- pour ça qu'aucune IA ne passait jamais « en ligne » : la vraie population
-- IA, ce sont les 1000 comptes `is_ai = true` (migration 0064), jamais visés
-- par le job.
--
-- On repointe le même job sur `is_ai = true`. À appliquer dans l'éditeur SQL
-- de Supabase. Peut être rejoué sans risque.

do $$
begin
  perform cron.unschedule('seed_presence_heartbeat');
exception when others then
  null;
end $$;

select cron.schedule(
  'ai_presence_heartbeat',
  '*/5 * * * *',
  $$
  update public.profiles
  set last_seen = now()
  where is_ai = true
    and random() < 0.2;
  $$
);
