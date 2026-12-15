-- Regression: Shadow -> Discipline after publication, and a healer joining outside the suggestion.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000f101', 'fluid-officer@example.test', '{}'),
  ('00000000-0000-0000-0000-00000000f102', 'fluid-priest@example.test', '{}'),
  ('00000000-0000-0000-0000-00000000f103', 'fluid-healer@example.test', '{}');
insert into auth.identities (user_id, provider, provider_id, identity_data) values
  ('00000000-0000-0000-0000-00000000f101', 'discord', '811111111111111111', '{"sub":"811111111111111111"}'),
  ('00000000-0000-0000-0000-00000000f102', 'discord', '822222222222222222', '{"sub":"822222222222222222"}'),
  ('00000000-0000-0000-0000-00000000f103', 'discord', '833333333333333333', '{"sub":"833333333333333333"}');
create function pg_temp.act_as(u uuid) returns void language sql as $$
  select set_config('role','authenticated',true),
    set_config('request.jwt.claims',json_build_object('sub',u,'role','authenticated')::text,true)
$$;
create temp table t (guild uuid, week date, start_ms bigint, job uuid, request uuid);
grant all on t to authenticated;
insert into t (week,start_ms,job,request) values ((date_trunc('week', (now()) - interval '1 day')::date + 1)+7,
  (extract(epoch from now()+interval '8 days')*1000)::bigint,
  '00000000-0000-0000-0000-00000000f110','00000000-0000-0000-0000-00000000f111');
select pg_temp.act_as('00000000-0000-0000-0000-00000000f101');
update t set guild=public.create_guild(
  '{"name":"Fluid","timezone":"UTC","dayStartHour":18,"slotsPerDay":12,"settings":{"raids":[{"id":"raid-10","name":"Ten","size":10,"targets":[2,2,6],"durationSlots":6}],"checkinDeadline":null}}',
  '{"id":"m-officer","name":"Officer"}');
reset role;
select set_config('request.jwt.claims','',true);
update public.guilds set discord_server_id='844444444444444444' where id=(select guild from t);
insert into public.guild_discord (guild_id,channel_id) select guild,'855555555555555555' from t;
insert into public.members (guild_id,id,name,discord_id,position) values
  ((select guild from t),'m-priest','Shadow player','822222222222222222',1),
  ((select guild from t),'m-new','Quicksand Goofen','833333333333333333',2);
insert into public.characters (guild_id,id,member_id,name,realm,class,spec,role,main,position) values
  ((select guild from t),'c-priest','m-priest','Priest','R','Priest','Shadow','DPS',true,0),
  ((select guild from t),'c-new','m-new','Goofen','R','Priest','Holy','Healer',true,1);
insert into public.plans (guild_id,week,raid_id,start,team,locked,attendance,published)
  select guild,week,'raid-10',start_ms,'[{"memberId":"m-priest","characterId":"c-priest","role":"DPS"}]',
    '[]','{}',jsonb_build_object('start',start_ms,'end',start_ms+10800000,'publishedAt',1000,
      'day',1,'startSlot',2,'raidName','Ten','targets','[2,2,6]'::jsonb,
      'team','[{"memberId":"m-priest","characterId":"c-priest","role":"DPS"}]'::jsonb) from t;
insert into public.discord_deliveries (id,guild_id,delivery_key,week,raid_id,kind,payload,webhook_fingerprint,message_ids,status)
  select job,guild,'roster:'||week||':raid-10',week,'raid-10','roster','{}',md5('bot:855555555555555555'),
    '["866666666666666666"]','sent' from t;
create function pg_temp.entry(m text) returns jsonb language sql as $$
  select e from public.plans p, jsonb_array_elements(p.published->'team') e
    where p.guild_id=(select guild from t) and e->>'memberId'=m
$$;
create function pg_temp.press(interaction text, member_discord text, answer text default 'confirmed') returns jsonb language sql as $$
  select public.respond_to_discord_raid(interaction,member_discord,'844444444444444444','855555555555555555',
    '866666666666666666',(select job from t),1,answer)
$$;
create function pg_temp.spec(interaction text, spec text, role text) returns jsonb language sql as $$
  select public.signup_spec_from_discord(interaction,'822222222222222222','844444444444444444','855555555555555555',
    '866666666666666666',(select job from t),spec,role)
$$;

select is(pg_temp.press('877777777777777771','822222222222222222')->>'outcome','saved','Shadow confirms');
select is(pg_temp.spec('877777777777777772','Discipline','Healer')->>'outcome','saved','spec can change from the roster confirmation');
select is(pg_temp.entry('m-priest')->>'role','Healer','published team moves Discipline into healers');
select is((select role from public.characters where id='c-priest'),'DPS','per-raid choice leaves profile alone');
select is((select role from public.raid_signups where member_id='m-priest'),'Healer','signup stores healer role');
select is((select status from public.live_raid_responses((select guild from t),(select week from t),'raid-10')
  where member_id='m-priest'),'confirmed','spec change keeps the confirmation');
select is(pg_temp.press('877777777777777773','822222222222222222')->>'role','Healer','Confirm again keeps Discipline');
select is(pg_temp.entry('m-priest')->>'role','Healer','Confirm does not restore original DPS role');

select pg_temp.act_as('00000000-0000-0000-0000-00000000f103');
select lives_ok($$ select public.answer_raid((select guild from t),(select week from t),'raid-10','signed',
  'c-new','Holy','Healer',(select request from t)) $$,'website signup joins from outside the suggestion');
select is((select status from public.get_raid_responses((select guild from t),(select week from t),'raid-10')),
  'confirmed','joining healer sees their confirmation on the website');
reset role;
select set_config('request.jwt.claims','',true);
select is(pg_temp.entry('m-new')->>'role','Healer','joining member is in published healer team');
select is((select count(*)::int from public.live_raid_responses((select guild from t),(select week from t),'raid-10')
  where status='confirmed'),2,'both healers count without officer republication');
select is((select jsonb_array_length(team) from public.plans where guild_id=(select guild from t)),1,'officer draft stays separate');
select is((select status from public.discord_deliveries where id=(select job from t)),'pending','existing Discord card is queued to refresh');
update public.discord_deliveries set status='sending',lease_token='00000000-0000-0000-0000-00000000f112' where id=(select job from t);
select is((select count(*)::int from jsonb_array_elements(public.raid_roster_live_payload((select job from t),
  '00000000-0000-0000-0000-00000000f112')->'team') e where e->>'role'='Healer' and e->>'response'='confirmed'),2,
  'Discord payload contains two confirmed healers');
select is(public.raid_roster_live_payload((select job from t),'00000000-0000-0000-0000-00000000f112')->'team'->1->>'via',
  'web','joining website answer carries its source');

select pg_temp.act_as('00000000-0000-0000-0000-00000000f103');
select lives_ok($$ select public.undo_raid_answer((select request from t)) $$,'new signup can be undone');
reset role;
select set_config('request.jwt.claims','',true);
select is(pg_temp.entry('m-new'),null,'undo removes the new member from the live suggestion');
select is(pg_temp.press('877777777777777774','833333333333333333')->>'outcome','saved','Discord Confirm joins an outside healer too');
select is(pg_temp.entry('m-new')->>'role','Healer','outside Discord player is a healer, not standby');
select is((select count(*)::int from public.raid_standby where guild_id=(select guild from t)),0,'joining player is not left on standby');
select is(pg_temp.spec('877777777777777775','Shadow','DPS')->>'outcome','saved','switching back to profile spec succeeds');
select is(pg_temp.entry('m-priest')->>'role','DPS','healer can switch back to ranged DPS');
update public.characters set spec='Discipline',role='Healer' where id='c-priest';
select is(pg_temp.entry('m-priest')->>'role','Healer','profile spec change updates the published role without a raid override');
select is(pg_temp.spec('877777777777777776','Protection','Tank')->>'outcome','bad-spec','invalid class/spec is still rejected');
select is(pg_temp.press('877777777777777777','822222222222222222','unavailable')->>'outcome','saved','member can withdraw');
select is((select status from public.live_raid_responses((select guild from t),(select week from t),'raid-10')
  where member_id='m-priest'),'unavailable','withdrawn member is not counted as confirmed');
select is((select version from public.discord_deliveries where id=(select job from t)),1::bigint,
  'joining and spec changes do not expire the posted Confirm buttons');
select is(pg_temp.entry('m-priest')->>'spec','Discipline','published entry carries the current spec for the app');
update public.plans set published=published || jsonb_build_object('publishedAt',2000,
  'start',start+3600000,'end',start+14400000) where guild_id=(select guild from t);
select is((select count(*)::int from public.live_raid_responses((select guild from t),(select week from t),'raid-10')),0,
  'moving the raid time requires new answers from both players');
select pg_temp.act_as('00000000-0000-0000-0000-00000000f103');
select throws_ok($$ select public.sync_live_raid_roster((select guild from t),(select week from t),'raid-10') $$,
  '42501',null,'members cannot call the private roster reconciler');
select throws_ok($$ select * from public.live_raid_responses((select guild from t),(select week from t),'raid-10') $$,
  '42501',null,'members cannot bypass response visibility');
select * from finish();
rollback;
