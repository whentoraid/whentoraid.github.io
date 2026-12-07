begin;

-- Published teams are suggestions. A member's current raid choice determines their character and
-- role, and new signups join the live team. Keep the officer's suggestion for undo/republication.
-- Rollback: a forward migration can restore the previous RPC definitions and drop these triggers.
-- Existing publications are reconciled by the separate data migration. No destructive DDL.

alter table public.raid_signups add column if not exists source text check (source in ('web', 'discord'));
alter table public.raid_signups add column if not exists raid_start_ms bigint;
alter table public.raid_signups add column if not exists raid_end_ms bigint;

create or replace function public.stamp_raid_signup_source() returns trigger
language plpgsql security definer set search_path = '' as $$
declare occurrence record;
begin
  -- Reconciliation can fill the occurrence without changing who gave the answer.
  if tg_op <> 'UPDATE' or (new.status,new.character_id,new.spec,new.role,new.updated_at)
      is distinct from (old.status,old.character_id,old.spec,old.role,old.updated_at) then
    new.source := case when auth.uid() is null then 'discord' else 'web' end;
  end if;
  select * into occurrence from public.raid_occurrence(new.guild_id,new.week,new.raid_id);
  new.raid_start_ms := occurrence.start_ms;
  new.raid_end_ms := occurrence.end_ms;
  return new;
end $$;
drop trigger if exists raid_signups_source on public.raid_signups;
create trigger raid_signups_source before insert or update on public.raid_signups
  for each row execute function public.stamp_raid_signup_source();

-- Moving a member's own live role keeps their answer, its time, and its original source.
create or replace function public.stamp_raid_response_source() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.updated_at = old.updated_at and new.status = old.status
      and new.note = old.note and new.assignment is distinct from old.assignment then
    new.source := old.source;
  else
    new.source := case when auth.uid() is null then 'discord' else 'web' end;
  end if;
  return new;
end $$;

create or replace function public.sync_live_raid_roster(g uuid, w date, r text) returns void
language plpgsql security definer set search_path = '' as $$
declare p public.plans; suggestion jsonb; live_team jsonb; live_publication jsonb;
begin
  -- Serialize with guild saves and all signup writers before taking the plan lock.
  perform 1 from public.guild_revisions where guild_id = g for update;
  select * into p from public.plans where guild_id = g and week = w and raid_id = r for update;
  if p.published is null or p.cancelled
      or (p.published ->> 'start')::numeric <= extract(epoch from now()) * 1000 then return; end if;
  suggestion := coalesce(p.published -> 'suggestedTeam', p.published -> 'team', '[]');
  with candidates as (
    select t.value ->> 'memberId' as member_id, t.value ->> 'characterId' as character_id,
      t.value ->> 'role' as role, position::bigint as position
    from jsonb_array_elements(suggestion) with ordinality t(value, position)
    union all
    select s.member_id, coalesce(s.character_id, previous.value ->> 'characterId'), previous.value ->> 'role',
      jsonb_array_length(suggestion) + row_number() over (order by s.signed_at, s.member_id)
    from public.raid_signups s
    left join lateral (select t.value from jsonb_array_elements(p.published -> 'team') t(value)
      where t.value ->> 'memberId' = s.member_id limit 1) previous on true
    where s.guild_id = g and s.week = w and s.raid_id = r
      and not exists (select 1 from jsonb_array_elements(suggestion) original(value) where original.value ->> 'memberId' = s.member_id)
      and (s.character_id is not null or previous.value is not null)
  )
  select coalesce(jsonb_agg(jsonb_build_object('memberId', entry.member_id,
      'characterId', coalesce(c.id, entry.character_id),
      'spec', coalesce(case when s.character_id = c.id then s.spec end, c.spec),
      'role', coalesce(case when s.character_id = c.id then s.role end, c.role, entry.role))
      order by entry.position), '[]') into live_team
    from candidates entry
    left join public.raid_signups s on s.guild_id = g and s.week = w and s.raid_id = r and s.member_id = entry.member_id
    left join public.characters c on c.guild_id = g and c.member_id = entry.member_id
      and c.id = coalesce(s.character_id, entry.character_id);
  live_publication := p.published || jsonb_build_object('suggestedTeam', suggestion, 'team', live_team);
  if live_publication is distinct from p.published then
    update public.plans set published = live_publication where guild_id = g and week = w and raid_id = r;
    -- Only carry answers that matched before the member's change. An officer's time/assignment
    -- change still invalidates old answers, and removing one player never confirms someone else.
    update public.raid_responses response set assignment = public.raid_assignment(live_publication, response.member_id)
      where response.guild_id = g and response.week = w and response.raid_id = r
        and response.assignment = public.raid_assignment(p.published, response.member_id)
        and public.raid_assignment(live_publication, response.member_id) is not null
        and response.assignment is distinct from public.raid_assignment(live_publication, response.member_id);
    if current_setting('whentoraid.atomic_write', true) is distinct from 'on' then
      update public.guild_revisions set revision = revision + 1 where guild_id = g;
    end if;
  end if;
  perform public.refresh_roster_posts(g, r, w);
end $$;

create or replace function public.sync_roster_after_signup() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    perform public.sync_live_raid_roster(old.guild_id, old.week, old.raid_id);
  else
    perform public.sync_live_raid_roster(new.guild_id, new.week, new.raid_id);
  end if;
  return null;
end $$;
drop trigger if exists raid_signups_live_roster on public.raid_signups;
create trigger raid_signups_live_roster after insert or update or delete on public.raid_signups
  for each row execute function public.sync_roster_after_signup();

create or replace function public.sync_rosters_after_character() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p record;
begin
  for p in select week, raid_id from public.plans where guild_id = new.guild_id
      and published is not null and not cancelled
      and (published ->> 'start')::numeric > extract(epoch from now()) * 1000
      and (exists (select 1 from jsonb_array_elements(published -> 'team') e where e ->> 'memberId' = new.member_id)
        or exists (select 1 from public.raid_signups s where s.guild_id = new.guild_id
          and s.week = plans.week and s.raid_id = plans.raid_id and s.member_id = new.member_id))
  loop
    perform public.sync_live_raid_roster(new.guild_id, p.week, p.raid_id);
  end loop;
  return null;
end $$;
drop trigger if exists characters_live_roster on public.characters;
create trigger characters_live_roster after update of spec, role, name, class on public.characters
  for each row execute function public.sync_rosters_after_character();

create or replace function public.sync_roster_after_publication() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.published is not null and (tg_op = 'INSERT'
      or old.published -> 'publishedAt' is distinct from new.published -> 'publishedAt') then
    perform public.sync_live_raid_roster(new.guild_id, new.week, new.raid_id);
  end if;
  return null;
end $$;

create or replace function public.remember_roster_suggestion() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.published is not null and (tg_op = 'INSERT'
      or old.published -> 'publishedAt' is distinct from new.published -> 'publishedAt') then
    new.published := new.published || jsonb_build_object('suggestedTeam', new.published -> 'team');
  end if;
  return new;
end $$;
drop trigger if exists plans_roster_suggestion on public.plans;
create trigger plans_roster_suggestion before insert or update on public.plans
  for each row execute function public.remember_roster_suggestion();
drop trigger if exists plans_live_roster on public.plans;
create trigger plans_live_roster after insert or update on public.plans
  for each row execute function public.sync_roster_after_publication();

-- One effective answer for both surfaces. Signup/late means confirmed; the newest explicit
-- answer wins. Derive this instead of copying rows, so Undo also restores the previous answer.
create or replace function public.live_raid_responses(g uuid, w date, r text)
returns setof public.raid_responses language sql stable security definer set search_path = '' as $$
  select g, w, r, e ->> 'memberId', p.published ->> 'publishedAt',
    public.raid_assignment(p.published, e ->> 'memberId'),
    case when choice.use_signup then case s.status when 'absent' then 'unavailable'
      when 'tentative' then 'tentative' else 'confirmed' end else response.status end,
    coalesce(response.note, ''),
    case when choice.use_signup then s.updated_at else response.updated_at end,
    case when choice.use_signup then s.source else response.source end
  from public.plans p cross join lateral jsonb_array_elements(p.published -> 'team') e
  left join public.raid_responses response on response.guild_id = g and response.week = w
    and response.raid_id = r and response.member_id = e ->> 'memberId'
  left join public.raid_signups s on s.guild_id = g and s.week = w and s.raid_id = r and s.member_id = e ->> 'memberId'
    and s.raid_start_ms = (p.published ->> 'start')::numeric::bigint
    and s.raid_end_ms = (p.published ->> 'end')::numeric::bigint
  cross join lateral (select s.member_id is not null
    and (response.member_id is null or s.updated_at > response.updated_at) as use_signup) choice
  where p.guild_id = g and p.week = w and p.raid_id = r and p.published is not null and not p.cancelled
    and (response.assignment = public.raid_assignment(p.published, e ->> 'memberId')
      or response.member_id is null
      or (choice.use_signup and extract(epoch from s.updated_at) * 1000 >= (p.published ->> 'publishedAt')::numeric))
    and (choice.use_signup or response.member_id is not null)
$$;

create or replace function public.get_raid_responses(p_guild_id uuid, p_week date, p_raid_id text)
returns setof public.raid_responses language sql stable security definer set search_path = '' as $$
  select r.* from public.live_raid_responses(p_guild_id, p_week, p_raid_id) r
    where public.is_guild_officer(p_guild_id) or r.member_id = public.my_member_id(p_guild_id)
$$;

revoke execute on function public.stamp_raid_signup_source(), public.sync_live_raid_roster(uuid,date,text),
  public.sync_roster_after_signup(), public.sync_rosters_after_character(), public.sync_roster_after_publication(), public.remember_roster_suggestion(),
  public.live_raid_responses(uuid,date,text) from public, anon, authenticated;

create or replace function public.raid_roster_live_payload(p_id uuid,p_lease uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare d public.discord_deliveries; p public.plans; base jsonb; team jsonb; standby jsonb;
begin
  select * into d from public.discord_deliveries where id=p_id and lease_token=p_lease
    and status='sending' and kind='roster';
  if not found then return null; end if;
  if d.payload->>'cancelled'='true' or d.payload->>'withdrawn'='true' then return d.payload; end if;
  select * into p from public.plans where guild_id=d.guild_id and week=d.week and raid_id=d.raid_id;
  if p.published is null or p.cancelled then return d.payload; end if;
  base := public.raid_delivery_payload(d.guild_id,d.week,d.raid_id,p.published,false,false);
  select coalesce(jsonb_agg(e.value || jsonb_build_object('response',resp.status,'via',resp.source)
      order by e.ordinality),'[]') into team
    from jsonb_array_elements(base->'team') with ordinality e(value,ordinality)
    left join jsonb_array_elements(p.published->'team') with ordinality original(entry,position)
      on original.position=e.ordinality
    left join public.live_raid_responses(d.guild_id,d.week,d.raid_id) resp on resp.guild_id=d.guild_id and resp.week=d.week
      and resp.raid_id=d.raid_id and resp.member_id=original.entry->>'memberId'
      and resp.assignment=public.raid_assignment(p.published,original.entry->>'memberId');
  select coalesce(jsonb_agg(jsonb_build_object('name',coalesce(c.name,m.name),'player',m.name,
      'class',c.class,'spec',c.spec,'role',c.role,'discordId',m.discord_id) order by s.updated_at),'[]') into standby
    from public.raid_standby s join public.members m on m.guild_id=s.guild_id and m.id=s.member_id
    left join public.characters c on c.guild_id=s.guild_id and c.id=s.character_id
    where s.guild_id=d.guild_id and s.week=d.week and s.raid_id=d.raid_id
      and (s.until_ms is null or s.until_ms > extract(epoch from now())*1000)
      and not public.in_published_team(p,s.member_id);
  return base || jsonb_build_object('team',team,'standby',standby,
    'briefing',public.raid_briefing_json(d.guild_id,d.week,d.raid_id));
end $$;
revoke execute on function public.raid_roster_live_payload(uuid,uuid) from public,anon,authenticated;
grant execute on function public.raid_roster_live_payload(uuid,uuid) to service_role;


create or replace function public.respond_to_discord_raid(
  p_interaction_id text, p_discord_id text, p_discord_guild_id text, p_channel_id text,
  p_message_id text, p_delivery_id uuid, p_version bigint, p_status text,
  p_character_id text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.discord_deliveries; g public.guilds; hook public.guild_discord; m public.members;
  p public.plans; current_assignment text; chosen public.characters; active_count int;
begin
  if p_interaction_id !~ '^\d{17,20}$' or p_discord_id !~ '^\d{17,20}$'
     or p_discord_guild_id !~ '^\d{17,20}$' or p_channel_id !~ '^\d{17,20}$'
     or p_message_id !~ '^\d{17,20}$' or p_status is null
     or p_status not in ('confirmed','tentative','unavailable')
     or (p_character_id is not null and char_length(p_character_id) not between 1 and 64) then
    raise exception 'Invalid Discord response.' using errcode = '22023';
  end if;
  select * into d from public.discord_deliveries where id = p_delivery_id and kind = 'roster';
  if not found then return jsonb_build_object('outcome','unknown'); end if;
  select * into g from public.guilds where id = d.guild_id;
  select * into hook from public.guild_discord where guild_id = d.guild_id;
  if g.discord_server_id is distinct from p_discord_guild_id or hook.channel_id is distinct from p_channel_id
     or d.webhook_fingerprint <> md5('bot:' || p_channel_id) or not (d.message_ids ? p_message_id) then
    return jsonb_build_object('outcome','unknown');
  end if;
  if d.version <> p_version then return jsonb_build_object('outcome','stale'); end if;
  select * into m from public.members where guild_id = d.guild_id and discord_id = p_discord_id;
  if not found then return jsonb_build_object('outcome','not-member','guildId',d.guild_id); end if;
  perform 1 from public.guild_revisions where guild_id = d.guild_id for update;
  select * into p from public.plans where guild_id = d.guild_id and week = d.week and raid_id = d.raid_id for share;
  if p.published is null or p.cancelled or (p.published ->> 'start')::numeric <= extract(epoch from now()) * 1000 then
    return jsonb_build_object('outcome','closed');
  end if;
  current_assignment := public.raid_assignment(p.published, m.id);
  if current_assignment is null then
    if p_status <> 'confirmed' then return jsonb_build_object('outcome','not-rostered'); end if;
    select count(*) into active_count from public.characters c
      where c.guild_id = d.guild_id and c.member_id = m.id and not c.retired;
    if active_count = 0 then return jsonb_build_object('outcome','no-characters','guildId',d.guild_id); end if;
    if p_character_id is null and active_count > 1 then
      return jsonb_build_object('outcome','choose','characters',(
        select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'class',c.class,'spec',c.spec,'role',c.role)
          order by c.main desc,c.position)
        from (select * from public.characters where guild_id=d.guild_id and member_id=m.id and not retired
          order by main desc,position limit 25) c));
    end if;
    select * into chosen from public.characters c where c.guild_id=d.guild_id and c.member_id=m.id
      and not c.retired and (p_character_id is null or c.id=p_character_id) limit 1;
    if not found then return jsonb_build_object('outcome','bad-character'); end if;
  elsif p_character_id is not null then
    return jsonb_build_object('outcome','bad-character');
  end if;
  delete from public.discord_interactions where received_at < now() - interval '1 day';
  insert into public.discord_interactions(id) values(p_interaction_id) on conflict(id) do nothing;
  if not found then return jsonb_build_object('outcome','duplicate'); end if;
  if current_assignment is null then
    insert into public.raid_signups as s (guild_id,week,raid_id,member_id,status,character_id,spec,role)
      values(d.guild_id,d.week,d.raid_id,m.id,'signed',chosen.id,null,null)
    on conflict(guild_id,week,raid_id,member_id) do update set status='signed',
      character_id=excluded.character_id,
      spec=case when s.character_id=excluded.character_id then s.spec end,
      role=case when s.character_id=excluded.character_id then s.role end,updated_at=clock_timestamp();
    select * into p from public.plans where guild_id=d.guild_id and week=d.week and raid_id=d.raid_id;
    current_assignment := public.raid_assignment(p.published,m.id);
    delete from public.raid_standby where guild_id=d.guild_id and week=d.week and raid_id=d.raid_id and member_id=m.id;
  end if;
  select c.* into chosen from jsonb_array_elements(p.published->'team') e
    join public.characters c on c.guild_id=d.guild_id and c.member_id=m.id and c.id=e->>'characterId'
    where e->>'memberId'=m.id;
  insert into public.raid_signups as s (guild_id,week,raid_id,member_id,status,character_id,spec,role,updated_at)
    values(d.guild_id,d.week,d.raid_id,m.id,
      case p_status when 'unavailable' then 'absent' when 'tentative' then 'tentative' else 'signed' end,
      chosen.id,null,null,clock_timestamp())
    on conflict(guild_id,week,raid_id,member_id) do update set status=excluded.status,updated_at=excluded.updated_at;
  insert into public.raid_responses(guild_id,week,raid_id,member_id,publication,assignment,status,note,updated_at)
    values(d.guild_id,d.week,d.raid_id,m.id,p.published->>'publishedAt',current_assignment,p_status,'',clock_timestamp())
  on conflict(guild_id,week,raid_id,member_id) do update set publication=excluded.publication,
    note=case when raid_responses.assignment=excluded.assignment then raid_responses.note else '' end,
    assignment=excluded.assignment,status=excluded.status,updated_at=excluded.updated_at;
  update public.discord_deliveries set
    status=case when status='sent' then 'pending' else status end,
    payload=case when status='sending' then jsonb_set(payload,'{refreshRequested}','true') else payload end,
    next_attempt_at=now(),updated_at=now()
    where id=d.id and status in ('sent','sending');
  return jsonb_build_object('outcome','saved','status',p_status,'raidName',p.published->>'raidName',
    'guildId',d.guild_id) || public.signup_as(chosen,
      (select s.spec from public.raid_signups s where s.guild_id=d.guild_id and s.week=d.week and s.raid_id=d.raid_id and s.member_id=m.id),
      (select s.role from public.raid_signups s where s.guild_id=d.guild_id and s.week=d.week and s.raid_id=d.raid_id and s.member_id=m.id));
end $$;
revoke execute on function public.respond_to_discord_raid(text,text,text,text,text,uuid,bigint,text,text)
  from public,anon,authenticated;
grant execute on function public.respond_to_discord_raid(text,text,text,text,text,uuid,bigint,text,text)
  to service_role;


create or replace function public.signup_spec_from_discord(
  p_interaction_id text, p_discord_id text, p_discord_guild_id text, p_channel_id text,
  p_message_id text, p_delivery_id uuid, p_spec text, p_role text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  d public.discord_deliveries; g public.guilds; hook public.guild_discord; m public.members; o record;
  existing public.raid_signups; chosen public.characters; new_spec text; new_role text;
begin
  if p_interaction_id !~ '^\d{17,20}$' or p_discord_id !~ '^\d{17,20}$' or p_discord_guild_id !~ '^\d{17,20}$'
     or p_channel_id !~ '^\d{17,20}$' or p_message_id !~ '^\d{17,20}$'
     or p_spec is null or char_length(p_spec) not between 1 and 40
     or p_role is null or p_role not in ('Tank', 'Healer', 'DPS') then
    raise exception 'Invalid Discord sign-up.' using errcode = '22023';
  end if;
  select * into d from public.discord_deliveries where id = p_delivery_id and kind in ('signup', 'roster');
  if not found then return jsonb_build_object('outcome', 'unknown'); end if;
  select * into g from public.guilds where id = d.guild_id;
  select * into hook from public.guild_discord where guild_id = d.guild_id;
  if g.discord_server_id is distinct from p_discord_guild_id or hook.channel_id is distinct from p_channel_id
     or d.webhook_fingerprint <> md5('bot:' || p_channel_id) or not (d.message_ids ? p_message_id) then
    return jsonb_build_object('outcome', 'unknown');
  end if;
  select * into m from public.members where guild_id = d.guild_id and discord_id = p_discord_id;
  if not found then return jsonb_build_object('outcome', 'not-member', 'guildName', g.name); end if;
  perform 1 from public.guild_revisions r where r.guild_id = d.guild_id for update;
  select * into o from public.raid_occurrence(d.guild_id, d.week, d.raid_id);
  if o.start_ms is null or o.cancelled or d.payload ? 'closed' or o.start_ms <= extract(epoch from now()) * 1000 then
    return jsonb_build_object('outcome', 'closed');
  end if;

  select * into existing from public.raid_signups
    where guild_id = d.guild_id and week = d.week and raid_id = d.raid_id and member_id = m.id;
  if not found or existing.status = 'absent' or existing.character_id is null then
    return jsonb_build_object('outcome', 'not-signed');
  end if;
  select * into chosen from public.characters
    where guild_id = d.guild_id and id = existing.character_id and member_id = m.id and not retired;
  if not found then return jsonb_build_object('outcome', 'not-signed'); end if;
  if not exists (select 1 from jsonb_array_elements(public.class_spec_roles(chosen.class)) x
      where x ->> 'spec' = p_spec and x ->> 'role' = p_role) then
    return jsonb_build_object('outcome', 'bad-spec');
  end if;

  delete from public.discord_interactions where received_at < now() - interval '1 day';
  insert into public.discord_interactions (id) values (p_interaction_id) on conflict (id) do nothing;
  if not found then return jsonb_build_object('outcome', 'duplicate'); end if;
  if p_spec <> chosen.spec or p_role <> chosen.role then
    new_spec := p_spec;
    new_role := p_role;
  end if;
  if existing.spec is not distinct from new_spec and existing.role is not distinct from new_role then
    return jsonb_build_object('outcome', 'saved', 'status', existing.status, 'raidName', o.raid_name,
      'afterDeadline', existing.after_deadline) || public.signup_as(chosen, new_spec, new_role);
  end if;

  update public.raid_signups set spec = new_spec, role = new_role, updated_at = clock_timestamp()
    where guild_id = d.guild_id and week = d.week and raid_id = d.raid_id and member_id = m.id;
  -- The planner reads the check-in, which the sign-up already wrote.
  update public.checkins c set raid_preferences = c.raid_preferences || jsonb_build_object(d.raid_id,
      (coalesce(c.raid_preferences -> d.raid_id, jsonb_build_object('participating', true, 'declined', c.declined))
        - 'signedAs')
      || case when new_spec is null then '{}'::jsonb else jsonb_build_object('signedAs',
        jsonb_build_object('characterId', chosen.id, 'spec', new_spec, 'role', new_role)) end)
    where c.guild_id = d.guild_id and c.week = d.week and c.member_id = m.id;
  update public.guild_revisions set revision = revision + 1 where guild_id = d.guild_id;
  perform public.bump_signup_post(d.guild_id, 'signup:' || d.week::text || '/' || d.raid_id);
  return jsonb_build_object('outcome', 'saved', 'status', existing.status, 'raidName', o.raid_name,
    'afterDeadline', existing.after_deadline, 'guildId', d.guild_id) || public.signup_as(chosen, new_spec, new_role);
end $$;


create or replace function public.capture_raid_publication() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p public.plans; prior public.plans; e jsonb; gu public.guilds; k text; cancel boolean;
begin
  if tg_op='DELETE' then p:=old; p.published:=null; p.cancelled:=true; prior:=old;
  else p:=new; if tg_op='UPDATE' then prior:=old; end if; end if;
  if tg_op='UPDATE' and p.published is not distinct from prior.published and p.cancelled=prior.cancelled then return new; end if;
  select * into gu from public.guilds where id=p.guild_id;
  cancel:=p.cancelled or p.published is null;
  update public.raid_calendar_events ce set cancelled=true,sequence=sequence+1,updated_at=now()
  where ce.guild_id=p.guild_id and ce.week=p.week and ce.raid_id=p.raid_id and not ce.cancelled
    and (cancel or not exists(select 1 from jsonb_array_elements(p.published->'team') x where x->>'memberId'=ce.member_id));
  if not cancel then
    for e in select * from jsonb_array_elements(p.published->'team') loop
      insert into public.raid_calendar_events(guild_id,member_id,week,raid_id,start_ms,end_ms,title,description)
      select p.guild_id,e->>'memberId',p.week,p.raid_id,(p.published->>'start')::numeric::bigint,(p.published->>'end')::numeric::bigint,
        gu.name||' · '||(p.published->>'raidName'),coalesce(c.name,m.name)||' · '||(e->>'role')
      from public.members m left join public.characters c on c.guild_id=p.guild_id and c.id=e->>'characterId'
      where m.guild_id=p.guild_id and m.id=e->>'memberId'
      on conflict(guild_id,member_id,week,raid_id) do update set start_ms=excluded.start_ms,end_ms=excluded.end_ms,title=excluded.title,
        description=excluded.description,cancelled=false,sequence=raid_calendar_events.sequence+1,updated_at=now();
    end loop;
  end if;
  -- Member choices edit the current card without expiring other players' buttons.
  if tg_op='UPDATE' and p.cancelled=prior.cancelled
      and p.published is not null and prior.published is not null
      and (p.published-'team'-'suggestedTeam') = (prior.published-'team'-'suggestedTeam') then
    perform public.refresh_roster_posts(p.guild_id,p.raid_id,p.week);
    return new;
  end if;
  k:=p.week::text||'/'||p.raid_id;
  if exists(select 1 from public.guild_discord d where d.guild_id=p.guild_id and (d.posts ? k or exists(
      select 1 from public.discord_deliveries q where q.guild_id=p.guild_id and q.delivery_key=k and q.action<>'delete'
        and q.webhook_fingerprint=md5(public.discord_target(d.webhook_url, d.channel_id))))) then
    perform public.enqueue_roster_delivery(p.guild_id,p.week,p.raid_id,coalesce(p.published,prior.published),p.cancelled,p.published is null);
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end $$;

create or replace function public.refresh_roster_posts(g uuid, r text, w date default null) returns void
language sql security definer set search_path = '' as $$
  update public.discord_deliveries d set
    status = case when d.status = 'sent' then 'pending' else d.status end,
    payload = case when d.status = 'sending' then jsonb_set(d.payload, '{refreshRequested}', 'true') else d.payload end,
    next_attempt_at = now(), updated_at = now()
  where d.guild_id = g and d.raid_id = r and d.kind = 'roster' and d.action = 'post'
    and d.status in ('sent', 'sending') and (w is null or d.week = w)
      and exists (select 1 from public.guild_discord hook where hook.guild_id=g
        and d.webhook_fingerprint=md5(public.discord_target(hook.webhook_url,hook.channel_id)))
    and exists (select 1 from public.plans p where p.guild_id = g and p.week = d.week and p.raid_id = r
      and p.published is not null and not p.cancelled
      and (p.published->>'start')::numeric > extract(epoch from now()) * 1000)
$$;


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
  first_week := date_trunc('week', now() at time zone g.timezone)::date;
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


create or replace function public.record_raid_history() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  g uuid := coalesce(new.guild_id, old.guild_id);
  actor text := public.my_member_id(g);
  actor_label text;
  diff jsonb;
  recent public.raid_history;
  old_pub jsonb := case when tg_op = 'INSERT' then null else old.published end;
  new_pub jsonb := case when tg_op = 'DELETE' then null else new.published end;
  changes jsonb;
begin
  -- A deleted guild takes its history with it.
  if not exists (select 1 from public.guilds where id = g) then return null; end if;
  select name into actor_label from public.members where guild_id = g and id = actor;

  if tg_op = 'DELETE' then
    -- Old weeks are not pruned online, so a deletion is an officer clearing a raid.
    if jsonb_array_length(old.team) > 0 or old.published is not null then
      insert into public.raid_history (guild_id, week, raid_id, actor_member_id, actor_name, kind, visibility,
          affects, details, before)
        values (g, old.week, old.raid_id, actor, actor_label, 'removed', 'officers',
          public.team_members(old.team), '{}',
          jsonb_build_object('start', old.start, 'team', old.team, 'locked', old.locked));
    end if;
    return null;
  end if;

  -- The draft roster or its time.
  if tg_op = 'INSERT' and jsonb_array_length(new.team) > 0
     or tg_op = 'UPDATE' and (old.team is distinct from new.team or old.start is distinct from new.start) then
    -- One officer's edits in a short burst read as one change, measured from before the first.
    select * into recent from public.raid_history
      where guild_id = g and week = new.week and raid_id = new.raid_id and kind = 'draft'
        and actor_member_id is not distinct from actor and reason is null and at > now() - interval '10 minutes'
      order by at desc limit 1;
    if found then
      diff := public.roster_diff(recent.before->'team', new.team);
      if public.roster_members(diff) = '{}' and (recent.before->>'start')::numeric = new.start then
        delete from public.raid_history where id = recent.id;
      else
        update public.raid_history set at = now(), affects = public.roster_members(diff),
            details = jsonb_build_object('roster', diff, 'fromStart', recent.before->'start', 'toStart', new.start)
          where id = recent.id;
      end if;
    else
      diff := public.roster_diff(case when tg_op = 'UPDATE' then old.team end, new.team);
      insert into public.raid_history (guild_id, week, raid_id, actor_member_id, actor_name, kind, visibility,
          affects, details, before)
        values (g, new.week, new.raid_id, actor, actor_label, 'draft', 'officers', public.roster_members(diff),
          jsonb_build_object('roster', diff, 'fromStart', case when tg_op = 'UPDATE' then old.start end,
            'toStart', new.start),
          case when tg_op = 'UPDATE' then jsonb_build_object('start', old.start, 'team', old.team, 'locked', old.locked) end);
    end if;
  end if;

  -- Publishing (or republishing) and withdrawing, which players see.
  if old_pub is distinct from new_pub and (new_pub is not null or old_pub is not null) then
    if new_pub is not null and (old_pub is null or old_pub->'publishedAt' is distinct from new_pub->'publishedAt'
        or public.roster_diff(old_pub->'team',new_pub->'team') <> '{"added":[],"removed":[],"changed":[]}'::jsonb or old_pub->'start' is distinct from new_pub->'start') then
      diff := public.roster_diff(old_pub->'team', new_pub->'team');
      insert into public.raid_history (guild_id, week, raid_id, actor_member_id, actor_name, kind, visibility,
          affects, details, before)
        values (g, new.week, new.raid_id, actor, actor_label, 'published', 'members',
          public.team_members(old_pub->'team', new_pub->'team'),
          jsonb_build_object('roster', diff, 'republished', old_pub is not null,
            'fromStart', old_pub->'start', 'toStart', new_pub->'start'),
          case when old_pub is not null then jsonb_build_object('start', old_pub->'start', 'team', old_pub->'team',
            'locked', '[]'::jsonb) end);
    elsif new_pub is null then
      insert into public.raid_history (guild_id, week, raid_id, actor_member_id, actor_name, kind, visibility,
          affects, details, before)
        values (g, new.week, new.raid_id, actor, actor_label, 'withdrawn', 'members',
          public.team_members(old_pub->'team'), '{}',
          jsonb_build_object('start', old_pub->'start', 'team', old_pub->'team', 'locked', '[]'::jsonb));
    end if;
  end if;

  if tg_op = 'UPDATE' and old.cancelled is distinct from new.cancelled then
    insert into public.raid_history (guild_id, week, raid_id, actor_member_id, actor_name, kind, visibility,
        affects, details)
      values (g, new.week, new.raid_id, actor, actor_label, case when new.cancelled then 'cancelled' else 'uncancelled' end,
        'members', public.team_members(new.team, new.published->'team'), '{}');
  end if;

  if tg_op = 'UPDATE' and old.attendance is distinct from new.attendance then
    select jsonb_object_agg(k, jsonb_build_object('from', old.attendance->k, 'to', new.attendance->k)) into changes
      from (select jsonb_object_keys(old.attendance) k union select jsonb_object_keys(new.attendance)) keys
      where old.attendance->k is distinct from new.attendance->k;
    if changes is not null then
      insert into public.raid_history (guild_id, week, raid_id, actor_member_id, actor_name, kind, visibility,
          affects, details)
        values (g, new.week, new.raid_id, actor, actor_label, 'attendance', 'officers',
          array(select jsonb_object_keys(changes)), jsonb_build_object('attendance', changes));
    end if;
  end if;

  -- Keep half a year.
  delete from public.raid_history where guild_id = g and at < now() - interval '183 days';
  return null;
end $$;
revoke execute on function public.record_raid_history() from public, anon, authenticated;


create or replace function public.save_raid_response(p_guild_id uuid, p_week date, p_raid_id text, p_publication text, p_status text, p_note text default '')
returns void language plpgsql security definer set search_path = '' as $$
declare m text := public.my_member_id(p_guild_id); p public.plans; current_assignment text;
begin
  if m is null then raise exception 'Sign in as a member of this guild.' using errcode = '42501'; end if;
  if p_status is null or p_status not in ('confirmed','tentative','unavailable') or char_length(coalesce(p_note,'')) > 500 then
    raise exception 'Choose a response and keep the note to 500 characters.' using errcode = '22023';
  end if;
  select * into p from public.plans where guild_id = p_guild_id and week = p_week and raid_id = p_raid_id for share;
  if p.published is null or p.cancelled or p.published ->> 'publishedAt' is distinct from p_publication then
    raise exception 'The published roster changed. Refresh it before responding.' using errcode = 'PT409';
  end if;
  current_assignment := public.raid_assignment(p.published, m);
  if current_assignment is null then
    raise exception 'Only rostered players can respond.' using errcode = '42501';
  end if;
  -- Deliberately separate from check-ins: late changes remain possible after their deadline.
  insert into public.raid_responses (guild_id,week,raid_id,member_id,publication,assignment,status,note,updated_at)
    values (p_guild_id,p_week,p_raid_id,m,p_publication,current_assignment,p_status,btrim(coalesce(p_note,'')),clock_timestamp())
  on conflict (guild_id,week,raid_id,member_id) do update set publication=excluded.publication,assignment=excluded.assignment,
    status=excluded.status,note=excluded.note,updated_at=excluded.updated_at;
end $$;


create or replace function public.app_schema_version() returns text
language sql stable security invoker set search_path = '' as $$ select '20261206120000'::text $$;

commit;
