<script>
  import { app } from '../lib/app.svelte.js'
  import {
    DEFAULT_REVIEW_WEEKS,
    templateConfirmedOn,
    templateFor,
    templateNeedsReview,
  } from '../lib/availability-template.js'
  import { changesClosedWeek, checkinsClosed } from '../lib/checkins.js'
  import { own } from '../lib/ids.js'
  import {
    confirmAvailabilityTemplate,
    removeAvailabilityTemplate,
    REVIEW_WEEK_OPTIONS,
    setAvailabilityTemplateEnd,
    setAvailabilityTemplateReview,
  } from '../lib/model.js'
  import { canManage } from '../lib/remote/sync.svelte.js'
  import { addDays, formatMonthDay, mondayOf, todayIso } from '../lib/time.js'
  import { offerUndo, showToast } from '../lib/toast.svelte.js'
  import { untrack } from 'svelte'
  import Icon from './Icon.svelte'

  /** The member's usual schedule: save or apply it, take a break, give it a last week, and review it. */
  let { memberId, weekIso } = $props()

  /** How far ahead pause and end weeks can be chosen. */
  const WEEKS_AHEAD = 26

  const template = $derived(own(app.data.templates, memberId))
  const usingTemplate = $derived(
    templateFor(template, weekIso) !== null && !own(app.data.weeks[weekIso]?.checkins, memberId),
  )
  const today = $derived(todayIso(app.data.guild.timezone))
  const thisWeek = $derived(mondayOf(today))
  /** Players cannot change a week whose check-ins closed, so changes start the week after. */
  const firstWeek = $derived(
    !canManage() && checkinsClosed(app.data, thisWeek) ? addDays(thisWeek, 7) : thisWeek,
  )
  const weeks = $derived(Array.from({ length: WEEKS_AHEAD }, (_, i) => addDays(firstWeek, 7 * i)))
  const weekLabel = (week) => `week of ${formatMonthDay(week)}`

  const reviewDue = $derived(templateNeedsReview(template, today))
  /** Opens by itself when a review is due; after that the member decides. */
  let expanded = $state(untrack(() => reviewDue))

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

  function setEnd(event) {
    const value = event.currentTarget.value || null
    const result = setAvailabilityTemplateEnd(app.data, memberId, value)
    if (result.error) return showToast(result.error)
    change(
      result.state,
      value
        ? `Usual schedule ends after the ${weekLabel(value)}. You’ll be asked for later weeks.`
        : 'Usual schedule has no last week.',
    )
  }

  function confirm() {
    app.data = confirmAvailabilityTemplate(app.data, memberId)
    showToast('Thanks. Your usual schedule is confirmed.')
  }
</script>

<details class="usual-schedule" bind:open={expanded}>
  <summary
    ><span><Icon name="repeat" size={17} /> More schedule options</span><small
      >Review reminders, last week, and removal.</small
    ></summary
  >
  {#if template}
    <p class="note">
      Usual schedule saved in {template.timezone}, from the week of {formatMonthDay(template.fromWeek)}.
      {usingTemplate ? 'This week uses it automatically.' : 'Saved weekly check-ins override it.'}
    </p>

    <section class="schedule-part" aria-label="Review your usual schedule">
      <p class:warning={reviewDue}>
        {reviewDue ? 'Is this still right? ' : ''}Last confirmed {formatMonthDay(
          templateConfirmedOn(template),
        )}.
      </p>
      <div class="buttons">
        <button class:primary={reviewDue} onclick={confirm}>Still right</button>
        <label class="field inline"
          >Ask me again every
          <select
            value={template.reviewWeeks ?? DEFAULT_REVIEW_WEEKS}
            onchange={(e) =>
              (app.data = setAvailabilityTemplateReview(app.data, memberId, Number(e.currentTarget.value)))}
          >
            {#each REVIEW_WEEK_OPTIONS as n (n)}<option value={n}>{n} weeks</option>{/each}
          </select></label
        >
      </div>
    </section>

    <section class="schedule-part" aria-label="Last week of your usual schedule">
      <label class="field"
        >Last week it applies
        <select value={template.endWeek ?? ''} onchange={setEnd}>
          <option value="">No last week</option>
          {#if template.endWeek && !weeks.includes(template.endWeek)}<option value={template.endWeek}
              >Week of {formatMonthDay(template.endWeek)}</option
            >{/if}
          {#each weeks.filter((week) => week >= template.fromWeek) as week (week)}<option value={week}
              >Week of {formatMonthDay(week)}</option
            >{/each}
        </select></label
      >
      <p class="note">
        After the selected last week, weeks without a saved answer are unanswered, not marked away. Saved
        weekly answers and published roster places stay unchanged.
      </p>
    </section>
    <section class="schedule-part" aria-label="Remove usual schedule">
      <p class="note">
        Removing this schedule also removes its pause and prior template. Saved weekly answers and published
        rosters stay unchanged; weeks that inherited times will need an answer.
      </p>
      <button
        onclick={() =>
          change(
            removeAvailabilityTemplate(app.data, memberId),
            'Usual schedule removed. Saved weekly answers are unchanged.',
          )}>Remove usual schedule</button
      >
    </section>
  {/if}
</details>

<style>
  summary > span {
    display: inline-flex;
    align-items: center;
    gap: 10px;
  }
  summary small {
    padding-left: 26px;
    margin-top: 5px;
  }
  .schedule-part {
    margin-top: 1rem;
    padding-top: 0.75rem;
    border-top: 1px solid var(--line);
  }
  .schedule-part p {
    margin: 0 0 0.5rem;
  }

  .inline {
    display: inline-flex;
    align-items: center;
    gap: 0.5rem;
  }
</style>
