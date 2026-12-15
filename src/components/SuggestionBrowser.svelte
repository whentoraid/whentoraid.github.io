<script>
  import { formatDateIn, formatTimesIn } from '../lib/grid.js'
  import { formatBackups, formatMissing, missingRoles } from '../lib/planning.js'

  let { suggestions, checkedInCount, totalSlots, targets, selectedStart, zone, onchoose } = $props()

  const PAGE_SIZE = 24
  let day = $state('all')
  let fullOnly = $state(false)
  let sort = $state('best')
  let limit = $state(PAGE_SIZE)
  const days = $derived(
    [...new Map(suggestions.map((s) => [s.day, s])).values()].sort((a, b) => a.day - b.day),
  )
  const filtered = $derived.by(() => {
    const matches = suggestions.filter(
      (s) => (day === 'all' || s.day === Number(day)) && (!fullOnly || s.team.length === totalSlots),
    )
    return sort === 'time' ? matches.sort((a, b) => a.start - b.start) : matches
  })
  const visible = $derived(filtered.slice(0, limit))
  function reset() {
    limit = PAGE_SIZE
  }
</script>

<section class="time-browser" aria-label="Raid time options">
  <!-- Filters stay folded so the best options are in view when the planner opens. -->
  <div class="browser-head">
    <p class="option-count" role="status">
      {filtered.length}
      {filtered.length === 1 ? 'option' : 'options'} · Showing {visible.length}
    </p>
    <details class="time-filter-toggle">
      <summary
        >Filter and sort{#if day !== 'all' || fullOnly}<span class="filtered"> · filtered</span>{/if}</summary
      >
      <div class="time-filters">
        <label class="field"
          >Day
          <select bind:value={day} onchange={reset}>
            <option value="all">All seven days</option>
            {#each days as suggestion (suggestion.day)}
              <option value={String(suggestion.day)}>{formatDateIn(suggestion, zone)}</option>
            {/each}
          </select>
        </label>
        <label class="field"
          >Sort by
          <select bind:value={sort} onchange={reset}>
            <option value="best">Best roster fit</option>
            <option value="time">Day and time</option>
          </select>
        </label>
        <label class="checkbox-row">
          <input type="checkbox" bind:checked={fullOnly} onchange={reset} /> Full rosters only
        </label>
      </div>
    </details>
  </div>
  {#if !checkedInCount}
    <p class="note">
      Nobody has checked in yet. You can still choose a time; roster counts will update as players answer.
    </p>
  {/if}
  <div class="time-options">
    {#each visible as suggestion (suggestion.start)}
      {@const missing = formatMissing(missingRoles(suggestion.team, targets))}
      <button
        class="time-option"
        class:selected={suggestion.start === selectedStart}
        aria-pressed={suggestion.start === selectedStart}
        onclick={() => onchoose(suggestion)}
      >
        <span class="time-label"
          ><strong>{formatDateIn(suggestion, zone)}</strong><span>{formatTimesIn(suggestion, zone)}</span
          ></span
        >
        <span class="fit"><strong>{suggestion.team.length} / {totalSlots}</strong> roles filled</span>
        <small class:short={Boolean(missing)}
          >{missing || 'All roles filled'}{#if suggestion.tentative}
            · {suggestion.tentative} tentative{/if}</small
        >
        <small>Backups: {formatBackups(suggestion.backups)}</small>
        <span class="choose-label">{suggestion.start === selectedStart ? '✓ Selected' : 'Choose time'}</span>
      </button>
    {/each}
  </div>
  {#if !filtered.length}
    <p class="note">No times match these filters. Try another day or turn off “Full rosters only”.</p>
  {:else if visible.length < filtered.length}
    <button class="show-more" onclick={() => (limit += PAGE_SIZE)}>
      Show {Math.min(PAGE_SIZE, filtered.length - visible.length)} more times
    </button>
  {/if}
</section>

<style>
  .browser-head {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    align-items: baseline;
    gap: 4px 16px;
    margin-bottom: 10px;
  }
  .time-filter-toggle[open] {
    flex-basis: 100%;
  }
  .time-filter-toggle summary {
    cursor: pointer;
    font-size: 13px;
    color: var(--gold);
  }
  .filtered {
    color: var(--muted);
  }
  .time-filters {
    margin-top: 10px;
    display: flex;
    flex-wrap: wrap;
    gap: 12px 16px;
    align-items: end;
  }
  .time-filters .field {
    flex: 1 1 150px;
  }
  .time-filters .checkbox-row {
    min-height: 44px;
  }
  .option-count {
    margin: 0;
    font-size: 13px;
    color: var(--muted);
  }
  .time-options {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 8px;
  }
  .time-option {
    display: grid;
    grid-template-columns: 1fr auto;
    gap: 6px 12px;
    padding: 14px;
    text-align: left;
    font-weight: normal;
    min-width: 0;
  }
  .time-option.selected {
    border-color: var(--gold);
    background: #29261f;
  }
  .time-label {
    display: grid;
    gap: 3px;
  }
  .fit {
    text-align: right;
    font-size: 12px;
    color: var(--muted);
  }
  .fit strong {
    display: block;
    font-size: 18px;
    color: var(--text);
  }
  small {
    grid-column: 1 / -1;
    color: var(--muted);
  }
  .short {
    color: var(--gold);
  }
  .choose-label {
    grid-column: 1 / -1;
    font-size: 12px;
    color: var(--gold);
    margin-top: 2px;
  }
  .show-more {
    display: block;
    margin: 16px auto;
  }
  @media (max-width: 760px) {
    .time-options {
      grid-template-columns: 1fr;
    }
  }
</style>
