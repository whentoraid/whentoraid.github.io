-- Safe ids, check-in deadlines, and storage budgets. Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000c1', 'officer@example.test', '{}'),
  ('00000000-0000-0000-0000-0000000000d1', 'player@example.test', '{}');
insert into auth.identities (user_id, provider, provider_id, identity_data, last_sign_in_at, created_at, updated_at) values
  ('00000000-0000-0000-0000-0000000000c1', 'discord', '611111111111111111', '{"sub": "611111111111111111"}', now(), now(), now()),
  ('00000000-0000-0000-0000-0000000000d1', 'discord', '622222222222222222', '{"sub": "622222222222222222"}', now(), now(), now());

create function pg_temp.act_as(user_id uuid) returns void language sql as $$
  select set_config('role', 'authenticated', true),
         set_config('request.jwt.claims', json_build_object('sub', user_id, 'role', 'authenticated')::text, true)
$$;

create temp table g (id uuid);
grant select, insert on g to authenticated;

-- Apply one operation at the guild's current revision.
create function pg_temp.apply(tbl text, kind text, items jsonb) returns bigint language sql as $$
  select public.apply_guild_changes((select id from g),
    (select revision from public.guild_revisions where guild_id = (select id from g)),
    jsonb_build_array(jsonb_build_object('table', tbl, 'kind', kind,
      case when kind = 'delete' then 'keys' else 'rows' end, items)))
$$;
create function pg_temp.week(offset_weeks int) returns date language sql as $$
  select ((date_trunc('week', (now() at time zone 'UTC') - interval '1 day')::date + 1) + 7 * offset_weeks)
$$;
create function pg_temp.checkin(member text, week date) returns jsonb language sql as $$
  select jsonb_build_object('guild_id', (select id from g), 'week', week, 'member_id', member,
    'checked_in', true, 'ranges', '[]'::jsonb, 'declined', '[]'::jsonb, 'raid_preferences', '{}'::jsonb)
$$;
create function pg_temp.template(member text, from_week date, previous jsonb default null) returns jsonb language sql as $$
  select jsonb_build_object('guild_id', (select id from g), 'member_id', member, 'template',
    jsonb_build_object('timezone', 'UTC', 'fromWeek', from_week, 'dayStartHour', 18,
      'slotsPerDay', 12, 'slots', '[1, 2]'::jsonb)
    || case when previous is null then '{}'::jsonb else jsonb_build_object('previous', previous) end)
$$;

-- The deadline is Monday 00:00 UTC, so it has passed for this week; that no longer locks it.
select pg_temp.act_as('00000000-0000-0000-0000-0000000000c1');
insert into g select public.create_guild(
  '{"name": "Deadlines", "timezone": "UTC", "dayStartHour": 18, "slotsPerDay": 12,
    "settings": {"raids": [{"id": "raid-20", "name": "20-player Raid", "size": 20, "targets": [2, 4, 14], "durationSlots": 6}],
      "checkinDeadline": {"day": 0, "minutes": 0}}}',
  '{"id": "m-officer", "name": "Sam"}'
);
select pg_temp.apply('members', 'upsert', jsonb_build_array(jsonb_build_object('guild_id', (select id from g),
  'id', 'm-player', 'name', 'Nova', 'discord_id', '622222222222222222', 'is_officer', false, 'position', 1)));

-- Ids that every JavaScript object inherits are refused.
select throws_ok($$
  select pg_temp.apply('members', 'upsert', jsonb_build_array(jsonb_build_object('guild_id', (select id from g),
    'id', 'constructor', 'name', 'Proto', 'discord_id', '', 'is_officer', false, 'position', 2)))
$$, '23514', null, 'a member id named like a built-in is refused');
select throws_ok($$
  select pg_temp.apply('plans', 'upsert', jsonb_build_array(jsonb_build_object('guild_id', (select id from g),
    'week', pg_temp.week(1), 'raid_id', 'raid-20', 'start', 1, 'team', '[]'::jsonb, 'locked', '[]'::jsonb,
    'attendance', '{"m-player": "maybe"}'::jsonb, 'cancelled', false, 'published', null)))
$$, '23514', null, 'attendance values must be known options');

-- Players: this week and last week stay open after the deadline; older weeks are locked.
select pg_temp.act_as('00000000-0000-0000-0000-0000000000d1');
select lives_ok($$ select pg_temp.apply('checkins', 'upsert', jsonb_build_array(pg_temp.checkin('m-player', pg_temp.week(1)))) $$,
  'a player checks in for next week');
select lives_ok($$ select pg_temp.apply('checkins', 'upsert', jsonb_build_array(pg_temp.checkin('m-player', pg_temp.week(0)))) $$,
  'a player checks in for this week after its deadline');
select lives_ok($$ select pg_temp.apply('checkins', 'upsert', jsonb_build_array(pg_temp.checkin('m-player', pg_temp.week(-1)))) $$,
  'a player changes last week');
select throws_like($$ select pg_temp.apply('checkins', 'upsert', jsonb_build_array(pg_temp.checkin('m-player', pg_temp.week(-2)))) $$,
  'The week of % is locked.%', 'a player cannot change a week before last week');

-- Usual schedules may start this week whatever the deadline, and may be removed.
select lives_ok($$ select pg_temp.apply('availability_templates', 'upsert', jsonb_build_array(pg_temp.template('m-player', pg_temp.week(0)))) $$,
  'a schedule covering this week is saved after the deadline');
select lives_ok($$ select pg_temp.apply('availability_templates', 'delete',
    jsonb_build_array(jsonb_build_object('guild_id', (select id from g), 'member_id', 'm-player'))) $$,
  'a player removes their usual schedule');

-- Officers still change locked weeks.
select pg_temp.act_as('00000000-0000-0000-0000-0000000000c1');
select lives_ok($$ select pg_temp.apply('checkins', 'upsert', jsonb_build_array(pg_temp.checkin('m-player', pg_temp.week(-3)))) $$,
  'an officer checks a player in for a locked week');

-- A deadline must be whole numbers, or every player write in the guild would fail.
select pg_temp.act_as('00000000-0000-0000-0000-0000000000c1');
select throws_ok($$
  select pg_temp.apply('guilds', 'update', jsonb_build_array((select to_jsonb(gu) || jsonb_build_object('settings',
    gu.settings || '{"checkinDeadline": {"day": 1.5, "minutes": 0}}'::jsonb) from public.guilds gu)))
$$, '23514', null, 'a fractional deadline day is refused');

-- Storage budget: about 10 MB of hard-to-compress rosters is more than one guild may keep.
select pg_temp.act_as('00000000-0000-0000-0000-0000000000c1');
create temp table big_plans as
  select jsonb_agg(jsonb_build_object('guild_id', (select id from g), 'week', pg_temp.week(-n), 'raid_id', 'raid-20',
    'start', 1, 'locked', '[]'::jsonb, 'attendance', '{}'::jsonb, 'cancelled', false, 'published', null,
    'team', (select jsonb_agg(jsonb_build_object('memberId', 'm-player', 'characterId', 'c-' || e, 'role', 'DPS',
      'note', (select string_agg(md5(random()::text || n || e || k), '') from generate_series(1, 12) k)))
      from generate_series(1, 40) e))) as rows
  from generate_series(1, 700) n;
grant select on big_plans to authenticated;
select throws_ok($$ select pg_temp.apply('plans', 'upsert', (select rows from big_plans)) $$,
  '54000', 'This guild has reached its storage limit for raid plans.', 'one guild cannot store unbounded plans');
select is((select count(*)::int from public.plans), 0, 'the refused batch left nothing behind');

select * from finish();
rollback;
