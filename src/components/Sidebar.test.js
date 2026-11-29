import { render, screen, within } from '@testing-library/svelte'
import { expect, test, vi } from 'vitest'
import { app } from '../lib/app.svelte.js'
import { createSeedState } from '../lib/seed.js'
import Sidebar from './Sidebar.svelte'

// An online player, not an officer.
vi.mock('../lib/remote/sync.svelte.js', () => ({
  canManage: () => false,
  remote: { guildId: 'test', status: 'saved' },
}))

test('a player sees the three member destinations and only the read-only Guild members tool', () => {
  app.data = createSeedState()
  render(Sidebar)
  const mine = screen.getByRole('navigation', { name: 'Member navigation' })
  for (const label of ['Raids', 'Schedule', 'Profile']) {
    expect(within(mine).getByRole('button', { name: label })).toBeTruthy()
  }
  const tools = screen.getByRole('navigation', { name: 'Guild tools' })
  expect(within(tools).getByRole('button', { name: 'Guild members' })).toBeTruthy()
  for (const label of ['Officer dashboard', 'Raid planner', 'Guild rosters', 'Guild settings']) {
    expect(screen.queryByRole('button', { name: label })).toBeNull()
  }
})
