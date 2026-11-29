-- First-time member feedback (2026-11-29):
--
-- 1. Players can fill in this week and last week at any time. Only weeks before last week are
--    locked to players; officers can still change any week. The check-in deadline stays, but only
--    times reminders and marks late sign-ups; it no longer locks the grid. Mirrors checkinsClosed
--    in src/lib/checkins.js.
-- 2. Feedback sent from the Profile page failed: `profile` was missing from the page check.
--    The list now matches VIEWS in src/lib/route.js.
--
-- Rollback: restore enforce_checkin_deadline and enforce_template_deadline from
-- 20261106120000_member_raid_answers.sql and 20261011120000_audit_hardening.sql.

-- The first week a player can still change: last week's Monday in the guild's time zone.
create function public.first_open_week(g uuid) returns date
language sql stable security definer set search_path = '' as $$
  select date_trunc('week', now() at time zone gu.timezone)::date - 7 from public.guilds gu where gu.id = g
$$;

create or replace function public.closed_week_message(w date) returns text
language sql immutable set search_path = '' as $$
  select format('The week of %s is locked. You can change this week and last week; ask an officer for older weeks.',
    to_char(w, 'FMMonth FMDD'))
$$;

create or replace function public.enforce_checkin_deadline() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  row_week date;
  row_guild uuid;
begin
  if tg_op = 'DELETE' then
    row_guild := old.guild_id;
    row_week := old.week;
  else
    row_guild := new.guild_id;
    row_week := new.week;
  end if;
  -- Only the private writer can authorize this exact row in this transaction.
  if exists (select 1 from public.raid_answer_write_guard guard
      where guard.transaction_id = txid_current() and guard.row_value =
        case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end
      and guard.deleting = (tg_op = 'DELETE')) then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  if public.is_player_not_officer(row_guild)
     and (row_week < public.first_open_week(row_guild)
          or (tg_op = 'UPDATE' and old.week < public.first_open_week(row_guild))) then
    raise exception '%', public.closed_week_message(row_week) using errcode = 'check_violation';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

-- A usual schedule only fills in weeks without a saved check-in, and this week is always open,
-- so changing it no longer needs a deadline guard.
drop trigger availability_templates_deadline on public.availability_templates;
drop function public.enforce_template_deadline();

-- A usual schedule saved from Discord starts from this week, as in the app.
create or replace function public.discord_schedule_week(g uuid) returns date
language sql stable security definer set search_path = '' as $$
  select date_trunc('week', now() at time zone gu.timezone)::date from public.guilds gu where gu.id = g
$$;

revoke execute on function public.first_open_week(uuid) from public, anon, authenticated;

alter table public.member_feedback drop constraint member_feedback_page_check;
alter table public.member_feedback add constraint member_feedback_page_check check (page in (
  'home', 'planner', 'availability', 'profile', 'characters', 'officer', 'members', 'settings'));

create or replace function public.app_schema_version() returns text
language sql stable security invoker set search_path = '' as $$ select '20261129120000'::text $$;
