import { expect, test } from '@playwright/test'
import { createSeedState, SEED_WEEK } from '../src/lib/seed.js'

async function loadRaids(page) {
  const state = createSeedState()
  state.settings.raids = state.settings.raids.filter((raid) => raid.id === 'raid-20')
  state.settings.raids[0].series = {
    day: 4,
    minutes: 19 * 60,
    timezone: state.guild.timezone,
    startDate: SEED_WEEK,
    endDate: '2026-10-25',
  }
  const start = Date.parse('2026-10-03T02:00:00Z')
  state.weeks[SEED_WEEK].plans['raid-20'] = {
    start: start + 3600000,
    team: [],
    published: {
      start,
      end: start + 3 * 3600000,
      publishedAt: 1000,
      raidName: state.settings.raids[0].name,
      targets: state.settings.raids[0].targets,
      team: [{ memberId: 'm0', characterId: 'c0a', role: 'Tank' }],
    },
  }
  await page.clock.setFixedTime(new Date('2026-09-28T12:00:00Z'))
  await page.addInitScript((initial) => {
    if (!localStorage.getItem('whentoraid-v3')) localStorage.setItem('whentoraid-v3', JSON.stringify(initial))
  }, state)
  await page.goto('./#/home')
}

test('featured raid, list and weekly board keep each date unique and preserve answers through calendar and reload', async ({
  page,
}, testInfo) => {
  await loadRaids(page)
  const cards = page.locator('.raid-card')
  const featured = cards.first()
  const nextWeek = page.locator('[data-raid-key="2026-10-05:raid-20"]')
  await expect(cards).toHaveCount(4)
  await expect(page.locator('.raid-card.featured')).toHaveCount(1)
  await expect(featured.getByText('YOUR NEXT RAID', { exact: true })).toBeVisible()
  await expect(featured.getByRole('button', { name: 'I’ll be there' })).toBeInViewport()
  await featured.getByRole('button', { name: 'I’ll be there' }).click()
  await expect(featured.getByText('You confirmed you’ll be there.')).toBeVisible()
  await nextWeek.getByRole('button', { name: 'I’m in', exact: true }).click()
  await expect(nextWeek.getByText(/Signed up · awaiting roster/)).toBeVisible()
  const views = page.getByRole('group', { name: 'Raid view' })
  for (const mode of ['List', 'Week board']) {
    await views.getByRole('button', { name: mode, exact: true }).click()
    await expect(cards).toHaveCount(4)
    await expect(nextWeek.getByRole('button', { name: 'Change answer' })).toBeVisible()
    await page.screenshot({
      path: testInfo.outputPath(`${mode.toLowerCase().replaceAll(' ', '-')}.png`),
      fullPage: true,
    })
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
  }
  await page.reload()
  await expect(views.getByRole('button', { name: 'Week board' })).toHaveAttribute('aria-pressed', 'true')
  await views.getByRole('button', { name: 'Calendar', exact: true }).click()
  const entries = page.locator('.calendar-entry')
  await expect(entries).toHaveCount(4)
  await expect(entries.filter({ hasText: 'Confirmed' })).toHaveCount(1)
  await expect(entries.filter({ hasText: 'Signed up · awaiting roster' })).toHaveCount(1)
  await entries.filter({ hasText: 'Signed up · awaiting roster' }).click()
  await expect(nextWeek).toBeFocused()
  await expect(views.getByRole('button', { name: 'List', exact: true })).toHaveAttribute(
    'aria-pressed',
    'true',
  )
  await nextWeek.getByRole('button', { name: 'Change answer' }).click()
  await nextWeek.getByRole('button', { name: 'Can’t make it' }).click()
  await page.getByRole('button', { name: 'Undo', exact: true }).click()
  await expect(nextWeek.getByText(/Signed up · awaiting roster/)).toBeVisible()
})

test('a failed roster response survives a view change and can be retried', async ({ page }) => {
  await loadRaids(page)
  await page.evaluate(() => {
    const original = Storage.prototype.setItem
    Storage.prototype.setItem = function (key, value) {
      if (key === 'whentoraid-raid-responses-v1') throw new DOMException('Blocked', 'QuotaExceededError')
      return original.call(this, key, value)
    }
    window.restoreRaidStorage = () => {
      Storage.prototype.setItem = original
    }
  })
  const featured = page.locator('.raid-card').first()
  await featured.getByRole('button', { name: 'I’ll be there' }).click()
  await expect(featured.getByRole('alert')).toContainText('Your answer was not saved')
  await page.getByRole('button', { name: 'Week board', exact: true }).click()
  await page.getByRole('button', { name: 'Calendar', exact: true }).click()
  await page.locator('.calendar-entry').first().click()
  await expect(featured.getByRole('button', { name: 'Try again' })).toBeVisible()
  await page.evaluate(() => window.restoreRaidStorage())
  await featured.getByRole('button', { name: 'Try again' }).click()
  await expect(featured.getByText('You confirmed you’ll be there.')).toBeVisible()
})
