import { addDays, isIsoDate, raidWeekOf, wallTime, weekdayIndex } from './time.js'
import { DEFAULT_RAID_ID } from './raids.js'

/** Every page, in sidebar order. The first is the default. */
export const VIEWS = [
  'home',
  'planner',
  'availability',
  'profile',
  'characters',
  'officer',
  'members',
  'settings',
]

/**
 * Guild tools only officers open. Players reach published rosters from their own raids instead.
 * Guild members is open to everyone, read-only for players.
 */
export const OFFICER_VIEWS = ['officer', 'settings']

/**
 * The page and week named by a URL hash such as `#/planner/2026-10-05`. Hash routing works on any
 * static host, including GitHub Pages, without server rewrites.
 * @returns {{ view: string, week: string | null }} `week` is a Tuesday, or null when the hash has none.
 */
export function parseHash(hash, state = null) {
  const [view, week, raid] = String(hash ?? '')
    .replace(/^#\/?/, '')
    .split('/')
  // `#/published/<week>/<raid>` is a shareable link to a published roster, shown in the planner.
  const published = view === 'published'
  return {
    view: published ? 'planner' : view === 'characters' ? 'profile' : VIEWS.includes(view) ? view : VIEWS[0],
    week: isIsoDate(week) ? linkedWeek(week, raid ?? DEFAULT_RAID_ID, state) : null,
    ...(raid && /^[a-z0-9-]{1,64}$/.test(raid) ? { raid } : {}),
    ...(published ? { published: true } : {}),
  }
}

/** Old shared links encoded a Monday week. Find the migrated raid by its original calendar dates. */
function linkedWeek(date, raidId, state) {
  if (weekdayIndex(date) !== 0) return raidWeekOf(date)
  if (state) {
    for (const candidate of [addDays(date, 1), addDays(date, -6)]) {
      const plan = state.weeks[candidate]?.plans?.[raidId]
      if (!plan) continue
      const clock = wallTime(plan.published?.start ?? plan.start, state.guild.timezone)
      const planningDate = addDays(clock.dateIso, clock.minutes < state.guild.dayStartHour * 60 ? -1 : 0)
      if (planningDate >= date && planningDate < addDays(date, 7)) return candidate
    }
  }
  return addDays(date, 1)
}

/**
 * A link that opens one raid's published roster in an online guild, for players to share.
 * @param {{ origin: string, pathname: string }} location where the app is served
 */
export function publishedRosterUrl(location, guildId, week, raidId) {
  const query = new URLSearchParams({ guild: guildId })
  return `${location.origin}${location.pathname}?${query}#/published/${week}/${raidId}`
}

export function formatHash(view, week, raidId = DEFAULT_RAID_ID) {
  return `#/${view}/${week}${raidId === DEFAULT_RAID_ID ? '' : `/${raidId}`}`
}
