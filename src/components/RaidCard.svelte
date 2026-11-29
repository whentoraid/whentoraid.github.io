<script>
  import { app } from '../lib/app.svelte.js'
  import { raidAnchor } from '../lib/action-inbox.js'
  import { displayZone } from '../lib/display.svelte.js'
  import { compactSessionLabel, exactSessionLabel } from '../lib/personal-raids.js'
  import { remote } from '../lib/remote/sync.svelte.js'
  import { standbyOnline } from '../lib/standby.svelte.js'
  import RaidQuickAnswer from './RaidQuickAnswer.svelte'
  import RaidResponse from './RaidResponse.svelte'
  import RaidBriefing from './RaidBriefing.svelte'
  import RaidChangeLog from './RaidChangeLog.svelte'
  import StandbyOffer from './StandbyOffer.svelte'

  let { item, memberId, now, featured = false, onopen, onstatus = () => {} } = $props()
  const personal = $derived(item.personal)
  const assigned = $derived(Boolean(personal?.assignment))
  const online = $derived(Boolean(remote.guildId) && remote.memberId === memberId)
  const zone = $derived(displayZone(app.data.guild))
  const datePart = (options) =>
    new Intl.DateTimeFormat('en-US', { timeZone: zone, ...options }).format(item.start)
</script>

<article
  class="raid-card"
  class:featured
  class:assigned
  id={raidAnchor(item.weekIso, item.raidId)}
  data-raid-key={`${item.weekIso}:${item.raidId}`}
  aria-label={`${item.raid.name} · ${datePart({ month: 'short', day: 'numeric' })}`}
  tabindex="-1"
>
  {#if featured}
    <div class="card-kicker">
      <span class="eyebrow gold"
        >{item.start <= now ? 'RAID IN PROGRESS' : assigned ? 'YOUR NEXT RAID' : 'NEXT ANNOUNCED RAID'}</span
      ><span class="raid-kind">{item.kind === 'published' ? 'Roster published' : 'Signups open'}</span>
    </div>
  {/if}
  <div class="raid-layout">
    <div class="raid-date" aria-hidden="true">
      <span>{datePart({ weekday: 'short' })}</span><strong>{datePart({ day: 'numeric' })}</strong><span
        >{datePart({ month: 'short' })}</span
      >
    </div>
    <div class="raid-information">
      <h3>{item.raid.name}</h3>
      <p class="raid-time" title={exactSessionLabel(item, zone)}>{compactSessionLabel(item, zone)}</p>
      {#if assigned}
        <p class="character">
          <strong>{personal.character?.name ?? 'Your assigned character'}</strong> · {personal.assignment
            .role}
        </p>
        {#if personal.character}<p class="character-detail">
            {personal.character.spec}
            {personal.character.class} · {personal.character.realm}
          </p>{/if}
      {/if}
    </div>
    <div class="raid-controls">
      {#if assigned}
        <RaidResponse item={personal} {memberId} {onstatus} />
        <button class="text-button roster-link" onclick={() => onopen(item)}
          >View published roster <span aria-hidden="true">↗</span></button
        >
      {:else if item.start > now}
        <RaidQuickAnswer {memberId} weekIso={item.weekIso} raidId={item.raidId} {now} compact {onstatus} />
      {:else}
        <p class="note">This raid has started. Signups are closed.</p>
        {#if online && standbyOnline() && personal}<StandbyOffer item={personal} {memberId} {now} />{/if}
        <button class="text-button" onclick={() => onopen(item)}>View published roster</button>
      {/if}
    </div>
  </div>
  {#if assigned && online}
    <div class="raid-context">
      <RaidBriefing item={personal} {now} />
      <RaidChangeLog item={personal} {memberId} />
      {#if featured}<button class="text-button" onclick={() => (app.view = 'profile')}
          >Follow your raids in your calendar <span aria-hidden="true">↗</span></button
        >{/if}
    </div>
  {/if}
</article>

<style>
  /* Long unbroken names (characters, raids) wrap instead of widening the page on phones. */
  .raid-information {
    min-width: 0;
    overflow-wrap: anywhere;
  }
  .raid-card {
    padding: 24px 0;
    border-bottom: 1px solid var(--line);
    min-width: 0;
    scroll-margin: 24px;
  }
  .raid-card:focus-visible {
    outline: 2px solid var(--gold);
    outline-offset: 5px;
  }
  .featured {
    padding: 24px;
    margin: 20px 0 28px;
    border: 1px solid #75613e;
    border-radius: var(--radius);
    background: #24251f;
  }
  .card-kicker {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    margin-bottom: 20px;
  }
  .raid-kind {
    color: var(--muted);
    font-size: 12px;
  }
  .raid-layout {
    display: grid;
    grid-template-columns: 52px minmax(0, 1fr);
    gap: 10px 20px;
    align-items: start;
  }
  .raid-date {
    display: grid;
    justify-items: start;
    line-height: 1.25;
    padding-top: 4px;
  }
  .raid-date span {
    color: var(--muted);
    font-size: 11px;
    text-transform: uppercase;
  }
  .raid-date strong {
    font-size: 30px;
    font-weight: 500;
    color: var(--text);
  }
  h3 {
    margin: 0;
    font-size: 19px;
    overflow-wrap: anywhere;
  }
  .featured h3 {
    font-family: 'Cinzel', serif;
    font-size: 25px;
  }
  .raid-time {
    margin: 6px 0;
    font-size: 13px;
    color: var(--muted);
  }
  .character {
    margin: 10px 0 2px;
    font-size: 14px;
  }
  .character-detail {
    margin: 0;
    color: var(--muted);
    font-size: 12px;
  }
  .raid-controls {
    grid-column: 2;
    min-width: 0;
  }
  .raid-context {
    margin-left: 72px;
  }
  .raid-controls :global(.raid-response) {
    margin-top: 0;
  }
  .raid-controls :global(button) {
    min-height: 44px;
  }
  .roster-link {
    margin-top: 6px;
  }
  @media (min-width: 1250px) {
    .assigned .raid-layout {
      grid-template-columns: 52px minmax(0, 1fr) minmax(280px, 0.9fr);
    }
    .assigned .raid-controls {
      grid-column: 3;
      grid-row: 1;
    }
  }
  :global(.week-board) .raid-layout {
    grid-template-columns: 38px minmax(0, 1fr);
    gap: 10px 12px;
  }
  :global(.week-board) .raid-controls {
    grid-column: 1 / -1;
    grid-row: auto;
  }
  :global(.week-board) .raid-context {
    margin-left: 0;
  }
  :global(.week-board) h3 {
    font-size: 17px;
  }
  @media (max-width: 600px) {
    .featured {
      padding: 18px;
    }
    .featured h3 {
      font-size: 21px;
    }
    .raid-layout {
      grid-template-columns: 38px minmax(0, 1fr);
      gap: 12px;
    }
    .raid-controls {
      grid-column: 1 / -1;
    }
    .raid-context {
      margin-left: 0;
    }
    .card-kicker {
      flex-wrap: wrap;
      gap: 6px;
    }
    .raid-date strong {
      font-size: 26px;
    }
  }
</style>
