import { fireEvent, render, screen } from '@testing-library/svelte'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { app } from '../lib/app.svelte.js'
import { display } from '../lib/display.svelte.js'
import { createSeedState, SEED_WEEK } from '../lib/seed.js'
import { getCheckin, pauseAvailabilityTemplate, saveAvailabilityTemplate } from '../lib/model.js'
import { slotWindow } from '../lib/grid.js'
import UsualScheduleEditor from './UsualScheduleEditor.svelte'

vi.mock('../lib/remote/sync.svelte.js', () => ({ canManage: () => false, remote: { guildId: 'g1' } }))
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date('2026-09-28T12:00:00Z'))
  app.data = saveAvailabilityTemplate(createSeedState(), SEED_WEEK, 'm0')
  app.data.settings.checkinDeadline = null
  display.localTime = false
})
afterEach(() => {
  vi.useRealTimers()
  display.localTime = true
})
const open = (props = {}) =>
  render(UsualScheduleEditor, { open: true, memberId: 'm0', onclose: vi.fn(), ...props })
async function addMonday(week = SEED_WEEK) {
  const interval = slotWindow(week, 0, 0, 2, app.data.guild)
  await fireEvent.change(screen.getByLabelText('Mon from'), { target: { value: String(interval.start) } })
  await fireEvent.change(screen.getByLabelText('Mon until'), { target: { value: String(interval.end) } })
  await fireEvent.click(screen.getByRole('button', { name: 'Add times for Mon' }))
}
test('canceling a draft leaves both the template and current-week answers untouched', async () => {
  const before = app.data
  open()
  await addMonday()
  await fireEvent.click(screen.getByRole('button', { name: 'Cancel' }))
  expect(app.data).toBe(before)
})
test('saving a usual schedule changes future inherited weeks without rewriting explicit weekly answers', async () => {
  const before = getCheckin(app.data, SEED_WEEK, 'm0')
  const slots = [...app.data.templates.m0.slots]
  open()
  await addMonday()
  await fireEvent.click(screen.getByRole('button', { name: 'Save usual schedule' }))
  expect(getCheckin(app.data, SEED_WEEK, 'm0')).toEqual(before)
  expect(app.data.templates.m0.slots).toEqual(expect.arrayContaining([...slots, 0, 1]))
})
test('the usual schedule can be painted and saved as a draft', async () => {
  const originalSlots = [...app.data.templates.m0.slots]
  open({ editor: 'grid' })
  expect(screen.getByRole('group', { name: 'Usual schedule editor' })).toBeTruthy()
  expect(screen.getByRole('button', { name: 'Paint grid' }).getAttribute('aria-pressed')).toBe('true')
  await fireEvent.click(screen.getByRole('button', { name: /Mark Mon.*unavailable|Mark Mon.*available/ }))
  await fireEvent.click(screen.getByRole('button', { name: 'Enter times' }))
  await fireEvent.click(screen.getByRole('button', { name: 'Paint grid' }))
  await fireEvent.click(screen.getByRole('button', { name: 'Save usual schedule' }))
  expect(app.data.templates.m0.slots).not.toEqual(originalSlots)
})
test('a closed weekly deadline starts usual-schedule changes next week', async () => {
  app.data.settings.checkinDeadline = { day: 0, minutes: 0 }
  open()
  expect(screen.getByText(/Repeats from Oct 5/)).toBeTruthy()
  await addMonday('2026-10-05')
  await fireEvent.click(screen.getByRole('button', { name: 'Save usual schedule' }))
  expect(app.data.templates.m0.fromWeek).toBe('2026-10-05')
  expect(app.data.templates.m0.previous.fromWeek).toBe(SEED_WEEK)
})
test('background guild updates do not erase the open draft', async () => {
  open()
  await addMonday()
  app.data = { ...app.data, guild: { ...app.data.guild, name: 'Updated guild name' } }
  await fireEvent.click(screen.getByRole('button', { name: 'Save usual schedule' }))
  expect(app.data.templates.m0.slots).toEqual(expect.arrayContaining([0, 1]))
  expect(app.data.guild.name).toBe('Updated guild name')
})

test('editing a paused schedule preserves its stored times and only resumes when saved', async () => {
  app.data = pauseAvailabilityTemplate(app.data, 'm0', SEED_WEEK).state
  const before = app.data
  const slots = [...app.data.templates.m0.slots]
  const weekly = getCheckin(app.data, SEED_WEEK, 'm0')
  open()
  expect(app.data).toBe(before)
  await fireEvent.click(screen.getByRole('button', { name: 'Save usual schedule' }))
  expect(app.data.templates.m0.slots).toEqual(slots)
  expect(app.data.templates.m0.pausedFrom).toBeUndefined()
  expect(getCheckin(app.data, SEED_WEEK, 'm0')).toEqual(weekly)
})
