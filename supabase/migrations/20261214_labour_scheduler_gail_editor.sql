-- 14 Dec 2026 (Michael): Gail can change the labour schedule too. Editors: Chadd, Cooper, Gail.
-- Michael stays view only (his call); one row here changes that.
insert into sched_private.editors (email) values ('gail@spokebi.com.au') on conflict do nothing;

create or replace function sched_private.editor(p_session text)
returns text language plpgsql security definer set search_path = '' as $$
declare e text;
begin
  e := sched_private.who(p_session);
  if not exists (select 1 from sched_private.editors d where d.email = e) then
    raise exception 'View only. Chadd, Cooper or Gail can change the schedule.' using errcode = 'P0001';
  end if;
  return e;
end $$;
revoke all on function sched_private.editor(text) from public, anon, authenticated;
