-- 0107_seed_presence_heartbeat.sql
--
-- Les comptes seed_* (profils IA injectés par admin/scripts/seed_test_profiles.mjs)
-- n'ouvrent jamais l'app : rien n'écrit leur `last_seen`, donc ils restent
-- figés "hors ligne" pour toujours (voir lib/services/presence_service.dart,
-- isPeerOnline : last_seen de moins de 3 min = en ligne).
--
-- pg_cron, toutes les 5 minutes, fait passer "en ligne" un sous-ensemble
-- aléatoire (~20%) de ces comptes en rafraîchissant leur last_seen. Comme la
-- fenêtre d'affichage (90s*2) est plus courte que la période du job, chaque
-- rafale retombe avant la suivante et un tirage différent est en ligne à
-- chaque fois : ça ressemble à des gens qui se connectent de temps en temps,
-- jamais à "tout le monde en ligne" ni à un horaire fixe.

create extension if not exists pg_cron;

do $$
begin
  perform cron.unschedule('seed_presence_heartbeat');
exception when others then
  null;
end $$;

select cron.schedule(
  'seed_presence_heartbeat',
  '*/5 * * * *',
  $$
  update public.profiles
  set last_seen = now()
  where handle like 'seed\_%'
    and random() < 0.2;
  $$
);
