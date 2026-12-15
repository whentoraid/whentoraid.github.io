<script>
  import { app } from '../lib/app.svelte.js'
  import { readTutorial } from '../lib/raider-tutorial.js'
  import { remote } from '../lib/remote/sync.svelte.js'
  import { formatWeekRange } from '../lib/time.js'
  import { acceptWeeklyQuest, offersWeeklyQuest, questWeek } from '../lib/weekly-quest.js'
  import Modal from './Modal.svelte'

  // App keys this component by guild + member, so "Not now" lasts until the next visit or account switch.
  let { scope } = $props()
  let handled = $state(false)

  const offered = $derived(
    offersWeeklyQuest(app.data, {
      online: Boolean(remote.guildId),
      officer: remote.officer,
      memberId: app.data.currentMemberId,
    }),
  )
  // Never on top of the tutorial, an unsaved-edit review, or the grid the quest leads to.
  const open = $derived(
    !handled &&
      offered &&
      app.view !== 'availability' &&
      !app.tutorialRequested &&
      !remote.hasUnsavedDraft &&
      readTutorial(scope).status !== 'active',
  )
  const week = $derived(formatWeekRange(questWeek(app.data)))

  function accept() {
    handled = true
    acceptWeeklyQuest(scope)
  }
</script>

<Modal {open} onclose={() => (handled = true)} label="New quest: Set your availability for the week">
  <div class="quest-scroll">
    <div class="quest-mark" aria-hidden="true">!</div>
    <p class="quest-kicker">New quest · {app.data.guild.name}</p>
    <h2>Set your availability for the week</h2>
    <p>
      Your raid leaders are planning the week of <strong>{week}</strong>, and they can’t plan without knowing
      when you can raid.
    </p>
    <h3>Objectives</h3>
    <ul class="quest-objectives">
      <li>Paint the times you can raid this week</li>
      <li>Press <strong>Save my schedule</strong></li>
    </ul>
    <h3>Reward</h3>
    <p>Your officers can plan raids around you.</p>
    <div class="quest-actions">
      <button class="primary" onclick={accept}>Accept quest</button>
      <button onclick={() => (handled = true)}>Not now</button>
    </div>
  </div>
</Modal>
