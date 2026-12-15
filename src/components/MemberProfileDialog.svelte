<script>
  import { app } from '../lib/app.svelte.js'
  import { RECORD_LOOKBACK_WEEKS } from '../lib/attendance.js'
  import { CLASS_COLORS } from '../lib/constants.js'
  import { viewerZone } from '../lib/display.svelte.js'
  import { charactersOf, getCheckin, memberById } from '../lib/model.js'
  import { availabilitySource } from '../lib/personal-raids.js'
  import { OUTCOMES, personalRecord } from '../lib/raid-record.js'
  import { formatWeekRange, raidWeekOf, todayIso } from '../lib/time.js'
  import Modal from './Modal.svelte'

  /**
   * A guildmate's profile, read-only: their characters, this week's check-in, and the raids they
   * played recently. Anyone in the guild can open it; only officers edit players (MemberDialog).
   */
  let { open, memberId, onclose } = $props()

  const member = $derived(memberId ? memberById(app.data, memberId) : null)
  const characters = $derived(memberId ? charactersOf(app.data, memberId) : [])
  const weekIso = $derived(app.data.currentWeek)
  const checkin = $derived(memberId ? getCheckin(app.data, weekIso, memberId) : null)
  const thisWeek = $derived(raidWeekOf(todayIso(app.data.guild.timezone)))
  const raids = $derived(memberId ? personalRecord(app.data, memberId, thisWeek) : [])
  const checkinLabel = $derived(
    !checkin?.checkedIn
      ? 'Not checked in yet'
      : checkin.ranges.length === 0 && !checkin.tentativeRanges?.length
        ? 'Can’t make it'
        : 'Checked in',
  )

  function raidDate(start) {
    return new Date(start).toLocaleDateString('en-US', {
      timeZone: viewerZone(),
      weekday: 'short',
      month: 'short',
      day: 'numeric',
    })
  }
</script>

<Modal {open} {onclose} label={`${member?.name ?? 'Player'}’s profile`}>
  {#if member}
    <h2>{member.name}</h2>
    {#if member.officer}<span class="badge">OFFICER</span>{/if}

    <h3>Characters</h3>
    {#if characters.length}
      <ul class="profile-list">
        {#each characters as character (character.id)}
          <li style:--class={CLASS_COLORS[character.class]}>
            <strong class="class-name">{character.name}</strong>
            {#if character.main}<span class="badge">MAIN</span>{/if}
            <small
              >{character.spec}
              {character.class} · {character.role}{character.realm ? ` · ${character.realm}` : ''}</small
            >
          </li>
        {/each}
      </ul>
    {:else}
      <p class="muted">No active character yet.</p>
    {/if}

    <h3>Week of {formatWeekRange(weekIso)}</h3>
    <p>{checkinLabel}<small class="block">{availabilitySource(app.data, weekIso, memberId)}</small></p>

    <h3>Recent raids</h3>
    {#if raids.length}
      <ul class="profile-list">
        {#each raids as row (`${row.weekIso}:${row.raidId}`)}
          <li>
            <strong>{row.raidName}</strong> · {raidDate(row.start)}
            <small>{OUTCOMES[row.outcome]}</small>
          </li>
        {/each}
      </ul>
    {:else}
      <p class="muted">No raids in the last {RECORD_LOOKBACK_WEEKS} weeks.</p>
    {/if}

    <button class="spaced-top" onclick={onclose}>Close</button>
  {/if}
</Modal>

<style>
  .profile-list {
    list-style: none;
    padding: 0;
    margin: 0 0 1rem;
    display: grid;
    gap: 0.6rem;
  }
  .profile-list small,
  .block {
    display: block;
    opacity: 0.75;
  }
  .class-name {
    color: var(--class, inherit);
  }
</style>
