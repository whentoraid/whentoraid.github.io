import { fireEvent, render, screen } from '@testing-library/svelte'
import { beforeEach, expect, test, vi } from 'vitest'

vi.mock('../lib/remote/sync.svelte.js', () => ({
  remote: { guildId: 'guild-1', officer: false, status: 'saved', hasUnsavedDraft: false },
  canManage: () => false,
  flushOnlineChanges: vi.fn(async () => {}),
}))
const { app } = await import('../lib/app.svelte.js')
const { remote } = await import('../lib/remote/sync.svelte.js')
const { createSeedState } = await import('../lib/seed.js')
const { default: WeeklyQuest } = await import('./WeeklyQuest.svelte')

const QUEST = { name: /New quest: Set your availability/ }

beforeEach(() => {
  localStorage.clear()
  remote.officer = false
  app.tutorialRequested = false
  app.view = 'home'
  app.data = { ...createSeedState(), weeks: {}, templates: {} }
})

test('a member who has not answered this week gets the quest, and accepting opens the paint grid', async () => {
  render(WeeklyQuest, { scope: 'member' })
  expect(screen.getByRole('dialog', QUEST)).toBeTruthy()
  expect(screen.getByRole('heading', { name: 'Set your availability for the week' })).toBeTruthy()
  await fireEvent.click(screen.getByRole('button', { name: 'Accept quest' }))
  expect(app.view).toBe('availability')
  expect(screen.queryByRole('dialog', QUEST)).toBeNull()
})

test('“Not now” closes the quest for this visit even after leaving the grid', async () => {
  render(WeeklyQuest, { scope: 'member' })
  await fireEvent.click(screen.getByRole('button', { name: 'Not now' }))
  expect(screen.queryByRole('dialog', QUEST)).toBeNull()
  app.view = 'characters'
  await Promise.resolve()
  expect(screen.queryByRole('dialog', QUEST)).toBeNull()
})

test('officers never see it', () => {
  remote.officer = true
  render(WeeklyQuest, { scope: 'officer' })
  expect(screen.queryByRole('dialog', QUEST)).toBeNull()
})

test('it waits while the raider tutorial is running', () => {
  app.tutorialRequested = true
  render(WeeklyQuest, { scope: 'member' })
  expect(screen.queryByRole('dialog', QUEST)).toBeNull()
})
