// Exercise the upgrade against the local pre-reset schema; every write rolls back.
// Run before applying 20261215120000 locally: node dev/test-tuesday-reset.js
import { readFileSync } from 'node:fs'
import { spawnSync } from 'node:child_process'

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8')
const migration = read('../supabase/migrations/20261215120000_tuesday_raid_weeks.sql')
  .replace(/^begin;$/m, '')
  .replace(/^commit;$/m, '')
const sql = `begin; set local lock_timeout='5s';
${read('./migration-checks/tuesday.before.sql')}
${migration}
${read('./migration-checks/tuesday.after.sql')}
rollback;`
const result = spawnSync(
  'docker',
  [
    'exec',
    '-i',
    'supabase_db_whentoraid',
    'psql',
    '-U',
    'postgres',
    '-d',
    'postgres',
    '-v',
    'ON_ERROR_STOP=1',
  ],
  {
    input: sql,
    encoding: 'utf8',
    maxBuffer: 4 * 1024 * 1024,
  },
)
if (result.error) throw result.error
if (result.status !== 0) {
  process.stderr.write(result.stderr)
  process.exit(result.status ?? 1)
}
process.stdout.write('Tuesday reset migration checks passed; all database changes rolled back.\n')
