-- 0113_latest_message_per_conversation.sql
--
-- ✅ APPLICABLE IMMÉDIATEMENT. L'app sait s'en passer : tant que la fonction
--    n'existe pas, elle garde l'ancien chemin (1000 derniers messages + un
--    rattrapage par conversation manquante).
--
-- La liste Messages a besoin du DERNIER message de chaque conversation. Elle
-- téléchargeait les 1000 derniers messages (~500 Ko) puis, pour un gros compte
-- dont certaines conversations sont plus anciennes que ces 1000, allait
-- chercher chacune à part, 8 par 8. Mesuré le 2026-12-06 pour Iasmim :
-- 53 conversations manquantes, 7 vagues successives, 1 à 1,6 s depuis un PC
-- (bien plus sur mobile au Brésil), pendant lesquelles la liste affichait
-- « vous ne vous êtes pas encore parlé ».
--
-- Une seule requête, une ligne par conversation.
--
-- SECURITY INVOKER : la RLS de `messages` s'applique (on ne lit que les
-- messages où l'on est expéditeur ou destinataire). Demander pour l'id de
-- quelqu'un d'autre ne renvoie donc que les messages échangés avec lui.

create or replace function public.latest_message_per_conversation(p_user_id uuid)
returns setof public.messages
language sql
stable
security invoker
set search_path = public
as $$
  select distinct on (m.conversation_id) m.*
  from public.messages m
  where m.sender = p_user_id or m.recipient = p_user_id
  order by m.conversation_id, m.created_at desc;
$$;

grant execute on function public.latest_message_per_conversation(uuid) to authenticated;
