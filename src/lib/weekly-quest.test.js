import { beforeEach, expect, test } from 'vitest'
import { app } from './app.svelte.js'
import { markUnavailable, saveAvailabilityTemplate } from './model.js'
import { createSeedState, SEED_WEEK } from './seed.js'
import { readAvailabilityPreferences } from './view-preferences.js'
import { acceptWeeklyQuest, offersWeeklyQuest, questWeek } from './weekly-quest.js'

// A Wednesday in the seed week, so "this week" is SEED_WEEK.
const NOW = Date.parse(SEED_WEEK + 'T18:00:00Z') + 2 * 86_400_000
const MEMBER = { online: true, officer: false, memberId: 'm0', now: NOW }

function unanswered() {
  const state = createSeedState()
  return { ...state, weeks: {}, templates: {} }
}

beforeEach(() => localStorage.clear())

test('the quest is this week', () => {
  expect(questWeek(createSeedState(), NOW)).toBe(SEED_WEEK)
})

test('a member with a character who has not answered this week is offered the quest', () => {
  expect(offersWeeklyQuest(unanswered(), MEMBER)).toBe(true)
})

test('officers, browser-only guilds and signed-out players are never offered it', () => {
  expect(offersWeeklyQuest(unanswered(), { ...MEMBER, officer: true })).toBe(false)
  expect(offersWeeklyQuest(unanswered(), { ...MEMBER, online: false })).toBe(false)
  expect(offersWeeklyQuest(unanswered(), { ...MEMBER, memberId: null })).toBe(false)
})

test('a player without a character goes through the tutorial instead', () => {
  const state = unanswered()
  const noCharacters = { ...state, characters: state.characters.filter((c) => c.memberId !== 'm0') }
  expect(offersWeeklyQuest(noCharacters, MEMBER)).toBe(false)
})

test('any answer this week completes it: painted times, can’t make it, or a usual schedule', () => {
  expect(offersWeeklyQuest(createSeedState(), MEMBER)).toBe(false)
  expect(offersWeeklyQuest(markUnavailable(unanswered(), SEED_WEEK, 'm0'), MEMBER)).toBe(false)
  const usual = saveAvailabilityTemplate(createSeedState(), SEED_WEEK, 'm0')
  expect(offersWeeklyQuest({ ...usual, weeks: {} }, MEMBER)).toBe(false)
})

test('accepting opens this week on the paint grid', () => {
  app.data = { ...unanswered(), currentWeek: '2026-01-06' }
  app.view = 'home'
  acceptWeeklyQuest('scope', NOW)
  expect(app.view).toBe('availability')
  expect(app.data.currentWeek).toBe(SEED_WEEK)
  expect(readAvailabilityPreferences('scope', { editor: 'ranges', section: 'times' }).editor).toBe('grid')
})
