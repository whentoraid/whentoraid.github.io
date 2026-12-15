import { expect, test } from 'vitest'
import { migrateRaidWeeks } from './raid-week-migration.js'
import { raidWeekOf, todayIso } from './time.js'
import { templateRanges } from './availability-template.js'

const fixture = () => ({
  version: 7,
  currentWeek: '2026-12-14',
  members: [{ id: 'm' }],
  guild: { timezone: 'UTC', dayStartHour: 12, slotsPerDay: 24 },
  settings: { raids: [{ id: 'raid' }] },
  templates: {},
  weeks: {
    '2026-12-14': { checkins: {}, plans: {} },
    '2026-12-21': { checkins: {}, plans: {} },
  },
})
const evening = (date) => ({ start: Date.parse(`${date}T18:00:00Z`), end: Date.parse(`${date}T21:00:00Z`) })

test('the week turns over on Tuesday in guild time, including month and year boundaries', () => {
  expect(raidWeekOf('2026-12-14')).toBe('2026-12-08')
  expect(raidWeekOf('2026-12-15')).toBe('2026-12-15')
  expect(raidWeekOf('2026-12-21')).toBe('2026-12-15')
  expect(raidWeekOf('2027-01-01')).toBe('2026-12-29')
  expect(raidWeekOf(todayIso('America/Los_Angeles', Date.parse('2026-12-15T07:59:00Z')))).toBe('2026-12-08')
  expect(raidWeekOf(todayIso('America/Los_Angeles', Date.parse('2026-12-15T08:00:00Z')))).toBe('2026-12-15')
})

test('Monday raids and availability join the preceding reset week without changing their times', () => {
  const state = fixture()
  const monday = evening('2026-12-21')
  state.weeks['2026-12-14'].checkins.m = { checkedIn: true, ranges: [evening('2026-12-18')], declined: [] }
  state.weeks['2026-12-21'].checkins.m = {
    checkedIn: true,
    ranges: [monday],
    declined: [],
    absentDates: ['2026-12-21'],
    raids: { raid: { participating: false, declined: [] } },
  }
  state.weeks['2026-12-21'].plans.raid = { start: monday.start, team: [], published: { ...monday, team: [] } }
  const before = structuredClone(state)
  const next = migrateRaidWeeks(state)
  expect(next.weeks['2026-12-15'].plans.raid).toEqual(state.weeks['2026-12-21'].plans.raid)
  expect(next.weeks['2026-12-15'].checkins.m.ranges).toEqual([evening('2026-12-18'), monday])
  expect(next.weeks['2026-12-15'].checkins.m.absentDates).toEqual(['2026-12-21'])
  expect(next.weeks['2026-12-15'].checkins.m.raids.raid.participating).toBe(false)
  expect(state).toEqual(before)
})

test('a moved raid keeps the week-wide answer as a complete raid preference', () => {
  const state = fixture()
  const monday = evening('2026-12-21')
  state.weeks['2026-12-21'].checkins.m = { checkedIn: true, ranges: [monday], declined: ['alt'] }
  state.weeks['2026-12-21'].plans.raid = { start: monday.start, team: [] }
  const next = migrateRaidWeeks(state)
  expect(next.weeks['2026-12-15'].checkins.m.raids.raid).toEqual({ participating: true, declined: ['alt'] })
})

test('usual schedules retain their calendar weekdays and same local clock time across DST', () => {
  const state = fixture()
  state.templates.m = {
    timezone: 'America/Los_Angeles',
    dayStartHour: 18,
    slotsPerDay: 2,
    fromWeek: '2026-10-26',
    slots: [0, 1],
  }
  const next = migrateRaidWeeks(state)
  expect(templateRanges(next.templates.m, '2026-10-27')).toEqual([
    { start: Date.parse('2026-11-03T02:00:00Z'), end: Date.parse('2026-11-03T03:00:00Z') },
  ])
})

test('conversion refuses to overwrite two raids that fall in the same reset week', () => {
  const state = fixture()
  state.weeks['2026-12-14'].plans.raid = { start: evening('2026-12-18').start, team: [] }
  state.weeks['2026-12-21'].plans.raid = { start: evening('2026-12-21').start, team: [] }
  expect(() => migrateRaidWeeks(state)).toThrow(/Two raid raids/)
})
