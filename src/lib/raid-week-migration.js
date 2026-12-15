import { getRawCheckin } from './model.js'
import { addDays, raidWeekOf, wallTime, zonedTimeToUtc } from './time.js'

const nextTuesday = (week) => addDays(week, 1)
const RANGE_FIELDS = ['ranges', 'preferredRanges', 'tentativeRanges']

/** Keep calendar weekdays and absolute raid times when importing a Monday-based backup. */
export function migrateRaidWeeks(state) {
  const weeks = {}
  const weekAt = (week) => (weeks[week] ??= { checkins: {}, plans: {} })
  const planWeeks = new Map()
  for (const [oldWeek, data] of Object.entries(state.weeks)) {
    for (const [raidId, plan] of Object.entries(data.plans)) {
      const clock = wallTime(plan.published?.start ?? plan.start, state.guild.timezone)
      const planningDate = addDays(clock.dateIso, clock.minutes < state.guild.dayStartHour * 60 ? -1 : 0)
      const week = raidWeekOf(planningDate)
      if (weekAt(week).plans[raidId]) {
        throw new Error(
          `Two ${raidId} raids fall in the reset week of ${week}. Keep the original backup and resolve the duplicate before importing.`,
        )
      }
      weekAt(week).plans[raidId] = plan
      planWeeks.set(`${oldWeek}/${raidId}`, week)
    }
  }

  // A new week contains Tue–Sun from one old week and Monday from the next.
  // Read effective schedules before migrating them so implicit times are preserved too.
  const targets = new Set(Object.keys(state.weeks).flatMap((w) => [nextTuesday(w), addDays(w, -6)]))
  for (const week of targets) {
    const oldWeek = addDays(week, -1)
    const monday = addDays(week, 6)
    const boundary = (date) => zonedTimeToUtc(date, state.guild.dayStartHour * 60, state.guild.timezone)
    for (const member of state.members) {
      const first = state.weeks[oldWeek]?.checkins[member.id]
      const last = state.weeks[monday]?.checkins[member.id]
      if (!first && !last) continue
      const parts = [
        [getRawCheckin(state, oldWeek, member.id), boundary(week), boundary(monday)],
        [getRawCheckin(state, monday, member.id), boundary(monday), boundary(addDays(week, 7))],
      ]
      const checkin = {
        checkedIn: parts.some(([c]) => c.checkedIn),
        declined: [...(first?.declined ?? [])],
      }
      for (const field of RANGE_FIELDS) {
        checkin[field] = parts.flatMap(([c, from, until]) =>
          (c[field] ?? [])
            .map((r) => ({ start: Math.max(r.start, from), end: Math.min(r.end, until) }))
            .filter((r) => r.end > r.start),
        )
      }
      checkin.absentDates = parts
        .flatMap(([c]) => c.absentDates ?? [])
        .filter((date) => date >= week && date <= monday)
      checkin.raids = { ...(first?.raids ?? {}) }
      for (const [sourceWeek, source] of [
        [oldWeek, first],
        [monday, last],
      ]) {
        if (!source) continue
        for (const [raidId, choice] of Object.entries(source.raids ?? {})) {
          const target = planWeeks.get(`${sourceWeek}/${raidId}`) ?? nextTuesday(sourceWeek)
          if (target === week) checkin.raids[raidId] = choice
          else if (sourceWeek === oldWeek) delete checkin.raids[raidId]
        }
        for (const raidId of Object.keys(state.weeks[sourceWeek]?.plans ?? {})) {
          if (planWeeks.get(`${sourceWeek}/${raidId}`) === week && !checkin.raids[raidId])
            checkin.raids[raidId] = { participating: true, declined: [...source.declined] }
        }
      }
      weekAt(week).checkins[member.id] = checkin
    }
  }

  const template = (value) => {
    const next = { ...value }
    for (const field of ['fromWeek', 'pausedFrom', 'pausedUntil', 'endWeek'])
      if (next[field]) next[field] = nextTuesday(next[field])
    if (next.previous) next.previous = template(next.previous)
    return next
  }
  return {
    ...state,
    version: 8,
    currentWeek: nextTuesday(state.currentWeek),
    weeks,
    templates: Object.fromEntries(Object.entries(state.templates ?? {}).map(([id, t]) => [id, template(t)])),
    settings: {
      ...state.settings,
      raids: state.settings.raids.map((raid) => {
        if (!raid.series) return raid
        const series = raid.series
        return {
          ...raid,
          series: {
            ...series,
            changes: (series.changes ?? []).map((c) => ({
              ...c,
              fromWeek: raidWeekOf(addDays(c.fromWeek, c.day)),
            })),
            exceptions: Object.fromEntries(
              Object.entries(series.exceptions ?? {}).map(([week, ex]) => {
                const change = (series.changes ?? [])
                  .filter((c) => c.fromWeek <= week)
                  .sort((a, b) => a.fromWeek.localeCompare(b.fromWeek))
                  .at(-1)
                const day = ex.day ?? change?.day ?? series.day
                return [raidWeekOf(addDays(week, day)), ex]
              }),
            ),
          },
        }
      }),
    },
  }
}
