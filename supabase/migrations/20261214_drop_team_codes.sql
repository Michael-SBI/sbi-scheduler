-- 14 Dec 2026 (Michael's yes): Google sign-in is live, so the shared team codes are switched off.
-- Rollback: supabase/rollback/20261214_restore_team_codes.sql
drop function if exists public.sched_team(text);
drop function if exists public.sched_projects(text);
drop function if exists public.sched_services(text);
drop function if exists public.sched_allocs(text, text, text);
drop function if exists public.sched_alloc_put(text, jsonb);
drop function if exists public.sched_alloc_del(text, text);
drop function if exists public.sched_team_put(text, jsonb);
drop function if exists public.sched_team_del(text, text);
drop function if exists sched_private.ok(text, text);
delete from sched_private.config where k in ('team_code_sha256', 'team_view_code_sha256');
