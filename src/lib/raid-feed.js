import { personalRaids } from './personal-raids.js'
import { announcedRaidHorizon } from './raid-answers.js'

export const raidFeedKey = (item) => `${item.weekIso}:${item.raidId}`

/** One entry per announced raid, including ongoing and farther-out published rosters. Never drafts. */
export function raidFeed(state, memberId, thisWeek, horizonWeeks, now) {
  const items = new Map(
    announcedRaidHorizon(state, thisWeek, horizonWeeks)
      .filter((item) => item.start > now)
      .map((item) => [raidFeedKey(item), item]),
  )
  for (const personal of personalRaids(state, memberId, now)) {
    items.set(raidFeedKey(personal), {
      weekIso: personal.weekIso,
      raidId: personal.raidId,
      raid: personal.raid,
      ...personal.session,
      kind: 'published',
      personal,
    })
  }
  return [...items.values()].sort((a, b) => a.start - b.start || a.raid.name.localeCompare(b.raid.name))
}

const VIEW_PREFIX = 'whentoraid-raid-view:'
const VIEWS = ['list', 'board', 'calendar']

export function readRaidView(scope) {
  try {
    const value = localStorage.getItem(VIEW_PREFIX + scope)
    return VIEWS.includes(value) ? value : 'list'
  } catch {
    return 'list'
  }
}

export function saveRaidView(scope, view) {
  if (!VIEWS.includes(view)) return
  try {
    localStorage.setItem(VIEW_PREFIX + scope, view)
  } catch {
    // Presentation still works when storage is unavailable.
  }
}
