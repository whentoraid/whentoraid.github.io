<script>
  import { app } from '../lib/app.svelte.js'
  import { changesClosedWeek, checkinsClosed } from '../lib/checkins.js'
  import { own } from '../lib/ids.js'
  import { pauseAvailabilityTemplate, resumeAvailabilityTemplate } from '../lib/model.js'
  import { personalRaids } from '../lib/personal-raids.js'
  import { canManage } from '../lib/remote/sync.svelte.js'
  import { addDays, daysBetween, formatMonthDay, mondayOf, todayIso } from '../lib/time.js'
  import { offerUndo, showToast } from '../lib/toast.svelte.js'

  /** Pause or resume the member's usual schedule without discarding its saved times. */
  let { memberId } = $props()

  /** How far ahead pause and resume weeks can be chosen. */
  const WEEKS_AHEAD = 26

  const template = $derived(own(app.data.templates, memberId))
  const today = $derived(todayIso(app.data.guild.timezone))
  const thisWeek = $derived(mondayOf(today))
  /** Players cannot change a week whose check-ins closed, so changes start the week after. */
  const firstWeek = $derived(
    !canManage() && checkinsClosed(app.data, thisWeek) ? addDays(thisWeek, 7) : thisWeek,
  )
  const weeks = $derived(Array.from({ length: WEEKS_AHEAD }, (_, i) => addDays(firstWeek, 7 * i)))
  const weekLabel = (week) => `week of ${formatMonthDay(week)}`

  /** A pause that is on now or still to come; one that already ended leaves the form available. */
  const pause = $derived(
    template?.pausedFrom && (!template.pausedUntil || template.pausedUntil > thisWeek)
      ? { from: template.pausedFrom, until: template.pausedUntil ?? null }
      : null,
  )

  let pauseFrom = $state('')
  let pauseUntil = $state('')
  const from = $derived(pauseFrom || firstWeek)
  const until = $derived(pauseUntil && pauseUntil > from ? pauseUntil : null)
  /** Published places in the weeks a pause would cover: pausing does not withdraw from them. */
  const rosteredDuring = $derived(
    personalRaids(app.data, memberId).filter(
      (item) => item.assignment && item.weekIso >= from && (!until || item.weekIso < until),
    ),
  )
  const pausePreview = $derived.by(() => {
    if (!until)
      return `From the ${weekLabel(from)}, weeks without a saved weekly answer count as away until you resume or the schedule ends.`
    const count = daysBetween(from, until) / 7
    return `${count} ${count === 1 ? 'week' : 'weeks'} (${formatMonthDay(from)} – ${formatMonthDay(addDays(until, -1))}) count as away unless you already saved a weekly answer.`
  })

  /** Apply a change unless it would alter a week whose check-ins closed; Undo restores the last state. */
  function change(next, message) {
    const previous = app.data
    if (!canManage() && changesClosedWeek(previous, next, memberId)) {
      showToast(
        'This week’s check-ins have closed and your usual schedule fills them in. Change it from next week instead.',
      )
      return
    }
    app.data = next
    offerUndo(message, previous)
  }

  function takeBreak(event) {
    event.preventDefault()
    const result = pauseAvailabilityTemplate(app.data, memberId, from, until)
    if (result.error) return showToast(result.error)
    change(result.state, 'Usual schedule paused. Your times are kept for when you resume.')
  }

  function resume() {
    change(
      resumeAvailabilityTemplate(app.data, memberId, firstWeek),
      `Usual schedule resumed from the ${weekLabel(firstWeek)}.`,
    )
  }
</script>

{#if template}
  <section class="schedule-part" aria-label="Pause whole weeks">
    <h3>Pause whole weeks</h3>
    {#if pause}
      <p role="status">
        Paused from the {weekLabel(pause.from)}{pause.until
          ? ` until the ${weekLabel(pause.until)}`
          : ' until you resume'}. Weeks without a saved weekly answer count as away. Your times are kept; the
        last week of your usual schedule still applies.
      </p>
      <button onclick={resume}
        >{pause.from > firstWeek ? 'Cancel this break' : `Resume from the ${weekLabel(firstWeek)}`}</button
      >
    {:else}
      <form class="pause-form" onsubmit={takeBreak}>
        <label class="field"
          >Pause starting
          <select bind:value={pauseFrom}>
            {#each weeks as week (week)}<option value={week === firstWeek ? '' : week}
                >Week of {formatMonthDay(week)}</option
              >{/each}
          </select></label
        >
        <label class="field"
          >Resume on (optional)
          <select bind:value={pauseUntil}>
            <option value="">Until I return</option>
            {#each weeks.filter((week) => week > from) as week (week)}<option value={week}
                >Week of {formatMonthDay(week)}</option
              >{/each}
          </select></label
        >
        <button>Pause usual schedule</button>
      </form>
      <p class="note">
        {pausePreview} Your usual times stay saved. Saved weekly answers and individual raid answers stay unchanged.
        This pause does not change a published roster.
      </p>
      {#if rosteredDuring.length}
        <p class="warning">
          You’re on the roster for {rosteredDuring
            .map((item) => `${item.raid.name} (${formatMonthDay(item.weekIso)})`)
            .join(', ')}. A break doesn’t take you off it: tell your officers from Raids.
        </p>
      {/if}
    {/if}
  </section>
{/if}

<style>
  .schedule-part {
    margin-top: 1rem;
    padding-top: 0.75rem;
    border-top: 1px solid var(--line);
  }
  .schedule-part p {
    margin: 0 0 0.5rem;
  }
  .pause-form {
    display: flex;
    flex-wrap: wrap;
    align-items: end;
    gap: 0.5rem 1rem;
  }
</style>
