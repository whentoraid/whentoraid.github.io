import { fireEvent, render, screen, within } from '@testing-library/svelte'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'

vi.mock('../lib/remote/sync.svelte.js', () => ({
  remote: { guildId: 'guild-1', officer: false, status: 'saved', hasUnsavedDraft: false },
  flushOnlineChanges: vi.fn(async () => {}),
}))
const { app } = await import('../lib/app.svelte.js')
const { flushOnlineChanges, remote } = await import('../lib/remote/sync.svelte.js')
const { IDLE_SAVE_PROMPT_MS } = await import('../lib/weekly-quest.js')
const { default: ScheduleSaveBar } = await import('./ScheduleSaveBar.svelte')

const WEEK = '2026-09-29'

beforeEach(() => {
  remote.status = 'saved'
  app.view = 'availability'
  flushOnlineChanges.mockReset().mockResolvedValue(undefined)
})
afterEach(() => vi.useRealTimers())

test('saving waits for the save to finish, then shows quest complete', async () => {
  const { rerender } = render(ScheduleSaveBar, { edits: 0, answered: false, weekIso: WEEK })
  await rerender({ edits: 1, answered: true, weekIso: WEEK })
  await fireEvent.click(screen.getByRole('button', { name: 'Save my schedule' }))
  expect(flushOnlineChanges).toHaveBeenCalled()
  const done = await screen.findByRole('dialog', { name: 'Quest complete' })
  expect(within(done).getByText(/is saved online/)).toBeTruthy()
  await fireEvent.click(within(done).getByRole('button', { name: 'Keep editing' }))
  expect(screen.getByRole('button', { name: '✓ Schedule saved' })).toBeTruthy()
})

test('nothing painted yet: saving explains what to do instead of pretending', async () => {
  render(ScheduleSaveBar, { edits: 0, answered: false, weekIso: WEEK })
  await fireEvent.click(screen.getByRole('button', { name: 'Save my schedule' }))
  expect(screen.getByText(/Paint at least one time on the grid first/)).toBeTruthy()
  expect(flushOnlineChanges).not.toHaveBeenCalled()
})

test('a failed save says so and does not show quest complete', async () => {
  render(ScheduleSaveBar, { edits: 0, answered: true, weekIso: WEEK })
  remote.status = 'error'
  await fireEvent.click(screen.getByRole('button', { name: /Schedule saved|Save my schedule/ }))
  expect(await screen.findByText(/did not save/)).toBeTruthy()
  expect(screen.queryByRole('dialog', { name: 'Quest complete' })).toBeNull()
})

test('pausing after painting asks to save or continue, once per pause', async () => {
  vi.useFakeTimers()
  const { rerender } = render(ScheduleSaveBar, { edits: 0, answered: true, weekIso: WEEK })
  await rerender({ edits: 3, answered: true, weekIso: WEEK })
  await vi.advanceTimersByTimeAsync(IDLE_SAVE_PROMPT_MS - 1000)
  expect(screen.queryByRole('dialog', { name: 'Save your schedule?' })).toBeNull()
  await vi.advanceTimersByTimeAsync(1000)
  const prompt = screen.getByRole('dialog', { name: 'Save your schedule?' })
  await fireEvent.click(within(prompt).getByRole('button', { name: 'Continue painting' }))
  await vi.advanceTimersByTimeAsync(IDLE_SAVE_PROMPT_MS * 2)
  expect(screen.queryByRole('dialog', { name: 'Save your schedule?' })).toBeNull()

  await rerender({ edits: 4, answered: true, weekIso: WEEK })
  await vi.advanceTimersByTimeAsync(IDLE_SAVE_PROMPT_MS)
  const again = screen.getByRole('dialog', { name: 'Save your schedule?' })
  await fireEvent.click(within(again).getByRole('button', { name: 'Save my schedule' }))
  expect(await screen.findByRole('dialog', { name: 'Quest complete' })).toBeTruthy()
})
