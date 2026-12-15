<script>
  import PageTitle from '../components/PageTitle.svelte'
  import Icon from '../components/Icon.svelte'
  import OnboardingChecklist from '../components/OnboardingChecklist.svelte'
  import InlineSaveStatus from '../components/InlineSaveStatus.svelte'
  import RaidAgenda from '../components/RaidAgenda.svelte'
  import ActionInbox from '../components/ActionInbox.svelte'
  import { SCHEDULE_REVIEW_ANCHOR } from '../lib/action-inbox.js'
  import { canManage, remote } from '../lib/remote/sync.svelte.js'
  import { app } from '../lib/app.svelte.js'
  import { displayZone } from '../lib/display.svelte.js'
  import { confirmAvailabilityTemplate, getCheckin, memberById } from '../lib/model.js'
  import { templateConfirmedOn, templateNeedsReview } from '../lib/availability-template.js'
  import { own } from '../lib/ids.js'
  import { showToast } from '../lib/toast.svelte.js'
  import { availabilitySource } from '../lib/personal-raids.js'
  import { raidFeed } from '../lib/raid-feed.js'
  import { availabilityPreferenceScope } from '../lib/view-preferences.js'
  import { formatMonthDay, raidWeekOf, todayIso } from '../lib/time.js'

  let now = $state(Date.now())
  $effect(() => {
    const timer = setInterval(() => (now = Date.now()), 60_000)
    return () => clearInterval(timer)
  })
  const zone = $derived(displayZone(app.data.guild))
  const memberId = $derived(app.data.currentMemberId)
  const member = $derived(memberById(app.data, memberId))
  const thisWeek = $derived(raidWeekOf(todayIso(app.data.guild.timezone, now)))
  const checkin = $derived(getCheckin(app.data, thisWeek, memberId))
  const scope = $derived(availabilityPreferenceScope(app.data, remote))
  let horizonWeeks = $state(4)
  let agenda = $state(null)
  const items = $derived(raidFeed(app.data, memberId, thisWeek, horizonWeeks, now))
  const template = $derived(own(app.data.templates, memberId))
  const reviewDue = $derived(templateNeedsReview(template, todayIso(app.data.guild.timezone, now)))

  function openRaid(item) {
    app.data = { ...app.data, currentWeek: item.weekIso, currentRaidId: item.raidId }
    app.plannerIntent = 'published'
    app.view = 'planner'
  }
  function confirmSchedule() {
    app.data = confirmAvailabilityTemplate(app.data, memberId, now)
    showToast('Thanks. Your usual schedule is confirmed.')
  }
  function checkIn() {
    app.data = { ...app.data, currentWeek: thisWeek }
    app.view = 'availability'
  }
</script>

<PageTitle
  icon="shield"
  eyebrow={member ? `YOUR RAID WEEK · ${member.name}` : 'YOUR RAID WEEK'}
  title="Raids"
  subtitle={`Upcoming dates and your spot · ${zone.replaceAll('_', ' ')}`}
>
  {#snippet action()}<button class="title-action" onclick={checkIn}
      ><Icon name="calendar" size={18} /> Edit my availability</button
    >{/snippet}
</PageTitle>

<OnboardingChecklist {memberId} weekIso={thisWeek} />

<ActionInbox
  {memberId}
  {thisWeek}
  {now}
  onavailability={checkIn}
  onraid={(anchor) => agenda?.revealRaid(anchor)}
  hideConfirm
  hideAvailability={items.length > 0}
  hideSchedule
/>

{#if reviewDue}
  <div
    class="schedule-review"
    id={SCHEDULE_REVIEW_ANCHOR}
    role="group"
    aria-label="Review your usual schedule"
  >
    <div>
      <strong>Is your usual schedule still right?</strong>
      <p>You last confirmed it {formatMonthDay(templateConfirmedOn(template))}.</p>
    </div>
    <div class="buttons">
      <button class="primary" onclick={confirmSchedule}>Still right</button><button onclick={checkIn}
        >Review it</button
      >
    </div>
  </div>
{/if}

{#key scope}
  <RaidAgenda
    bind:this={agenda}
    {scope}
    {items}
    {memberId}
    {now}
    onopen={openRaid}
    onavailability={checkIn}
  />
{/key}

{#if horizonWeeks < 53}
  <button class="load-horizon" onclick={() => (horizonWeeks = Math.min(53, horizonWeeks + 4))}
    >Load next 4 weeks</button
  >
{/if}

<details class="schedule-summary" aria-label="This week’s check-in">
  <summary
    ><span>This week’s availability</span><span class="availability-status"
      >{availabilitySource(app.data, thisWeek, memberId)}</span
    ></summary
  >
  <p>
    {!checkin.checkedIn
      ? items.length
        ? 'Answer your raids above, or share weekly times if that is easier.'
        : 'Share your times so officers can plan around you.'
      : checkin.paused
        ? 'Your usual schedule is paused, so you count as away this week.'
        : checkin.ranges.length
          ? 'Your times are ready for planning. Review them if anything has changed.'
          : checkin.tentativeRanges?.length
            ? 'You saved tentative times. Officers can see them when planning.'
            : checkin.absentDates?.length === 7
              ? 'You marked yourself away for the week.'
              : 'No available times are saved for this week. Raid answers are shown on their raid cards.'}
  </p>
  <button onclick={checkIn}>Update my availability <Icon name="arrow" size={16} /></button>
  <InlineSaveStatus />
</details>

<nav class="related-links" aria-label="Related pages">
  <button class="text-button" onclick={() => (app.view = 'profile')}
    >Open Profile <span aria-hidden="true">↗</span></button
  >
  {#if canManage()}<button class="text-button" onclick={() => (app.view = 'officer')}
      >Open officer dashboard <span aria-hidden="true">↗</span></button
    >{/if}
</nav>

<style>
  .schedule-review {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
    padding: 16px 0 16px 16px;
    border-left: 2px solid var(--gold);
    margin: 18px 0;
  }
  .schedule-review p {
    margin: 3px 0 0;
    color: var(--muted);
    font-size: 13px;
  }
  .load-horizon {
    display: block;
    margin: 24px auto;
  }
  .schedule-summary {
    padding: 16px 0;
    margin-top: 28px;
    border-block: 1px solid var(--line);
  }
  .schedule-summary summary {
    cursor: pointer;
    min-height: 44px;
    padding: 10px 0;
  }
  .schedule-summary p {
    color: var(--muted);
  }
  .availability-status {
    color: var(--muted);
    margin-left: 16px;
    font-size: 12px;
  }
  .related-links {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    gap: 10px;
  }
  .related-links button {
    min-height: 44px;
  }
  @media (max-width: 600px) {
    .availability-status {
      display: block;
      margin-left: 18px;
    }
  }
</style>
