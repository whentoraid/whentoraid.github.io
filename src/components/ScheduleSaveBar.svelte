<script>
  import { untrack } from 'svelte'
  import { app } from '../lib/app.svelte.js'
  import { flushOnlineChanges, remote } from '../lib/remote/sync.svelte.js'
  import { localSave } from '../lib/save-status.svelte.js'
  import { formatWeekRange } from '../lib/time.js'
  import { IDLE_SAVE_PROMPT_MS } from '../lib/weekly-quest.js'
  import Modal from './Modal.svelte'

  /**
   * Edits save on their own; this bar is the visible "it's saved" moment players asked for.
   * `edits` counts this player's changes on the page; Availability keys this bar by week.
   */
  let { edits, answered, weekIso } = $props()
  let confirmed = $state(untrack(() => edits))
  /** The edit count when the idle prompt last asked, so it asks once per pause, not on a loop. */
  let askedAt = $state(null)
  let saving = $state(false)
  let error = $state('')
  let idleOpen = $state(false)
  let doneOpen = $state(false)

  const dirty = $derived(edits !== confirmed)
  const where = $derived(remote.guildId ? 'online' : 'in this browser')
  const syncStatus = $derived(remote.guildId ? remote.status : localSave.status)
  const hint = $derived.by(() => {
    if (saving || syncStatus === 'saving') return 'Saving…'
    if (syncStatus === 'error' || syncStatus === 'stale')
      return 'Your last change has not reached the server.'
    if (dirty) return 'Done painting? Save your schedule.'
    if (answered) return 'Your schedule for this week is saved.'
    return 'Paint the times you can raid, then save.'
  })

  $effect(() => {
    if (!dirty || edits === askedAt || saving || idleOpen || doneOpen) return
    const timer = setTimeout(() => {
      askedAt = edits
      idleOpen = true
    }, IDLE_SAVE_PROMPT_MS)
    return () => clearTimeout(timer)
  })

  async function save() {
    if (saving) return
    idleOpen = false
    error = ''
    if (!answered) {
      error = 'Paint at least one time on the grid first, or choose “Can’t make it this week”.'
      return
    }
    saving = true
    const target = edits
    try {
      await flushOnlineChanges()
      if (remote.guildId ? remote.status !== 'saved' : localSave.status === 'error')
        throw new Error('Your schedule did not save. Check your connection and press Save again.')
      confirmed = target
      doneOpen = true
    } catch (failure) {
      error = failure.message
    } finally {
      saving = false
    }
  }
</script>

<div class="schedule-save-bar" class:dirty>
  <button class="primary save-schedule" disabled={saving} onclick={save}>
    {saving ? 'Saving…' : !dirty && answered ? '✓ Schedule saved' : 'Save my schedule'}
  </button>
  <p class="save-hint" class:warning={Boolean(error) || syncStatus === 'error'} role="status">
    {error || hint}
  </p>
</div>

<Modal open={idleOpen} onclose={() => (idleOpen = false)} label="Save your schedule?">
  <div class="quest-scroll">
    <p class="quest-kicker">Still there?</p>
    <h2>Save your schedule?</h2>
    <p>You’ve painted times for the week of {formatWeekRange(weekIso)}. Save them now, or keep painting.</p>
    <div class="quest-actions">
      <button class="primary" onclick={save}>Save my schedule</button>
      <button onclick={() => (idleOpen = false)}>Continue painting</button>
    </div>
  </div>
</Modal>

<Modal open={doneOpen} onclose={() => (doneOpen = false)} label="Quest complete">
  <div class="quest-scroll">
    <div class="quest-mark" aria-hidden="true">?</div>
    <p class="quest-kicker">Quest complete</p>
    <h2>Your schedule is saved</h2>
    <p>
      Your availability for the week of <strong>{formatWeekRange(weekIso)}</strong> is saved {where}, and your
      officers can see it now. You can come back and change it any time this week.
    </p>
    <div class="quest-actions">
      <button
        class="primary"
        onclick={() => {
          doneOpen = false
          app.view = 'home'
        }}>Go to Raids</button
      >
      <button onclick={() => (doneOpen = false)}>Keep editing</button>
    </div>
  </div>
</Modal>

<style>
  .schedule-save-bar {
    position: sticky;
    bottom: 0;
    z-index: 5;
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px 16px;
    margin-top: 16px;
    padding: 14px 0;
    background: var(--panel);
    border-top: 1px solid var(--line);
  }
  .save-schedule {
    min-height: 52px;
    padding-inline: 28px;
    font-size: 17px;
  }
  .schedule-save-bar:not(.dirty) .save-schedule {
    background: transparent;
    color: var(--green);
    border-color: var(--green);
    box-shadow: none;
  }
  .save-hint {
    flex: 1 1 200px;
    margin: 0;
    color: var(--muted);
  }
  .save-hint.warning {
    color: var(--red);
  }
  @media (max-width: 760px) {
    .schedule-save-bar {
      bottom: calc(70px + env(safe-area-inset-bottom));
    }
    .save-schedule {
      flex: 1 1 100%;
    }
  }
</style>
