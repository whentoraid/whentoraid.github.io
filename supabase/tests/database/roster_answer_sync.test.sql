-- Roster answers given on the website redraw the posted Discord roster and are marked as website
-- answers; answers the bot saves for a Discord press are marked as Discord ones.
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(6);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000e1', 'officer@example.test', '{}'),
  ('00000000-0000-0000-0000-0000000000e2', 'ash@example.test', '{}');
insert into auth.identities (user_id, provider, provider_id, identity_data, last_sign_in_at, created_at, updated_at) values
  ('00000000-0000-0000-0000-0000000000e1', 'discord', '811111111111111114', '{"sub": "811111111111111114"}', now(), now(), now()),
  ('00000000-0000-0000-0000-0000000000e2', 'discord', '822222222222222224', '{"sub": "822222222222222224"}', now(), now(), now());
create function pg_temp.act_as(user_id uuid) returns void language sql as $$
  select set_config('role', 'authenticated', true),
         set_config('request.jwt.claims', json_build_object('sub', user_id, 'role', 'authenticated')::text, true)
$$;

-- Next week's raid with Ash picked, published and already posted to Discord.
create temp table t (guild uuid, week date, start_ms bigint, job uuid);
grant select, insert, update on t to authenticated;
insert into t (week, start_ms) values ((date_trunc('week', (now() at time zone 'UTC') - interval '1 day')::date + 1) + 7,
  (extract(epoch from now() + interval '8 days') * 1000)::bigint);
select pg_temp.act_as('00000000-0000-0000-0000-0000000000e1');
update t set guild = public.create_guild(
  '{"name": "Answers", "timezone": "UTC", "dayStartHour": 18, "slotsPerDay": 12,
    "settings": {"raids": [{"id": "raid-20", "name": "20-player Raid", "size": 20, "targets": [2, 4, 14], "durationSlots": 6}], "checkinDeadline": null}}',
  '{"id": "m-officer", "name": "Sam"}');
reset role;
select set_config('request.jwt.claims', '', true);
insert into public.members (guild_id, id, name, discord_id, position)
  select guild, 'm-ash', 'Ash', '822222222222222224', 1 from t;
insert into public.characters (guild_id, id, member_id, name, realm, class, spec, role, main, retired, position)
  select guild, 'c-ash', 'm-ash', 'Ashe', 'Whitemane', 'Mage', 'Fire', 'DPS', true, false, 0 from t;
insert into public.plans (guild_id, week, raid_id, start, team, locked, attendance, cancelled, published)
  select guild, week, 'raid-20', start_ms, '[]', '[]', '{}', false,
    jsonb_build_object('start', start_ms, 'end', start_ms + 10800000, 'publishedAt', 1000, 'day', 1,
      'startSlot', 2, 'raidName', '20-player Raid', 'targets', '[2,4,14]'::jsonb,
      'team', '[{"memberId": "m-ash", "characterId": "c-ash", "role": "DPS"}]'::jsonb) from t;
insert into public.guild_discord (guild_id,channel_id) select guild,'844444444444444444' from t;
insert into public.discord_deliveries (guild_id, delivery_key, week, raid_id, kind, payload, webhook_fingerprint,
    message_ids, status)
  select guild, 'roster:' || week || ':raid-20', week, 'raid-20', 'roster', '{}', md5('bot:844444444444444444'), '["855555555555555555"]', 'sent'
  from t;
update t set job = (select id from public.discord_deliveries where guild_id = (select guild from t));

-- Ash answers on the website.
select pg_temp.act_as('00000000-0000-0000-0000-0000000000e2');
select lives_ok($$ select public.save_raid_response((select guild from t), (select week from t), 'raid-20', '1000', 'tentative') $$,
  'a picked player answers on the website');
reset role;
select set_config('request.jwt.claims', '', true);
select is((select status from public.discord_deliveries where id = (select job from t)), 'pending',
  'the posted roster is queued for a redraw');
select is((select source from public.raid_responses where member_id = 'm-ash'), 'web',
  'the answer is marked as given on the website');
update public.discord_deliveries set status = 'sending', lease_token = '00000000-0000-0000-0000-00000000beef'
  where id = (select job from t);
select is(public.raid_roster_live_payload((select job from t), '00000000-0000-0000-0000-00000000beef') -> 'team' -> 0
    -> 'response', '"tentative"'::jsonb, 'the redraw carries the website answer');
select is(public.raid_roster_live_payload((select job from t), '00000000-0000-0000-0000-00000000beef') -> 'team' -> 0
    ->> 'via', 'web', 'and says where it was given');

-- The bot saves a Discord press with no signed-in user.
update public.raid_responses set status = 'confirmed' where member_id = 'm-ash';
select is((select source from public.raid_responses where member_id = 'm-ash'), 'discord',
  'an answer saved by the bot is marked as a Discord one');

select * from finish();
rollback;
