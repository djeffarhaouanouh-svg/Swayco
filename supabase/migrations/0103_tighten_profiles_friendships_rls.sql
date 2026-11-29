-- 0103_tighten_profiles_friendships_rls.sql
--
-- ╔═══════════════════════════════════════════════════════════════════════════╗
-- ║  ⚠️  ORDRE OBLIGATOIRE — NE PAS APPLIQUER MAINTENANT                      ║
-- ║                                                                           ║
-- ║  Le `revoke select (email)` ci-dessous fait échouer tout `select=*` sur   ║
-- ║  `profiles`. Les versions de l'app DÉJÀ INSTALLÉES en font un : elles     ║
-- ║  appellent `.select()` sans nommer de colonnes. Appliquer ce fichier      ║
-- ║  avant qu'elles soient à jour casse le chargement des profils — donc      ║
-- ║  Discover, les avatars de conversation et les demandes d'ami — pour       ║
-- ║  TOUS les utilisateurs actuels.                                           ║
-- ║                                                                           ║
-- ║  La séquence :                                                            ║
-- ║    1. publier une version de l'app contenant `RemoteProfile.columns`      ║
-- ║       (déjà au dépôt, commit ed20ba65) ;                                  ║
-- ║    2. laisser le parc se mettre à jour ;                                  ║
-- ║    3. SEULEMENT ALORS appliquer ce fichier.                               ║
-- ║                                                                           ║
-- ║  Les autres sections (trigger sur le body, policies redondantes,          ║
-- ║  revoke execute à anon) ne dépendent d'aucune version du client et        ║
-- ║  peuvent être appliquées tout de suite, séparément.                      ║
-- ╚═══════════════════════════════════════════════════════════════════════════╝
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
-- Les messages privés ne sont donc pas exposés. Il reste trois choses.
--
--
-- ── 1. profiles.email moissonnable par tout compte connecté  [LA FAILLE] ─────
--
--   profiles  SELECT  {authenticated}  using (true)
--
-- La lecture de `profiles` est ouverte à tout utilisateur connecté, sans
-- restriction de ligne NI de colonne. C'est volontaire et nécessaire pour une
-- app de découverte — les profils des autres doivent être lisibles — mais la
-- table porte une colonne `email`, ajoutée par 0004_profile_email.sql
-- uniquement pour le confort de l'éditeur Supabase. Ce fichier le disait
-- lui-même :
--
--   « Adding the email here means anyone with the anon key can scrape every
--     email. »
--
-- C'est le cas, pour `authenticated` : un compte est trivial à créer, et
-- `select email from profiles` rend alors l'adresse de toute la base.
--
-- Le RLS est au niveau LIGNE, il ne peut pas protéger une colonne. L'outil
-- adapté est le privilège de colonne, ci-dessous.
--
-- Pourquoi ça ne casse rien — À CONDITION que le parc soit à jour (voir le
-- cadre en tête de fichier) :
--   * le client ne lit plus `email` — `RemoteProfile.fromMap` ne l'a jamais
--     lue, et les quatre `select()` nus de profile_api.dart ont été remplacés
--     par `select(RemoteProfile.columns)`, une liste explicite de 40 colonnes
--     sans `email` (sans quoi un revoke de colonne ferait échouer `select=*`).
--     Une version ANTÉRIEURE à ce changement, elle, se casse ;
--   * `globe_places.dart:89` listait déjà ses colonnes ;
--   * le backend garde l'accès : `ai_agents.js:175` et `:187` lisent `email`
--     avec le SERVICE ROLE, que les privilèges de colonne n'affectent pas.

revoke select (email) on public.profiles from anon, authenticated;

-- ── 2. Le destinataire peut réécrire le message qu'il a reçu ─────────────────
--
--   messages  UPDATE  {authenticated}  using (recipient = auth.uid())
--                                      with_check  ABSENT
--
-- En PostgreSQL, un UPDATE sans `with check` réutilise l'expression `using`
-- comme contrôle de la ligne écrite. Ici cela signifie : le destinataire peut
-- modifier une ligne qu'il a reçue, pourvu qu'il reste le destinataire — donc
-- **y compris le `body`**. Il peut réécrire ce que l'autre a dit.
--
-- Cette policy existe pour que le destinataire marque un message comme lu, ou
-- réagisse (migrations 0054, 0055). Le RLS ne sait pas restreindre les
-- colonnes, donc on borne par un trigger : hors service role, un UPDATE fait
-- par le destinataire ne peut pas toucher le contenu. L'expéditeur garde son
-- droit d'édition (policy `messages_update_own`, migration 0083).

create or replace function public.protect_message_body()
returns trigger
language plpgsql
as $$
begin
  if coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;
  -- Celui qui n'est pas l'auteur ne change ni le texte, ni ses traductions,
  -- ni les pièces jointes : il ne peut qu'annoter (lu, réaction…).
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
-- l'édition (`chat_api.dart:851`) et la suppression douce
-- (`chat_api.dart:876`, qui vide body / image_url / audio_url), toutes deux
-- faites par l'AUTEUR du message. Les réactions vivent dans la table
-- `message_reactions`, les accusés de lecture dans `conversation_reads` : ni
-- l'une ni l'autre ne passe par un UPDATE de `messages`. Le trigger ne gêne
-- donc aucun flux actuel.
--
-- ATTENTION pour plus tard : si un jour on ajoute « supprimer pour moi » côté
-- destinataire, ce trigger annulera l'écriture EN SILENCE. Il faudra alors une
-- colonne dédiée (par exemple `hidden_for`) plutôt que de vider `body`.

-- ── 3. Policies redondantes ──────────────────────────────────────────────────
--
-- Chaque opération porte deux ou trois policies qui disent la même chose, dans
-- une syntaxe différente (`requester = auth.uid()` et `auth.uid() = requester`).
-- Vestiges de passes successives.
--
-- Ce n'est pas qu'une question de propreté : plusieurs policies permissives se
-- combinent en OU. Tant qu'il y en a plusieurs, resserrer l'une ne resserre
-- rien, et l'oubli d'une seule rouvre la porte en silence. On garde une policy
-- par opération, en conservant celles créées en dernier (noms `*_own`,
-- `*_as_requester`, etc.).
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
-- `authenticated` :
--   messages_delete_own  DELETE  {public}  (sender = auth.uid())
--   messages_update_own  UPDATE  {public}  (sender = auth.uid())
-- Inoffensif en pratique — pour `anon`, `auth.uid()` est NULL et
-- `sender = NULL` n'est jamais vrai — mais autant dire ce qu'on veut dire.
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

-- ── CE QUI RESTE OUVERT : discover_feed ──────────────────────────────────────
--
-- Le `revoke` du point 1 ferme la lecture DIRECTE de la table. Il ne ferme pas
-- `discover_feed()`, et c'est important de le savoir :
--
--   create or replace function public.discover_feed(...)
--   returns setof public.profiles          <-- TOUTES les colonnes
--   security definer                       <-- s'exécute avec les droits
--                                              de son propriétaire
--
-- Une fonction SECURITY DEFINER n'est pas soumise aux privilèges de colonne de
-- l'appelant : elle rend le type `public.profiles` complet, `email` incluse, et
-- elle est accordée à `anon` et `authenticated`. Qui appelle la RPC sans
-- préciser de colonnes reçoit donc encore les adresses.
--
-- Atténuation déjà en place côté app (profile_api.dart) : l'appel demande
-- `select(RemoteProfile.columns)`, que PostgREST applique au résultat côté
-- serveur — les e-mails ne circulent plus pour l'usage normal.
--
-- Le correctif de fond, NON FAIT ici volontairement : remplacer
-- `returns setof public.profiles` par un `returns table(...)` énumérant les 40
-- colonnes utiles. C'est mécanique mais long, ça exige de réécrire le `select
-- p.*` du corps en liste explicite dans le même ordre, et `discover_feed` est
-- le cœur du fil Discover — une erreur d'ordre ou de type casse la découverte
-- entière. À faire sur une passe dédiée, avec l'app sous les yeux et un test
-- réel du fil, pas en aveugle au milieu d'une migration de sécurité.
--
-- En attendant, geste gratuit et sans risque : `anon` n'a aucune raison
-- d'appeler le fil, l'app exige un compte.

revoke execute on function public.discover_feed(uuid, int, text[], text[]) from anon;

-- ── À VÉRIFIER APRÈS APPLICATION ─────────────────────────────────────────────
--
-- 1. `select email from profiles limit 1` avec un compte connecté
--    → doit échouer en `42501 permission denied for column email`.
-- 2. Dans l'app, avec un compte de test :
--    ouvrir Discover, ouvrir le profil d'un autre, chercher quelqu'un,
--    ouvrir une conversation, envoyer un message, réagir à un message reçu.
--    Tout doit fonctionner. Un échec signifie qu'une colonne manque dans
--    `RemoteProfile.columns` : l'ajouter là, pas annuler le revoke.
-- 3. Se faire envoyer un message, puis vérifier qu'on ne peut pas en changer
--    le texte (le trigger du point 2 doit le restaurer en silence).
--
-- Rollback, si une régression apparaît :
--   grant select (email) on public.profiles to authenticated;
--   drop trigger if exists trg_protect_message_body on public.messages;
--   grant execute on function public.discover_feed(uuid, int, text[], text[]) to anon;
-- Les policies supprimées au point 3 étaient des doublons exacts : rien à
-- restaurer, les policies gardées couvrent les mêmes droits.
