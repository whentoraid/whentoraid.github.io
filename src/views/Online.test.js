import { fireEvent, render, screen, within } from '@testing-library/svelte'
import { afterEach, beforeEach, describe, expect, test } from 'vitest'
import App from '../App.svelte'
import { app } from '../lib/app.svelte.js'
import { remote } from '../lib/remote/sync.svelte.js'
import { discordChannel } from '../lib/discord-channel.svelte.js'
import { createSeedState } from '../lib/seed.js'

/** A signed-in player in an online guild who is not an officer. */
describe('online guild, as a player', () => {
  beforeEach(() => {
    localStorage.clear()
    app.data = createSeedState()
    app.view = 'planner'
    Object.assign(remote, { guildId: 'guild-1', memberId: app.data.members[3].id, officer: false })
    app.data = { ...app.data, currentMemberId: remote.memberId }
  })

  afterEach(() => {
    Object.assign(remote, { guildId: null, memberId: null, officer: false })
    Object.assign(discordChannel, { guildKey: null, loaded: false, channelId: '', webhookUrl: '' })
  })

  test('players see only the published roster, without editing controls', () => {
    const before = app.data
    render(App)
    expect(screen.queryByRole('button', { name: /Rebuild roster/ })).toBeNull()
    expect(screen.queryByRole('button', { name: /Publish/ })).toBeNull()
    expect(screen.getByText(/Viewing the published roster/)).toBeTruthy()
    expect(app.data).toBe(before)
  })

  test('players are not offered managing the guild or acting as others', () => {
    app.view = 'members'
    render(App)
    expect(screen.queryByRole('button', { name: '+ Add player' })).toBeNull()
    expect(screen.queryByRole('button', { name: /^Edit / })).toBeNull()
    expect(screen.queryByRole('button', { name: 'Act as' })).toBeNull()
    expect(screen.queryByLabelText(/Acting as|Editing as/)).toBeNull()
  })

  test('nothing is written to browser storage', () => {
    render(App)
    expect(localStorage.getItem('whentoraid-v3')).toBeNull()
  })

  test('a player opens Guild members read-only and can view a guildmate’s profile', async () => {
    app.view = 'members'
    render(App)
    expect(screen.getByRole('heading', { level: 1, name: 'Guild members' })).toBeTruthy()
    expect(screen.queryByRole('button', { name: '+ Add player' })).toBeNull()
    expect(screen.queryByRole('button', { name: /^Edit / })).toBeNull()
    const guildmate = app.data.members.find((m) => m.id !== app.data.currentMemberId)
    await fireEvent.click(screen.getByRole('button', { name: `View ${guildmate.name}’s profile` }))
    const dialog = screen.getByRole('dialog', { name: `${guildmate.name}’s profile` })
    expect(within(dialog).getByRole('heading', { name: 'Characters' })).toBeTruthy()
    expect(within(dialog).getByRole('heading', { name: 'Recent raids' })).toBeTruthy()
    expect(within(dialog).queryByRole('textbox')).toBeNull()
  })

  test.each(['settings', 'officer'])('a player opening %s by URL is pointed back to Raids', async (view) => {
    app.view = view
    render(App)
    expect(screen.getByRole('heading', { level: 1, name: 'This page is for officers' })).toBeTruthy()
    expect(screen.queryByRole('button', { name: 'Save settings' })).toBeNull()
    await fireEvent.click(screen.getByRole('button', { name: 'Go to Raids' }))
    expect(app.view).toBe('home')
  })

  test('officers keep every control', () => {
    remote.officer = true
    app.view = 'members'
    render(App)
    expect(screen.getByRole('button', { name: '+ Add player' })).toBeTruthy()
  })

  test('officers fill in only their own week while editing as others is set aside', () => {
    remote.officer = true
    app.view = 'members'
    render(App)
    expect(screen.queryByLabelText('Editing as')).toBeNull()
    expect(screen.queryByRole('button', { name: 'Act as' })).toBeNull()
  })

  test('a bot-only guild can reach automatic Discord sign-up settings', () => {
    remote.officer = true
    app.view = 'settings'
    Object.assign(discordChannel, {
      guildKey: 'guild-1',
      loaded: true,
      channelId: '800000000000000001',
      webhookUrl: '',
    })
    render(App)
    expect(screen.getByRole('heading', { name: 'Discord sign-ups and reminders' })).toBeTruthy()
    expect(screen.getByRole('button', { name: 'Set a weekly raid time' })).toBeTruthy()
  })
})
