<script>
  import AvailabilityGrid from '../components/AvailabilityGrid.svelte'
  import AvailabilityRanges from '../components/AvailabilityRanges.svelte'
  import InlineSaveStatus from '../components/InlineSaveStatus.svelte'
  import OnboardingChecklist from '../components/OnboardingChecklist.svelte'
  import PageTitle from '../components/PageTitle.svelte'
  import ScheduleSaveBar from '../components/ScheduleSaveBar.svelte'
  import Icon from '../components/Icon.svelte'
  import WeekBar from '../components/WeekBar.svelte'
  import RaidSelector from '../components/RaidSelector.svelte'
  import UsualScheduleEditor from '../components/UsualScheduleEditor.svelte'
  import UsualSchedule from '../components/UsualSchedule.svelte'
  import UsualSchedulePause from '../components/UsualSchedulePause.svelte'
  import Modal from '../components/Modal.svelte'
  import { getRaid } from '../lib/raids.js'
  import { app } from '../lib/app.svelte.js'
  import { checkinsClosed, deadlineUtc, firstOpenWeek, formatDeadline } from '../lib/checkins.js'
  import { displayZone } from '../lib/display.svelte.js'
  import { own } from '../lib/ids.js'
  import { stableJson } from '../lib/remote/rows.js'
  import { canManage, remote } from '../lib/remote/sync.svelte.js'
  import {
    availabilityPreferenceScope,
    readAvailabilityPreferences,
    saveAvailabilityPreference,
  } from '../lib/view-preferences.js'
  import { CLASS_COLORS } from '../lib/constants.js'
  import { availabilitySource, hasGivenAvailability } from '../lib/personal-raids.js'
  import { templateFor } from '../lib/availability-template.js'
  import { weekStatus } from '../lib/raid-status.js'
  import { untrack } from 'svelte'
  import { slotWindow } from '../lib/grid.js'
  import { addDays, daysBetween, formatMonthDay, formatWeekRange, raidWeekOf, todayIso } from '../lib/time.js'
  import {
    charactersOf,
    getCheckin,
    getWeek,
    isOfferingAny,
    isOffered,
    markUnavailable,
    restoreCheckin,
    saveAvailabilityTemplate,
    setAbsenceDates,
    setAvailabilityKind,
    setCharacterOffered,
    setRaidParticipation,
    useAvailabilityTemplate,
    upcomingAbsences,
  } from '../lib/model.js'
  import { showToast, offerUndo } from '../lib/toast.svelte.js'

  const memberId = $derived(app.data.currentMemberId)
  const defaultEditor = 'ranges'
  const preferenceScope = $derived(availabilityPreferenceScope(app.data, remote))
  let preferences = $derived(
    readAvailabilityPreferences(preferenceScope, { editor: defaultEditor, section: 'times' }),
  )
  const editor = $derived(preferences.editor)
  let raidPreferencesOpen = $state(false)
  function chooseView(key, value) {
    preferences = { ...preferences, [key]: value }
    saveAvailabilityPreference(preferenceScope, key, value)
  }
  let beforeEdit = null
  const weekIso = $derived(app.data.currentWeek)
  const checkin = $derived(getCheckin(app.data, weekIso, memberId))
  const myCharacters = $derived(charactersOf(app.data, memberId))
  /**
   * A first-time player is told which timezone they are answering in, and after their first answer
   * sees what it achieved. Captured on arrival so the result stays until they leave the page.
   */
  const firstVisit = untrack(
    () => !hasGivenAvailability(app.data, app.data.currentWeek, app.data.currentMemberId),
  )
  const answered = $derived(hasGivenAvailability(app.data, weekIso, memberId))
  const mainCharacter = $derived(myCharacters.find((c) => c.main) ?? myCharacters[0])
  const zoneName = $derived(displayZone(app.data.guild).replaceAll('_', ' '))
  const zoneClock = $derived(
    new Date(now).toLocaleTimeString('en-US', {
      timeZone: displayZone(app.data.guild),
      hour: 'numeric',
      minute: '2-digit',
    }),
  )
  const offeringAny = $derived(isOfferingAny(app.data, weekIso, memberId))
  const raid = $derived(getRaid(app.data))
  const participating = $derived(checkin.raids?.[raid.id]?.participating !== false)

  /** Re-checked every minute, so the page locks when the deadline passes while it is open. */
  const CLOCK_TICK_MS = 60_000
  let now = $state(Date.now())
  $effect(() => {
    const timer = setInterval(() => (now = Date.now()), CLOCK_TICK_MS)
    return () => clearInterval(timer)
  })
  /** Players can change this week and last week; older weeks are locked to them. Officers can change any. */
  const closed = $derived(!canManage() && checkinsClosed(app.data, weekIso, now))
  const thisWeek = $derived(raidWeekOf(todayIso(app.data.guild.timezone, now)))
  /** A locked week is no place to paint: take the player to this week instead. */
  function goToThisWeek() {
    app.data = { ...app.data, currentWeek: thisWeek }
  }
  function lockedWeekTapped() {
    if (!closed) return
    showToast(`The week of ${formatMonthDay(weekIso)} is locked. Here is this week instead.`)
    goToThisWeek()
  }
  const deadline = $derived(deadlineUtc(app.data, weekIso))
  const deadlineAhead = $derived(deadline !== null && now < deadline)

  const status = $derived.by(() => {
    if (!checkin.checkedIn) return 'Not checked in yet · mark your times and they save automatically'
    if (checkin.ranges.length === 0 && checkin.tentativeRanges?.length)
      return 'Checked in · only tentative times this week'
    if (checkin.ranges.length === 0) return 'Checked in · no available times saved'
    return 'Checked in · changes save automatically and count right away'
  })

  /** What painting marks. Preferred times are firm; tentative times never count as firm. */
  let kind = $state('firm')
  let usualOpen = $state(false)
  let resetConfirm = $state(false)
  let editingOptionsOpen = $state(false)
  const usual = $derived(own(app.data.templates, memberId))
  const canResetToUsual = $derived(Boolean(checkin.checkedIn && templateFor(usual, weekIso)))
  function editThisWeek() {
    document.querySelector('.day-editor summary, .availability-times [role=grid] button')?.focus()
  }
  function markAway() {
    const panel = document.querySelector('.away-dates')
    if (panel) {
      panel.open = true
      panel.querySelector('input')?.focus()
    }
  }
  function repeatWeek() {
    if (closed) return
    const previous = app.data
    app.data = saveAvailabilityTemplate(app.data, weekIso, memberId)
    offerUndo('These times now repeat each week. Existing weekly answers are kept.', previous)
  }
  function resetWeekToUsual() {
    if (closed || !canResetToUsual) return
    const previous = app.data
    app.data = useAvailabilityTemplate(app.data, weekIso, memberId)
    resetConfirm = false
    offerUndo('This week now uses your usual times. Raid and character choices are unchanged.', previous)
  }
  const KIND_LABELS = { firm: 'available', preferred: 'preferred', tentative: 'tentative' }
  const kindRanges = $derived(
    kind === 'preferred'
      ? (checkin.preferredRanges ?? [])
      : kind === 'tentative'
        ? (checkin.tentativeRanges ?? [])
        : checkin.ranges,
  )

  /** Guild days this week the player marked themselves away. */
  const awayWindows = $derived(
    (checkin.absentDates ?? []).map((dateIso) =>
      slotWindow(weekIso, daysBetween(weekIso, dateIso), 0, app.data.guild.slotsPerDay, app.data.guild),
    ),
  )

  function paint(interval, available) {
    if (closed) return lockedWeekTapped()
    if (awayWindows.some((away) => away.start < interval.end && interval.start < away.end)) {
      showToast('You are marked away that day. Remove the away dates first.')
      return
    }
    app.data = setAvailabilityKind(app.data, weekIso, memberId, interval, kind, available)
    edits++
  }

  /** This player's changes on the page, so the save bar knows when there is something to confirm. */
  let edits = $state(0)

  let awayFrom = $state('')
  let awayTo = $state('')
  const absences = $derived(upcomingAbsences(app.data, memberId, now))

  /** A player cannot change a week before last week; officers can. */
  function closedWeekIn(fromIso, toIso) {
    if (canManage()) return null
    for (let week = raidWeekOf(fromIso); week <= toIso; week = addDays(week, 7)) {
      if (checkinsClosed(app.data, week, now)) return week
    }
    return null
  }

  function changeAbsence(fromIso, toIso, away) {
    const closedWeek = closedWeekIn(fromIso, toIso)
    if (closedWeek) {
      showToast(`The week of ${formatMonthDay(closedWeek)} is locked. Ask an officer to change it.`)
      return false
    }
    const previous = app.data
    const result = setAbsenceDates(app.data, memberId, fromIso, toIso, away)
    if (result.error) {
      showToast(result.error)
      return false
    }
    app.data = result.state
    offerUndo(away ? 'Away dates saved. Your times are kept underneath.' : 'Away dates removed.', previous)
    return true
  }

  function addAbsence(event) {
    event.preventDefault()
    if (changeAbsence(awayFrom, awayTo || awayFrom, true)) awayFrom = awayTo = ''
  }

  function beginEdit() {
    beforeEdit = app.data
  }

  function endEdit() {
    if (beforeEdit && beforeEdit !== app.data) offerCheckinUndo('Availability updated.', beforeEdit)
    beforeEdit = null
  }

  /**
   * Undo only this player's check-in for the week, so edits by other people that arrived
   * meanwhile (in an online guild) are kept rather than blocking or being reverted.
   */
  function offerCheckinUndo(message, previous) {
    const week = weekIso
    const member = memberId
    const saved = (state) => own(getWeek(state, week).checkins, member)
    const before = saved(previous)
    const after = saved(app.data)
    showToast(message, {
      label: 'Undo',
      run: () => {
        if (stableJson(saved(app.data)) !== stableJson(after)) {
          showToast('Can’t undo: your availability has changed since.')
          return
        }
        app.data = restoreCheckin(app.data, week, member, before)
        showToast('Undone.')
      },
    })
  }

  function toggleOffered(characterId, offered) {
    app.data = setCharacterOffered(app.data, weekIso, memberId, characterId, offered)
  }

  function cantMakeIt() {
    if (closed) return
    const previous = app.data
    app.data = markUnavailable(app.data, weekIso, memberId)
    edits++
    offerCheckinUndo('Marked as not available this week', previous)
  }
</script>

<PageTitle
  icon="calendar"
  eyebrow="YOUR WEEK, YOUR WAY"
  title="When can you raid?"
  subtitle="Set your available times for this week or save a usual schedule."
>
  {#snippet action()}<span class="badge checkin-badge" class:success={checkin.checkedIn}
      ><Icon name={checkin.checkedIn ? 'check' : 'clock'} size={15} />
      {closed ? 'Week locked' : checkin.checkedIn ? 'Checked in this week' : 'Check-in needed'}</span
    >{/snippet}
</PageTitle>

<WeekBar />

<section class="schedule-summary" aria-label="Your usual schedule">
  {#if usual}
    <div>
      <strong>{checkin.paused ? 'Usual schedule paused' : 'Your usual schedule is saved'}</strong>
      <small
        >{availabilitySource(app.data, weekIso, memberId)} · One-off changes keep future weeks unchanged.</small
      >
    </div>
    <div class="buttons">
      <button disabled={closed} onclick={editThisWeek}>Change this week</button>
      <button onclick={() => (usualOpen = true)}>Change my usual schedule</button>
      <button onclick={markAway}>Away dates</button>
      {#if canResetToUsual}
        <button disabled={closed} onclick={() => (resetConfirm = true)}>Reset this week to usual times</button
        >
      {/if}
    </div>
  {:else if checkin.ranges.length && !closed}
    <button onclick={repeatWeek}>Repeat weekly</button>
  {:else}
    <button onclick={() => (usualOpen = true)}>Repeat weekly</button>
  {/if}
</section>
<UsualScheduleEditor
  open={usualOpen}
  onclose={() => (usualOpen = false)}
  {memberId}
  {editor}
  oneditorchange={(value) => chooseView('editor', value)}
/>
<Modal open={resetConfirm} onclose={() => (resetConfirm = false)} label="Reset this week to usual times">
  <h2>Reset this week to your usual times?</h2>
  <p>
    This replaces the available, preferred, and tentative times saved for {formatWeekRange(weekIso)}. Raid
    participation and character choices stay as they are, and other weeks are unchanged.
  </p>
  <div class="buttons">
    <button onclick={() => (resetConfirm = false)}>Keep this week’s times</button>
    <button class="primary" onclick={resetWeekToUsual}>Reset this week</button>
  </div>
</Modal>

{#if !myCharacters.length}
  <OnboardingChecklist {memberId} {weekIso} />
{:else if firstVisit && !answered}
  <p class="note first-answer">
    Your times are in <strong>{zoneName}</strong>, where it’s {zoneClock} now. Mark when you can raid, or choose
    <em>Can’t make it this week</em>. Either answer completes your setup.
  </p>
{:else if firstVisit && answered}
  <section class="panel setup-done" aria-label="Setup complete">
    <h2>You’re set for raid planning</h2>
    <ul>
      <li>
        Character: <strong>{mainCharacter?.name}</strong> · {mainCharacter?.spec}
        {mainCharacter?.class}
      </li>
      <li>Times in: <strong>{zoneName}</strong></li>
      <li>This week: <strong>{weekStatus(app.data, weekIso, memberId)}</strong></li>
    </ul>
    <p>
      Your officers can now plan around your times. Answer announced raids in Raids; availability does not
      guarantee a place. When a roster with you on it is published, it appears in Raids for you to confirm.
    </p>
    <button class="primary" onclick={() => (app.view = 'home')}>Go to Raids</button>
  </section>
{/if}

{#if closed}
  <p class="note warning" role="status">
    The week of {formatMonthDay(weekIso)} is locked. You can change this week and last week (from {formatMonthDay(
      firstOpenWeek(app.data, now),
    )}).
    <button class="primary" onclick={goToThisWeek}>Go to this week</button>
  </p>
{:else if deadlineAhead}
  <p class="note checkin-deadline">
    Answer by <strong>{formatDeadline(deadline, displayZone(app.data.guild))}</strong>.
    {canManage() ? '' : 'You can still change your times after that.'}
  </p>
{/if}

<div class="schedule-layout">
  <div
    class="panel availability-times"
    id="availability-panel-times"
    role="region"
    aria-label="This week’s available times"
    aria-disabled={closed || undefined}
    onpointerdowncapture={(event) => {
      if (!closed) return
      event.preventDefault()
      event.stopPropagation()
      lockedWeekTapped()
    }}
  >
    <div class="availability-heading">
      <div>
        <h2>This week’s available times</h2>
      </div>
    </div>
    <!-- Stays in view on long phone forms: which week this edits, what it covers, and whether it saved. -->
    <div class="availability-save">
      <p class="edit-scope">
        Week of {formatWeekRange(weekIso)} · This week only · helps plan {app.data.settings.raids.length === 1
          ? app.data.settings.raids[0].name
          : `all ${app.data.settings.raids.length} raids`}
      </p>
      <InlineSaveStatus />
    </div>
    <div class="editor-toolbar">
      <div class="buttons editor-choice segmented" role="group" aria-label="Availability editor">
        <button aria-pressed={editor === 'ranges'} onclick={() => chooseView('editor', 'ranges')}
          ><Icon name="clock" size={16} /> Enter times</button
        >
        <button aria-pressed={editor === 'grid'} onclick={() => chooseView('editor', 'grid')}
          ><Icon name="dashboard" size={16} /> Paint grid</button
        >
      </div>
      <span class="editor-hint"
        >{editor === 'ranges' ? 'Open a day to add or edit times' : 'Click or drag to mark your times'}</span
      >
    </div>
    {#if checkin.absentDates?.length}
      <p class="note" role="status">
        Away this week: {checkin.absentDates.map((date) => formatMonthDay(date)).join(', ')}.
      </p>
    {/if}
    <details
      class="editor-options"
      open={editingOptionsOpen || kind !== 'firm'}
      ontoggle={(event) => (editingOptionsOpen = event.currentTarget.open)}
    >
      <summary
        ><span>More time options</span>
        <span
          >· {kind === 'firm' ? 'Available times' : KIND_LABELS[kind]}{checkin.preferredRanges?.length ||
          checkin.tentativeRanges?.length
            ? ' · additional times saved'
            : ''}</span
        ></summary
      >

      <p class="note">
        Preferred and tentative times apply to this week only. A usual schedule repeats available times only.
      </p>
      <div class="buttons kind-choice" role="group" aria-label="Mark times as">
        <button class="kind-firm" aria-pressed={kind === 'firm'} onclick={() => (kind = 'firm')}
          ><Icon name="check" size={16} /> Available</button
        >
        <button
          class="kind-preferred"
          aria-pressed={kind === 'preferred'}
          onclick={() => (kind = 'preferred')}><Icon name="spark" size={16} /> Preferred</button
        >
        <button
          class="kind-tentative"
          aria-pressed={kind === 'tentative'}
          onclick={() => (kind = 'tentative')}><Icon name="clock" size={16} /> Tentative</button
        >
      </div>
      {#if kind !== 'firm'}
        <p class="note">
          {kind === 'preferred'
            ? 'Preferred times are times you can definitely make and would most like to raid.'
            : 'Tentative times are maybes. Officers see them, but you are only rostered there if they confirm with you.'}
        </p>
      {/if}
    </details>
    {#if editor === 'ranges'}
      <AvailabilityRanges
        {weekIso}
        grid={app.data.guild}
        ranges={kindRanges}
        onpaint={paint}
        oneditstart={beginEdit}
        oneditend={endEdit}
      />
    {:else}
      <AvailabilityGrid
        {weekIso}
        grid={app.data.guild}
        ranges={kindRanges}
        preferredRanges={checkin.preferredRanges ?? []}
        tentativeRanges={checkin.tentativeRanges ?? []}
        kindLabel={KIND_LABELS[kind]}
        onpaint={paint}
        oneditstart={beginEdit}
        oneditend={endEdit}
      />
    {/if}
    <div class="buttons form-actions">
      <button onclick={cantMakeIt}>Can’t make it this week</button>
      <small role="status">{status}</small>
    </div>
    {#if !closed}
      {#key weekIso}
        <ScheduleSaveBar {edits} answered={checkin.checkedIn} {weekIso} />
      {/key}
    {/if}
  </div>
  <div class="schedule-extras">
    <details class="usual-schedule away-dates">
      <summary
        ><span
          ><Icon name="calendar" size={17} /> Away dates{absences.length ? ` (${absences.length})` : ''}</span
        ><small>Skip specific dates or pause your usual schedule until you return.</small></summary
      >
      <p class="note">
        Specific dates use {app.data.guild.timezone}. Only those dates are skipped; your saved times stay
        underneath.
      </p>
      <form class="away-form" onsubmit={addAbsence}>
        <label class="field">Away from<input type="date" required bind:value={awayFrom} /></label>
        <label class="field">To<input type="date" min={awayFrom} bind:value={awayTo} /></label>
        <button>Mark away</button>
      </form>
      {#if absences.length}
        <ul class="away-list">
          {#each absences as span (span.from)}
            <li>
              <span
                >{formatMonthDay(span.from)}{span.to !== span.from
                  ? ` – ${formatMonthDay(span.to)}`
                  : ''}</span
              ><button onclick={() => changeAbsence(span.from, span.to, false)}>Remove</button>
            </li>
          {/each}
        </ul>
      {/if}
      {#if usual}<UsualSchedulePause {memberId} />{/if}
    </details>
    {#if usual}<UsualSchedule {memberId} {weekIso} />{/if}
  </div>

  <details class="raid-preferences" bind:open={raidPreferencesOpen}>
    <summary>Raid preferences · characters and participation</summary>
    <p class="note">
      Optional choices for this week, including raid types with no announced date. For an announced raid,
      choose your character when answering in Raids.
    </p>
    <div class="availability-characters" id="availability-panel-characters">
      <div class="availability-heading">
        <span class="step-number">02</span>
        <div>
          <h2>Who are you bringing?</h2>
          <p>Choose a raid and offer your characters.</p>
        </div>
      </div>
      {#if !myCharacters.length}
        <p class="note warning">Add a character before officers can include you in a roster.</p>
        <button onclick={() => (app.view = 'characters')}>Add my first character</button>
      {/if}
      <RaidSelector />
      <fieldset class="plain" disabled={closed}>
        <label class="checkbox-row"
          ><input
            type="checkbox"
            checked={participating}
            onchange={(e) =>
              (app.data = setRaidParticipation(
                app.data,
                weekIso,
                memberId,
                raid.id,
                e.currentTarget.checked,
              ))}
          />Participate in {raid.name} this week</label
        >
        <p>Choose characters for {raid.name}. Your other raid choices stay separate.</p>
        {#each myCharacters as character (character.id)}
          <div
            class="character-card"
            class:offered={participating && isOffered(checkin, character.id, raid.id)}
            style:--class={CLASS_COLORS[character.class]}
          >
            <div class="character-identity">
              <span class="character-avatar"><Icon name="character" size={22} /></span>
              <div>
                <strong>{character.name}</strong><small
                  >{character.spec} {character.class} · {character.role}</small
                >
              </div>
            </div>
            <label>
              <input
                type="checkbox"
                checked={isOffered(checkin, character.id, raid.id)}
                disabled={!participating}
                onchange={(e) => toggleOffered(character.id, e.currentTarget.checked)}
              />
              Offer {character.name} for {raid.name}
            </label>
          </div>
        {/each}
      </fieldset>
      {#if !offeringAny}
        <p class="note warning">
          You aren’t offering any characters this week, so the planner can’t place you.
        </p>
      {/if}
      <p class="note">
        New weeks use your usual schedule when saved. Raid and character choices are specific to each week.
      </p>
      <div class="availability-finish">
        <span class="step-number"><Icon name="check" size={17} /></span>
        <div>
          <strong>That’s your check-in.</strong>
          <p>Your changes save automatically. When you’re selected, your assignment appears in Raids.</p>
          <button class="text-button" onclick={() => (app.view = 'home')}
            >View my raids <Icon name="arrow" size={15} /></button
          >
        </div>
      </div>
    </div>
  </details>
</div>

<style>
  .schedule-layout {
    display: grid;
    gap: 16px;
  }
  .raid-preferences > summary {
    cursor: pointer;
    padding-block: 14px;
  }
  .schedule-summary {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 8px 16px;
    padding: 12px 0;
    margin-bottom: 12px;
    border-bottom: 1px solid var(--line);
  }
  .schedule-summary small {
    font-size: 13px;
  }
  .editor-options {
    margin-block: 8px 12px;
  }
  .editor-options > summary {
    cursor: pointer;
    min-height: 44px;
    display: flex;
    align-items: center;
    gap: 4px;
    color: var(--gold);
  }
  .editor-options > summary span {
    color: var(--muted);
    font-size: 13px;
  }

  .availability-save {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 4px 12px;
    padding: 0;
  }
  .setup-done ul {
    margin: 0.5rem 0;
    padding-left: 1.25rem;
  }
  .edit-scope {
    margin: 0.25rem 0;
    font-size: 13px;
    color: var(--muted);
  }
  .editor-choice {
    margin: 0;
  }
  .kind-choice {
    align-items: center;
    margin: 0 0 1rem;
  }
  .availability-heading {
    display: flex;
    align-items: center;
    gap: 12px;
    margin-bottom: 16px;
  }
  .availability-heading p {
    font-size: 12px;
    margin: 4px 0 0;
  }
  .editor-toolbar {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    gap: 12px;
    align-items: center;
    padding: 14px 0;
    margin-top: 12px;
    border-top: 1px solid var(--line);
  }
  .editor-hint {
    font-size: 11px;
    color: var(--muted);
  }
  .editor-choice button,
  .kind-choice button {
    display: inline-flex;
    align-items: center;
    gap: 6px;
  }
  .kind-choice {
    gap: 6px;
  }
  .kind-choice button {
    flex: 1;
    justify-content: center;
    font-size: 12px;
    background: transparent;
  }
  .kind-choice .kind-firm[aria-pressed='true'] {
    color: var(--green);
    border-color: var(--green);
    background: #90c5a312;
  }
  .kind-choice .kind-preferred[aria-pressed='true'] {
    color: var(--gold);
    border-color: var(--gold);
    background: #dbb57412;
  }
  .kind-choice .kind-tentative[aria-pressed='true'] {
    color: var(--blue);
    border-color: var(--blue);
    background: #98bddc12;
  }
  .form-actions {
    padding-block: 18px;
    border-block: 1px solid var(--line);
  }
  .form-actions small {
    flex: 1 1 200px;
  }
  .schedule-extras {
    margin-top: 20px;
  }
  .away-form {
    margin-top: 18px;
  }
  .away-dates summary > span {
    display: inline-flex;
    align-items: center;
    gap: 10px;
  }
  .away-dates summary small {
    padding-left: 26px;
    margin-top: 5px;
  }
  .character-card {
    border-top: 1px solid var(--line);
    border-left: 3px solid var(--class);
    padding: 18px;
    background: var(--panel);
  }
  .character-card.offered {
    background: color-mix(in srgb, var(--class) 5%, var(--panel));
  }
  .character-identity {
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .character-identity > div {
    min-width: 0;
  }
  .character-identity strong {
    color: var(--class);
  }
  .character-avatar {
    width: 40px;
    height: 40px;
    flex-shrink: 0;
    display: grid;
    place-items: center;
    border-radius: 10px;
    background: color-mix(in srgb, var(--class) 12%, var(--panel));
    color: var(--class);
  }
  .availability-finish {
    display: flex;
    gap: 12px;
    border-top: 1px solid var(--line);
    margin-top: 24px;
    padding-top: 22px;
  }
  .availability-finish p {
    font-size: 12px;
    margin: 6px 0 0;
  }
  .availability-finish .step-number {
    color: var(--green);
    border-color: #426a50;
    background: #90c5a30a;
  }
  @media (max-width: 760px) {
    .checkin-badge {
      display: none;
    }
    .availability-save :global(.save-status) {
      margin: 4px 0;
      font-size: 12px;
    }
    .availability-save .edit-scope {
      flex-basis: 100%;
      font-size: 13px;
    }
    .availability-heading {
      margin-bottom: 10px;
    }
    .editor-toolbar {
      gap: 8px;
      padding-block: 12px;
      margin-top: 10px;
    }
    .editor-hint {
      display: none;
    }
  }
  @media (max-width: 400px) {
    .kind-choice button {
      padding-inline: 6px;
      gap: 4px;
      font-size: 13px;
    }
  }
  .away-form {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem 1rem;
    align-items: end;
  }
  .away-list {
    list-style: none;
    padding: 0;
  }
  .away-list li {
    display: flex;
    justify-content: space-between;
    align-items: center;
    gap: 1rem;
    padding: 0.25rem 0;
  }
</style>
