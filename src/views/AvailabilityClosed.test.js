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

// The week of Oct 5 closed on Wednesday Oct 7, 6 pm Los Angeles time (Oct 8, 01:00 UTC).
const CLOSED_WEEK = '2026-10-05'
const OPEN_WEEK = '2026-10-12'

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(Date.UTC(2026, 9, 8, 2, 0))
})

afterEach(() => vi.useRealTimers())

test('after the deadline a player sees the week but cannot change it', () => {
  app.data = setCurrentWeek(createSeedState(), CLOSED_WEEK)
  const { container } = render(Availability)
  expect(screen.getByText(/Check-ins for this week closed at the deadline/)).toBeTruthy()
  expect(container.querySelector('.availability-times').inert).toBe(true)
  expect(container.querySelector('fieldset').disabled).toBe(true)
})

test('a week whose deadline is ahead stays editable', () => {
  app.data = setCurrentWeek(createSeedState(), OPEN_WEEK)
  const { container } = render(Availability)
  expect(screen.queryByText(/closed at the deadline/)).toBeNull()
  const scope = container.querySelector('.edit-scope').textContent
  expect(scope).toContain(formatWeekRange(OPEN_WEEK))
  expect(scope).toContain('This week only')
  // Players read the deadline in their own timezone by default.
  const due = formatDeadline(deadlineUtc(app.data, OPEN_WEEK), viewerZone)
  expect(screen.getByText(/Answer by/).textContent).toContain(due)
  expect(container.querySelector('.availability-times').inert).toBeFalsy()
  expect(container.querySelector('fieldset').disabled).toBe(false)
})

test('a closed weekly editor still lets a member pause the usual schedule from next week', async () => {
  app.data = setCurrentWeek(createSeedState(), CLOSED_WEEK)
  app.data = saveAvailabilityTemplate(app.data, CLOSED_WEEK, 'm0')
  const closedAnswer = getCheckin(app.data, CLOSED_WEEK, 'm0')
  const { container } = render(Availability)
  const pause = screen.getByRole('region', { name: 'Pause whole weeks' })
  expect(pause.closest('[inert]')).toBeNull()
  expect(container.querySelector('.availability-times').inert).toBe(true)
  await fireEvent.submit(screen.getByRole('button', { name: 'Pause usual schedule' }).closest('form'))
  expect(app.data.templates.m0.pausedFrom).toBe(OPEN_WEEK)
  expect(getCheckin(app.data, CLOSED_WEEK, 'm0')).toEqual(closedAnswer)
  expect(getCheckin(app.data, OPEN_WEEK, 'm0').paused).toBe(true)
})
