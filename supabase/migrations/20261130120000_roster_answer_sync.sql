-- Roster answers given on the website reach Discord. Website and Discord already share
-- raid_responses, so the website shows Discord answers; the posted roster, however, was redrawn only
-- by Discord presses. Now every saved answer redraws it, and each answer records where it was given
-- so the card can mark website answers "via website".
-- Rollback: drop the triggers, their functions and the column; the previous raid_roster_live_payload
-- ignores `source`. No data backfill: existing answers have no source and show no tag.

alter table public.raid_responses add column source text check (source in ('web', 'discord'));

-- Players answer on the website signed in (auth.uid() is set); the Discord bot answers for them
-- through the service role, which has no user.
create function public.stamp_raid_response_source() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.source := case when auth.uid() is null then 'discord' else 'web' end;
  return new;
end $$;
create trigger raid_responses_source before insert or update on public.raid_responses
  for each row execute function public.stamp_raid_response_source();

create function public.refresh_roster_after_response() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.refresh_roster_posts(new.guild_id, new.raid_id, new.week);
  return null;
end $$;
create trigger raid_responses_refresh_roster after insert or update on public.raid_responses
  for each row execute function public.refresh_roster_after_response();
revoke execute on function public.stamp_raid_response_source(), public.refresh_roster_after_response()
  from public, anon, authenticated;

-- As in 20261101120000, plus where each answer was given (`via`).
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
    left join public.raid_responses resp on resp.guild_id=d.guild_id and resp.week=d.week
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

create or replace function public.app_schema_version() returns text
language sql stable security invoker set search_path = '' as $$ select '20261130120000'::text $$;
