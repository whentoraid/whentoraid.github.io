import { describe, expect, it } from 'vitest'
import { briefingLines, rosterMessages } from '../../supabase/functions/_shared/roster-post.js'

const START = 1792000800000
const ID = (n) => `1${String(n).padStart(17, '0')}`
const roster = (overrides = {}) => ({
  guildName: 'Raid Test Client',
  raidName: '10-player Raid 1',
  start: START,
  targets: [1, 2, 7],
  cancelled: false,
  withdrawn: false,
  team: [
    {
      name: 'Skoogerino',
      player: 'Skooger',
      class: 'Rogue',
      spec: 'Combat',
      role: 'DPS',
      discordId: ID(1),
      response: 'confirmed',
    },
    {
      name: 'Tankus',
      player: 'Tankus',
      class: 'Warrior',
      spec: 'Protection',
      role: 'Tank',
      discordId: ID(2),
      response: 'confirmed',
    },
  ],
  ...overrides,
})

describe('roster card', () => {
  it('shows raid details and two-column sections with a separate melee/ranged breakdown', () => {
    const [message] = rosterMessages(roster())
    const [embed] = message.embeds
    expect(embed.author.name).toBe('Raid Test Client')
    expect(embed.title).toBe('10-player Raid 1')
    expect(embed.timestamp).toBe(new Date(START).toISOString())
    expect(embed.description).toContain(`<t:${START / 1000}:F>`)
    expect(embed.description).toContain(
      '🛡️ Tanks **1**/1 · 💚 Healers **0**/2 · ⚔️ DPS **1**/7 · **2** rostered',
    )
    expect(embed.description).toContain('**Still needed:** 2 healers, 6 DPS')
    const fields = Object.fromEntries(embed.fields.map((field) => [field.name, field.value]))
    expect(fields['🛡️ Tanks (1/1)']).toBe('`1` 🟫 **Tankus**')
    expect(fields['💚 Healers (0/2)']).toBe('None')
    expect(fields['⚔️ Melee DPS (1)']).toBe('`2` 🟨 **Skoogerino** (Skooger)')
    expect(fields['🏹 Ranged DPS (0)']).toBe('None')
    expect(embed.fields.map(({ name, inline }) => [name, inline])).toEqual([
      ['🛡️ Tanks (1/1)', true],
      ['💚 Healers (0/2)', true],
      ['​', false],
      ['⚔️ Melee DPS (1)', true],
      ['🏹 Ranged DPS (0)', true],
    ])
    expect(embed.description).toContain('⚔️ Melee DPS **1** · 🏹 Ranged DPS **0**')
    expect(embed.footer.text).toContain('Tentative')
  })

  it('pings raiders in the message text, since Discord never pings from an embed', () => {
    const [message] = rosterMessages(roster(), [ID(1), ID(2), 'not-an-id'])
    expect(message.content).toBe(`**Raiders:** <@${ID(1)}> <@${ID(2)}>`)
    expect(rosterMessages(roster())[0].content).toBe('')
  })

  it('keeps the ping line inside Discord’s message limit', () => {
    const ids = Array.from({ length: 100 }, (_, i) => ID(i + 1))
    const [message] = rosterMessages(roster(), ids)
    expect(message.content.length).toBeLessThanOrEqual(2000)
  })

  it('says when every role target is filled', () => {
    const [message] = rosterMessages(roster({ targets: [1, 0, 1] }))
    expect(message.embeds[0].description).toContain('All role targets filled.')
  })

  it('shows a withdrawn or cancelled roster without names or pings', () => {
    for (const [overrides, text] of [
      [{ withdrawn: true }, 'This roster has been withdrawn. Await a new published roster.'],
      [{ cancelled: true }, 'This raid has been cancelled.'],
    ]) {
      const messages = rosterMessages(roster(overrides), [ID(1)])
      expect(messages).toHaveLength(1)
      expect(messages[0].content).toBe('')
      expect(messages[0].embeds[0].description).toContain(text)
      expect(messages[0].embeds[0].fields ?? []).toHaveLength(0)
    }
  })

  it('escapes user-controlled names and never drops players from long rosters', () => {
    const team = Array.from({ length: 40 }, (_, i) => ({
      name: `[Free nitro](https://evil.example) ${'N'.repeat(60)}${i}`,
      role: 'DPS',
      class: 'Priest',
      spec: 'Shadow',
    }))
    const messages = rosterMessages(roster({ guildName: '@everyone', raidName: '@here', team }), [], {
      specEmojis: { wtr_priest_shadow: ID(3) },
    })
    const text = JSON.stringify(messages)
    expect(text).not.toContain('](')
    expect(messages[0].embeds[0].title).not.toBe('@here')
    for (let i = 0; i < 40; i++) expect(text).toContain(`N${i}`)
    for (const {
      embeds: [embed],
    } of messages) {
      expect(embed.fields.every(({ value }) => value.length <= 1024)).toBe(true)
      const size = [
        embed.title,
        embed.author.name,
        embed.description,
        embed.footer.text,
        ...embed.fields.flatMap(({ name, value }) => [name, value]),
      ].reduce((sum, value) => sum + value.length, 0)
      expect(size).toBeLessThanOrEqual(6000)
    }
  })

  it('still renders payloads queued before targets, classes and specs were added', () => {
    const [message] = rosterMessages({
      guildName: 'Guild',
      raidName: 'Raid',
      start: START,
      team: [{ name: 'Old', role: 'DPS', response: 'confirmed' }],
    })
    expect(message.embeds[0].fields.find((field) => field.name.startsWith('❔ DPS')).value).toBe(
      '`1` ▫️ **Old**',
    )
  })

  it('rosters only players who confirmed or are tentative; the rest of the pick waits at the bottom', () => {
    const [message] = rosterMessages(
      roster({
        team: [
          { name: 'Kiwi', class: 'Priest', spec: 'Holy', role: 'Healer', response: 'confirmed' },
          { name: 'Shole', class: 'Mage', spec: 'Fire', role: 'DPS', response: 'tentative' },
          { name: 'Roast', class: 'Warrior', spec: 'Protection', role: 'Tank' },
          { name: 'Beef', class: 'Rogue', spec: 'Combat', role: 'DPS', response: null },
          { name: 'Gone', class: 'Druid', spec: 'Balance', role: 'DPS', response: 'unavailable' },
        ],
      }),
    )
    const [embed] = message.embeds
    const fields = Object.fromEntries(embed.fields.map((field) => [field.name, field.value]))
    expect(embed.description).toContain('**2** rostered')
    expect(embed.description).toContain('**Still needed:** 1 tank, 1 healer, 6 DPS')
    expect(embed.description).toContain('🕓 **2** possible raiders have not answered yet.')
    expect(fields['🛡️ Tanks (0/1)']).toBe('None')
    expect(fields['💚 Healers (1/2)']).toContain('**Kiwi**')
    expect(fields['🏹 Ranged DPS (1)']).toBe('`2` 🩵 **Shole** · tentative')
    expect(fields['🕓 Possible raiders (2)']).toBe('`1` 🟫 **Roast** · Tank\n\n`2` 🟨 **Beef** · DPS')
    expect(fields['❌ Can’t attend (1)']).toBe('Gone')
    const names = embed.fields.map((field) => field.name)
    // A blank full-width row sets each bottom section apart from the one above it.
    expect(names.slice(-4)).toEqual(['​', '🕓 Possible raiders (2)', '​', '❌ Can’t attend (1)'])
  })

  it('marks answers given on the website, never those pressed on the post', () => {
    const [message] = rosterMessages(
      roster({
        team: [
          { name: 'Web', class: 'Mage', spec: 'Fire', role: 'DPS', response: 'confirmed', via: 'web' },
          { name: 'Bot', class: 'Mage', spec: 'Fire', role: 'DPS', response: 'tentative', via: 'discord' },
          { name: 'Away', class: 'Rogue', spec: 'Combat', role: 'DPS', response: 'unavailable', via: 'web' },
        ],
      }),
    )
    const fields = Object.fromEntries(message.embeds[0].fields.map((field) => [field.name, field.value]))
    expect(fields['🏹 Ranged DPS (2)']).toBe('`1` 🩵 **Web** · via website\n\n`2` 🩵 **Bot** · tentative')
    expect(fields['❌ Can’t attend (1)']).toBe('Away · via website')
  })

  it('shows a freshly published pick as possible raiders only', () => {
    const [message] = rosterMessages(
      roster({ team: [{ name: 'Fresh', class: 'Mage', spec: 'Frost', role: 'DPS', response: null }] }),
    )
    const [embed] = message.embeds
    expect(embed.description).toContain('**0** rostered')
    expect(embed.description).toContain('🕓 **1** possible raider has not answered yet.')
    expect(embed.fields.find((field) => field.name === '🕓 Possible raiders (1)').value).toContain(
      '**Fresh**',
    )
  })

  it('places the actual spec icon beside the name, with blank lines between players', () => {
    const specEmojis = { wtr_priest_shadow: ID(3) }
    const messages = rosterMessages(
      roster({
        team: [
          { name: 'Skuggerino', class: 'Priest', spec: 'Shadow', role: 'DPS', response: 'confirmed' },
          { name: 'Second', class: 'Priest', spec: 'Shadow', role: 'DPS', response: 'confirmed' },
        ],
      }),
      [],
      { specEmojis },
    )
    const field = messages[0].embeds[0].fields.find((field) => field.name.startsWith('🏹'))
    expect(field.value).toBe(
      `\`1\` <:wtr_priest_shadow:${ID(3)}> **Skuggerino**\n\n\`2\` <:wtr_priest_shadow:${ID(3)}> **Second**`,
    )
    expect(field.value).not.toContain('⬜')
  })
  it('keeps roster and backup players in the native role fields without redundant spec text', () => {
    const [message] = rosterMessages(
      roster({
        team: [{ name: 'Tankus', class: 'Warrior', spec: 'Protection', role: 'Tank', response: 'confirmed' }],
        standby: [{ name: 'Oak', class: 'Priest', spec: 'Shadow', role: 'DPS' }],
      }),
    )
    const values = message.embeds[0].fields.map((field) => field.value).join('\n')
    expect(values).toContain('**Tankus**')
    expect(values).toContain('**Oak**')
    expect(values).not.toMatch(/Protection|Shadow/)
    expect(values).not.toContain('🟦')
    expect(message.embeds[0].image).toBeUndefined()
    expect(message.embeds[0].fields.some((field) => /backup|available/i.test(field.name))).toBe(false)
  })
})

describe('raid-day briefing on the roster card', () => {
  it('summarises the officer’s logistics under the start time', () => {
    const [message] = rosterMessages(
      roster({
        briefing: {
          assemblyMinutes: 15,
          location: 'Stormwind gates',
          voiceUrl: 'https://discord.gg/abc123',
          contact: 'Sam',
          notes: 'Bring *flasks*.',
          weekNote: 'Late pull',
        },
      }),
    )
    const description = message.embeds[0].description
    expect(description).toContain(`📍 Meet <t:${START / 1000 - 900}:t> (15 min early) · Stormwind gates`)
    expect(description).toContain('🔊 [Voice chat (discord.gg)](https://discord.gg/abc123)')
    expect(description).toContain('🙋 Problems? Contact Sam')
    expect(description).toContain(String.raw`📝 Bring \*flasks\*`)
    expect(description).toContain('📌 This week: Late pull')
  })

  it('leaves out an unsafe link and adds nothing without a briefing', () => {
    expect(briefingLines({ voiceUrl: 'javascript:alert(1)' }, START)).toEqual([])
    expect(briefingLines({ voiceUrl: 'https://x.test/a)(b' }, START)).toEqual([])
    expect(rosterMessages(roster({ briefing: null }))[0].embeds[0].description).not.toContain('📍')
  })
})
