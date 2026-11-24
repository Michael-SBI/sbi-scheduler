-- Labour scheduler: sign in with an SBI Google account instead of a shared team code.
-- Anyone @spokebi.com.au can view; only the people in sched_private.editors can change it.
-- Every change is written to sched_private.changes with who made it.
-- Additive: the old team-code sched_* functions stay until the new page is live.

create table if not exists sched_private.sessions (
  token_hash text primary key,
  email      text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  last_seen  timestamptz,
  user_agent text
);
create index if not exists sessions_email_idx on sched_private.sessions (email);

create table if not exists sched_private.editors (
  email    text primary key,
  added_at timestamptz not null default now()
);
insert into sched_private.editors (email) values
  ('chadd@spokebi.com.au'), ('cooper@spokebi.com.au')
on conflict do nothing;

create table if not exists sched_private.changes (
  id      bigserial primary key,
  at      timestamptz not null default now(),
  email   text not null,
  action  text not null,          -- booking_saved, booking_deleted, team_saved, team_removed
  ref     text,                   -- allocation key or team member id
  before  jsonb,
  after   jsonb
);
create index if not exists changes_at_idx on sched_private.changes (at desc);

alter table sched_private.sessions enable row level security;
alter table sched_private.editors  enable row level security;
alter table sched_private.changes  enable row level security;
revoke all on sched_private.sessions, sched_private.editors, sched_private.changes from public, anon, authenticated;

-- Who is signed in on this session token. Not signed in / expired -> 42501 (the page shows sign-in).
create or replace function sched_private.who(p_session text)
returns text language plpgsql security definer set search_path = '' as $$
declare e text;
begin
  if p_session is null or length(p_session) < 32 then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  update sched_private.sessions s set last_seen = now()
   where s.token_hash = encode(sha256(convert_to(p_session, 'UTF8')), 'hex')
     and s.expires_at > now()
  returning s.email into e;
  if e is null or e not like '%@spokebi.com.au' then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  return e;
end $$;

-- Signed in AND allowed to change the schedule. Viewers get a plain error, not a sign-out.
create or replace function sched_private.editor(p_session text)
returns text language plpgsql security definer set search_path = '' as $$
declare e text;
begin
  e := sched_private.who(p_session);
  if not exists (select 1 from sched_private.editors d where d.email = e) then
    raise exception 'View only. Chadd or Cooper can change the schedule.' using errcode = 'P0001';
  end if;
  return e;
end $$;

revoke all on function sched_private.who(text), sched_private.editor(text) from public, anon, authenticated;

-- Called only by the sched-signin edge function (service role) after it has checked the Google token.
create or replace function public.lab_session_create(p_email text, p_token_hash text, p_ua text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare exp timestamptz := now() + interval '30 days';
begin
  if p_email is null or lower(p_email) not like '%@spokebi.com.au' then
    raise exception 'SBI accounts only' using errcode = '42501';
  end if;
  delete from sched_private.sessions where expires_at < now();
  insert into sched_private.sessions (token_hash, email, expires_at, user_agent)
  values (p_token_hash, lower(p_email), exp, left(p_ua, 300));
  return jsonb_build_object(
    'email', lower(p_email),
    'can_edit', exists (select 1 from sched_private.editors d where d.email = lower(p_email)),
    'expires_at', exp);
end $$;
revoke all on function public.lab_session_create(text, text, text) from public, anon, authenticated;
grant execute on function public.lab_session_create(text, text, text) to service_role;

create or replace function public.lab_me(p_session text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e text;
begin
  e := sched_private.who(p_session);
  return jsonb_build_object('email', e,
    'can_edit', exists (select 1 from sched_private.editors d where d.email = e));
end $$;

create or replace function public.lab_signout(p_session text)
returns void language sql security definer set search_path = '' as $$
  delete from sched_private.sessions
   where token_hash = encode(sha256(convert_to(coalesce(p_session, ''), 'UTF8')), 'hex');
$$;

create or replace function public.lab_team(p_session text)
returns setof public.team_members language plpgsql security definer set search_path = '' as $$
begin perform sched_private.who(p_session);
  return query select * from public.team_members order by sort_order; end $$;

create or replace function public.lab_projects(p_session text)
returns table(name text) language plpgsql security definer set search_path = '' as $$
begin perform sched_private.who(p_session);
  return query select p.name from public.projects p order by p.name; end $$;

create or replace function public.lab_services(p_session text)
returns table(name text, clickup_task_id text, clickup_task_url text)
language plpgsql security definer set search_path = '' as $$
begin perform sched_private.who(p_session);
  return query select s.name, s.clickup_task_id, s.clickup_task_url from public.service_tasks s order by s.name; end $$;

create or replace function public.lab_allocs(p_session text, p_from text, p_to text)
returns setof public.allocations language plpgsql security definer set search_path = '' as $$
begin perform sched_private.who(p_session);
  return query select * from public.allocations a where a.date >= p_from and a.date <= p_to; end $$;

create or replace function public.lab_alloc_put(p_session text, p_row jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare e text; b jsonb; k text := p_row->>'key';
begin
  e := sched_private.editor(p_session);
  select to_jsonb(a) into b from public.allocations a where a.key = k;
  insert into public.allocations as a (key, date, person, start_slot, hours, label, type, phase, color, note, updated_at)
  select r.key, r.date, r.person, r.start_slot, r.hours, r.label, r.type, r.phase, r.color, r.note, coalesce(r.updated_at, now())
  from jsonb_populate_record(null::public.allocations, p_row) r
  on conflict (key) do update set date = excluded.date, person = excluded.person, start_slot = excluded.start_slot,
    hours = excluded.hours, label = excluded.label, type = excluded.type, phase = excluded.phase,
    color = case when p_row ? 'color' then excluded.color else a.color end, note = excluded.note, updated_at = excluded.updated_at;
  insert into sched_private.changes (email, action, ref, before, after)
  select e, 'booking_saved', k, b, to_jsonb(a) from public.allocations a where a.key = k;
end $$;

create or replace function public.lab_alloc_del(p_session text, p_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare e text; b jsonb;
begin
  e := sched_private.editor(p_session);
  delete from public.allocations a where a.key = p_key returning to_jsonb(a) into b;
  insert into sched_private.changes (email, action, ref, before) values (e, 'booking_deleted', p_key, b);
end $$;

create or replace function public.lab_team_put(p_session text, p_row jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare e text; b jsonb; i text := p_row->>'id';
begin
  e := sched_private.editor(p_session);
  select to_jsonb(t) into b from public.team_members t where t.id = i;
  insert into public.team_members as t (id, name, apprentice, tafe_day, weekly_capacity, sort_order, updated_at)
  select r.id, r.name, r.apprentice, r.tafe_day, r.weekly_capacity, r.sort_order, coalesce(r.updated_at, now())
  from jsonb_populate_record(null::public.team_members, p_row) r
  on conflict (id) do update set name = excluded.name, apprentice = excluded.apprentice, tafe_day = excluded.tafe_day,
    weekly_capacity = excluded.weekly_capacity, sort_order = excluded.sort_order, updated_at = excluded.updated_at;
  insert into sched_private.changes (email, action, ref, before, after)
  select e, 'team_saved', i, b, to_jsonb(t) from public.team_members t where t.id = i;
end $$;

create or replace function public.lab_team_del(p_session text, p_id text)
returns void language plpgsql security definer set search_path = '' as $$
declare e text; b jsonb;
begin
  e := sched_private.editor(p_session);
  delete from public.team_members t where t.id = p_id returning to_jsonb(t) into b;
  insert into sched_private.changes (email, action, ref, before) values (e, 'team_removed', p_id, b);
end $$;

revoke all on function
  public.lab_me(text), public.lab_signout(text), public.lab_team(text), public.lab_projects(text),
  public.lab_services(text), public.lab_allocs(text, text, text), public.lab_alloc_put(text, jsonb),
  public.lab_alloc_del(text, text), public.lab_team_put(text, jsonb), public.lab_team_del(text, text)
from public;
grant execute on function
  public.lab_me(text), public.lab_signout(text), public.lab_team(text), public.lab_projects(text),
  public.lab_services(text), public.lab_allocs(text, text, text), public.lab_alloc_put(text, jsonb),
  public.lab_alloc_del(text, text), public.lab_team_put(text, jsonb), public.lab_team_del(text, text)
to anon, authenticated;
