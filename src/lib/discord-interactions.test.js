// @vitest-environment node
import { beforeAll, describe, expect, it, vi } from 'vitest'
import { Buffer } from 'node:buffer'
import { webcrypto } from 'node:crypto'
import {
  handleDiscordInteraction,
  parseRosterUpdate,
  parseStandbyChoice,
  rosterComponents,
  rosterReply,
  signupReply,
  verifyDiscordSignature,
} from '../../supabase/functions/_shared/discord-interactions.js'
import { deliverMessages } from '../../supabase/functions/_shared/raid-service-core.js'

const APP = '123456789012345678'
const USER = '223456789012345678'
const CHANNEL = '323456789012345678'
const SERVER = '423456789012345678'
const MESSAGE = '523456789012345678'
const JOB = '00000000-0000-4000-8000-000000000001'
const NOW = 1792000000000
let keys, publicKey
const hex = (bytes) => Buffer.from(bytes).toString('hex')
beforeAll(async () => {
  keys = await webcrypto.subtle.generateKey('Ed25519', true, ['sign', 'verify'])
  publicKey = hex(await webcrypto.subtle.exportKey('raw', keys.publicKey))
})
async function signed(body, timestamp = String(NOW / 1000)) {
  const raw = typeof body === 'string' ? body : JSON.stringify(body)
  const signature = hex(
    await webcrypto.subtle.sign('Ed25519', keys.privateKey, new TextEncoder().encode(timestamp + raw)),
  )
  return new Request('https://test/functions/v1/raid-interactions', {
    method: 'POST',
    body: raw,
    headers: { 'x-signature-ed25519': signature, 'x-signature-timestamp': timestamp },
  })
}
const click = (overrides = {}) => ({
  id: '623456789012345678',
  application_id: APP,
  type: 3,
  token: 'valid_interaction_token',
  guild_id: SERVER,
  channel_id: CHANNEL,
  member: { user: { id: USER } },
  message: { id: MESSAGE, author: { id: APP, bot: true } },
  data: { component_type: 2, custom_id: `wtr:${JOB}:2:confirmed` },
  ...overrides,
})
describe('signed Discord responses', () => {
  it('verifies timestamp plus exact body and rejects stale, malformed and tampered requests', async () => {
    const request = await signed({ type: 1, application_id: APP })
    const raw = await request.text()
    const args = {
      publicKey,
      signature: request.headers.get('x-signature-ed25519'),
      timestamp: request.headers.get('x-signature-timestamp'),
      body: raw,
      now: NOW,
    }
    expect(await verifyDiscordSignature(args)).toBe(true)
    expect(await verifyDiscordSignature({ ...args, body: raw + ' ' })).toBe(false)
    expect(await verifyDiscordSignature({ ...args, now: NOW + 301000 })).toBe(false)
    expect(await verifyDiscordSignature({ ...args, now: NOW - 301000 })).toBe(false)
    expect(await verifyDiscordSignature({ ...args, signature: 'zz'.repeat(64) })).toBe(false)
  })
  it('requires signatures for PING and rejects another application before scheduling any work', async () => {
    const schedule = vi.fn()
    const config = { publicKey, applicationId: APP, now: NOW, schedule }
    expect(
      await (await handleDiscordInteraction(await signed({ type: 1, application_id: APP }), config)).json(),
    ).toEqual({ type: 1 })
    expect(
      (await handleDiscordInteraction(new Request('https://test', { method: 'POST', body: '{}' }), config))
        .status,
    ).toBe(401)
    expect(
      (await handleDiscordInteraction(await signed(click({ application_id: USER })), config)).status,
    ).toBe(401)
    expect(schedule).not.toHaveBeenCalled()
  })
  it.each(['confirmed', 'tentative', 'unavailable'])(
    'saves %s with signed identity and acknowledges it privately',
    async (status) => {
      const work = []
      const rpc = vi.fn().mockResolvedValue({ outcome: 'saved', status })
      const followup = vi.fn()
      const response = await handleDiscordInteraction(
        await signed(click({ data: { component_type: 2, custom_id: `wtr:${JOB}:2:${status}` } })),
        {
          publicKey,
          applicationId: APP,
          now: NOW,
          rpc,
          followup,
          schedule: (promise) => work.push(promise),
        },
      )
      expect(await response.json()).toEqual({ type: 5, data: { flags: 64 } })
      await Promise.all(work)
      expect(rpc).toHaveBeenCalledWith('respond_to_discord_raid', {
        p_interaction_id: '623456789012345678',
        p_discord_id: USER,
        p_discord_guild_id: SERVER,
        p_channel_id: CHANNEL,
        p_message_id: MESSAGE,
        p_delivery_id: JOB,
        p_version: 2,
        p_status: status,
      })
      expect(followup).toHaveBeenCalledWith(
        expect.any(Object),
        expect.stringMatching(
          { confirmed: /confirmed/i, tentative: /tentative.*unsure/i, unavailable: /can't attend/i }[status],
        ),
      )
    },
  )
  it('rejects DM, non-bot messages and malformed components without touching storage', async () => {
    const rpc = vi.fn(),
      schedule = vi.fn()
    for (const payload of [
      click({ guild_id: null }),
      click({ member: null }),
      click({ message: { id: MESSAGE, author: { id: USER } } }),
      click({ data: { component_type: 2, custom_id: `wtr:${JOB}:2:delete` } }),
    ]) {
      const response = await handleDiscordInteraction(await signed(payload), {
        publicKey,
        applicationId: APP,
        now: NOW,
        rpc,
        schedule,
      })
      expect(response.status).toBe(400)
    }
    expect(rpc).not.toHaveBeenCalled()
    expect(schedule).not.toHaveBeenCalled()
  })
  it('offers character setup privately when a member has no characters', () => {
    const message = rosterReply(
      { outcome: 'no-characters', guildId: JOB },
      {},
      'https://whentoraid.example/app/',
    )
    expect(message.content).toMatch(/Add a character/)
    expect(message.components[0].components[0].url).toBe(
      `https://whentoraid.example/app/?guild=${JOB}#/characters`,
    )
    expect(
      signupReply({ outcome: 'no-characters' }, {}, 'https://whentoraid.example/app/').components[0]
        .components[0].url,
    ).toBe('https://whentoraid.example/app/#/characters')
  })
  it('tells someone who never logged in to log in first, with a link and the button to press again', () => {
    const roster = rosterReply(
      { outcome: 'not-member', guildId: JOB },
      { p_status: 'tentative' },
      'https://whentoraid.example/app/',
    )
    expect(roster.content).toMatch(/^🔒 \*\*Log in to WhenToRaid first\. Nothing was saved\.\*\*/)
    expect(roster.content).toContain('press **Tentative** again')
    expect(roster.components[0].components[0]).toMatchObject({
      label: 'Log in to WhenToRaid',
      url: `https://whentoraid.example/app/?guild=${JOB}#/characters`,
    })
    const signup = signupReply(
      { outcome: 'not-member', guildName: 'Guild' },
      { p_status: 'late' },
      'https://whentoraid.example/app/',
    )
    expect(signup.content).toContain('press **Late** again')
    expect(signup.components[0].components[0].label).toBe('Log in to WhenToRaid')
  })
  it('binds a joining player’s character choice to the signed post', () => {
    const args = { p_delivery_id: JOB, p_message_id: MESSAGE, p_version: 2 }
    const message = rosterReply(
      {
        outcome: 'choose',
        characters: [{ id: 'c-main', name: 'Oak', class: 'Warrior', spec: 'Protection' }],
      },
      args,
    )
    expect(message.components[0].components[0].custom_id).toBe(`wtb:${JOB}:${MESSAGE}:2`)
    expect(message.content).toBe('Which character are you bringing to this raid?')
    expect(
      parseStandbyChoice(
        click({
          data: { component_type: 3, custom_id: `wtb:${JOB}:${MESSAGE}:2`, values: ['c-main'] },
        }),
        APP,
      ),
    ).toMatchObject({
      p_message_id: MESSAGE,
      p_delivery_id: JOB,
      p_version: 2,
      p_status: 'confirmed',
      p_character_id: 'c-main',
    })
    expect(rosterReply({ outcome: 'standby', raidName: 'Raid', character: 'Oak' })).toMatch(/backup/)
  })
  it('lets a confirmed player change from Shadow to Discipline on the roster itself', () => {
    const message = rosterReply(
      {
        outcome: 'saved',
        status: 'confirmed',
        raidName: 'Ten',
        character: 'Priest',
        spec: 'Shadow',
        role: 'DPS',
        specs: [
          { spec: 'Shadow', role: 'DPS' },
          { spec: 'Discipline', role: 'Healer' },
        ],
      },
      { p_delivery_id: JOB, p_message_id: MESSAGE },
    )
    expect(message.content).toContain('Priest · Shadow · DPS')
    const menu = message.components[0].components[0]
    expect(menu.custom_id).toBe(`wtp:${JOB}:${MESSAGE}`)
    expect(menu.options).toContainEqual({ label: 'Discipline · Healer', value: 'Discipline|Healer' })
  })
  it('replaces the private standby picker after a character is saved', async () => {
    const work = []
    const followup = vi.fn()
    const refresh = vi.fn()
    const rpc = vi.fn().mockResolvedValue({
      outcome: 'standby',
      raidName: 'Raid',
      character: 'Oak',
      guildId: JOB,
    })
    const response = await handleDiscordInteraction(
      await signed(
        click({
          data: { component_type: 3, custom_id: `wtb:${JOB}:${MESSAGE}:2`, values: ['c-main'] },
        }),
      ),
      {
        publicKey,
        applicationId: APP,
        now: NOW,
        rpc,
        followup,
        refresh,
        schedule: (promise) => work.push(promise),
      },
    )
    expect(await response.json()).toEqual({ type: 6 })
    await Promise.all(work)
    expect(followup).toHaveBeenCalledWith(expect.any(Object), {
      content: expect.stringContaining('backup'),
      components: [],
    })
    expect(refresh).toHaveBeenCalledWith(JOB)
  })
})
describe('private officer roster updates', () => {
  const officerClick = () =>
    click({
      member: { user: { id: USER }, roles: ['723456789012345678'] },
      message: { id: MESSAGE, author: { id: APP, bot: true }, flags: 64 },
      data: { component_type: 2, custom_id: `wtu:${JOB}:2` },
    })
  it('accepts only private bot controls and takes officer roles from the signed member', () => {
    expect(parseRosterUpdate(officerClick(), APP)).toMatchObject({
      p_discord_id: USER,
      p_delivery_id: JOB,
      p_version: 2,
      p_role_ids: ['723456789012345678'],
    })
    for (const payload of [
      { ...officerClick(), message: { id: MESSAGE, author: { id: APP }, flags: 0 } },
      { ...officerClick(), message: { id: MESSAGE, author: { id: USER }, flags: 64 } },
      { ...officerClick(), member: null },
      { ...officerClick(), data: { component_type: 2, custom_id: `wtu:${JOB}:oops` } },
    ])
      expect(parseRosterUpdate(payload, APP)).toBeNull()
  })
  it.each([
    ['updated', 'sent', /Recovered 2 missed confirmations/],
    ['updated', 'retrying', /queued to refresh/],
    ['forbidden', null, /Only members with a configured Discord officer role/],
    ['stale', null, /roster changed/i],
    ['duplicate', null, /already processed/],
  ])('handles %s with refresh status %s privately', async (outcome, status, notice) => {
    const work = [],
      followup = vi.fn(),
      refresh = vi.fn().mockResolvedValue([{ id: JOB, status }])
    const rpc = vi.fn().mockResolvedValue({ outcome, guildId: JOB, recovered: 2, confirmed: 7 })
    const response = await handleDiscordInteraction(await signed(officerClick()), {
      publicKey,
      applicationId: APP,
      now: NOW,
      rpc,
      followup,
      refresh,
      schedule: (promise) => work.push(promise),
    })
    expect(await response.json()).toEqual({ type: 5, data: { flags: 64 } })
    await Promise.all(work)
    expect(rpc).toHaveBeenCalledWith('update_roster_from_discord', parseRosterUpdate(officerClick(), APP))
    expect(rpc.mock.calls.some(([name]) => name === 'respond_to_discord_raid')).toBe(false)
    expect(followup).toHaveBeenCalledWith(expect.any(Object), expect.stringMatching(notice))
    expect(refresh).toHaveBeenCalledTimes(outcome === 'updated' ? 1 : 0)
  })
})

describe('application-authored roster posts', () => {
  const job = { id: JOB, version: 2, guild_id: JOB, week: '2026-10-12', raid_id: 'raid-20', payload: {} }
  it('keeps public response buttons and omits both View Roster and officer update controls', () => {
    const [row, shortcuts] = rosterComponents(job, 'https://whentoraid.example/app/')
    expect(shortcuts.components.map((c) => [c.label, c.custom_id])).toEqual([
      ['My characters', 'wtv:characters'],
      ['My availability', 'wtv:availability'],
    ])
    expect(row.components.map((c) => c.label)).toEqual(['Confirm', 'Tentative', "Can't attend"])
    expect(row.components[1]).toMatchObject({ style: 2, custom_id: `wtr:${JOB}:2:tentative` })
    expect(row.components[0].custom_id).toBe(`wtr:${JOB}:2:confirmed`)
    expect(row.components[0].custom_id.length).toBeLessThanOrEqual(100)
    expect(row.components).toHaveLength(3)
    expect(rosterComponents({ ...job, payload: { cancelled: true } }, 'https://whentoraid.example')).toEqual(
      [],
    )
    expect(rosterComponents({ ...job, payload: { withdrawn: true } }, 'https://whentoraid.example')).toEqual(
      [],
    )
    expect(() => rosterComponents(job, 'http://evil.example')).toThrow(/HTTPS/)
  })
  it('posts and updates bot messages using the bot endpoint, clearing obsolete controls without repinging', async () => {
    const calls = [],
      checkpoint = vi.fn()
    const fetchFn = vi.fn(async (url, init) => {
      calls.push({ url, ...init })
      return new Response(JSON.stringify({ id: MESSAGE }), { status: 200 })
    })
    const target = { type: 'bot', channelId: CHANNEL, token: 'server-secret' }
    await deliverMessages(target, ['Roster'], [], {
      fetchFn,
      checkpoint,
      components: rosterComponents(job, 'https://example.com'),
      mentionIds: [USER],
    })
    await deliverMessages(target, ['Cancelled'], [MESSAGE], {
      fetchFn,
      checkpoint,
      components: [],
      mentionIds: [USER],
    })
    expect(calls[0].url).toBe(`https://discord.com/api/v10/channels/${CHANNEL}/messages`)
    expect(calls[0].headers.Authorization).toBe('Bot server-secret')
    expect(JSON.parse(calls[0].body).components[0].components).toHaveLength(3)
    expect(calls[1].method).toBe('PATCH')
    expect(JSON.parse(calls[1].body)).toMatchObject({ components: [], allowed_mentions: { users: [] } })
    expect(checkpoint).toHaveBeenCalledWith([MESSAGE])
  })
})
