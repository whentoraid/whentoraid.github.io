/**
 * Published roster cards with role sections in two columns (Tanks | Healers, Melee | Ranged) and talent spec icons.
 * Pings go in the message text, because Discord never pings from an embed, and edits never ping
 * again (see deliverMessages). Complete lists continue in additional messages; no name is dropped.
 */
import { escapeDiscord } from './raid-service-core.js'
import { entryLine } from './signup-post.js'
import { ROLE_HEADINGS, displayRoles, damageSummary } from './raid-presentation.js'
import { SIGNUP_ROLES } from './signup-lineup.js'
import { roleNeeds } from './raid-readiness.js'
import { listFields, columnFields, fieldPages, spacerField } from './discord-lists.js'
import { safeVoiceLink } from './raid-briefing.js'
import { playerName } from './discord-roster.js'

/** Discord accepts at most 100 user mentions, and 2000 characters, per message. */
const MAX_MENTIONS = 100
const MAX_CONTENT = 2000
const COLORS = { published: 0x5865f2, withdrawn: 0x99aab5, cancelled: 0xed4245 }
const FOOTERS = {
  published: 'Published roster · Choose Confirm, Tentative, or Can’t attend',
  withdrawn: 'Roster withdrawn',
  cancelled: 'This raid has been cancelled',
}
const CLOSED = {
  withdrawn: '**This roster has been withdrawn. Await a new published roster.**',
  cancelled: '**This raid has been cancelled.**',
}

function statusOf(payload) {
  if (payload.cancelled) return 'cancelled'
  return payload.withdrawn ? 'withdrawn' : 'published'
}

/** Answers that put a picked player on the card's roster; anyone else picked is still only possible. */
const ON_ROSTER = new Set(['confirmed', 'tentative'])

/**
 * Picked players grouped by role in published order, numbered down the card. Only players who
 * answered Confirm or Tentative are rostered; the officers' pick alone makes a player `possible`.
 */
function lineup(payload) {
  const picked = payload.team ?? []
  const team = picked.filter((entry) => ON_ROSTER.has(entry.response))
  const possible = picked.filter((entry) => !entry.response)
  const unavailable = picked.filter((entry) => entry.response === 'unavailable')
  let count = 0
  const numbered = (entry) => ({ ...entry, number: ++count })
  const budgetRoles = SIGNUP_ROLES.map((role, i) => ({
    role,
    target: Math.max(0, Math.floor(Number(payload.targets?.[i]) || 0)),
    members: team.filter((entry) => entry.role === role),
  }))
  const roles = displayRoles(budgetRoles).map((group) => ({ ...group, members: group.members.map(numbered) }))
  const other = team.filter((entry) => !SIGNUP_ROLES.includes(entry.role)).map(numbered)
  return { roles, budgetRoles, other, total: count, possible, unavailable }
}

/** M15: the officer's raid-day logistics, one short line each; nothing when the guild set none. */
export function briefingLines(briefing, start) {
  if (!briefing) return []
  const text = (value, max) => escapeDiscord(String(value).replace(/\s+/g, ' ').slice(0, max))
  const lines = []
  const minutes = Number(briefing.assemblyMinutes)
  const meet = Number.isInteger(minutes) && minutes > 0 && start
  if (meet || briefing.location) {
    const when = meet
      ? `Meet <t:${Math.floor((start - minutes * 60000) / 1000)}:t> (${minutes} min early)`
      : 'Meet'
    lines.push(`📍 ${when}${briefing.location ? ` · ${text(briefing.location, 120)}` : ''}`)
  }
  const voice = safeVoiceLink(briefing.voiceUrl)
  if (voice) lines.push(`🔊 [Voice chat (${voice.host})](${voice.href})`)
  if (briefing.contact) lines.push(`🙋 Problems? Contact ${text(briefing.contact, 80)}`)
  if (briefing.notes) lines.push(`📝 ${text(briefing.notes, 500)}`)
  if (briefing.weekNote) lines.push(`📌 This week: ${text(briefing.weekNote, 300)}`)
  return lines.length ? ['', ...lines] : []
}

function describe(payload, { budgetRoles, total, possible }) {
  const seconds = Math.floor(payload.start / 1000)
  const counts = budgetRoles.map(
    ({ role, target, members }) =>
      `${ROLE_HEADINGS[role]} **${members.length}**${target ? `/${target}` : ''}`,
  )
  const needed = roleNeeds(
    budgetRoles.map(({ role, target, members }) => ({ role, missing: Math.max(0, target - members.length) })),
  )
  return [
    `🗓️ <t:${seconds}:F>`,
    `⏰ Starts <t:${seconds}:R>`,
    ...briefingLines(payload.briefing, payload.start),
    '',
    `${counts.join(' · ')} · **${total}** rostered`,
    damageSummary(budgetRoles),
    '',
    needed ? `**Still needed:** ${needed}` : 'All role targets filled.',
    ...(possible.length
      ? [
          '',
          `🕓 **${possible.length}** possible ${possible.length === 1 ? 'raider has' : 'raiders have'} not answered yet. Press **Confirm** or **Tentative** to take your place.`,
        ]
      : []),
  ].join('\n')
}

const ROLE_LABELS = { Tank: 'Tank', Healer: 'Healer', DPS: 'DPS' }

/** Where a player answered, when it was the website rather than this post. */
const viaText = (entry) => (entry.via === 'web' ? ' · via website' : '')

/**
 * Picked players waiting to answer, then those who can't come; always at the bottom of the card,
 * each section set apart by a blank row so it doesn't run into the one above.
 */
function answerFields({ possible, unavailable }, specEmojis) {
  const fields = []
  if (possible.length)
    fields.push(
      spacerField(),
      ...listFields(
        `🕓 Possible raiders (${possible.length})`,
        possible.map((entry, index) => {
          const line = entryLine({ ...entry, number: index + 1 }, { specEmojis, showSpec: false })
          const role = ROLE_LABELS[entry.role]
          return role ? `${line} · ${role}` : line
        }),
        { joiner: '\n\n' },
      ),
    )
  if (unavailable.length)
    fields.push(
      spacerField(),
      ...listFields(
        `❌ Can’t attend (${unavailable.length})`,
        unavailable.map((entry) => `${playerName(entry)}${viaText(entry)}`),
        { joiner: ', ' },
      ),
    )
  return fields
}

function rosterFields({ roles, other }, standby, specEmojis) {
  const rosterLine = (entry) =>
    `${entryLine(entry, { specEmojis, showSpec: false })}${entry.response === 'tentative' ? ' · tentative' : ''}${viaText(entry)}`
  const standbyGroups = displayRoles(
    SIGNUP_ROLES.map((role) => ({
      role,
      members: standby.filter((entry) => entry.role === role),
    })),
  )
  const numberedStandby = (members) => members.map((entry, index) => ({ ...entry, number: index + 1 }))
  const fields = columnFields(
    roles.map(({ role, target, members }) => ({
      name: `${ROLE_HEADINGS[role]} (${members.length}${target ? `/${target}` : ''})`,
      items: [
        ...members,
        ...numberedStandby(standbyGroups.find((group) => group.role === role)?.members ?? []),
      ].map(rosterLine),
      options: { joiner: '\n\n' },
    })),
  )
  const unknown = standbyGroups.find((group) => group.role === 'Unknown')?.members ?? []
  if (unknown.length && !roles.some((group) => group.role === 'Unknown'))
    fields.push(
      ...listFields(`${ROLE_HEADINGS.Unknown} (0)`, numberedStandby(unknown).map(rosterLine), {
        joiner: '\n\n',
      }),
    )
  const otherStandby = standby.filter((entry) => !SIGNUP_ROLES.includes(entry.role))
  if (other.length || otherStandby.length)
    fields.push(
      ...listFields(
        `❔ No role (${other.length})`,
        [...other, ...numberedStandby(otherStandby)].map(rosterLine),
        { joiner: '\n\n' },
      ),
    )
  return fields
}

/** As many valid mentions as fit in one message's text. */
function pingLine(mentionIds) {
  const pings = []
  let length = '**Raiders:**'.length
  for (const id of mentionIds.filter((id) => /^\d{17,20}$/.test(id)).slice(0, MAX_MENTIONS)) {
    if (length + id.length + 4 > MAX_CONTENT) break
    pings.push(`<@${id}>`)
    length += id.length + 4
  }
  return pings.length ? `**Raiders:** ${pings.join(' ')}` : ''
}

/** `mentionIds`: players to ping (only on the first post; edits never ping again). */
export function rosterMessages(payload, mentionIds = [], { specEmojis = {} } = {}) {
  const status = statusOf(payload)
  const embed = {
    // Discord shows the author line as plain text (no markdown, no mentions), so it is not escaped.
    author: {
      name: String(payload.guildName ?? '')
        .replace(/[\r\n]/g, ' ')
        .slice(0, 256),
    },
    title: escapeDiscord(payload.raidName).slice(0, 256),
    color: COLORS[status],
    footer: { text: FOOTERS[status] },
    ...(payload.start ? { timestamp: new Date(payload.start).toISOString() } : {}),
  }
  if (status !== 'published') return [{ content: '', embeds: [{ ...embed, description: CLOSED[status] }] }]
  const groups = lineup(payload)
  const fields = [
    ...rosterFields(groups, payload.standby ?? [], specEmojis),
    ...answerFields(groups, specEmojis),
  ]
  const pages = fieldPages(fields)
  return pages.map((fields, index) => ({
    content: index ? '' : pingLine(mentionIds),
    embeds: [
      {
        ...embed,
        description: index
          ? `Roster continued · Page ${index + 1}/${pages.length}`
          : describe(payload, groups),
        fields,
        footer: {
          text: pages.length > 1 ? `${FOOTERS[status]} · Page ${index + 1}/${pages.length}` : FOOTERS[status],
        },
      },
    ],
  }))
}
