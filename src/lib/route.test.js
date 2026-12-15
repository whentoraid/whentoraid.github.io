import { describe, expect, test } from 'vitest'
import { formatHash, parseHash } from './route.js'

describe('parseHash', () => {
  test('reads the page and week', () => {
    expect(parseHash('#/members/2026-10-05')).toEqual({ view: 'members', week: '2026-10-06' })
  })

  test('snaps a mid-week date to its Tuesday', () => {
    expect(parseHash('#/planner/2026-10-08').week).toBe('2026-10-06')
  })

  test('falls back to My raids and no week for empty or unknown hashes', () => {
    expect(parseHash('')).toEqual({ view: 'home', week: null })
    expect(parseHash('#/admin/not-a-date')).toEqual({ view: 'home', week: null })
    expect(parseHash(undefined)).toEqual({ view: 'home', week: null })
  })

  test('accepts a page without a week', () => {
    expect(parseHash('#/settings')).toEqual({ view: 'settings', week: null })
  })

  test('keeps the old characters link working through Profile', () => {
    expect(parseHash('#/characters')).toEqual({ view: 'profile', week: null })
    expect(parseHash('#/characters/2026-10-08')).toEqual({ view: 'profile', week: '2026-10-06' })
  })

  test('round-trips with formatHash', () => {
    expect(parseHash(formatHash('availability', '2026-10-06'))).toEqual({
      view: 'availability',
      week: '2026-10-06',
    })
  })
})

test('old Monday links find the original Monday raid in the preceding reset week', () => {
  const state = {
    guild: { timezone: 'UTC', dayStartHour: 12 },
    weeks: {
      '2026-12-15': { plans: { 'raid-20': { start: Date.parse('2026-12-21T18:00:00Z') } } },
      '2026-12-22': { plans: { 'raid-20': { start: Date.parse('2026-12-28T18:00:00Z') } } },
    },
  }
  expect(parseHash('#/published/2026-12-21/raid-20', state).week).toBe('2026-12-15')
})
