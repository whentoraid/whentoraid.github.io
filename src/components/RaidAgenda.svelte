<script>
  import { tick, untrack } from 'svelte'
  import Icon from './Icon.svelte'
  import RaidCard from './RaidCard.svelte'
  import { DAYS, RAID_DAYS } from '../lib/constants.js'
  import { displayZone } from '../lib/display.svelte.js'
  import { app } from '../lib/app.svelte.js'
  import { raidAnchor } from '../lib/action-inbox.js'
  import { raidFeedKey, readRaidView, saveRaidView } from '../lib/raid-feed.js'
  import {
    addDays,
    daysBetween,
    formatMonthDay,
    formatWeekRange,
    raidWeekOf,
    todayIso,
    wallTime,
    weekdayIndex,
  } from '../lib/time.js'

  // Home keys the whole agenda by guild + member, including preference and answer state.
  let { items, memberId, now, scope, onopen, onavailability } = $props()
  let mode = $state(untrack(() => readRaidView(scope)))
  let statuses = $state({})
  const zone = $derived(displayZone(app.data.guild))
  const featured = $derived(items[0])
  const remaining = $derived(items.slice(1))
  const localWeek = (item) => raidWeekOf(wallTime(item.start, zone).dateIso)
  const weeks = $derived([...new Set(remaining.map(localWeek))])
  const currentWeek = $derived(raidWeekOf(todayIso(zone, now)))
  const firstDate = $derived(items.length ? wallTime(items[0].start, zone).dateIso : todayIso(zone, now))
  const lastDate = $derived(items.length ? wallTime(items.at(-1).start, zone).dateIso : firstDate)
  const firstDay = $derived(raidWeekOf(firstDate))
  const calendarWeeks = $derived(Math.max(1, Math.ceil((daysBetween(firstDay, lastDate) + 1) / 7)))
  const days = $derived(Array.from({ length: calendarWeeks * 7 }, (_, index) => addDays(firstDay, index)))
  const today = $derived(todayIso(zone, now))

  function chooseView(value) {
    mode = value
    saveRaidView(scope, value)
  }

  // Reveal the existing controls without remounting a pending save or failed answer.
  export async function revealRaid(anchor) {
    chooseView('list')
    await tick()
    const row = document.getElementById(anchor)
    row?.scrollIntoView?.({ block: 'center' })
    row?.focus({ preventScroll: true })
  }

  function reportStatus(item, status) {
    const key = raidFeedKey(item)
    if (statuses[key] !== status) statuses = { ...statuses, [key]: status }
  }
  const statusFor = (item) =>
    item.start <= now && !item.personal?.assignment
      ? 'In progress · signups closed'
      : (statuses[raidFeedKey(item)] ?? 'Loading your status')
  const displayDate = (instant, options) =>
    new Intl.DateTimeFormat('en-US', { timeZone: zone, ...options }).format(instant)
  const itemsOn = (date) => items.filter((item) => wallTime(item.start, zone).dateIso === date)
  const weekName = (week) =>
    week === currentWeek
      ? 'This week'
      : week === addDays(currentWeek, 7)
        ? 'Next week'
        : `Week of ${formatMonthDay(week)}`
</script>

<section class="raid-agenda" aria-label="Upcoming raids">
  <div class="agenda-heading">
    <div>
      <h2>
        {items.length
          ? `${items.length} upcoming ${items.length === 1 ? 'raid' : 'raids'}`
          : 'Upcoming raids'}
      </h2>
      <p>One answer per raid. A signup becomes a spot when your officers publish the roster.</p>
    </div>
    <div class="view-toggle" role="group" aria-label="Raid view">
      <button class:active={mode === 'list'} aria-pressed={mode === 'list'} onclick={() => chooseView('list')}
        ><Icon name="list" size={16} /> List</button
      >
      <button
        class:active={mode === 'board'}
        aria-pressed={mode === 'board'}
        onclick={() => chooseView('board')}><Icon name="dashboard" size={16} /> Week board</button
      >
      <button
        class:active={mode === 'calendar'}
        aria-pressed={mode === 'calendar'}
        onclick={() => chooseView('calendar')}><Icon name="calendar" size={16} /> Calendar</button
      >
    </div>
  </div>
  {#if !items.length}
    <div class="empty-raids">
      <Icon name="calendar" size={28} />
      <h3>No raids announced yet</h3>
      <p>No announced raids in this time range.</p>
      <p>Your guild’s dates will appear here. Share your availability while officers plan.</p>
      <button class="primary" onclick={onavailability}>Set my availability</button>
    </div>
  {:else}
    <div hidden={mode === 'calendar'}>
      <RaidCard
        item={featured}
        {memberId}
        {now}
        {onopen}
        featured
        onstatus={(status) => reportStatus(featured, status)}
      />
      <div class="raid-weeks" class:week-board={mode === 'board'}>
        {#each weeks as week (week)}
          <section class="raid-week" aria-label={`Raids · ${formatWeekRange(week)}`}>
            <div class="week-heading">
              <h2>{weekName(week)}</h2>
              <span>{formatWeekRange(week)}</span>
            </div>
            {#each remaining.filter((item) => localWeek(item) === week) as item (raidFeedKey(item))}
              <RaidCard {item} {memberId} {now} {onopen} onstatus={(status) => reportStatus(item, status)} />
            {/each}
          </section>
        {/each}
      </div>
    </div>
    {#if mode === 'calendar'}
      <p class="calendar-range">
        {formatMonthDay(firstDay)} – {formatMonthDay(addDays(firstDay, calendarWeeks * 7 - 1))} · {zone.replaceAll(
          '_',
          ' ',
        )}
      </p>
      <div class="calendar-grid" aria-label="Raid calendar dates">
        {#each RAID_DAYS as day (day)}<div class="weekday" aria-hidden="true">{DAYS[day]}</div>{/each}
        {#each days as date (date)}
          {@const dayItems = itemsOn(date)}
          <div class="calendar-day" class:today={date === today} class:empty={!dayItems.length}>
            <strong class="day-number"
              ><span class="weekday-inline">{DAYS[weekdayIndex(date)].slice(0, 3)} </span>{formatMonthDay(
                date,
              )}</strong
            >
            {#each dayItems as item (raidFeedKey(item))}
              <button
                class="calendar-entry"
                class:published={item.kind === 'published'}
                onclick={() => revealRaid(raidAnchor(item.weekIso, item.raidId))}
                ><strong>{item.raid.name}</strong><small
                  >{displayDate(item.start, { hour: 'numeric', minute: '2-digit' })}</small
                ><small>{statusFor(item)}</small></button
              >
            {/each}
          </div>
        {/each}
      </div>
    {/if}
  {/if}
</section>

<style>
  .raid-agenda {
    margin: 24px 0;
  }
  .agenda-heading {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
    flex-wrap: wrap;
    padding-bottom: 18px;
    border-bottom: 1px solid var(--line);
  }
  .agenda-heading h2 {
    margin: 0 0 6px;
    font-size: 17px;
  }
  .agenda-heading p {
    margin: 0;
    color: var(--muted);
    font-size: 12px;
    max-width: 40rem;
  }
  .view-toggle {
    display: flex;
    gap: 5px;
    flex-wrap: wrap;
  }
  .view-toggle button {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 6px;
    min-height: 44px;
    font-size: 13px;
  }
  .view-toggle .active {
    background: #302c24;
    color: var(--gold);
    border-color: #8d744b;
  }
  .raid-weeks {
    display: grid;
    gap: 24px;
  }
  .raid-week {
    min-width: 0;
  }
  .week-heading {
    display: flex;
    align-items: baseline;
    flex-wrap: wrap;
    gap: 10px;
    padding-bottom: 12px;
    border-bottom: 1px solid var(--line);
  }
  .week-heading h2 {
    margin: 0;
    font-size: 15px;
  }
  .week-heading span {
    color: var(--muted);
    font-size: 12px;
  }
  .week-board {
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 310px), 1fr));
    align-items: start;
  }
  .week-board .week-heading {
    border-bottom-color: #8d744b;
  }
  .empty-raids {
    padding: 36px 0;
  }
  .empty-raids :global(svg) {
    color: var(--gold);
  }
  .empty-raids h3 {
    margin: 16px 0 8px;
  }
  .empty-raids p {
    color: var(--muted);
    max-width: 36rem;
  }
  .empty-raids .primary {
    margin-top: 8px;
  }
  .calendar-range {
    color: var(--muted);
    font-size: 13px;
    margin-top: 20px;
  }
  .calendar-grid {
    display: grid;
    grid-template-columns: repeat(7, minmax(0, 1fr));
    gap: 6px;
    margin-top: 16px;
  }
  .weekday {
    padding: 6px;
    color: var(--muted);
    text-align: center;
    font-size: 12px;
  }
  .calendar-day {
    min-height: 92px;
    min-width: 0;
    display: grid;
    align-content: start;
    gap: 6px;
    padding: 7px;
    border: 1px solid var(--line);
    border-radius: 8px;
    background: #12171966;
  }
  .calendar-day.today {
    border-color: var(--gold);
  }
  .calendar-day.empty {
    opacity: 0.6;
  }
  .day-number {
    color: var(--muted);
    font-size: 12px;
  }
  .today .day-number {
    color: var(--gold);
  }
  .weekday-inline {
    display: none;
  }
  .calendar-entry {
    display: grid;
    gap: 3px;
    min-width: 0;
    min-height: 44px;
    padding: 7px;
    text-align: left;
    font-size: 12px;
    border-left: 3px solid var(--muted);
  }
  .calendar-entry.published {
    border-left-color: var(--blue);
  }
  .calendar-entry strong,
  .calendar-entry small {
    overflow-wrap: anywhere;
  }
  @media (max-width: 760px) {
    .view-toggle {
      width: 100%;
    }
    .view-toggle button {
      flex: 1;
      padding-inline: 8px;
      font-size: 12px;
    }
    .week-board {
      grid-template-columns: 1fr;
    }
    .calendar-grid {
      grid-template-columns: 1fr;
    }
    .weekday,
    .calendar-day.empty {
      display: none;
    }
    .calendar-day {
      min-height: 0;
    }
    .weekday-inline {
      display: inline;
    }
  }
</style>
