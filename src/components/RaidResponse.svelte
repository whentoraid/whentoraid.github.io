<script>
  import { untrack } from 'svelte'
  import { MAX_RESPONSE_NOTE } from '../lib/raid-services.js'
  import { placeStatus } from '../lib/raid-status.js'
  import {
    canRespondAs,
    loadRaidResponses,
    respondToRaid,
    responseKey,
  } from '../lib/raid-responses.svelte.js'

  /**
   * A rostered player confirms their place or reports a problem. Responses stay open after the
   * check-in deadline, since that is when late changes matter most.
   * `item` is one of `personalRaids()`, with the player's assignment.
   */
  let { item, memberId, onstatus = () => {} } = $props()

  const key = $derived(responseKey(item.weekIso, item.raidId, item.plan))
  const canRespond = $derived(canRespondAs(memberId))
  let response = $state(null)
  let loadedKey = $state(null)
  let reporting = $state(false)
  let note = $state('')
  let saving = $state(false)
  let error = $state('')
  /** M12: the answer that did not reach the server, for Try again. */
  let failed = $state(null)
  const current = $derived(loadedKey === key ? response : null)
  $effect(() => {
    const label =
      loadedKey === key ? placeStatus(current) : error ? 'Confirmation unavailable' : 'Loading confirmation'
    untrack(() => onstatus(label))
  })

  $effect(() => {
    const wanted = key
    loadRaidResponses(item.weekIso, item.raidId, item.plan)
      .then((byMember) => {
        if (wanted !== key) return
        response = byMember[memberId] ?? null
        loadedKey = wanted
        error = ''
        failed = null
      })
      .catch((e) => {
        if (wanted === key) error = e.message
      })
  })

  async function respond(status, text = status === 'unavailable' ? note.trim() : '') {
    // The roster this answer is for; if it is republished meanwhile, the answer is not shown as current.
    const answered = key
    saving = true
    error = ''
    failed = null
    try {
      await respondToRaid({
        week: item.weekIso,
        raidId: item.raidId,
        published: item.plan,
        memberId,
        status,
        note: text,
      })
      if (answered !== key) return
      response = { member_id: memberId, status, note: text }
      loadedKey = answered
      reporting = false
      note = ''
    } catch (e) {
      error = e.message
      failed = { status, note: text, key: answered }
    } finally {
      saving = false
    }
  }

  /**
   * Before sending a failed answer again, check it still applies: the roster may have been
   * republished, or the first try may have reached the server after all.
   */
  async function retry() {
    const attempt = failed
    if (attempt.key !== key) {
      failed = null
      error = 'The roster changed since you answered. Check your place, then answer again.'
      return
    }
    saving = true
    try {
      const saved = (await loadRaidResponses(item.weekIso, item.raidId, item.plan))[memberId]
      if (attempt.key !== key) return
      if (saved?.status === attempt.status && (saved.note ?? '') === attempt.note) {
        response = saved
        loadedKey = attempt.key
        failed = null
        error = ''
        return
      }
    } catch (e) {
      error = e.message
      return
    } finally {
      saving = false
    }
    await respond(attempt.status, attempt.note)
  }
</script>

<div class="raid-response">
  {#if loadedKey === key}
    <span class="badge" class:success={current?.status === 'confirmed'}>{placeStatus(current)}</span>
  {/if}
  {#if loadedKey === key && !current && canRespond}
    <p class="status">Your officers picked you. Let them know you’ll be there.</p>
  {:else if current?.status === 'confirmed'}
    <p class="status confirmed">
      {canRespond ? 'You' : 'This player'} confirmed {canRespond ? 'you’ll' : 'they’ll'} be there.
    </p>
  {:else if current?.status === 'tentative'}
    <p class="status warning">
      {canRespond ? 'You’re' : 'This player is'} tentative. The officers can see this place is uncertain.
    </p>
  {:else if current?.status === 'unavailable'}
    <p class="status warning">
      {canRespond ? 'You' : 'This player'} told the officers {canRespond ? 'you' : 'they'} can’t make it{current.note
        ? `: “${current.note}”`
        : '.'}
    </p>
  {/if}

  {#if !canRespond}
    <p class="note">Only this player can confirm or report a problem, after signing in.</p>
  {:else if reporting}
    <label class="field">
      What’s changed? (optional)
      <textarea
        bind:value={note}
        maxlength={MAX_RESPONSE_NOTE}
        rows="2"
        placeholder="e.g. Working late, can join at 9"></textarea>
    </label>
    <div class="buttons">
      <button disabled={saving} onclick={() => respond('unavailable')}>Tell the officers</button>
      <button disabled={saving} onclick={() => (reporting = false)}>Cancel</button>
    </div>
  {:else}
    <div class="buttons">
      {#if current?.status !== 'confirmed'}
        <button class="primary" disabled={saving} onclick={() => respond('confirmed')}
          >{saving ? 'Saving…' : 'I’ll be there'}</button
        >
      {/if}
      {#if current?.status !== 'tentative'}
        <button disabled={saving} onclick={() => respond('tentative')}>Tentative</button>
      {/if}
      {#if current?.status !== 'unavailable'}
        <button disabled={saving} onclick={() => (reporting = true)}>I can’t make it</button>
      {/if}
    </div>
  {/if}
  {#if error}
    <p role="alert" class="warning">
      {failed ? `Your answer was not saved: ${error}` : error}
      {#if failed && canRespond}<button disabled={saving} onclick={retry}>Try again</button>{/if}
    </p>
  {/if}
</div>

<style>
  .raid-response {
    margin-top: 1rem;
  }
  .status {
    margin: 0.5rem 0;
  }
  .confirmed {
    color: var(--green, #92c892);
  }
  textarea {
    width: 100%;
  }
</style>
