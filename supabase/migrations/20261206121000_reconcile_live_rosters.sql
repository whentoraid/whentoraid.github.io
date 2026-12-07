-- Reconcile existing upcoming publications, including signups made before the fluid-roster fix.
-- Bounded by upcoming raids; each sync takes the guild revision lock before its plan lock.
-- Past and cancelled raids remain unchanged. This queues edits to existing Discord posts only.
-- Rollback is forward-only: the original suggestion remains in published.suggestedTeam.
begin;
do $$
declare p record;
begin
  for p in select guild_id, week, raid_id from public.plans
      where published is not null and not cancelled
        and (published ->> 'start')::numeric > extract(epoch from now()) * 1000
      union
      select s.guild_id, s.week, s.raid_id from public.raid_signups s
        cross join lateral public.raid_occurrence(s.guild_id,s.week,s.raid_id) occurrence
        where not occurrence.cancelled and occurrence.start_ms > extract(epoch from now()) * 1000
      order by guild_id, week, raid_id
  loop
    perform 1 from public.guild_revisions where guild_id=p.guild_id for update;
    -- Anchor legacy answers once, preserving their timestamp and source. Use the same lock order
    -- as normal signup writers before touching signup rows.
    update public.raid_signups s set raid_start_ms=occurrence.start_ms, raid_end_ms=occurrence.end_ms
      from public.raid_occurrence(p.guild_id,p.week,p.raid_id) occurrence
      where s.guild_id=p.guild_id and s.week=p.week and s.raid_id=p.raid_id and s.raid_start_ms is null;
    perform public.sync_live_raid_roster(p.guild_id, p.week, p.raid_id);
  end loop;
end $$;

create or replace function public.app_schema_version() returns text
language sql stable security invoker set search_path = '' as $$ select '20261206121000'::text $$;

commit;
