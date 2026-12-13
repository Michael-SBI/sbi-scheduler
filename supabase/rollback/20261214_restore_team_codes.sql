-- ROLLBACK ONLY. Brings back the team-code functions that Google sign-in replaced on 14 Dec 2026.
-- Saved from the live database (pg_get_functiondef) just before they were dropped.
-- To roll back:
--   1. Run this file in the Supabase SQL editor (project qocnejikjshiaxisutqg).
--   2. Set two new codes (only hashes are stored):
--        insert into sched_private.config (k, v) values
--          ('team_code_sha256',      encode(sha256(convert_to('<edit code>', 'UTF8')), 'hex')),
--          ('team_view_code_sha256', encode(sha256(convert_to('<view code>', 'UTF8')), 'hex'))
--        on conflict (k) do update set v = excluded.v;
--   3. git revert the Google sign-in commits in this repo and push (the page goes back to asking for a code).

CREATE OR REPLACE FUNCTION sched_private.ok(p_secret text, p_which text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare h text; ed text; vw text;
begin
  select v into ed from sched_private.config where k = 'team_code_sha256';
  select v into vw from sched_private.config where k = 'team_view_code_sha256';
  if p_secret is null or ed is null then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  h := encode(sha256(convert_to(p_secret, 'UTF8')), 'hex');
  if h = ed then return; end if;
  if vw is not null and h = vw then
    if p_which = 'edit' then
      raise exception 'View only. Chadd or Cooper can change the schedule.' using errcode = 'P0001';
    end if;
    return;
  end if;
  raise exception 'not allowed' using errcode = '42501';
end $function$;
revoke all on function sched_private.ok(text, text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.sched_team(p_code text)
 RETURNS SETOF team_members
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform sched_private.ok(p_code, 'team_code_sha256');
  return query select * from public.team_members order by sort_order; end $function$;

CREATE OR REPLACE FUNCTION public.sched_projects(p_code text)
 RETURNS TABLE(name text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform sched_private.ok(p_code, 'team_code_sha256');
  return query select p.name from public.projects p order by p.name; end $function$;

CREATE OR REPLACE FUNCTION public.sched_services(p_code text)
 RETURNS TABLE(name text, clickup_task_id text, clickup_task_url text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform sched_private.ok(p_code, 'team_code_sha256');
  return query select s.name, s.clickup_task_id, s.clickup_task_url from public.service_tasks s order by s.name; end $function$;

CREATE OR REPLACE FUNCTION public.sched_allocs(p_code text, p_from text, p_to text)
 RETURNS SETOF allocations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform sched_private.ok(p_code, 'team_code_sha256');
  return query select * from public.allocations a where a.date >= p_from and a.date <= p_to; end $function$;

CREATE OR REPLACE FUNCTION public.sched_alloc_put(p_code text, p_row jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform sched_private.ok(p_code, 'edit');
  insert into public.allocations as a (key, date, person, start_slot, hours, label, type, phase, color, note, updated_at)
  select r.key, r.date, r.person, r.start_slot, r.hours, r.label, r.type, r.phase, r.color, r.note, coalesce(r.updated_at, now())
  from jsonb_populate_record(null::public.allocations, p_row) r
  on conflict (key) do update set date = excluded.date, person = excluded.person, start_slot = excluded.start_slot,
    hours = excluded.hours, label = excluded.label, type = excluded.type, phase = excluded.phase,
    color = case when p_row ? 'color' then excluded.color else a.color end, note = excluded.note, updated_at = excluded.updated_at; end $function$;

CREATE OR REPLACE FUNCTION public.sched_alloc_del(p_code text, p_key text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform sched_private.ok(p_code, 'edit');
  delete from public.allocations where key = p_key; end $function$;

CREATE OR REPLACE FUNCTION public.sched_team_put(p_code text, p_row jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform sched_private.ok(p_code, 'edit');
  insert into public.team_members as t (id, name, apprentice, tafe_day, weekly_capacity, sort_order, updated_at)
  select r.id, r.name, r.apprentice, r.tafe_day, r.weekly_capacity, r.sort_order, coalesce(r.updated_at, now())
  from jsonb_populate_record(null::public.team_members, p_row) r
  on conflict (id) do update set name = excluded.name, apprentice = excluded.apprentice, tafe_day = excluded.tafe_day,
    weekly_capacity = excluded.weekly_capacity, sort_order = excluded.sort_order, updated_at = excluded.updated_at; end $function$;

CREATE OR REPLACE FUNCTION public.sched_team_del(p_code text, p_id text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform sched_private.ok(p_code, 'edit');
  delete from public.team_members where id = p_id; end $function$;

revoke all on function
  public.sched_team(text), public.sched_projects(text), public.sched_services(text),
  public.sched_allocs(text, text, text), public.sched_alloc_put(text, jsonb), public.sched_alloc_del(text, text),
  public.sched_team_put(text, jsonb), public.sched_team_del(text, text)
from public;
grant execute on function
  public.sched_team(text), public.sched_projects(text), public.sched_services(text),
  public.sched_allocs(text, text, text), public.sched_alloc_put(text, jsonb), public.sched_alloc_del(text, text),
  public.sched_team_put(text, jsonb), public.sched_team_del(text, text)
to anon, authenticated, service_role;
