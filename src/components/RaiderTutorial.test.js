import { fireEvent, render, screen, within } from '@testing-library/svelte'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'

vi.mock('../lib/remote/sync.svelte.js', () => ({
  remote: { guildId: null, status: 'saved', hasUnsavedDraft: false },
  canManage: () => true,
  flushOnlineChanges: vi.fn(async () => {}),
  refreshOnlineGuild: vi.fn(),
}))
const { app } = await import('../lib/app.svelte.js')
const { flushOnlineChanges } = await import('../lib/remote/sync.svelte.js')
const { localSave } = await import('../lib/save-status.svelte.js')
const { createSeedState, SEED_WEEK } = await import('../lib/seed.js')
const { readTutorial } = await import('../lib/raider-tutorial.js')
const { default: RaiderTutorial } = await import('./RaiderTutorial.svelte')
const scope = 'test-member'

beforeEach(() => {
  localStorage.clear()
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date('2026-09-28T12:00:00Z'))
  app.data = createSeedState()
  app.data.weeks = {}
  app.data.characters = app.data.characters.filter((c) => c.memberId !== 'm0')
  app.tutorialRequested = true
  app.view = 'characters'
  localSave.status = 'saved'
  flushOnlineChanges.mockReset().mockResolvedValue(undefined)
})
afterEach(() => vi.useRealTimers())

async function character() {
  await fireEvent.input(screen.getByLabelText('Character name'), { target: { value: 'Firstblade' } })
  await fireEvent.input(screen.getByLabelText('Realm'), { target: { value: 'Whitemane' } })
  await fireEvent.change(screen.getByLabelText('Specialization'), { target: { value: 'Arms' } })
  await fireEvent.submit(screen.getByRole('button', { name: 'Save my character & continue' }).closest('form'))
}

test('after the character, the last step sends the player to the paint grid for this week', async () => {
  app.data.currentWeek = '2026-09-14'
  render(RaiderTutorial, { scope })
  await character()
  await screen.findByRole('heading', { name: 'Set your availability' })
  expect(screen.getByText(/Now let’s set your availability for the week/)).toBeTruthy()
  expect(screen.queryByText(/practice/i)).toBeNull()
  const progress = screen.getByRole('list', { name: 'Tutorial progress' })
  expect(within(progress).getAllByRole('listitem')).toHaveLength(2)
  await fireEvent.click(screen.getByRole('button', { name: 'Set my availability' }))
  expect(app.view).toBe('availability')
  expect(app.data.currentWeek).toBe(SEED_WEEK)
  expect(readTutorial(scope)).toEqual({ status: 'complete', step: 1 })
  expect(screen.queryByRole('dialog')).toBeNull()
})

test('a failed save stays on the character step and can be retried without making duplicates', async () => {
  flushOnlineChanges.mockRejectedValueOnce(new Error('Connection interrupted'))
  render(RaiderTutorial, { scope })
  await character()
  expect((await screen.findByRole('alert')).textContent).toBe('Connection interrupted')
  expect(screen.getByRole('heading', { name: 'Add your raiding character' })).toBeTruthy()
  await fireEvent.click(screen.getByRole('button', { name: 'Continue' }))
  await screen.findByRole('heading', { name: 'Set your availability' })
  expect(app.data.characters.filter((c) => c.memberId === 'm0')).toHaveLength(1)
})

test('pausing keeps the saved character and resumes at availability after a remount', async () => {
  const first = render(RaiderTutorial, { scope })
  await character()
  await screen.findByRole('heading', { name: 'Set your availability' })
  await fireEvent.click(screen.getByRole('button', { name: 'Finish later' }))
  expect(readTutorial(scope)).toEqual({ status: 'paused', step: 1 })
  first.unmount()
  render(RaiderTutorial, { scope })
  expect(screen.queryByRole('dialog')).toBeNull()
  app.tutorialRequested = true
  await screen.findByRole('heading', { name: 'Set your availability' })
  expect(screen.queryByLabelText('Character name')).toBeNull()
})

test('a new guild scope does not inherit an active tutorial', async () => {
  const first = render(RaiderTutorial, { scope })
  await character()
  await screen.findByRole('heading', { name: 'Set your availability' })
  first.unmount()
  render(RaiderTutorial, { scope: 'another-guild' })
  expect(screen.queryByRole('dialog')).toBeNull()
})
