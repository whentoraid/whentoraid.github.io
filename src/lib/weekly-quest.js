import { app } from './app.svelte.js'
import { charactersOf, getCheckin } from './model.js'
import { raidWeekOf, todayIso } from './time.js'
import { saveAvailabilityPreference } from './view-preferences.js'

/** How long a player can stop painting, with changes not yet confirmed, before being asked to save. */
export const IDLE_SAVE_PROMPT_MS = 20_000

/** The quest is always for this week, which players can always change. */
export function questWeek(state, now = Date.now()) {
  return raidWeekOf(todayIso(state.guild.timezone, now))
}

/**
 * The weekly quest is for members of an online guild only. Officers and browser-only guilds never
 * see it, and new players without a character go through the raider tutorial instead.
 */
export function offersWeeklyQuest(state, { online, officer, memberId, now = Date.now() }) {
  if (!online || officer || !memberId) return false
  if (!charactersOf(state, memberId).length) return false
  return !getCheckin(state, questWeek(state, now), memberId).checkedIn
}

/** Accepting the quest opens this week on the paint grid. */
export function acceptWeeklyQuest(scope, now = Date.now()) {
  saveAvailabilityPreference(scope, 'editor', 'grid')
  app.data = { ...app.data, currentWeek: questWeek(app.data, now) }
  app.view = 'availability'
}
