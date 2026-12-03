-- 0112_ai_presence_heartbeat_less_often.sql
--
-- La 0111 remettait le job pg_cron d'aplomb (ciblait is_ai=true), mais à 20 %
-- toutes les 5 min, ça fait beaucoup trop d'IA « en ligne » en même temps —
-- un ami en a plusieurs en ligne d'un coup, tout le temps.
--
-- Décidé : un compte IA n'apparaît plus en ligne au hasard que ~3 fois par
-- jour (le reste de sa présence vient de ses VRAIES réponses, qui touchent
-- déjà last_seen depuis le commit precedent). Même cadence de job (5 min,
-- 288 tops/jour) mais une probabilité ramenee a ~1 % par tick : 288 * 0.01 ≈
-- 3 tirages gagnants par jour et par compte, espaces aleatoirement plutot que
-- masses.
--
-- À appliquer dans l'éditeur SQL de Supabase. Peut être rejoué sans risque.

do $$
begin
  perform cron.unschedule('ai_presence_heartbeat');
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
    and random() < 0.01;
  $$
);
