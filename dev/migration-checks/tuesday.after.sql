do $$
declare g uuid := '00000000-0000-0000-0000-000000000a71'; c public.checkins; s jsonb; actual bigint;
begin
  if public.raid_week('2026-12-14') <> '2026-12-08' or public.raid_week('2026-12-15') <> '2026-12-15'
    or public.raid_week('2027-01-01') <> '2026-12-29' then raise exception 'Incorrect reset boundary'; end if;
  if not exists(select 1 from public.plans where guild_id=g and week='2026-12-15'
    and start=(pg_temp.evening('2026-12-21')->0->>'start')::numeric::bigint) then
    raise exception 'Monday plan moved or lost'; end if;
  select * into c from public.checkins where guild_id=g and week='2026-12-15' and member_id='m';
  if c.ranges <> pg_temp.evening('2026-12-18')||pg_temp.evening('2026-12-21')
    or c.availability->'absent' <> '["2026-12-21"]'::jsonb
    or c.raid_preferences#>>'{raid,participating}' <> 'false' then
    raise exception 'Availability or raid choices changed during conversion'; end if;
  if exists(select 1 from public.checkins where guild_id=g and extract(isodow from week)<>2) then
    raise exception 'Monday checkins remain'; end if;
  if not exists(select 1 from public.discord_deliveries where guild_id=g and week='2026-12-15'
    and delivery_key='2026-12-15/raid') then raise exception 'Delivery key did not follow raid'; end if;
  if not exists(select 1 from public.raid_calendar_events where guild_id=g and week='2026-12-15'
    and uid_week='2026-12-21') then raise exception 'Calendar event identity changed'; end if;
  if public.checkin_deadline(g,'2026-12-15') <> '2026-12-16 18:00:00+00'::timestamptz then
    raise exception 'Wednesday deadline changed weekday'; end if;
  select template into s from public.availability_templates where guild_id=g and member_id='m';
  if public.template_ranges(s,'2026-12-15') <> jsonb_build_array(jsonb_build_object(
    'start',extract(epoch from '2026-12-21 18:00:00+00'::timestamptz)*1000,
    'end',extract(epoch from '2026-12-21 19:00:00+00'::timestamptz)*1000)) then
    raise exception 'Usual Monday schedule changed weekday'; end if;
  -- Remove the draft to exercise the converted recurring schedule and its Monday change.
  delete from public.plans where guild_id=g;
  select start_ms into actual from public.raid_occurrence(g,'2026-12-15','raid');
  if actual is distinct from (extract(epoch from '2026-12-21 18:30:00+00'::timestamptz)*1000)::bigint then
    raise exception 'Monday recurring schedule change moved'; end if;
  if not (select cancelled from public.raid_occurrence(g,'2026-12-22','raid')) then
    raise exception 'Cancelled Monday exception moved'; end if;
end $$;
