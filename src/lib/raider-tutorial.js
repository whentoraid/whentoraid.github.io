import { raidWeekOf, todayIso } from './time.js'

const PREFIX = 'whentoraid-raider-tutorial:'

/** Keep tutorial progress private to this browser, guild and member. */
export function readTutorial(scope) {
  try {
    const value = JSON.parse(localStorage.getItem(PREFIX + scope))
    // Step 2 was the old practice step; progress saved there resumes on availability.
    if (['active', 'paused', 'complete'].includes(value?.status) && [0, 1, 2].includes(value.step))
      return { status: value.status, step: Math.min(value.step, 1) }
  } catch {
    // The tutorial works without browser storage.
  }
  return { status: 'new', step: 0 }
}

export function saveTutorial(scope, status, step) {
  try {
    localStorage.setItem(PREFIX + scope, JSON.stringify({ status, step }))
  } catch {
    // Saved characters and answers use the app's normal save path independently.
  }
}

/** The week the tutorial sends a player to: this week, which players can always change. */
export function tutorialWeek(state, now = Date.now()) {
  return raidWeekOf(todayIso(state.guild.timezone, now))
}
