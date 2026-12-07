-- « Pourquoi untel a supprimé son compte ? » : après la suppression, les
-- évènements perdent leur user_id et plus rien ne dit qui c'était.
--
-- À l'arrivée de l'évènement `account_deleted` (envoyé AVANT l'effacement), on
-- y recopie le prénom, la date d'inscription et le NOMBRE de messages envoyés /
-- reçus (jamais leur contenu). Effacé au bout de 30 jours (privacy.html §5).
--
-- Côté base : aucune nouvelle version de l'app n'est nécessaire.

create or replace function public.tag_account_deleted()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text;
  v_since timestamptz;
begin
  if new.event <> 'account_deleted' or new.user_id is null then
    return new;
  end if;
  begin
    select split_part(btrim(p.display_name), ' ', 1), p.created_at
      into v_name, v_since
      from public.profiles p
     where p.id::text = new.user_id::text;

    new.props := coalesce(new.props, '{}'::jsonb) || jsonb_build_object(
      'first_name', v_name,
      'signed_up_at', v_since,
      'messages_sent',
        (select count(*) from public.messages m
          where m.sender::text = new.user_id::text),
      'messages_received',
        (select count(*) from public.messages m
          where m.recipient::text = new.user_id::text),
      -- Reçus après la dernière ouverture du fil (ou fil jamais ouvert).
      'messages_unread',
        (select count(*) from public.messages m
          left join public.conversation_reads r
            on r.conversation_id = m.conversation_id::text
           and r.user_id::text = new.user_id::text
          where m.recipient::text = new.user_id::text
            and (r.last_read_at is null or m.created_at > r.last_read_at)),
      -- Un jeton n'est enregistré que si la personne a ACCEPTÉ les
      -- notifications (notification_client_io). Le jeton VoIP des appels ne
      -- demande pas cet accord : il ne compte pas. L'évènement arrive avant le
      -- désenregistrement fait par la suppression.
      'push_enabled',
        exists (select 1 from public.notification_targets t
                 where t.user_id::text = new.user_id::text
                   and t.platform in ('ios', 'android', 'web'))
    );
  exception when others then
    -- Une statistique ne doit jamais faire échouer l'envoi des évènements.
    null;
  end;
  return new;
end;
$$;

drop trigger if exists analytics_tag_account_deleted on public.analytics_events;
create trigger analytics_tag_account_deleted
  before insert on public.analytics_events
  for each row execute function public.tag_account_deleted();

-- Chaque nuit : retire prénom et date d'inscription au-delà de 30 jours.
select cron.schedule(
  'purge_account_deleted_names',
  '20 3 * * *',
  $$
    update public.analytics_events
       set props = props - 'first_name' - 'signed_up_at'
                         - 'messages_sent' - 'messages_received'
                         - 'messages_unread' - 'push_enabled'
     where event = 'account_deleted'
       and created_at < now() - interval '30 days'
       and props ? 'first_name';
  $$
);
