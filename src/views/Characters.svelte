<script>
  import CharacterDialog from '../components/CharacterDialog.svelte'
  import PageTitle from '../components/PageTitle.svelte'
  import { app } from '../lib/app.svelte.js'
  import { RAIDER_TUTORIAL } from '../lib/features.js'
  import { CLASS_COLORS } from '../lib/constants.js'
  import { characterById, charactersOf, setMainCharacter } from '../lib/model.js'
  import { hasGivenAvailability, onboardingSteps } from '../lib/personal-raids.js'
  import { showToast } from '../lib/toast.svelte.js'

  let { embedded = false } = $props()

  function makeMain(character) {
    app.data = setMainCharacter(app.data, app.data.currentMemberId, character.id)
    showToast(`${character.name} is now your main.`)
  }

  /** null: dialog closed. { characterId: null }: adding. { characterId }: editing. */
  let editing = $state(null)

  const myCharacters = $derived(charactersOf(app.data, app.data.currentMemberId))
  const needsAvailability = $derived(
    !hasGivenAvailability(app.data, app.data.currentWeek, app.data.currentMemberId),
  )
  const editingCharacter = $derived(
    editing?.characterId ? characterById(app.data, editing.characterId) : null,
  )
  const answerStep = $derived(onboardingSteps(app.data, app.data.currentMemberId)[2])
</script>

{#if embedded}
  <div class="embedded-heading">
    <div>
      <h2>Your characters</h2>
      <p>Your main is the default. Change character or spec when answering a raid.</p>
    </div>
    <button class="primary" onclick={() => (editing = { characterId: null })}>+ Add character</button>
  </div>
{:else}
  <PageTitle
    eyebrow="YOUR ADVENTURERS"
    title="My characters"
    subtitle="Manage your main and alts. Change character or spec when answering a raid."
  >
    {#snippet action()}
      <button class="primary" onclick={() => (editing = { characterId: null })}>+ Add character</button>
    {/snippet}
  </PageTitle>
{/if}

{#if !myCharacters.length}
  <section class="panel" aria-label="Your first character">
    <h2>Add the character you want to raid with</h2>
    <p>
      Your officers need a character and role before they can include you in a roster. Start with one; you can
      add alts later.
    </p>
    <button class="primary" onclick={() => (editing = { characterId: null })}>Add my first character</button>
    {#if RAIDER_TUTORIAL}
      <button onclick={() => (app.tutorialRequested = true)}>Guide me through setup</button>
    {/if}
  </section>
{:else if needsAvailability}
  <section class="panel" aria-label="Next setup step">
    <h2>Your character is ready</h2>
    <p>
      Next, let your officers know when you can raid. You can also tell them you’re unavailable this week.
    </p>
    <button class="primary" onclick={() => (app.view = answerStep.view)}>{answerStep.action}</button>
  </section>
{/if}

<div class="character-list">
  {#each myCharacters as character (character.id)}
    <div class="character-card" style:--class={CLASS_COLORS[character.class]}>
      <span class="badge">{character.main ? 'MAIN' : 'ALT'}</span>
      <h2>{character.name}</h2>
      <p>{character.spec} {character.class}</p>
      <small>{character.realm} · {character.role}</small>
      <div class="buttons spaced-top">
        <button onclick={() => (editing = { characterId: character.id })}>Edit character</button>
        {#if !character.main}
          <button onclick={() => makeMain(character)}>Make main</button>
        {/if}
      </div>
    </div>
  {/each}
</div>

<CharacterDialog open={editing !== null} character={editingCharacter} onclose={() => (editing = null)} />

<style>
  .embedded-heading {
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 1rem;
  }
  .embedded-heading h2,
  .embedded-heading p {
    margin: 0;
  }
</style>
