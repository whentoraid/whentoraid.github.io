begin;

-- Old off-roster Discord Confirms became standby entries. Preserve proven receipts before their
-- one-day cleanup. Ordinary website standby offers must never become confirmations on refresh.
alter table public.raid_standby add column discord_confirmed_at timestamptz;

create function public.clear_standby_confirmation() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.discord_confirmed_at := null;
  return new;
end $$;
create trigger raid_standby_clear_confirmation before update of character_id, until_ms, updated_at
  on public.raid_standby for each row execute function public.clear_standby_confirmation();

create function public.recover_discord_roster_confirmations(g uuid, w date, r text) returns integer
language plpgsql security definer set search_path = '' as $$
declare p public.plans; candidate record; recovered integer := 0;
begin
  perform 1 from public.guild_revisions where guild_id=g for update;
  select * into p from public.plans where guild_id=g and week=w and raid_id=r for update;
  if p.published is null or p.cancelled
      or (p.published->>'start')::numeric <= extract(epoch from now())*1000 then return 0; end if;
  update public.raid_standby s set discord_confirmed_at=s.updated_at
    where s.guild_id=g and s.week=w and s.raid_id=r and s.until_ms is null
      and s.discord_confirmed_at is null
      and exists(select 1 from public.discord_interactions i where i.received_at=s.updated_at);
  for candidate in
    select s.* from public.raid_standby s
      join public.characters c on c.guild_id=s.guild_id and c.id=s.character_id and c.member_id=s.member_id
    where s.guild_id=g and s.week=w and s.raid_id=r and not c.retired and s.until_ms is null
      and s.discord_confirmed_at=s.updated_at
      -- Republishing or moving the raid requires fresh intent from an outside player.
      and extract(epoch from s.discord_confirmed_at)*1000 >= (p.published->>'publishedAt')::numeric
      -- An explicit saved answer always wins over legacy recovery, including Tentative/Absent.
      and not exists (select 1 from public.raid_signups a where a.guild_id=g and a.week=w
        and a.raid_id=r and a.member_id=s.member_id)
      and not exists (select 1 from public.raid_responses a where a.guild_id=g and a.week=w
        and a.raid_id=r and a.member_id=s.member_id and a.updated_at >= s.discord_confirmed_at)
    order by s.updated_at,s.member_id for update of s
  loop
    insert into public.raid_signups(guild_id,week,raid_id,member_id,status,character_id,signed_at,updated_at)
      values(g,w,r,candidate.member_id,'signed',candidate.character_id,
        candidate.discord_confirmed_at,candidate.discord_confirmed_at);
    delete from public.raid_standby where guild_id=g and week=w and raid_id=r and member_id=candidate.member_id;
    recovered := recovered + 1;
  end loop;
  perform public.sync_live_raid_roster(g,w,r);
  return recovered;
end $$;

-- Use current roles from the verified Discord interaction, not the persisted officer flag, which
-- deliberately survives role removal in the website's membership system.
create function public.has_discord_officer_role(g uuid, player text, server text, roles text[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.guilds gu
    join public.guild_discord_servers ds on ds.guild_id=gu.id and ds.server_id=server
    join public.members m on m.guild_id=gu.id and m.discord_id=player
    where gu.id=g and gu.discord_server_id=server
      and public.officer_role_list(gu.officer_role_ids) && coalesce(roles,'{}'))
$$;

-- Called only while rendering an ephemeral /raid roster response. No control metadata is returned
-- to a player without a current Discord officer role.
create function public.discord_roster_control(
  p_guild_id uuid,p_week date,p_raid_id text,p_discord_id text,p_discord_guild_id text,p_role_ids text[]
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d public.discord_deliveries;
begin
  if not public.has_discord_officer_role(p_guild_id,p_discord_id,p_discord_guild_id,p_role_ids) then
    return '{"outcome":"forbidden"}';
  end if;
  select q.* into d from public.discord_deliveries q
    join public.guild_discord hook on hook.guild_id=q.guild_id
    join public.plans p on p.guild_id=q.guild_id and p.week=q.week and p.raid_id=q.raid_id
    where q.guild_id=p_guild_id and q.week=p_week and q.raid_id=p_raid_id
      and q.kind='roster' and q.action='post' and jsonb_array_length(q.message_ids)>0
      and q.webhook_fingerprint=md5('bot:'||hook.channel_id)
      and p.published is not null and not p.cancelled
      and (p.published->>'start')::numeric > extract(epoch from now())*1000
    order by q.updated_at desc limit 1;
  if not found then return '{"outcome":"unknown"}'; end if;
  return jsonb_build_object('outcome','ok','deliveryId',d.id,'version',d.version);
end $$;

create function public.update_roster_from_discord(
  p_interaction_id text,p_discord_id text,p_discord_guild_id text,p_channel_id text,
  p_delivery_id uuid,p_version bigint,p_role_ids text[]
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.discord_deliveries; p public.plans; recovered integer; confirmed integer;
begin
  if coalesce(p_interaction_id,'') !~ '^\d{17,20}$' or coalesce(p_discord_id,'') !~ '^\d{17,20}$'
      or coalesce(p_discord_guild_id,'') !~ '^\d{17,20}$' or coalesce(p_channel_id,'') !~ '^\d{17,20}$'
      or p_version is null then raise exception 'Invalid Discord roster update.' using errcode='22023'; end if;
  select * into d from public.discord_deliveries where id=p_delivery_id and kind='roster';
  if not found then return '{"outcome":"unknown"}'; end if;
  -- Same lock order as all guild and signup writers; re-read mutable configuration after the lock.
  perform 1 from public.guild_revisions where guild_id=d.guild_id for update;
  select * into d from public.discord_deliveries where id=p_delivery_id and kind='roster';
  if not public.has_discord_officer_role(d.guild_id,p_discord_id,p_discord_guild_id,p_role_ids) then
    return '{"outcome":"forbidden"}';
  end if;
  if d.action<>'post' or jsonb_array_length(d.message_ids)=0 or not exists (
    select 1 from public.guild_discord hook where hook.guild_id=d.guild_id
      and d.webhook_fingerprint=md5('bot:'||hook.channel_id)) then return '{"outcome":"unknown"}'; end if;
  if d.version<>p_version then return '{"outcome":"stale"}'; end if;
  select * into p from public.plans where guild_id=d.guild_id and week=d.week and raid_id=d.raid_id for update;
  if p.published is null or p.cancelled
      or (p.published->>'start')::numeric <= extract(epoch from now())*1000 then return '{"outcome":"closed"}'; end if;
  insert into public.discord_interactions(id) values(p_interaction_id) on conflict do nothing;
  if not found then return '{"outcome":"duplicate"}'; end if;
  recovered := public.recover_discord_roster_confirmations(d.guild_id,d.week,d.raid_id);
  -- Existing failed edits can be retried safely; sending edits retain their lease and request a refresh.
  update public.discord_deliveries set status='pending',attempts=0,next_attempt_at=now(),updated_at=now()
    where id=d.id and status='failed';
  select count(*) into confirmed from public.live_raid_responses(d.guild_id,d.week,d.raid_id) where status='confirmed';
  return jsonb_build_object('outcome','updated','guildId',d.guild_id,'recovered',recovered,'confirmed',confirmed);
end $$;

revoke execute on function public.clear_standby_confirmation(),
  public.recover_discord_roster_confirmations(uuid,date,text),
  public.has_discord_officer_role(uuid,text,text,text[]) from public,anon,authenticated,service_role;
revoke execute on function public.discord_roster_control(uuid,date,text,text,text,text[]),
  public.update_roster_from_discord(text,text,text,text,uuid,bigint,text[]) from public,anon,authenticated;
grant execute on function public.discord_roster_control(uuid,date,text,text,text,text[]),
  public.update_roster_from_discord(text,text,text,text,uuid,bigint,text[]) to service_role;

create or replace function public.app_schema_version() returns text
language sql stable security invoker set search_path = '' as $$ select '20261207120000'::text $$;
commit;
