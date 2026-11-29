<script>
  import { tick, untrack } from 'svelte'
  import { app } from '../lib/app.svelte.js'
  import { readCharacterFields } from '../lib/forms.js'
  import { charactersOf, saveCharacter } from '../lib/model.js'
  import { readTutorial, saveTutorial, tutorialWeek } from '../lib/raider-tutorial.js'
  import { flushOnlineChanges, remote } from '../lib/remote/sync.svelte.js'
  import { localSave } from '../lib/save-status.svelte.js'
  import CharacterFields from './CharacterFields.svelte'
  import Modal from './Modal.svelte'

  // App keys this component by guild + member so an open tutorial cannot cross accounts.
  let { scope } = $props()
  const previous = untrack(() => readTutorial(scope))
  let open = $state(previous.status === 'active')
  let step = $state(previous.step)
  let busy = $state(false)
  let error = $state('')
  let heading
  const memberId = $derived(app.data.currentMemberId)
  const characters = $derived(charactersOf(app.data, memberId))
  const main = $derived(characters.find((character) => character.main) ?? characters[0])
  const STEPS = ['Character', 'Availability']
  const titles = ['Add your raiding character', 'Set your availability']

  $effect(() => {
    if (!app.tutorialRequested) return
    app.tutorialRequested = false
    const saved = readTutorial(scope)
    step = saved.status === 'complete' ? 0 : saved.step
    error = ''
    open = true
  })
  $effect(() => {
    if (!open) return
    // A failed save, retired character or different device must not skip the character step.
    if (step > 0 && !characters.length) step = 0
    saveTutorial(scope, 'active', step)
  })
  $effect(() => {
    if (!open) return
    void step
    void tick().then(() => heading?.focus())
  })

  function pause() {
    if (!open) return
    saveTutorial(scope, 'paused', step)
    open = false
  }

  async function next() {
    if (busy) return
    busy = true
    error = ''
    try {
      await flushOnlineChanges()
      if (remote.guildId ? remote.status !== 'saved' : localSave.status === 'error')
        throw new Error('Your changes have not saved yet. Keep this tutorial open and try again.')
      if (open && characters.length) step = 1
    } catch (failure) {
      error = failure.message
    } finally {
      busy = false
    }
  }

  function addCharacter(event) {
    event.preventDefault()
    const result = saveCharacter(app.data, memberId, readCharacterFields(new FormData(event.currentTarget)))
    if (result.error) {
      error = result.error
      return
    }
    app.data = result.state
    void next()
  }

  /** The last step hands off to the real paint grid, on a week the player can change. */
  function setAvailability() {
    saveTutorial(scope, 'complete', 1)
    open = false
    app.data = { ...app.data, currentWeek: tutorialWeek(app.data) }
    app.view = 'availability'
  }
</script>

<Modal open={open && !remote.hasUnsavedDraft} onclose={pause} label="Raider tutorial">
  <div class="tutorial">
    <p class="eyebrow gold">WELCOME TO {app.data.guild.name}</p>
    <ol class="tutorial-progress" aria-label="Tutorial progress">
      {#each STEPS as label, index (label)}
        <li
          class:current={step === index}
          class:done={step > index}
          aria-current={step === index ? 'step' : undefined}
        >
          <span aria-hidden="true">{step > index ? '✓' : index + 1}</span>{label}
        </li>
      {/each}
    </ol>
    <p class="note">Step {step + 1} of {STEPS.length}</p>
    <h2 bind:this={heading} tabindex="-1">{titles[step]}</h2>

    {#if step === 0}
      {#if main}
        <p>Your character is already here. You can keep going without adding another.</p>
        <div class="tutorial-card">
          <strong>{main.name}</strong>
          <p>{main.spec} {main.class} · {main.role}</p>
          <small>{main.realm}</small>
        </div>
        <button class="primary" disabled={busy} onclick={next}>{busy ? 'Checking save…' : 'Continue'}</button>
      {:else}
        <p>
          Add the character you want to bring. This saves to {remote.guildId
            ? 'your guild profile'
            : 'this browser'}; alts can wait.
        </p>
        <form onsubmit={addCharacter}>
          <fieldset class="plain" disabled={busy}>
            <div class="tutorial-fields"><CharacterFields /></div>
            <p class="note">Choosing a specialization suggests your raid role.</p>
            <button class="primary">{busy ? 'Saving…' : 'Save my character & continue'}</button>
          </fieldset>
        </form>
      {/if}
    {:else}
      <p>Now let’s set your availability for the week, so your officers know when you can raid.</p>
      <button class="primary" onclick={setAvailability}>Set my availability</button>
    {/if}

    {#if error}<p class="warning" role="alert">{error}</p>{/if}
    <div class="tutorial-footer">
      {#if step > 0}<button
          disabled={busy}
          onclick={() => {
            step--
            error = ''
          }}>Back</button
        >{/if}
      <button onclick={pause}>Finish later</button>
      <small>Reopen from Profile → Raider tutorial. Saved answers are kept.</small>
    </div>
  </div>
</Modal>

<style>
  .tutorial {
    clear: both;
  }
  .tutorial-progress {
    display: flex;
    gap: 12px;
    list-style: none;
    padding: 0;
    margin: 20px 0;
  }
  .tutorial-progress li {
    display: flex;
    flex: 1;
    flex-direction: column;
    gap: 6px;
    color: var(--muted);
    font-size: 12px;
  }
  .tutorial-progress span {
    display: grid;
    place-items: center;
    width: 30px;
    height: 30px;
    border: 1px solid var(--line);
    border-radius: 50%;
  }
  .tutorial-progress .current {
    color: var(--gold);
  }
  .current span {
    border-color: var(--gold);
    background: #dbb57412;
  }
  .tutorial-progress .done {
    color: var(--green);
  }
  h2:focus {
    outline: none;
  }
  .tutorial-fields {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 14px;
  }
  .tutorial-fields :global(input),
  .tutorial-fields :global(select) {
    width: 100%;
    min-width: 0;
  }
  .tutorial-card {
    padding: 16px;
    margin: 16px 0;
    border: 1px solid var(--line);
    border-radius: 10px;
    background: var(--bg);
  }
  .tutorial-card p:last-child {
    margin-bottom: 0;
  }
  .tutorial-footer {
    display: flex;
    flex-wrap: wrap;
    gap: 10px;
    border-top: 1px solid var(--line);
    margin-top: 24px;
    padding-top: 16px;
  }
  .tutorial-footer small {
    flex-basis: 100%;
  }
  @media (max-width: 600px) {
    .tutorial-fields {
      grid-template-columns: 1fr;
    }
  }
</style>
