import { fireEvent, render, screen, within } from '@testing-library/svelte'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { app } from '../lib/app.svelte.js'
import { markUnavailable, setAvailabilityKind } from '../lib/model.js'
import { createSeedState, SEED_WEEK } from '../lib/seed.js'
import Home from './Home.svelte'
import Profile from './Profile.svelte'
import { announcedRaids, raidAnswer } from '../lib/raid-answers.js'
import { templateFromRanges } from '../lib/availability-template.js'
import { localRaidResponses, saveLocalRaidResponse } from '../lib/raid-services.js'
import { remote } from '../lib/remote/sync.svelte.js'

const cards = () => screen.getAllByRole('article').filter((node) => node.hasAttribute('data-raid-key'))
const firstRaid = () => cards()[0]

beforeEach(() => {
  localStorage.clear()
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(Date.parse('2026-09-28T12:00:00Z'))
  app.data = createSeedState()
  const start = Date.parse('2026-10-02T23:30:00Z')
  app.data.weeks[SEED_WEEK].plans['raid-20'] = {
    start: start + 60000,
    team: [],
    published: {
      start,
      end: start + 3 * 3600000,
      publishedAt: 1000,
      team: [{ memberId: 'm0', characterId: 'c0a', role: 'Tank' }],
    },
  }
})

afterEach(() => vi.useRealTimers())

test('announced future raid dates can be answered from Home without exposing a draft time', () => {
  app.data.settings.raids.find((raid) => raid.id === 'raid-20').series = {
    startDate: '2026-10-05',
    endDate: '2026-10-10',
    day: 5,
    minutes: 19 * 60,
    timezone: app.data.guild.timezone,
  }
  app.data.weeks['2026-10-05'] = {
    checkins: {},
    plans: { 'raid-20': { start: Date.parse('2026-10-10T02:00:00Z'), team: [] } },
  }
  render(Home)

  const future = screen.getByRole('region', { name: 'Raids · Oct 5–11' })
  expect(within(future).getByRole('group', { name: /Your answer for 20-player Raid/ })).toBeTruthy()
  expect(within(future).queryByText(/Draft/)).toBeNull()
})

test('list, week board and calendar share one raid and preserve its confirmation', async () => {
  render(Home)

  const agenda = screen.getByRole('region', { name: 'Upcoming raids' })
  expect(within(agenda).getByText('20-player Raid')).toBeTruthy()
  await fireEvent.click(within(firstRaid()).getByRole('button', { name: 'I’ll be there' }))
  await within(firstRaid()).findByText('You confirmed you’ll be there.')
  const views = within(agenda).getByRole('group', { name: 'Raid view' })
  const original = firstRaid()
  await fireEvent.click(within(views).getByRole('button', { name: 'Week board' }))
  expect(firstRaid()).toBe(original)
  expect(cards()).toHaveLength(1)
  await fireEvent.click(within(views).getByRole('button', { name: /Calendar/ }))
  const calendarRaid = within(agenda).getByRole('button', { name: /20-player Raid/ })
  expect(calendarRaid).toBeTruthy()
  expect(calendarRaid.textContent).toContain('Confirmed')
  await fireEvent.click(calendarRaid)
  const raidRow = firstRaid()
  expect(document.activeElement).toBe(raidRow)
  expect(within(raidRow).getByText('You confirmed you’ll be there.')).toBeTruthy()
})

test('future raid answers stay in their own week and are edited in place', async () => {
  app.data.settings.raids.find((raid) => raid.id === 'raid-20').series = {
    startDate: '2026-10-05',
    endDate: '2026-10-10',
    day: 5,
    minutes: 19 * 60,
    timezone: app.data.guild.timezone,
  }
  app.data.weeks['2026-10-05'] = { checkins: {}, plans: {} }
  app.data = { ...app.data, currentMemberId: 'm1' }
  render(Home)

  const future = cards().at(-1)
  const previous = app.data.weeks[SEED_WEEK].checkins.m1
  await fireEvent.click(within(future).getByRole('button', { name: 'I’m in' }))
  expect(app.data.weeks['2026-10-05'].checkins.m1.raids['raid-20'].signupStatus).toBe('signed')
  expect(app.data.weeks[SEED_WEEK].checkins.m1).toEqual(previous)
  expect(within(future).getByRole('button', { name: 'Change answer' })).toBeTruthy()
})

test('shows the current member’s published assignment and opens its week and raid', async () => {
  render(Home)
  const next = firstRaid()
  expect(within(next).getByText('Stoneguard')).toBeTruthy()
  expect(next.textContent).toContain('Tank')
  expect(cards()).toHaveLength(1)
  expect(screen.getByText('You’re ready for planning')).toBeTruthy()
  expect(screen.queryByRole('region', { name: 'Getting ready to raid' })).toBeNull()
  await fireEvent.click(within(next).getByRole('button', { name: 'View published roster' }))
  expect(app.view).toBe('planner')
  expect(app.plannerIntent).toBe('published')
  expect(app.data.currentWeek).toBe(SEED_WEEK)
  expect(app.data.currentRaidId).toBe('raid-20')
})

test('another player is not shown someone else’s assignment', () => {
  app.data = { ...app.data, currentMemberId: 'm1' }
  render(Home)
  expect(screen.queryByText('YOUR NEXT RAID')).toBeNull()
  expect(within(firstRaid()).getByRole('group', { name: /Your answer for/ })).toBeTruthy()
  expect(screen.queryByText('Stoneguard')).toBeNull()
  expect(screen.getByRole('button', { name: 'View published roster' })).toBeTruthy()
})

test('a newly joined player is guided to add a character and check in', async () => {
  app.data = {
    ...app.data,
    currentMemberId: 'new-player',
    members: [...app.data.members, { id: 'new-player', name: 'Nova', discordId: '' }],
  }
  render(Home)
  expect(screen.getByRole('heading', { name: 'Get ready for raid planning' })).toBeTruthy()
  await fireEvent.click(screen.getByRole('button', { name: 'Add character' }))
  expect(app.view).toBe('characters')
})

test('a rostered player confirms their place, then reports a late problem with a note', async () => {
  render(Home)
  const next = firstRaid()
  await fireEvent.click(within(next).getByRole('button', { name: 'Tentative' }))
  expect(await within(next).findByText(/You’re tentative/)).toBeTruthy()
  expect(localRaidResponses('browser', SEED_WEEK, 'raid-20')[0].status).toBe('tentative')
  await fireEvent.click(within(next).getByRole('button', { name: 'I’ll be there' }))
  expect(await within(next).findByText('You confirmed you’ll be there.')).toBeTruthy()
  expect(within(next).queryByRole('button', { name: 'I’ll be there' })).toBeNull()

  await fireEvent.click(within(next).getByRole('button', { name: 'I can’t make it' }))
  await fireEvent.input(within(next).getByLabelText(/What’s changed/), { target: { value: 'Working late' } })
  await fireEvent.click(within(next).getByRole('button', { name: 'Tell the officers' }))
  expect(await within(next).findByText(/can’t make it: “Working late”/)).toBeTruthy()
  const [saved] = localRaidResponses('browser', SEED_WEEK, 'raid-20')
  expect(saved).toMatchObject({
    member_id: 'm0',
    status: 'unavailable',
    note: 'Working late',
    publication: '1000',
  })
})

test('a response given before the raid time changed is not shown as current', async () => {
  const published = app.data.weeks[SEED_WEEK].plans['raid-20'].published
  const earlier = { ...published, start: published.start - 3600000, end: published.end - 3600000 }
  saveLocalRaidResponse('browser', SEED_WEEK, 'raid-20', 'm0', earlier, 'unavailable', 'Old')
  render(Home)
  const next = firstRaid()
  expect(await within(next).findByRole('button', { name: 'I’ll be there' })).toBeTruthy()
  expect(within(next).queryByText(/Old/)).toBeNull()
})

test('an officer’s My raids stays about their own raids and links to the officer dashboard', async () => {
  render(Home)
  expect(screen.queryByRole('region', { name: 'Officer dashboard' })).toBeNull()
  const jump = screen.getByRole('navigation', { name: 'Related pages' })
  await fireEvent.click(within(jump).getByRole('button', { name: /Open officer dashboard/ }))
  expect(app.view).toBe('officer')
})

test('availability is a compact disclosure with a direct edit action', async () => {
  render(Home)
  const summary = screen.getByText('This week’s availability').closest('details')
  expect(summary.open).toBe(false)
  summary.open = true
  await fireEvent.click(within(summary).getByRole('button', { name: 'Update my availability' }))
  expect(app.view).toBe('availability')
  expect(app.data.currentWeek).toBe(SEED_WEEK)
})

test('the confirmation includes the assigned character and does not duplicate a signup', () => {
  render(Home)
  const next = firstRaid()
  expect(next.querySelector('.character').textContent).toContain('Stoneguard · Tank')
  expect(within(next).getByRole('button', { name: 'I’ll be there' })).toBeTruthy()
  expect(within(next).queryByRole('group', { name: /Your answer for/ })).toBeNull()
})

test('a player answers a raid in one tap, and only that raid changes', async () => {
  app.data = { ...app.data, currentMemberId: 'm1' }
  render(Home)
  const quick = firstRaid()
  const group = within(quick).getByRole('group', { name: /Your answer for/ })
  await fireEvent.click(within(group).getByRole('button', { name: 'Can’t make it' }))
  const [raid] = announcedRaids(app.data, SEED_WEEK)
  expect(raidAnswer(app.data, SEED_WEEK, 'm1', raid)).toBe('out')
  expect(within(group).getByRole('button', { name: 'Change answer' })).toBeTruthy()
  expect(within(quick).getByText(/Your answer/).textContent).toContain('Not attending')
  expect(cards()).toHaveLength(1)
  expect(within(quick).getByRole('button', { name: 'Change answer' })).toBeTruthy()
})

test('weekly summary distinguishes tentative-only times from an empty availability answer', () => {
  const interval = { start: Date.parse('2026-09-29T18:00:00Z'), end: Date.parse('2026-09-29T20:00:00Z') }
  app.data = setAvailabilityKind(
    markUnavailable(app.data, SEED_WEEK, 'm0'),
    SEED_WEEK,
    'm0',
    interval,
    'tentative',
    true,
  )
  render(Home)
  const summary = screen.getByText('This week’s availability').closest('details')
  expect(summary.textContent).toContain('You saved tentative times. Officers can see them when planning.')
  expect(summary.textContent).not.toContain('can’t make it this week')
})

test('weekly summary describes empty legacy times neutrally', () => {
  app.data = markUnavailable(app.data, SEED_WEEK, 'm0')
  render(Home)
  const summary = screen.getByText('This week’s availability').closest('details')
  expect(summary.textContent).toContain('No available times are saved for this week.')
  expect(summary.textContent).not.toContain('can’t make it this week')
})

test('a usual schedule due for review is confirmed from Home in one tap', async () => {
  app.data.templates = {
    m0: { ...templateFromRanges(SEED_WEEK, [], app.data.guild), confirmedAt: '2026-07-01' },
  }
  render(Home)
  const review = screen.getByRole('group', { name: 'Review your usual schedule' })
  expect(within(review).getByText(/You last confirmed it Jul 1/)).toBeTruthy()
  await fireEvent.click(within(review).getByRole('button', { name: 'Still right' }))
  expect(app.data.templates.m0.confirmedAt).toBe('2026-09-28')
  expect(screen.queryByRole('group', { name: 'Review your usual schedule' })).toBeNull()
})

test('an online player with a first assignment can open Profile for calendar settings', async () => {
  Object.assign(remote, { guildId: 'guild-1', memberId: 'm0', officer: false })
  try {
    render(Home)
    const next = firstRaid()
    await fireEvent.click(within(next).getByRole('button', { name: /Follow your raids in your calendar/ }))
    expect(app.view).toBe('profile')
  } finally {
    Object.assign(remote, { guildId: null, memberId: null, officer: false })
  }
})

test('Profile remains available before a first assignment', () => {
  Object.assign(remote, { guildId: 'guild-1', memberId: 'm1', officer: false })
  app.data = { ...app.data, currentMemberId: 'm1' }
  try {
    render(Home)
    expect(screen.queryByRole('button', { name: /Follow your raids in your calendar/ })).toBeNull()
    expect(screen.getByRole('button', { name: /Open Profile/ })).toBeTruthy()
  } finally {
    Object.assign(remote, { guildId: null, memberId: null, officer: false })
  }
})

test('a rostered player confirms directly on their assignment without an inbox duplicate', async () => {
  render(Home)
  expect(screen.queryByText('Confirm your place in 20-player Raid')).toBeNull()
  const next = firstRaid()
  await fireEvent.click(within(next).getByRole('button', { name: 'I’ll be there' }))
  await within(next).findByText('You confirmed you’ll be there.')
  await vi.waitFor(() => expect(screen.queryByText('Confirm your place in 20-player Raid')).toBeNull())
})

test('a player sees their recent raids and how sitting out is counted', async () => {
  const start = Date.parse('2026-09-21T23:30:00Z')
  const previous = '2026-09-21'
  app.data = {
    ...app.data,
    weeks: {
      ...app.data.weeks,
      [previous]: {
        checkins: {},
        plans: {
          'raid-20': {
            start,
            team: [{ memberId: 'm0', characterId: 'c0a', role: 'Tank' }],
            attendance: { m0: 'attended' },
          },
        },
      },
    },
  }
  render(Profile)
  const record = screen.getByText('Your recent raids').closest('details')
  expect(within(record).getByText('Played')).toBeTruthy()
  expect(within(record).getByText(/doesn’t measure skill or effort/)).toBeTruthy()
  expect(within(record).getAllByText(/no sit-outs in the 4 weeks before this one/)).toHaveLength(3)
})
