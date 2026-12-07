begin;
-- The old Discord handler wrote its receipt and standby.updated_at with the exact same transaction
-- timestamp. Website standby offers have no matching receipt. Capture that evidence before cleanup.
-- Restrict recovery to the current publication; old and cancelled raids stay unchanged.
do $$
declare p record;
begin
  for p in select guild_id,week,raid_id from public.plans
    where published is not null and not cancelled
      and (published->>'start')::numeric > extract(epoch from now())*1000
    order by guild_id,week,raid_id
  loop
    perform public.recover_discord_roster_confirmations(p.guild_id,p.week,p.raid_id);
  end loop;
end $$;
create or replace function public.app_schema_version() returns text
language sql stable security invoker set search_path = '' as $$ select '20261207121000'::text $$;
commit;
