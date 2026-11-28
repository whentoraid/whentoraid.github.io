-- These are application conflicts, not transient database serialization failures.
-- PostgREST 14 can retry SQLSTATE 40001 indefinitely; PT409 returns HTTP 409 promptly.
-- Replace only the error code in the four existing definitions. This preserves their
-- signatures, security modes, search paths, ownership, grants, locks and validation.
-- No rows or tables are changed. Rollback requires a new forward migration, restoring
-- 40001 only after the serving PostgREST version no longer retries it indefinitely.
do $migration$
declare target regprocedure; definition text;
begin
  foreach target in array array[
    'public.claim_guild_revision(uuid,bigint)'::regprocedure,
    'public.save_raid_response(uuid,date,text,text,text,text)'::regprocedure,
    'public.checkpoint_discord_delivery(uuid,uuid,jsonb)'::regprocedure,
    'public.undo_raid_answer(uuid)'::regprocedure
  ] loop
    definition := pg_get_functiondef(target);
    if definition !~ 'errcode\s*=\s*''40001''' then
      raise exception 'Expected application conflict code is missing in %', target;
    end if;
    execute regexp_replace(definition, '(errcode\s*=\s*)''40001''', '\1''PT409''', 'g');
  end loop;
end $migration$;

create or replace function public.app_schema_version() returns text
language sql stable security invoker set search_path = '' as $$ select '20261127120000'::text $$;
