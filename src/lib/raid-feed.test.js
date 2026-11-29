import { beforeEach, expect, test, vi } from 'vitest'
import { raidFeed, readRaidView, saveRaidView } from './raid-feed.js'
import { createSeedState, SEED_WEEK } from './seed.js'

const NOW = Date.parse('2026-09-28T12:00:00Z')
beforeEach(() => localStorage.clear())

test('published, scheduled, ongoing and far-future raids appear once without draft or cancelled times', () => {
  const state = createSeedState()
  const raid = state.settings.raids.find((r) => r.id === 'raid-20')
  raid.series = {
    startDate: SEED_WEEK,
    endDate: '2026-10-11',
    day: 4,
    minutes: 1140,
    timezone: state.guild.timezone,
  }
  const published = {
    start: NOW - 60000,
    end: NOW + 3600000,
    publishedAt: 1,
    team: [{ memberId: 'm0', characterId: 'c0a', role: 'Tank' }],
  }
  state.weeks[SEED_WEEK].plans['raid-20'] = { start: NOW + 999999, published }
  state.weeks['2026-10-05'] = { checkins: {}, plans: { 'raid-20': { cancelled: true } } }
  state.weeks['2027-01-04'] = {
    checkins: {},
    plans: {
      'raid-20': {
        published: {
          ...published,
          start: Date.parse('2027-01-08T20:00:00Z'),
          end: Date.parse('2027-01-08T23:00:00Z'),
        },
      },
    },
  }
  const items = raidFeed(state, 'm0', SEED_WEEK, 4, NOW)
  expect(items).toHaveLength(2)
  expect(items[0]).toMatchObject({ start: published.start, personal: { assignment: { memberId: 'm0' } } })
  expect(items[1].weekIso).toBe('2027-01-04')
  expect(raidFeed(state, 'm1', SEED_WEEK, 4, NOW)[0].personal.assignment).toBeNull()
})

test('view choice is scoped, validated and optional when browser storage is unavailable', () => {
  saveRaidView('guild-a:member-a', 'board')
  expect(readRaidView('guild-a:member-a')).toBe('board')
  expect(readRaidView('guild-b:member-a')).toBe('list')
  expect(readRaidView('guild-a:member-b')).toBe('list')
  saveRaidView('guild-a:member-a', 'bad')
  expect(readRaidView('guild-a:member-a')).toBe('board')
  const spy = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
    throw new Error('Storage blocked')
  })
  try {
    expect(() => saveRaidView('new', 'calendar')).not.toThrow()
  } finally {
    spy.mockRestore()
  }
})
