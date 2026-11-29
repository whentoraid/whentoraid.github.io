import { fireEvent, render, screen } from '@testing-library/svelte'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { app } from '../lib/app.svelte.js'
import { deadlineUtc, formatDeadline } from '../lib/checkins.js'
import { viewerZone } from '../lib/display.svelte.js'
import { getCheckin, saveAvailabilityTemplate, setCurrentWeek } from '../lib/model.js'
import { createSeedState } from '../lib/seed.js'
import { formatWeekRange } from '../lib/time.js'
import Availability from './Availability.svelte'

// An online player, not an officer.
vi.mock('../lib/remote/sync.svelte.js', () => ({
  canManage: () => false,
  remote: { guildId: 'test', status: 'saved' },
}))

// It is Thursday Oct 8: this week (Oct 5) is past its Wednesday deadline but stays open, as does
// last week (Sep 28). Sep 21 and earlier are locked to players.
const THIS_WEEK = '2026-10-05'
const LAST_WEEK = '2026-09-28'
const LOCKED_WEEK = '2026-09-21'
const OPEN_WEEK = '2026-10-12'

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(Date.UTC(2026, 9, 8, 2, 0))
})

afterEach(() => vi.useRealTimers())

test.each([THIS_WEEK, LAST_WEEK])('after the deadline a player can still change the week of %s', (week) => {
  app.data = setCurrentWeek(createSeedState(), week)
  const { container } = render(Availability)
  expect(screen.queryByText(/is locked/)).toBeNull()
  expect(container.querySelector('.availability-times').getAttribute('aria-disabled')).toBeNull()
  expect(container.querySelector('fieldset').disabled).toBe(false)
})

test('a week before last week is locked, and tapping its grid brings the player to this week', async () => {
  app.data = setCurrentWeek(createSeedState(), LOCKED_WEEK)
  const { container } = render(Availability)
  expect(screen.getByText(/The week of Sep 21 is locked/)).toBeTruthy()
  expect(container.querySelector('fieldset').disabled).toBe(true)
  await fireEvent.pointerDown(container.querySelector('.availability-times'))
  expect(app.data.currentWeek).toBe(THIS_WEEK)
})

test('the locked-week note offers a way to this week', async () => {
  app.data = setCurrentWeek(createSeedState(), LOCKED_WEEK)
  render(Availability)
  await fireEvent.click(screen.getByRole('button', { name: 'Go to this week' }))
  expect(app.data.currentWeek).toBe(THIS_WEEK)
})

test('a week whose deadline is ahead stays editable', () => {
  app.data = setCurrentWeek(createSeedState(), OPEN_WEEK)
  const { container } = render(Availability)
  expect(screen.queryByText(/is locked/)).toBeNull()
  const scope = container.querySelector('.edit-scope').textContent
  expect(scope).toContain(formatWeekRange(OPEN_WEEK))
  expect(scope).toContain('This week only')
  // Players read the deadline in their own timezone by default.
  const due = formatDeadline(deadlineUtc(app.data, OPEN_WEEK), viewerZone)
  expect(screen.getByText(/Answer by/).textContent).toContain(due)
  expect(container.querySelector('fieldset').disabled).toBe(false)
})

test('after the deadline a member can still pause their usual schedule from this week', async () => {
  app.data = setCurrentWeek(createSeedState(), THIS_WEEK)
  app.data = saveAvailabilityTemplate(app.data, THIS_WEEK, 'm0')
  render(Availability)
  await fireEvent.submit(screen.getByRole('button', { name: 'Pause usual schedule' }).closest('form'))
  expect(app.data.templates.m0.pausedFrom).toBe(THIS_WEEK)
  expect(getCheckin(app.data, OPEN_WEEK, 'm0').paused).toBe(true)
})
