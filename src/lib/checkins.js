import { getCheckin } from './model.js'
import { escapeDiscord } from './roster-export.js'
import { addDays, dayOffset, formatMonthDay, raidWeekOf, todayIso, zonedTimeToUtc } from './time.js'

/** Members who have not answered for the week, in guild order. */
export function waitingOn(state, weekIso) {
  return state.members.filter((m) => !getCheckin(state, weekIso, m.id).checkedIn)
}

/** The week's check-in deadline as a UTC instant, or null when the guild has none. */
export function deadlineUtc(state, weekIso) {
  const deadline = state.settings.checkinDeadline
  if (!deadline) return null
  return zonedTimeToUtc(
    addDays(weekIso, dayOffset(weekIso, deadline.day)),
    deadline.minutes,
    state.guild.timezone,
  )
}

/** A deadline instant as "Fri, Oct 23, 7:00 PM PDT" in `zone`; the zone name keeps it unambiguous. */
export function formatDeadline(deadline, zone) {
  return new Date(deadline).toLocaleString('en-US', {
    timeZone: zone,
    weekday: 'short',
    month: 'short',
    day: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
    timeZoneName: 'short',
  })
}

/** The earliest week a player can still change: last week's Tuesday, in the guild's time zone. */
export function firstOpenWeek(state, now = Date.now()) {
  return addDays(raidWeekOf(todayIso(state.guild.timezone, now)), -7)
}

/**
 * Whether a week is locked to players: anything before last week. This week and last week stay
 * open whatever the deadline says; the deadline only times reminders and marks late sign-ups.
 * Online, only officers change a locked week; the database enforces this too
 * (enforce_checkin_deadline, first_open_week).
 */
export function checkinsClosed(state, weekIso, now = Date.now()) {
  return weekIso < firstOpenWeek(state, now)
}

/** A Discord mention when the member's ID is known; otherwise their name as plain text. */
function mention(member) {
  return member.discordId ? `<@${member.discordId}>` : escapeDiscord(member.name)
}

/**
 * Discord message nudging everyone who has not checked in. The deadline uses Discord timestamps,
 * so each reader sees it in their own timezone. Returns null when nobody is outstanding.
 */
export function reminderDiscord(state, weekIso) {
  const missing = waitingOn(state, weekIso)
  if (missing.length === 0) return null

  const deadline = deadlineUtc(state, weekIso)
  const seconds = deadline === null ? null : Math.floor(deadline / 1000)
  const ask =
    seconds === null
      ? 'Please mark when you can raid this week.'
      : `Please mark when you can raid this week by <t:${seconds}:F> (<t:${seconds}:R>).`
  return [
    `**${escapeDiscord(state.guild.name)} · raid check-in · week of ${formatMonthDay(weekIso)}**`,
    ask,
    'If you can’t make it, press “Can’t make it this week” so we know.',
    `Still waiting on: ${missing.map(mention).join(', ')}`,
  ].join('\n')
}
