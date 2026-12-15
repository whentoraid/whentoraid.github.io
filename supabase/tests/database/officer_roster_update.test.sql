begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

create temp table t as select '00000000-0000-0000-0000-00000000e901'::uuid as guild,
  '00000000-0000-0000-0000-00000000e902'::uuid as job,
  (date_trunc('week', (now()) - interval '1 day')::date + 1)+7 as week,
  (extract(epoch from now()+interval '8 days')*1000)::bigint as start;
insert into public.guilds(id,name,timezone,day_start_hour,slots_per_day,discord_server_id,officer_role_ids,settings)
  select guild,'Update roster','UTC',18,12,'810000000000000001','890000000000000001',
    '{"raids":[{"id":"raid-10","name":"Ten","size":10,"targets":[2,2,6],"durationSlots":6}],"checkinDeadline":null}' from t;
insert into public.guild_discord_servers(guild_id,server_id) select guild,'810000000000000001' from t;
insert into public.guild_discord(guild_id,channel_id) select guild,'830000000000000001' from t;
insert into public.members(guild_id,id,name,discord_id,is_officer,position)
  select guild,'m-'||n,'Player '||n,'8200000000000000'||lpad(n::text,2,'0'),n=1,n
  from t cross join generate_series(1,10) n;
insert into public.characters(guild_id,id,member_id,name,realm,class,spec,role,main,position,retired)
  select guild,'c-'||n,'m-'||n,case when n=2 then 'Quicksand Goofin' else 'Healer '||n end,
    'Realm','Priest','Holy','Healer',true,n,n=7 from t cross join generate_series(1,10) n;
insert into public.plans(guild_id,week,raid_id,start,team,locked,attendance,published)
  select guild,week,'raid-10',start,'[]','[]','{}',jsonb_build_object('start',start,'end',start+10800000,
    'publishedAt',extract(epoch from now()-interval '2 hours')*1000,'raidName','Ten','targets','[2,2,6]'::jsonb,
    'day',1,'startSlot',2,'team','[{"memberId":"m-1","characterId":"c-1","role":"Healer"}]'::jsonb) from t;
insert into public.discord_deliveries(id,guild_id,delivery_key,week,raid_id,kind,payload,webhook_fingerprint,message_ids,status,version)
  select job,guild,'roster:'||week||':raid-10',week,'raid-10','roster','{}',md5('bot:830000000000000001'),
    '["840000000000000001"]','sent',2 from t;

-- Legacy Confirm receipts share the exact transaction timestamp with the old standby write.
insert into public.raid_standby(guild_id,week,raid_id,member_id,character_id,until_ms,updated_at)
  select guild,week,'raid-10','m-'||n,case when n=10 then 'c-2' else 'c-'||n end,
    case when n=6 then start-1 end,
    case when n=9 then now()-interval '3 hours' else now()-interval '1 hour'-n*interval '1 minute' end
  from t cross join generate_series(2,10) n;
insert into public.discord_interactions(id,received_at)
  select '8500000000000000'||lpad(substring(member_id from 3),2,'0'),updated_at
  from public.raid_standby where guild_id=(select guild from t) and member_id<>'m-3';
insert into public.raid_signups(guild_id,week,raid_id,member_id,character_id,status)
  select guild,week,'raid-10','m-'||n,'c-'||n,case when n=4 then 'tentative' else 'absent' end
  from t cross join generate_series(4,5) n;
insert into public.raid_responses(guild_id,week,raid_id,member_id,publication,assignment,status)
  select guild_id,week,raid_id,'m-1',published->>'publishedAt',public.raid_assignment(published,'m-1'),'confirmed'
  from public.plans where guild_id=(select guild from t);
insert into public.raid_responses(guild_id,week,raid_id,member_id,publication,assignment,status)
  select guild,week,'raid-10','m-8','old','old','unavailable' from t;

create function pg_temp.control(roles text[] default array['890000000000000001'],server text default '810000000000000001')
returns jsonb language sql as $$ select public.discord_roster_control((select guild from t),(select week from t),
  'raid-10','820000000000000001',server,roles) $$;
create function pg_temp.press(id text default '860000000000000001',roles text[] default array['890000000000000001'],
  version bigint default 2,server text default '810000000000000001')
returns jsonb language sql as $$ select public.update_roster_from_discord(id,'820000000000000001',server,
  '830000000000000001',(select job from t),version,roles) $$;

select is(pg_temp.control()->>'outcome','ok','current officer role receives the private control');
select is(pg_temp.control('{}')->>'outcome','forbidden','persisted officer flag cannot replace a current Discord role');
select is(pg_temp.control(null)->>'outcome','forbidden','missing signed roles hide the control');
select is(pg_temp.control(array['890000000000000002'])->>'outcome','forbidden','other role cannot see the control');
select is(pg_temp.control(array['890000000000000001'],'810000000000000002')->>'outcome','forbidden','roles in another server do not authorize');
select is(pg_temp.press('860000000000000002','{}')->>'outcome','forbidden','losing the role also prevents pressing an older private button');
select is((select count(*)::int from public.raid_signups where member_id='m-2' and guild_id=(select guild from t)),0,'unauthorized update makes no signup');
select is(pg_temp.press('860000000000000003',array['890000000000000001'],1)->>'outcome','stale','stale publication version is rejected');
select is(pg_temp.press()->>'recovered','1','recovers the outside healer Confirm and skips all other standby cases');
select is((select count(*)::int from public.live_raid_responses((select guild from t),(select week from t),'raid-10') where status='confirmed'),2,'recovered healer counts with the existing confirmed healer');
select is((select source from public.raid_signups where guild_id=(select guild from t) and member_id='m-2'),'discord','recovered confirmation retains Discord attribution');
select is((select count(*)::int from public.raid_standby where guild_id=(select guild from t) and member_id='m-2'),0,'recovered player is removed from standby');
select is((select count(*)::int from public.raid_standby where guild_id=(select guild from t) and member_id='m-3'),1,'ordinary standby remains standby');
select is((select status from public.raid_signups where guild_id=(select guild from t) and member_id='m-4'),'tentative','Tentative remains Tentative');
select is((select status from public.raid_signups where guild_id=(select guild from t) and member_id='m-5'),'absent','Absent remains Absent');
select is((select status from public.discord_deliveries where id=(select job from t)),'pending','current public post is queued for refresh');
select is((select version from public.discord_deliveries where id=(select job from t)),2::bigint,'refresh does not expire response buttons');
select is(pg_temp.press()->>'outcome','duplicate','same signed interaction cannot apply twice');
select is(pg_temp.press('860000000000000004')->>'recovered','0','repeated Update Roster does not duplicate recovered players');

-- Updating a standby offer clears legacy evidence; retaining a receipt cannot overwrite newer intent.
update public.raid_standby set updated_at=clock_timestamp() where guild_id=(select guild from t) and member_id='m-4';
select is((select discord_confirmed_at from public.raid_standby where guild_id=(select guild from t) and member_id='m-4'),null::timestamptz,'new standby intent clears the old receipt');
update public.discord_deliveries set status='failed',attempts=5 where id=(select job from t);
select is(pg_temp.press('860000000000000005')->>'outcome','updated','officer can retry a failed existing post');
select is((select attempts from public.discord_deliveries where id=(select job from t)),0,'failed edit retries reset attempts');
update public.discord_deliveries set status='sending',lease_token='00000000-0000-0000-0000-00000000e903' where id=(select job from t);
select is(pg_temp.press('860000000000000006')->>'outcome','updated','an in-flight edit can request another refresh');
select is((select payload->>'refreshRequested' from public.discord_deliveries where id=(select job from t)),'true','in-flight lease keeps its refresh request');
update public.guild_discord set channel_id='830000000000000002' where guild_id=(select guild from t);
select is(pg_temp.press('860000000000000007')->>'outcome','unknown','old-channel control cannot update the roster');
update public.guild_discord set channel_id='830000000000000001' where guild_id=(select guild from t);
update public.plans set cancelled=true where guild_id=(select guild from t);
select is(pg_temp.press('860000000000000008')->>'outcome','closed','cancelled raid cannot be reconciled');
select is(pg_temp.control()->>'outcome','unknown','cancelled raid has no officer control');
select ok(not has_function_privilege('authenticated','public.update_roster_from_discord(text,text,text,text,uuid,bigint,text[])','EXECUTE'),'browser cannot submit spoofed Discord roles');
select ok(not has_function_privilege('anon','public.discord_roster_control(uuid,date,text,text,text,text[])','EXECUTE'),'anonymous callers cannot get officer controls');
select ok(not has_function_privilege('service_role','public.recover_discord_roster_confirmations(uuid,date,text)','EXECUTE'),'recovery helper remains private');
select * from finish();
rollback;
