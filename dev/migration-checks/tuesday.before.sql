insert into public.guilds(id,name,timezone,day_start_hour,slots_per_day,settings) values (
  '00000000-0000-0000-0000-000000000a71','Tuesday migration test','UTC',12,24,
  '{"checkinDeadline":{"day":2,"minutes":1080},"raids":[{"id":"raid","name":"Monday raid","size":1,"targets":[0,0,1],"durationSlots":6,
    "series":{"startDate":"2026-12-14","endDate":"2026-12-28","timezone":"UTC","day":0,"minutes":1080,
      "changes":[{"fromWeek":"2026-12-21","day":0,"minutes":1110}],"exceptions":{"2026-12-28":{"cancelled":true}}}}]}');
insert into public.members(guild_id,id,name,is_officer) values ('00000000-0000-0000-0000-000000000a71','m','Test officer',true);

create function pg_temp.evening(d date) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('start',extract(epoch from (d::timestamp+interval '18 hours') at time zone 'UTC')*1000,
    'end',extract(epoch from (d::timestamp+interval '21 hours') at time zone 'UTC')*1000))
$$;
insert into public.checkins(guild_id,week,member_id,checked_in,ranges,raid_preferences,availability) values
  ('00000000-0000-0000-0000-000000000a71','2026-12-14','m',true,pg_temp.evening('2026-12-18'),'{}','{}'),
  ('00000000-0000-0000-0000-000000000a71','2026-12-21','m',true,pg_temp.evening('2026-12-21'),
    '{"raid":{"declined":[],"participating":false}}','{"absent":["2026-12-21"]}');
insert into public.availability_templates(guild_id,member_id,template) values (
  '00000000-0000-0000-0000-000000000a71','m',
  '{"fromWeek":"2026-12-14","timezone":"UTC","dayStartHour":18,"slotsPerDay":2,"slots":[0,1]}');
insert into public.plans(guild_id,week,raid_id,start,team) values (
  '00000000-0000-0000-0000-000000000a71','2026-12-21','raid',
  (pg_temp.evening('2026-12-21')->0->>'start')::numeric::bigint,'[]');
insert into public.raid_calendar_events(guild_id,member_id,week,raid_id,start_ms,end_ms,title,description) values (
  '00000000-0000-0000-0000-000000000a71','m','2026-12-21','raid',
  (pg_temp.evening('2026-12-21')->0->>'start')::numeric::bigint,
  (pg_temp.evening('2026-12-21')->0->>'end')::numeric::bigint,'Monday raid','');
insert into public.discord_deliveries(guild_id,week,raid_id,delivery_key,kind,payload,webhook_fingerprint) values (
  '00000000-0000-0000-0000-000000000a71','2026-12-21','raid','2026-12-21/raid','roster','{}','test');
