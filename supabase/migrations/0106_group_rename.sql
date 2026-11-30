-- 0106_group_rename.sql
--
-- Le nom d'un groupe ne pouvait être choisi qu'à sa création. Comme pour la
-- photo (0089), tout membre peut le modifier ensuite.
create or replace function public.group_rename(p_group uuid, p_name text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  clean text := btrim(coalesce(p_name, ''));
begin
  if not public.is_group_member(p_group) then
    raise exception 'not a member';
  end if;
  if clean = '' then
    raise exception 'empty name';
  end if;
  update public.chat_groups
  set name = left(clean, 60)
  where id = p_group;
end;
$$;

grant execute on function public.group_rename(uuid, text) to authenticated;
