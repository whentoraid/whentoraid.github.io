-- Tuesday reset weeks. Calendar weekday numbers remain Monday=0 in recurring schedules,
-- Discord controls and deadlines; absolute raid timestamps and calendar UIDs do not change.
-- Atomic conversion: a uniqueness conflict aborts the entire migration rather than losing a raid.
-- Rollback requires restoring a pre-migration database backup and the matching app version.
begin;

create function public.raid_week(d date) returns date
language sql immutable strict set search_path = '' as $$
  select d - ((extract(isodow from d)::int + 5) % 7)
$$;
create function public.weekday_offset(w date, d int) returns int
language sql immutable strict set search_path = '' as $$
  select (d - (extract(isodow from w)::int - 1) + 7) % 7
$$;

-- Take the same guild revision lock as application/Discord writers, then hold the affected
-- tables while their keys change. Suppress side effects: this is not a new publication.
lock table public.guild_revisions, public.guilds, public.availability_templates,
  public.checkins, public.plans, public.raid_responses, public.raid_calendar_events,
  public.discord_deliveries, public.guild_discord, public.raid_signups, public.raid_standby,
  public.raid_offers, public.raid_record_flags, public.raid_week_notes, public.raid_history
  in access exclusive mode;

-- Preserve the identity calendar apps already subscribed to, even though the storage key changes.
alter table public.raid_calendar_events add column uid_week date;
update public.raid_calendar_events set uid_week=week;

-- Resolve every raid's old week before changing series or plans, including signups without drafts.
create temporary table reset_raid_weeks on commit drop as
with keys as (
  select guild_id, week, raid_id from public.plans
  union select guild_id, week, raid_id from public.raid_signups
  union select guild_id, week, raid_id from public.raid_responses
  union select guild_id, week, raid_id from public.raid_calendar_events
  union select guild_id, week, raid_id from public.discord_deliveries where raid_id is not null
  union select guild_id, week, raid_id from public.raid_standby
  union select guild_id, week, raid_id from public.raid_offers
  union select guild_id, week, raid_id from public.raid_record_flags
  union select guild_id, week, raid_id from public.raid_week_notes
  union select guild_id, week, raid_id from public.raid_history
  union select guild_id, left(e.key,10)::date, substring(e.key from 12)
    from public.guild_discord d cross join lateral jsonb_each(d.posts) e
)
select k.*, case when o.start_ms is null then k.week + 1 else public.raid_week(
  (to_timestamp(o.start_ms / 1000.0) at time zone g.timezone
    - make_interval(hours => g.day_start_hour))::date) end as new_week
from keys k join public.guilds g on g.id = k.guild_id
left join lateral public.raid_occurrence(k.guild_id,k.week,k.raid_id) o on true;
create unique index on reset_raid_weeks(guild_id,week,raid_id);

do $$ begin
  if exists (select 1 from public.plans p join reset_raid_weeks m using(guild_id,week,raid_id)
      group by p.guild_id,m.new_week,p.raid_id having count(*) > 1) then
    raise exception 'Two saved raids for one profile fall in the same Tuesday reset week. Resolve the duplicate before migrating.';
  end if;
  -- In-flight Discord sends carry old keys outside this transaction. Retry after their leases end.
  if exists (select 1 from public.discord_deliveries where status = 'sending' and lease_until > now()) then
    raise exception 'A Discord delivery is in progress. Retry the reset migration after its lease ends.';
  end if;
end $$;

-- Materialize effective old check-ins before changing templates. Only weeks with explicit
-- answers need new rows; the other half of each week can come from the member's usual schedule.
create temporary table reset_checkin_parts on commit drop as
with targets as (
  select guild_id, member_id, week + 1 as week from public.checkins
  union select guild_id, member_id, week - 6 from public.checkins
), parts as (
  select t.*, n, case when n = 0 then t.week - 1 else t.week + 6 end as old_week,
    case when n = 0 then t.week else t.week + 6 end as from_date,
    case when n = 0 then t.week + 6 else t.week + 7 end as until_date
  from targets t cross join generate_series(0,1) n
)
select p.*, c.declined, coalesce(c.raid_preferences,'{}'::jsonb) as raid_preferences,
  coalesce(c.checked_in,public.template_answers_week(t.template,p.old_week),false) as checked_in,
  coalesce(c.ranges,public.template_ranges(public.template_for_week(t.template,p.old_week),p.old_week),'[]'::jsonb) as ranges,
  coalesce(c.availability,'{}'::jsonb) as availability,
  int8multirange(int8range(
    (extract(epoch from ((p.from_date::timestamp + make_interval(hours => g.day_start_hour)) at time zone g.timezone))*1000)::bigint,
    (extract(epoch from ((p.until_date::timestamp + make_interval(hours => g.day_start_hour)) at time zone g.timezone))*1000)::bigint
  )) as window
from parts p join public.guilds g on g.id=p.guild_id
left join public.checkins c on c.guild_id=p.guild_id and c.member_id=p.member_id and c.week=p.old_week
left join public.availability_templates t on t.guild_id=p.guild_id and t.member_id=p.member_id;

create temporary table reset_checkins on commit drop as
select a.guild_id,a.week,a.member_id,(a.checked_in or b.checked_in) as checked_in,
  public.multirange_to_ranges((public.ranges_to_multirange(a.ranges)*a.window)
    + (public.ranges_to_multirange(b.ranges)*b.window)) as ranges,
  coalesce(a.declined,'[]'::jsonb) as declined,
  jsonb_build_object(
    'preferred',public.multirange_to_ranges((public.ranges_to_multirange(a.availability->'preferred')*a.window)
      + (public.ranges_to_multirange(b.availability->'preferred')*b.window)),
    'tentative',public.multirange_to_ranges((public.ranges_to_multirange(a.availability->'tentative')*a.window)
      + (public.ranges_to_multirange(b.availability->'tentative')*b.window)),
    'absent',coalesce((select jsonb_agg(distinct d) from jsonb_array_elements(
      coalesce(a.availability->'absent','[]') || coalesce(b.availability->'absent','[]')) d
      where (d #>> '{}')::date between a.week and a.week+6),'[]'::jsonb)) as availability,
  coalesce((select jsonb_object_agg(choices.raid_id,choices.choice) from (
    select e.key as raid_id,e.value as choice from jsonb_each(a.raid_preferences) e
      left join reset_raid_weeks m on m.guild_id=a.guild_id and m.week=a.old_week and m.raid_id=e.key
      where coalesce(m.new_week,a.old_week+1)=a.week
    union all
    select e.key,e.value from jsonb_each(b.raid_preferences) e
      join reset_raid_weeks m on m.guild_id=b.guild_id and m.week=b.old_week and m.raid_id=e.key
      where m.new_week=a.week
    union all
    select m.raid_id,jsonb_build_object('participating',true,'declined',coalesce(p.declined,'[]'::jsonb))
      from reset_checkin_parts p join reset_raid_weeks m on m.guild_id=p.guild_id and m.week=p.old_week
      where p.guild_id=a.guild_id and p.member_id=a.member_id and p.week=a.week
        and m.new_week=a.week and not (p.raid_preferences ? m.raid_id)
  ) choices),'{}'::jsonb) as raid_preferences
from reset_checkin_parts a join reset_checkin_parts b using(guild_id,week,member_id)
where a.n=0 and b.n=1;

-- Rekey all references together. Constraint names are the names PostgreSQL assigned in the
-- original migrations. Other constraints and foreign keys remain enforced throughout.
do $$ declare t text; begin
  foreach t in array array['guilds','availability_templates','checkins','plans','raid_responses',
    'raid_calendar_events','discord_deliveries','guild_discord','raid_signups','raid_standby',
    'raid_offers','raid_record_flags','raid_week_notes','raid_history'] loop
    execute format('alter table public.%I disable trigger user',t);
  end loop;
  foreach t in array array['checkins','plans','raid_signups','raid_standby','raid_offers','raid_record_flags','raid_week_notes'] loop
    execute format('alter table public.%I drop constraint %I',t,t||'_week_check');
  end loop;
end $$;

delete from public.checkins;
insert into public.checkins(guild_id,week,member_id,checked_in,ranges,declined,availability,raid_preferences)
  select guild_id,week,member_id,checked_in,ranges,declined,availability,raid_preferences from reset_checkins;

update public.discord_deliveries d set
  delivery_key=replace(d.delivery_key,d.week::text,coalesce(m.new_week,d.week+1)::text),
  week=coalesce(m.new_week,d.week+1)
from (select q.id,r.new_week from public.discord_deliveries q left join reset_raid_weeks r
  on r.guild_id=q.guild_id and r.week=q.week and r.raid_id=q.raid_id) m where m.id=d.id;
update public.guild_discord d set posts=coalesce((select jsonb_object_agg(
  coalesce(m.new_week,left(e.key,10)::date+1)::text||'/'||substring(e.key from 12),e.value)
  from jsonb_each(d.posts) e left join reset_raid_weeks m
    on m.guild_id=d.guild_id and m.week=left(e.key,10)::date and m.raid_id=substring(e.key from 12)),'{}'::jsonb);

do $$ declare t text; begin
  foreach t in array array['plans','raid_responses','raid_calendar_events','raid_signups','raid_standby',
    'raid_offers','raid_record_flags','raid_week_notes','raid_history'] loop
    execute format('update public.%I p set week=m.new_week from reset_raid_weeks m
      where p.guild_id=m.guild_id and p.week=m.week and p.raid_id=m.raid_id',t);
  end loop;
end $$;

create function pg_temp.reset_template(t jsonb) returns jsonb language plpgsql as $$
declare k text; result jsonb := t;
begin
  foreach k in array array['fromWeek','pausedFrom','pausedUntil','endWeek'] loop
    if result ? k then result := jsonb_set(result,array[k],to_jsonb(((result->>k)::date+1)::text)); end if;
  end loop;
  if result ? 'previous' then result := jsonb_set(result,'{previous}',pg_temp.reset_template(result->'previous')); end if;
  return result;
end $$;

create function pg_temp.reset_series(s jsonb) returns jsonb language plpgsql as $$
declare result jsonb := s; ex jsonb := '{}'; e record; base jsonb; w date; new_w date;
begin
  if s is null then return null; end if;
  if s ? 'changes' then
    result := jsonb_set(result,'{changes}',coalesce((select jsonb_agg(c||jsonb_build_object('fromWeek',public.raid_week((c->>'fromWeek')::date+(c->>'day')::int)::text))
      from jsonb_array_elements(s->'changes') c),'[]'::jsonb));
  end if;
  for e in select * from jsonb_each(coalesce(s->'exceptions','{}')) loop
    w := e.key::date;
    select c into base from jsonb_array_elements(coalesce(s->'changes','[]')) c
      where (c->>'fromWeek')::date <= w order by c->>'fromWeek' desc limit 1;
    new_w := public.raid_week(w+coalesce((e.value->>'day')::int,(base->>'day')::int,(s->>'day')::int));
    if ex ? new_w::text then raise exception 'Two schedule exceptions fall in the same Tuesday reset week.'; end if;
    ex := ex||jsonb_build_object(new_w::text,e.value);
  end loop;
  if s ? 'exceptions' then result := jsonb_set(result,'{exceptions}',ex); end if;
  return result;
end $$;

-- Function definitions below switch validation and date arithmetic before the converted
-- templates/settings are written. Existing weekday values (including Monday=0) are preserved.

create or replace function public.valid_availability_template(t jsonb) returns boolean
language plpgsql stable set search_path = '' as $$
begin
  if jsonb_typeof(t) is distinct from 'object'
    or jsonb_typeof(t -> 'timezone') is distinct from 'string'
    or not exists (select 1 from pg_catalog.pg_timezone_names where name = t ->> 'timezone')
    or jsonb_typeof(t -> 'fromWeek') is distinct from 'string'
    or extract(isodow from (t ->> 'fromWeek')::date) <> 2
    or jsonb_typeof(t -> 'dayStartHour') is distinct from 'number'
    or (t ->> 'dayStartHour')::numeric not between 0 and 23
    or (t ->> 'dayStartHour')::numeric <> trunc((t ->> 'dayStartHour')::numeric)
    or jsonb_typeof(t -> 'slotsPerDay') is distinct from 'number'
    or (t ->> 'slotsPerDay')::numeric not between 1 and 48
    or (t ->> 'slotsPerDay')::numeric <> trunc((t ->> 'slotsPerDay')::numeric)
    or jsonb_typeof(t -> 'slots') is distinct from 'array' then return false; end if;
  -- Pause, end and review details: optional, but well formed when present.
  if (t ? 'pausedFrom' and (jsonb_typeof(t -> 'pausedFrom') is distinct from 'string'
        or extract(isodow from (t ->> 'pausedFrom')::date) <> 2))
    or (t ? 'pausedUntil' and (not t ? 'pausedFrom'
        or jsonb_typeof(t -> 'pausedUntil') is distinct from 'string'
        or extract(isodow from (t ->> 'pausedUntil')::date) <> 2
        or (t ->> 'pausedUntil')::date <= (t ->> 'pausedFrom')::date))
    or (t ? 'endWeek' and (jsonb_typeof(t -> 'endWeek') is distinct from 'string'
        or extract(isodow from (t ->> 'endWeek')::date) <> 2
        or (t ->> 'endWeek')::date < (t ->> 'fromWeek')::date))
    or (t ? 'confirmedAt' and (jsonb_typeof(t -> 'confirmedAt') is distinct from 'string'
        or (t ->> 'confirmedAt')::date is null))
    or (t ? 'reviewWeeks' and (jsonb_typeof(t -> 'reviewWeeks') is distinct from 'number'
        or (t ->> 'reviewWeeks')::numeric not between 1 and 52
        or (t ->> 'reviewWeeks')::numeric <> trunc((t ->> 'reviewWeeks')::numeric))) then return false; end if;
  if t ? 'previous' and (
    jsonb_typeof(t -> 'previous') is distinct from 'object'
    or t -> 'previous' ? 'previous'
    or not public.valid_availability_template(t -> 'previous')
    or (t #>> '{previous,fromWeek}')::date >= (t ->> 'fromWeek')::date
  ) then return false; end if;
  return jsonb_array_length(t -> 'slots') <= 336 and not exists (
    select 1 from jsonb_array_elements(t -> 'slots') s
    where jsonb_typeof(s) is distinct from 'number'
      or (s #>> '{}')::numeric < 0
      or (s #>> '{}')::numeric >= 7 * (t ->> 'slotsPerDay')::numeric
      or (s #>> '{}')::numeric <> trunc((s #>> '{}')::numeric)
  );
exception when others then return false;
end $$;

create or replace function public.checkin_deadline(g uuid, w date) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select ((w + public.weekday_offset(w, (gu.settings #>> '{checkinDeadline,day}')::int))::timestamp
           + make_interval(mins => (gu.settings #>> '{checkinDeadline,minutes}')::int))
         at time zone gu.timezone
  from public.guilds gu
  where gu.id = g and jsonb_typeof(gu.settings -> 'checkinDeadline') = 'object'
$$;

create or replace function public.enqueue_due_raid_reminders() returns void
language plpgsql security definer set search_path = '' as $$
declare s record; p record; w date; k text; deadline timestamptz; raid_id text; o record;
  now_ms bigint := (extract(epoch from now()) * 1000)::bigint;
begin
  delete from public.discord_deliveries where kind <> 'roster' and status in ('sent', 'failed') and updated_at < now() - interval '30 days';
  for s in select rs.*, g.timezone, md5(public.discord_target(d.webhook_url, d.channel_id)) as fingerprint
    from public.raid_reminder_settings rs join public.guilds g on g.id = rs.guild_id
    join public.guild_discord d on d.guild_id = rs.guild_id where rs.checkin_enabled or rs.upcoming_enabled
    for update of rs skip locked loop
    w := public.raid_week((now() at time zone s.timezone)::date);
    deadline := public.checkin_deadline(s.guild_id, w);
    if s.checkin_enabled and s.next_checkin_at <= now() and (deadline is null or deadline > now()) then
      k := 'checkin:' || w::text || ':' || floor(extract(epoch from now()) / (s.interval_hours * 3600))::text;
      insert into public.discord_deliveries (guild_id, delivery_key, week, kind, payload, webhook_fingerprint)
      values (s.guild_id, k, w, 'checkin', '{}', s.fingerprint) on conflict (guild_id, delivery_key) do nothing;
      update public.raid_reminder_settings set next_checkin_at = now() + make_interval(hours => s.interval_hours) where guild_id = s.guild_id;
    end if;
    if s.upcoming_enabled then
      for p in select * from public.plans where guild_id = s.guild_id and published is not null and not cancelled
        and (published ->> 'start')::numeric > now_ms
        and (published ->> 'start')::numeric <= extract(epoch from now() + make_interval(hours => s.lead_hours)) * 1000 loop
        k := 'upcoming:' || p.week::text || '/' || p.raid_id || ':' || (p.published ->> 'start');
        insert into public.discord_deliveries (guild_id, delivery_key, week, raid_id, kind, payload, webhook_fingerprint)
        values (s.guild_id, k, p.week, p.raid_id, 'upcoming', '{}', s.fingerprint) on conflict (guild_id, delivery_key) do nothing;
      end loop;
    end if;
  end loop;

  for s in select rs.guild_id, rs.signup_lead_days, g.timezone, g.settings, md5('bot:' || d.channel_id) as fingerprint
    from public.raid_reminder_settings rs join public.guilds g on g.id = rs.guild_id
    join public.guild_discord d on d.guild_id = rs.guild_id
    where rs.signup_enabled and d.channel_id <> '' loop
    for w in select generate_series(public.raid_week((now() at time zone s.timezone)::date),
        public.raid_week((now() at time zone s.timezone)::date) + make_interval(days => (s.signup_lead_days / 7 + 1) * 7),
        interval '7 days')::date loop
      for raid_id in select x ->> 'id' from jsonb_array_elements(s.settings -> 'raids') x loop
        select * into o from public.raid_occurrence(s.guild_id, w, raid_id);
        if o.start_ms is null or o.cancelled or o.published or o.start_ms <= now_ms
           or o.start_ms > now_ms + s.signup_lead_days::bigint * 86400000 then
          continue;
        end if;
        insert into public.discord_deliveries (guild_id, delivery_key, week, raid_id, kind, payload, webhook_fingerprint)
        values (s.guild_id, 'signup:' || w::text || '/' || raid_id, w, raid_id, 'signup', '{}', s.fingerprint)
        -- After the guild moves the bot to another channel, post there instead.
        on conflict (guild_id, delivery_key) do update set webhook_fingerprint = excluded.webhook_fingerprint,
          message_ids = '[]', payload = '{}', version = discord_deliveries.version + 1, status = 'pending',
          attempts = 0, next_attempt_at = now(), last_error = null, updated_at = now()
        where discord_deliveries.webhook_fingerprint <> excluded.webhook_fingerprint
          and discord_deliveries.status not in ('sending', 'uncertain');
      end loop;
    end loop;
  end loop;

  -- Once a raid starts its sign-up post loses its buttons. `closed` makes this happen only once.
  update public.discord_deliveries q set payload = q.payload || '{"closed": true}', version = q.version + 1,
    status = case when q.status in ('sending', 'uncertain') then q.status else 'pending' end,
    attempts = 0, next_attempt_at = now(), last_error = null, updated_at = now()
  where q.kind = 'signup' and not (q.payload ? 'closed') and q.message_ids <> '[]'
    and exists (select 1 from public.raid_occurrence(q.guild_id, q.week, q.raid_id) x where x.start_ms <= now_ms);
end $$;

create or replace function public.valid_raid_series(s jsonb) returns boolean
language plpgsql stable set search_path = '' as $$
begin
  if coalesce(jsonb_typeof(s) is distinct from 'object' or not public.valid_series_time(s)
     or jsonb_typeof(s -> 'startDate') is distinct from 'string'
     or jsonb_typeof(s -> 'endDate') is distinct from 'string'
     or jsonb_typeof(s -> 'timezone') is distinct from 'string'
     or (s ->> 'startDate') !~ '^\d{4}-\d{2}-\d{2}$' or (s ->> 'endDate') !~ '^\d{4}-\d{2}-\d{2}$'
     or (s ->> 'endDate')::date < (s ->> 'startDate')::date
     or (s ->> 'endDate')::date - (s ->> 'startDate')::date >= 366
     or not exists (select 1 from pg_catalog.pg_timezone_names where name = s ->> 'timezone'), true) then
    return false;
  end if;
  if s ? 'changes' and coalesce(
    jsonb_typeof(s -> 'changes') is distinct from 'array' or jsonb_array_length(s -> 'changes') > 52
    or exists (select 1 from jsonb_array_elements(s -> 'changes') c
      where coalesce(not public.valid_series_time(c)
        or jsonb_typeof(c -> 'fromWeek') is distinct from 'string'
        or extract(isodow from (c ->> 'fromWeek')::date) <> 2, true)), true
  ) then return false; end if;
  if s ? 'exceptions' and coalesce(
    jsonb_typeof(s -> 'exceptions') is distinct from 'object'
    or (select count(*) from jsonb_object_keys(s -> 'exceptions')) > 52
    or exists (select 1 from jsonb_each(s -> 'exceptions') e
      where coalesce(e.key !~ '^\d{4}-\d{2}-\d{2}$' or extract(isodow from e.key::date) <> 2
        or jsonb_typeof(e.value) is distinct from 'object'
        or (e.value ? 'cancelled' and jsonb_typeof(e.value -> 'cancelled') is distinct from 'boolean')
        -- A moved week needs both a day and a time, as in validateRaidSeries.
        or ((e.value ? 'day' or e.value ? 'minutes') and not public.valid_series_time(e.value)), true)), true
  ) then return false; end if;
  return true;
exception when others then return false;
end $$;

create or replace function public.template_ranges(t jsonb, w date) returns jsonb
language sql stable set search_path = '' as $$
  select case when t is null then null else public.multirange_to_ranges(coalesce((
    select range_agg(int8range(s, e)) filter (where e > s)
    from (
      select (extract(epoch from (((w + public.weekday_offset(w, cell / spd))::timestamp
                + make_interval(mins => dsh * 60 + (cell % spd) * 30)) at time zone tz)) * 1000)::bigint s,
             (extract(epoch from (((w + public.weekday_offset(w, cell / spd))::timestamp
                + make_interval(mins => dsh * 60 + (cell % spd + 1) * 30)) at time zone tz)) * 1000)::bigint e
      from jsonb_array_elements_text(coalesce(t -> 'slots', '[]'::jsonb)) c(cell_text)
      cross join lateral (select c.cell_text::int cell, (t ->> 'slotsPerDay')::int spd,
        (t ->> 'dayStartHour')::int dsh, t ->> 'timezone' tz) v
    ) cells
  ), '{}'::int8multirange)) end
$$;

create or replace function public.raid_occurrence(g uuid, w date, r text)
returns table (start_ms bigint, end_ms bigint, cancelled boolean, published boolean, raid_name text, targets jsonb)
language plpgsql stable security definer set search_path = '' as $$
declare
  raid jsonb; p public.plans; s jsonb; base jsonb; ex jsonb; d int; mins int;
  local_start timestamp; utc_start timestamptz; duration_ms bigint;
begin
  select x into raid from public.guilds gu, jsonb_array_elements(gu.settings -> 'raids') x
    where gu.id = g and x ->> 'id' = r;
  if raid is null then return; end if;
  duration_ms := (raid ->> 'durationSlots')::bigint * 30 * 60 * 1000;
  select * into p from public.plans where guild_id = g and week = w and raid_id = r;
  if found then
    if p.published is not null then
      return query select (p.published ->> 'start')::numeric::bigint, (p.published ->> 'end')::numeric::bigint,
        p.cancelled, true, coalesce(p.published ->> 'raidName', raid ->> 'name'), raid -> 'targets';
    else
      return query select p.start, p.start + duration_ms, p.cancelled, false, raid ->> 'name', raid -> 'targets';
    end if;
    return;
  end if;
  s := raid -> 'series';
  if jsonb_typeof(s) is distinct from 'object' then return; end if;
  select c into base from jsonb_array_elements(coalesce(s -> 'changes', '[]'::jsonb)) c
    where (c ->> 'fromWeek')::date <= w order by (c ->> 'fromWeek')::date desc limit 1;
  base := coalesce(base, s);
  ex := coalesce(s -> 'exceptions' -> (w::text), '{}'::jsonb);
  d := coalesce((ex ->> 'day')::int, (base ->> 'day')::int);
  d := public.weekday_offset(w, d);
  mins := coalesce((ex ->> 'minutes')::int, (base ->> 'minutes')::int);
  if w + d < (s ->> 'startDate')::date or w + d > (s ->> 'endDate')::date then return; end if;
  local_start := (w + d)::timestamp + make_interval(mins => mins);
  utc_start := local_start at time zone (s ->> 'timezone');
  if (utc_start at time zone (s ->> 'timezone')) <> local_start then return; end if;
  return query select (extract(epoch from utc_start) * 1000)::bigint,
    (extract(epoch from utc_start) * 1000)::bigint + duration_ms,
    coalesce((ex ->> 'cancelled')::boolean, false), false, raid ->> 'name', raid -> 'targets';
end $$;

create or replace function public.queue_signup_post(p_guild_id uuid, p_week date, p_raid_id text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare hook public.guild_discord; o record; fingerprint text; k text := 'signup:' || p_week::text || '/' || p_raid_id; result uuid;
begin
  perform public.require_guild_officer(p_guild_id);
  if p_week is null or extract(isodow from p_week) <> 2 then
    raise exception 'Choose a week starting on Monday.' using errcode = '22023';
  end if;
  select * into hook from public.guild_discord where guild_id = p_guild_id;
  if not found or hook.channel_id = '' then
    raise exception 'Sign-up posts need the WhenToRaid bot. Choose its channel in Guild settings.' using errcode = '22023';
  end if;
  select * into o from public.raid_occurrence(p_guild_id, p_week, p_raid_id);
  if o.start_ms is null then raise exception 'Set a time for this raid first.' using errcode = '22023'; end if;
  if o.cancelled then raise exception 'This raid is cancelled.' using errcode = '22023'; end if;
  if o.start_ms <= extract(epoch from now()) * 1000 then
    raise exception 'This raid has already started.' using errcode = '22023';
  end if;
  -- Finished sign-up posts are cleaned up after 30 days, so a post must not outlive its raid by that.
  if o.start_ms > extract(epoch from now() + interval '28 days') * 1000 then
    raise exception 'Sign-up posts can be made up to four weeks ahead.' using errcode = '22023';
  end if;
  fingerprint := md5('bot:' || hook.channel_id);
  insert into public.discord_deliveries (guild_id, delivery_key, week, raid_id, kind, payload, webhook_fingerprint)
  values (p_guild_id, k, p_week, p_raid_id, 'signup', '{}', fingerprint)
  on conflict (guild_id, delivery_key) do update set payload = '{}', version = discord_deliveries.version + 1,
    status = case when discord_deliveries.status in ('sending', 'uncertain') then discord_deliveries.status else 'pending' end,
    -- A post in a channel the guild no longer uses cannot be edited: start a new one.
    message_ids = case when discord_deliveries.webhook_fingerprint = excluded.webhook_fingerprint
      then discord_deliveries.message_ids else '[]' end,
    webhook_fingerprint = excluded.webhook_fingerprint, attempts = 0, next_attempt_at = now(), last_error = null, updated_at = now()
  returning id into result;
  return result;
end $$;

create or replace function public.discord_raid_overview(p_discord_id text, p_discord_guild_id text, p_channel_id text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  candidates uuid[]; g public.guilds; m public.members; hook public.guild_discord;
  first_week date; horizon bigint; current_ms bigint; event record; mine jsonb; signups jsonb;
  roster_entry jsonb; roster_character text; response_status text; confirmed int; tentative int; unavailable int;
  roster_counts jsonb; roster jsonb; result jsonb := '[]';
begin
  if coalesce(p_discord_id, '') !~ '^\d{17,20}$'
     or coalesce(p_discord_guild_id, '') !~ '^\d{17,20}$'
     or coalesce(p_channel_id, '') !~ '^\d{17,20}$' then
    raise exception 'Invalid Discord identity.' using errcode = '22023';
  end if;
  with memberships as (
    select gu.id, coalesce(d.channel_id = p_channel_id, false) as in_channel
    from public.guilds gu
    join public.guild_discord_servers ds on ds.guild_id = gu.id and ds.server_id = p_discord_guild_id
    join public.members me on me.guild_id = gu.id and me.discord_id = p_discord_id
    left join public.guild_discord d on d.guild_id = gu.id
    where gu.discord_server_id = ds.server_id
  )
  select array_agg(id order by id) into candidates from memberships
  where in_channel or not exists (select 1 from memberships where in_channel);
  if coalesce(cardinality(candidates), 0) = 0 then return '{"outcome":"not-member"}'; end if;
  if cardinality(candidates) <> 1 then return '{"outcome":"ambiguous"}'; end if;
  select * into g from public.guilds where id = candidates[1];
  select * into m from public.members where guild_id = g.id and discord_id = p_discord_id;
  select * into hook from public.guild_discord where guild_id = g.id;
  first_week := public.raid_week((now() at time zone g.timezone)::date);
  current_ms := (extract(epoch from now()) * 1000)::bigint;
  horizon := (extract(epoch from now() + interval '28 days') * 1000)::bigint;

  for event in
    with weeks as (
      select first_week + offset_days as week from generate_series(-7, 28, 7) offset_days
      union
      select p.week from public.plans p where p.guild_id = g.id
        and coalesce((p.published ->> 'start')::numeric::bigint, p.start) between current_ms and horizon
    )
    select w.week, r ->> 'id' as raid_id, o.*, p.published as publication,
      s.message_ids ->> -1 as signup_message, d.message_ids ->> -1 as roster_message
    from weeks w cross join jsonb_array_elements(g.settings -> 'raids') r
    cross join lateral public.raid_occurrence(g.id, w.week, r ->> 'id') o
    left join public.plans p on p.guild_id = g.id and p.week = w.week and p.raid_id = r ->> 'id'
    left join public.discord_deliveries s on s.guild_id = g.id and s.week = w.week
      and s.raid_id = r ->> 'id' and s.kind = 'signup' and s.action = 'post'
      and s.webhook_fingerprint = md5('bot:' || hook.channel_id) and not (s.payload ? 'closed')
    left join public.discord_deliveries d on d.guild_id = g.id and d.week = w.week
      and d.raid_id = r ->> 'id' and d.kind = 'roster' and d.action = 'post'
      and d.webhook_fingerprint = md5('bot:' || hook.channel_id)
      -- A queued edit may leave buttons on an older post; do not offer that confirmation link.
      and d.status = 'sent' and o.published
      and not coalesce((d.payload ->> 'cancelled')::boolean, false)
      and not coalesce((d.payload ->> 'withdrawn')::boolean, false)
    where not o.cancelled and o.start_ms > current_ms and o.start_ms <= horizon
      -- Players see announced signups and published rosters, never unannounced officer drafts.
      and (m.is_officer or o.published or s.message_ids ->> 0 is not null)
    order by o.start_ms, r ->> 'id', w.week limit 50
  loop
    with ordered as (
      select s.*, c.name, member.name as player_name, c.class, c.spec as saved_spec, coalesce(s.role, c.role) as chosen_role,
        case when s.status in ('signed','late') then
          count(*) filter (where s.status in ('signed','late')) over
            (partition by coalesce(s.role, c.role) order by s.signed_at, s.member_id)
        end as place
      from public.raid_signups s
      join public.members member on member.guild_id = s.guild_id and member.id = s.member_id
      left join public.characters c on c.guild_id = s.guild_id and c.id = s.character_id
      where s.guild_id = g.id and s.week = event.week and s.raid_id = event.raid_id
    )
    select coalesce(jsonb_agg(jsonb_build_object('memberId', member_id, 'name', coalesce(name, player_name),
      'player', player_name, 'class', class, 'spec', coalesce(spec, saved_spec), 'role', chosen_role,
      'status', status) order by signed_at, member_id), '[]'),
      coalesce((jsonb_agg(jsonb_build_object('status', status, 'character', name, 'spec', coalesce(spec, saved_spec),
        'role', chosen_role, 'place', place, 'afterDeadline', after_deadline,
        'bench', coalesce(place > (event.targets ->> (array_position(array['Tank','Healer','DPS'], chosen_role) - 1))::int
          and (event.targets ->> (array_position(array['Tank','Healer','DPS'], chosen_role) - 1))::int > 0, false)))
        filter (where member_id = m.id)) -> 0, '{}')
    into signups, mine from ordered;

    select entry into roster_entry from jsonb_array_elements(coalesce(event.publication -> 'team', '[]')) entry
      where entry ->> 'memberId' = m.id limit 1;
    select c.name into roster_character from public.characters c
      where c.guild_id = g.id and c.id = roster_entry ->> 'characterId';
    select r.status into response_status from public.live_raid_responses(g.id,event.week,event.raid_id) r
      where r.guild_id = g.id and r.week = event.week and r.raid_id = event.raid_id and r.member_id = m.id
        and r.assignment = public.raid_assignment(event.publication, m.id);
    mine := mine || jsonb_build_object('rostered', roster_entry is not null,
      'rosterCharacter', roster_character, 'rosterRole', roster_entry ->> 'role', 'response', response_status);

    select count(*) filter (where r.status = 'confirmed'), count(*) filter (where r.status = 'tentative'),
      count(*) filter (where r.status = 'unavailable')
      into confirmed, tentative, unavailable from public.live_raid_responses(g.id,event.week,event.raid_id) r
      where r.guild_id = g.id and r.week = event.week and r.raid_id = event.raid_id
        and r.assignment = public.raid_assignment(event.publication, r.member_id);
    select jsonb_build_array(count(*) filter (where e ->> 'role' = 'Tank'),
      count(*) filter (where e ->> 'role' = 'Healer'), count(*) filter (where e ->> 'role' = 'DPS'))
      into roster_counts from jsonb_array_elements(coalesce(event.publication -> 'team', '[]')) e;
    select coalesce(jsonb_agg(jsonb_build_object('memberId', e ->> 'memberId',
      'name', coalesce(c.name, member.name, 'Removed player'), 'player', member.name, 'class', c.class,
      'spec', case when s.character_id = e ->> 'characterId' and s.role = e ->> 'role'
        then coalesce(s.spec, c.spec) else c.spec end,
      'role', e ->> 'role', 'status', s.status)
      order by array_position(array['Tank','Healer','DPS'], e ->> 'role'), team.position), '[]') into roster
    from jsonb_array_elements(coalesce(event.publication -> 'team', '[]')) with ordinality team(e, position)
    left join public.members member on member.guild_id = g.id and member.id = e ->> 'memberId'
    left join public.characters c on c.guild_id = g.id and c.id = e ->> 'characterId'
    left join public.raid_signups s on s.guild_id = g.id and s.week = event.week and s.raid_id = event.raid_id
      and s.member_id = e ->> 'memberId';
    result := result || jsonb_build_array(jsonb_build_object(
      'raidId', event.raid_id, 'raidName', event.raid_name, 'week', event.week,
      'start', event.start_ms, 'end', event.end_ms, 'targets', event.targets,
      'published', event.published, 'signups', signups, 'roster', roster, 'mine', mine,
      'signupMessageId', event.signup_message, 'rosterMessageId', event.roster_message)
      || case when m.is_officer then jsonb_build_object(
        'rosterCounts', roster_counts, 'rosterTargets', coalesce(event.publication -> 'targets', event.targets),
        'confirmed', confirmed, 'tentative', tentative, 'unavailable', unavailable,
        'unconfirmed', jsonb_array_length(coalesce(event.publication -> 'team', '[]')) - confirmed - tentative - unavailable)
        else '{}'::jsonb end);
  end loop;
  return jsonb_build_object('outcome', 'ok', 'guildId', g.id, 'guildName', g.name,
    'serverId', p_discord_guild_id, 'channelId', hook.channel_id, 'officer', m.is_officer, 'raids', result);
end $$;

create or replace function public.signup_from_app(
  p_guild_id uuid, p_week date, p_raid_id text, p_status text, p_character_id text default null,
  p_member_id text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_member text; o record; existing public.raid_signups; chosen public.characters;
  deadline timestamptz; late_entry boolean; next_status text; same_character boolean;
begin
  if p_week is null or extract(isodow from p_week) <> 2 or p_raid_id is null or p_raid_id !~ '^[a-z0-9-]{1,64}$'
     or p_status is null or p_status not in ('signed', 'tentative', 'absent', 'none')
     or (p_character_id is not null and char_length(p_character_id) not between 1 and 64) then
    raise exception 'Invalid sign-up.' using errcode = '22023';
  end if;
  v_member := public.my_member_id(p_guild_id);
  if v_member is null and not public.is_guild_officer(p_guild_id) then
    raise exception 'You are not a guild member.' using errcode = '42501';
  end if;
  if p_member_id is not null and p_member_id is distinct from v_member then
    if not public.is_guild_officer(p_guild_id) then
      raise exception 'Only officers can answer for another player.' using errcode = '42501';
    end if;
    if not exists (select 1 from public.members m where m.guild_id = p_guild_id and m.id = p_member_id) then
      raise exception 'Player not found.' using errcode = '22023';
    end if;
    v_member := p_member_id;
  end if;
  if v_member is null then raise exception 'Choose a player to answer for.' using errcode = '22023'; end if;
  deadline := public.checkin_deadline(p_guild_id, p_week);
  late_entry := deadline is not null and deadline <= now();
  if late_entry and public.is_player_not_officer(p_guild_id) then
    raise exception '%', public.closed_week_message(p_week) using errcode = 'check_violation';
  end if;
  select * into o from public.raid_occurrence(p_guild_id, p_week, p_raid_id);
  if o.start_ms is null or o.cancelled or o.start_ms <= extract(epoch from now()) * 1000 then
    raise exception 'Sign-ups for this raid have closed.' using errcode = 'check_violation';
  end if;

  select * into existing from public.raid_signups s
    where s.guild_id = p_guild_id and s.week = p_week and s.raid_id = p_raid_id and s.member_id = v_member;
  if p_status = 'none' then
    delete from public.raid_signups s
      where s.guild_id = p_guild_id and s.week = p_week and s.raid_id = p_raid_id and s.member_id = v_member;
    if found then perform public.bump_signup_post(p_guild_id, 'signup:' || p_week::text || '/' || p_raid_id); end if;
    return jsonb_build_object('status', 'none');
  end if;

  -- The character: the one chosen in the app, else the one already signed with, else the main.
  if p_status <> 'absent' then
    select * into chosen from public.characters c
      where c.guild_id = p_guild_id and c.member_id = v_member and not c.retired
        and (p_character_id is null or c.id = p_character_id)
      order by (c.id = existing.character_id) desc nulls last, c.main desc, c.position limit 1;
    if p_character_id is not null and chosen.id is null then
      raise exception 'Choose one of your characters.' using errcode = '22023';
    end if;
  end if;
  -- Arriving late was said on Discord; "I'm in" from the app keeps it.
  next_status := case when p_status = 'signed' and existing.status = 'late' then 'late' else p_status end;
  if existing.status = next_status and existing.character_id is not distinct from chosen.id then
    return jsonb_build_object('status', next_status);
  end if;
  same_character := chosen.id is not null and existing.character_id is not distinct from chosen.id;
  insert into public.raid_signups as s (guild_id, week, raid_id, member_id, status, character_id, after_deadline, signed_at, updated_at)
  values (p_guild_id, p_week, p_raid_id, v_member, next_status, chosen.id, late_entry, clock_timestamp(), now())
  on conflict (guild_id, week, raid_id, member_id) do update set status = excluded.status,
    character_id = excluded.character_id, after_deadline = s.after_deadline or excluded.after_deadline,
    -- As on Discord: changing character or moving between Sign up and Tentative keeps the player's place.
    signed_at = case when s.status = 'absent' or excluded.status = 'absent' then clock_timestamp() else s.signed_at end,
    spec = case when same_character then s.spec end, role = case when same_character then s.role end,
    updated_at = now();
  perform public.bump_signup_post(p_guild_id, 'signup:' || p_week::text || '/' || p_raid_id);
  return jsonb_build_object('status', next_status);
end $$;

create or replace function public.get_raid_briefings(p_guild_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_guild_member(p_guild_id) then
    raise exception 'You are not a guild member.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'raids', coalesce((select jsonb_object_agg(b.raid_id, jsonb_strip_nulls(jsonb_build_object(
        'assemblyMinutes', b.assembly_minutes, 'location', b.location, 'voiceUrl', b.voice_url,
        'contact', b.contact, 'notes', b.notes)))
      from public.raid_briefings b where b.guild_id = p_guild_id), '{}'::jsonb),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('week', n.week, 'raidId', n.raid_id, 'note', n.note)
        order by n.week, n.raid_id)
      from public.raid_week_notes n where n.guild_id = p_guild_id
        and n.week >= public.raid_week((now() at time zone 'UTC')::date) - 7), '[]'::jsonb));
end $$;

create or replace function public.set_raid_week_note(p_guild_id uuid, p_week date, p_raid_id text, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare officer text := public.my_member_id(p_guild_id); body text := btrim(coalesce(p_note, ''));
begin
  if not public.is_guild_officer(p_guild_id) then
    raise exception 'Only officers can change the raid briefing.' using errcode = '42501';
  end if;
  if p_week is null or extract(isodow from p_week) <> 2 or coalesce(p_raid_id, '') !~ '^[a-z0-9-]{1,64}$' then
    raise exception 'Choose a raid week.' using errcode = '22023';
  end if;
  if char_length(body) > 300 then
    raise exception 'Keep this week''s note to 300 characters.' using errcode = '22023';
  end if;
  if body = '' then
    delete from public.raid_week_notes where guild_id = p_guild_id and week = p_week and raid_id = p_raid_id;
  else
    insert into public.raid_week_notes (guild_id, week, raid_id, note, updated_by, updated_at)
      values (p_guild_id, p_week, p_raid_id, body, officer, now())
    on conflict (guild_id, week, raid_id) do update set note = excluded.note,
      updated_by = excluded.updated_by, updated_at = excluded.updated_at;
  end if;
  perform public.refresh_roster_posts(p_guild_id, p_raid_id, p_week);
end $$;

create or replace function public.discord_schedule_week(g uuid) returns date
language sql stable security definer set search_path = '' as $$
  select public.raid_week((now() at time zone gu.timezone)::date) from public.guilds gu where gu.id = g
$$;

create or replace function public.answer_raid(p_guild_id uuid, p_week date, p_raid_id text, p_status text,
  p_character_id text, p_spec text, p_role text, p_request_id uuid, p_member_id text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  m text; g public.guilds; o record; chosen public.characters; existing public.raid_signups;
  c public.checkins; old_checkin jsonb; old_signup jsonb; new_signup jsonb;
  request public.raid_answer_requests; args jsonb; result jsonb;
  template jsonb; ranges int8multirange; tentative int8multirange; preferred int8multirange;
  win int8multirange; preference jsonb; declined jsonb; planning_day text;
  selected_spec text; selected_role text; deadline timestamptz; late_entry boolean;
begin
  m := coalesce(p_member_id, public.my_member_id(p_guild_id));
  if auth.uid() is null or m is null or not public.is_guild_member(p_guild_id)
      or (m is distinct from public.my_member_id(p_guild_id) and not public.is_guild_officer(p_guild_id)) then
    raise exception 'You are not a guild member.' using errcode = '42501';
  end if;
  if p_request_id is null or p_week is null or extract(isodow from p_week) <> 2
     or p_raid_id is null or p_raid_id !~ '^[a-z0-9-]{1,64}$'
     or p_status is null or p_status not in ('signed', 'late', 'tentative', 'absent') then
    raise exception 'Choose a valid raid answer.' using errcode = '22023';
  end if;
  args := jsonb_build_object('guild', p_guild_id, 'member', m, 'week', p_week, 'raid', p_raid_id,
    'status', p_status, 'character', p_character_id, 'spec', p_spec, 'role', p_role);
  -- Same lock order as guild saves and Discord answers.
  perform 1 from public.guild_revisions where guild_id = p_guild_id for update;
  if not public.is_guild_member(p_guild_id)
      or (m is distinct from public.my_member_id(p_guild_id) and not public.is_guild_officer(p_guild_id)) then
    raise exception 'Your guild access changed. Reload and try again.' using errcode = '42501';
  end if;
  select * into request from public.raid_answer_requests where id = p_request_id;
  if found then
    if request.user_id <> auth.uid() or request.input <> args then
      raise exception 'This request belongs to another answer.' using errcode = '22023';
    end if;
    if request.undone then raise exception 'This answer was undone. Choose an answer again.' using errcode = '23514'; end if;
    return request.result;
  end if;
  if (select count(*) from public.raid_answer_requests
      where user_id = auth.uid() and created_at > now() - interval '1 hour') >= 120 then
    raise exception 'Too many changes. Please try again later.' using errcode = '23514';
  end if;
  select * into g from public.guilds where id = p_guild_id;
  select * into o from public.member_raid_occurrence(p_guild_id, p_week, p_raid_id);
  if o.start_ms is null or o.cancelled or o.start_ms <= extract(epoch from now()) * 1000 then
    raise exception 'Sign-ups for this raid have closed.' using errcode = '23514';
  end if;
  select * into existing from public.raid_signups
    where guild_id = p_guild_id and week = p_week and raid_id = p_raid_id and member_id = m;
  if found then old_signup := to_jsonb(existing); end if;
  if p_status <> 'absent' then
    select * into chosen from public.characters where guild_id = p_guild_id and member_id = m
      and not retired and (p_character_id is null or id = p_character_id)
      order by (id = existing.character_id) desc nulls last, main desc, position limit 1;
    if chosen.id is null then raise exception 'Add or choose one of your characters first.' using errcode = '22023'; end if;
    selected_spec := coalesce(p_spec, case when chosen.id = existing.character_id then existing.spec end, chosen.spec);
    selected_role := coalesce(p_role, case when chosen.id = existing.character_id then existing.role end, chosen.role);
    if not exists (select 1 from jsonb_array_elements(public.class_spec_roles(chosen.class)) option
        where option ->> 'spec' = selected_spec and option ->> 'role' = selected_role) then
      raise exception 'Choose a valid spec and role for this character.' using errcode = '22023';
    end if;
  end if;
  select * into c from public.checkins where guild_id = p_guild_id and week = p_week and member_id = m;
  if found then old_checkin := to_jsonb(c);
  else
    select t.template into template from public.availability_templates t where t.guild_id = p_guild_id and t.member_id = m;
    c.guild_id := p_guild_id; c.week := p_week; c.member_id := m;
    c.ranges := coalesce(public.template_ranges(public.template_for_week(template, p_week), p_week), '[]');
    c.declined := '[]'; c.raid_preferences := '{}'; c.availability := '{}';
  end if;
  c.checked_in := true;
  win := int8multirange(int8range(o.start_ms, o.end_ms));
  ranges := public.ranges_to_multirange(c.ranges);
  tentative := public.ranges_to_multirange(c.availability -> 'tentative');
  preferred := public.ranges_to_multirange(c.availability -> 'preferred');
  if p_status in ('signed', 'late') then
    ranges := ranges + win; tentative := tentative - win;
  elsif p_status = 'tentative' then
    ranges := ranges - win; preferred := preferred - win; tentative := tentative + win;
  end if;
  c.ranges := public.multirange_to_ranges(ranges);
  if c.availability ? 'tentative' or not isempty(tentative) then
    c.availability := c.availability || jsonb_build_object('tentative', public.multirange_to_ranges(tentative));
  end if;
  if c.availability ? 'preferred' then
    c.availability := c.availability || jsonb_build_object('preferred', public.multirange_to_ranges(preferred));
  end if;
  if p_status <> 'absent' and c.availability ? 'absent' then
    planning_day := ((to_timestamp(o.start_ms / 1000.0) at time zone g.timezone)
      - make_interval(hours => g.day_start_hour))::date::text;
    c.availability := jsonb_set(c.availability, '{absent}', coalesce((select jsonb_agg(x)
      from jsonb_array_elements(c.availability -> 'absent') x where x #>> '{}' <> planning_day), '[]'));
  end if;
  declined := coalesce(c.raid_preferences -> p_raid_id -> 'declined', c.declined, '[]');
  if chosen.id is not null then
    select coalesce(jsonb_agg(x.id order by x.position), '[]') into declined from public.characters x
      where x.guild_id = p_guild_id and x.member_id = m and not x.retired and x.id <> chosen.id;
  end if;
  preference := jsonb_build_object('participating', p_status <> 'absent', 'declined', declined);
  if chosen.id is not null then
    preference := preference || jsonb_build_object('signedAs', jsonb_build_object(
      'characterId', chosen.id, 'spec', selected_spec, 'role', selected_role));
  end if;
  c.raid_preferences := c.raid_preferences || jsonb_build_object(p_raid_id, preference);
  perform public.write_raid_answer_checkin(p_guild_id, p_week, m, to_jsonb(c));
  deadline := public.checkin_deadline(p_guild_id, p_week);
  late_entry := coalesce(existing.after_deadline, false) or (deadline is not null and deadline <= now());
  insert into public.raid_signups as s (guild_id, week, raid_id, member_id, status, character_id, spec, role, after_deadline, signed_at)
  values (p_guild_id, p_week, p_raid_id, m, p_status, chosen.id, selected_spec, selected_role, late_entry, clock_timestamp())
  on conflict (guild_id, week, raid_id, member_id) do update set status = excluded.status,
    character_id = excluded.character_id, spec = excluded.spec, role = excluded.role,
    after_deadline = excluded.after_deadline,
    signed_at = case when s.status = 'absent' or excluded.status = 'absent' then clock_timestamp() else s.signed_at end,
    updated_at = clock_timestamp();
  select to_jsonb(s) into new_signup from public.raid_signups s
    where guild_id = p_guild_id and week = p_week and raid_id = p_raid_id and member_id = m;
  update public.guild_revisions set revision = revision + 1 where guild_id = p_guild_id;
  perform public.bump_signup_post(p_guild_id, 'signup:' || p_week::text || '/' || p_raid_id);
  result := jsonb_build_object('signup', new_signup, 'undoId', p_request_id,
    'occurrence', jsonb_build_object('start', o.start_ms, 'end', o.end_ms));
  insert into public.raid_answer_requests (id, guild_id, member_id, user_id, input, before_checkin,
    after_checkin, before_signup, after_signup, result)
  values (p_request_id, p_guild_id, m, auth.uid(), args, old_checkin, to_jsonb(c), old_signup, new_signup, result);
  delete from public.raid_answer_requests where created_at < now() - interval '1 day';
  return result;
end $$;

create or replace function public.first_open_week(g uuid) returns date
language sql stable security definer set search_path = '' as $$
  select public.raid_week((now() at time zone gu.timezone)::date) - 7 from public.guilds gu where gu.id = g
$$;

create or replace function public.read_raid_calendar(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare t public.raid_calendar_tokens; result jsonb;
begin
  if p_token !~ '^[a-f0-9]{64}$' then return null; end if;
  select tok.* into t from public.raid_calendar_tokens tok
  join public.members m on m.guild_id=tok.guild_id and m.id=tok.member_id
  where tok.token_hash=encode(extensions.digest(p_token,'sha256'),'hex') and exists (
    select 1 from auth.identities i where i.user_id=tok.user_id and i.provider='discord' and i.provider_id=m.discord_id
  );
  if not found then return null; end if;
  select coalesce(jsonb_agg((to_jsonb(e)||jsonb_build_object('week',coalesce(e.uid_week,e.week))) order by e.start_ms),'[]') into result from public.raid_calendar_events e
  where e.guild_id=t.guild_id and e.member_id=t.member_id
    -- Recent and upcoming raids only, so a feed does not grow forever.
    and e.end_ms > extract(epoch from now() - interval '60 days') * 1000;
  return result;
end $$;

update public.availability_templates set template=pg_temp.reset_template(template);
update public.guilds set settings=jsonb_set(settings,'{raids}',(
  select jsonb_agg(case when r ? 'series' then jsonb_set(r,'{series}',pg_temp.reset_series(r->'series')) else r end)
  from jsonb_array_elements(settings->'raids') r
));

do $$ declare t text; begin
  foreach t in array array['checkins','plans','raid_signups','raid_standby','raid_offers','raid_record_flags','raid_week_notes'] loop
    execute format('alter table public.%I add constraint %I check (extract(isodow from week)=2)',t,t||'_week_check');
  end loop;
  foreach t in array array['guilds','availability_templates','checkins','plans','raid_responses',
    'raid_calendar_events','discord_deliveries','guild_discord','raid_signups','raid_standby',
    'raid_offers','raid_record_flags','raid_week_notes','raid_history'] loop
    execute format('alter table public.%I enable trigger user',t);
  end loop;
end $$;

-- Stale clients must reload before their next write; no new Discord messages are queued here.
update public.guild_revisions set revision=revision+1;
revoke execute on function public.raid_week(date),public.weekday_offset(date,int) from public,anon,authenticated;
create or replace function public.app_schema_version() returns text
language sql stable security invoker set search_path = '' as $$ select '20261215120000'::text $$;
commit;
