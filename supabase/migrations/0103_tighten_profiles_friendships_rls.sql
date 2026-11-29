-- 0103_tighten_profiles_friendships_rls.sql
--
-- ✅ APPLICABLE IMMÉDIATEMENT. Rien ici ne dépend d'une version de l'app :
--    aucune version installée ne casse, maintenant ou plus tard.
--
--    Le seul correctif qui exige d'attendre la mise à jour du parc a été
--    ISOLÉ dans 0105_revoke_profiles_email.sql, pour qu'il ne puisse pas être
--    appliqué par mégarde en collant ce fichier.
--
-- Écrit à partir de l'ÉTAT RÉEL de la base, relevé par `pg_policies` le
-- 2026-11-29 — pas d'après les fichiers de migration, qui sont en retard sur
-- la production (voir supabase/README.md).
--
--
-- ── CE QUE LE RELEVÉ A MONTRÉ ────────────────────────────────────────────────
--
-- Bonne nouvelle d'abord : les policies ouvertes de 0001 / 0002
-- (`anon_read_messages`, `anon_update_profiles`, `anon_all_friendships`, tous
-- en `using (true)`) **ne sont PAS en production**. Elles ont été remplacées
-- par des règles correctes, jamais reversées dans ce dossier :
--
--   messages      SELECT  (sender = auth.uid()) OR (recipient = auth.uid())
--                 SELECT  is_group_conversation_member(conversation_id)
--                 INSERT  sender = auth.uid()
--                 UPDATE  sender = auth.uid()  /  recipient = auth.uid()
--                 DELETE  sender = auth.uid()
--   friendships   tout ancré sur requester/addressee = auth.uid()
--   profiles      INSERT  id = auth.uid()
--                 UPDATE  id = auth.uid()
--
-- Les messages privés ne sont donc pas exposés. Restent les trois points
-- ci-dessous.

-- ── 1. Le destinataire peut réécrire le message qu'il a reçu ─────────────────
--
--   messages  UPDATE  {authenticated}  using (recipient = auth.uid())
--                                      with_check  ABSENT
--
-- En PostgreSQL, un UPDATE sans `with check` réutilise l'expression `using`
-- comme contrôle de la ligne écrite. Ici : le destinataire peut modifier une
-- ligne qu'il a reçue pourvu qu'il en reste le destinataire — donc **y compris
-- le `body`**. Il peut réécrire ce que l'autre a dit.
--
-- Cette policy existe pour qu'il marque un message comme lu ou réagisse
-- (migrations 0054, 0055). Le RLS ne sait pas restreindre les colonnes, donc
-- on borne par un trigger. L'expéditeur garde son droit d'édition (policy
-- `messages_update_own`, migration 0083).

create or replace function public.protect_message_body()
returns trigger
language plpgsql
as $$
begin
  if coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;
  -- Celui qui n'est pas l'auteur ne change ni le texte, ni l'expéditeur, ni
  -- l'horodatage : il ne peut qu'annoter (lu, réaction…).
  if auth.uid() is distinct from old.sender then
    new.body := old.body;
    new.sender := old.sender;
    new.recipient := old.recipient;
    new.created_at := old.created_at;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_protect_message_body on public.messages;
create trigger trg_protect_message_body
  before update on public.messages
  for each row
  execute function public.protect_message_body();

-- Vérifié avant d'écrire ce trigger : les seules écritures sur `body` sont
-- l'édition (`chat_api.dart:851`) et la suppression douce (`chat_api.dart:876`,
-- qui vide body / image_url / audio_url), toutes deux faites par l'AUTEUR du
-- message. Les réactions vivent dans `message_reactions`, les accusés de
-- lecture dans `conversation_reads` : ni l'une ni l'autre ne passe par un
-- UPDATE de `messages`. Le trigger ne gêne donc aucun flux actuel.
--
-- ATTENTION pour plus tard : si on ajoute « supprimer pour moi » côté
-- destinataire, ce trigger annulera l'écriture EN SILENCE. Il faudra alors une
-- colonne dédiée (par exemple `hidden_for`) plutôt que de vider `body`.

-- ── 2. Policies redondantes ──────────────────────────────────────────────────
--
-- Chaque opération porte deux ou trois policies qui disent la même chose dans
-- une syntaxe différente (`requester = auth.uid()` et `auth.uid() = requester`).
-- Vestiges de passes successives.
--
-- Ce n'est pas qu'une question de propreté : plusieurs policies permissives se
-- combinent en OU. Tant qu'il y en a plusieurs, resserrer l'une ne resserre
-- rien, et l'oubli d'une seule rouvre la porte en silence.
--
-- Les expressions supprimées sont strictement équivalentes à celles gardées —
-- vérifié une à une sur le relevé. Aucun droit n'est retiré ni ajouté.

drop policy if exists "users read friendships they're in"   on public.friendships;
drop policy if exists "users insert their own friendships"  on public.friendships;
drop policy if exists "users update friendships they're in" on public.friendships;
drop policy if exists "users delete friendships they're in" on public.friendships;
drop policy if exists "users read messages they're in"      on public.messages;
drop policy if exists "users insert their own messages"     on public.messages;

-- `friendships_update_addressee` + `friendships_update_requester` couvrent
-- ensemble exactement ce que couvrait « users update friendships they're in ».
-- Les deux sont conservées : le destinataire accepte, le demandeur annule.

-- Deux policies de `messages` ciblent le rôle `public` au lieu de
-- `authenticated`. Inoffensif en pratique — pour `anon`, `auth.uid()` est NULL
-- et `sender = NULL` n'est jamais vrai — mais autant dire ce qu'on veut dire.
drop policy if exists "messages_delete_own" on public.messages;
create policy "messages_delete_own"
  on public.messages for delete
  to authenticated
  using (sender = auth.uid());

drop policy if exists "messages_update_own" on public.messages;
create policy "messages_update_own"
  on public.messages for update
  to authenticated
  using (sender = auth.uid())
  with check (sender = auth.uid());

-- ── 3. Index des chemins chauds ──────────────────────────────────────────────
--
-- Repris de 0040_hot_path_indexes.sql, dont rien ne prouve qu'il a été
-- appliqué (les migrations le sont à la main, sans table de suivi). Tout est
-- `if not exists` : si l'index existe déjà, l'instruction ne fait rien.
--
-- À 7 500 messages la création est instantanée. C'est maintenant qu'il faut
-- les poser, pas à 100 000 lignes où un `create index` verrouille la table en
-- écriture le temps de la construction.
--
-- Sans eux, les écrans les plus ouverts de l'app balaient la table entière :
-- la liste des conversations, les compteurs de non-lus, les demandes d'ami.

-- Fil d'une conversation + son flux temps réel :
--   where conversation_id = ? order by created_at
create index if not exists messages_conversation_created_idx
  on public.messages (conversation_id, created_at);

-- Tout ce qui est adressé À quelqu'un : non-lus, activité reçue.
--   where recipient = ? [and created_at > ?] order by created_at desc
create index if not exists messages_recipient_created_idx
  on public.messages (recipient, created_at);

-- Tout ce qu'une personne a ENVOYÉ : réactions Discover, états du rail.
--   where sender = ? [and ...]
create index if not exists messages_sender_created_idx
  on public.messages (sender, created_at);

-- Demandes d'ami reçues (le badge « Demandes » et son abonnement temps réel) :
--   where addressee = ? and status = 'pending'
create index if not exists friendships_addressee_status_idx
  on public.friendships (addressee, status);

-- ── VÉRIFICATION APRÈS APPLICATION ───────────────────────────────────────────
--
-- 1. Les index sont en place :
--      select tablename, indexname from pg_indexes
--       where schemaname = 'public'
--         and indexname in ('messages_conversation_created_idx',
--                           'messages_recipient_created_idx',
--                           'messages_sender_created_idx',
--                           'friendships_addressee_status_idx');
--      → 4 lignes attendues.
--
-- 2. Dans l'app, avec un compte de test : ouvrir une conversation, envoyer un
--    message, réagir à un message reçu, accepter une demande d'ami. Tout doit
--    fonctionner.
--
-- 3. Se faire envoyer un message et vérifier qu'on ne peut pas en changer le
--    texte : le trigger du point 1 le restaure en silence.
--
-- Rollback :
--   drop trigger if exists trg_protect_message_body on public.messages;
-- Les policies supprimées au point 2 étaient des doublons exacts : rien à
-- restaurer. Les index peuvent rester, ils ne coûtent que de l'espace.
