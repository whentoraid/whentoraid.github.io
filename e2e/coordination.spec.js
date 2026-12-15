import { expect, test } from '@playwright/test'
import { createSeedState, SEED_WEEK } from '../src/lib/seed.js'
import { expand, navigate } from './helpers.js'

const saved = (page) => page.evaluate(() => JSON.parse(localStorage.getItem('whentoraid-v3')))

test.beforeEach(async ({ page }) => {
  await page.clock.setFixedTime(new Date('2026-09-29T12:00:00Z'))
  await page.addInitScript((state) => {
    if (!localStorage.getItem('whentoraid-v3')) localStorage.setItem('whentoraid-v3', JSON.stringify(state))
  }, createSeedState())
})

test('officers see upcoming raids and members get the same announced calendar scope', async ({ page }) => {
  await page.goto('./#/home')
  await expect(page.getByRole('region', { name: 'Officer dashboard' })).toHaveCount(0)
  await navigate(page, 'Officer dashboard')
  const dashboard = page.getByRole('region', { name: 'Officer dashboard' })
  await expect(dashboard.getByRole('heading', { name: 'Upcoming raids' })).toBeVisible()
  await expect(dashboard.getByText('6 need attention')).toBeVisible()
  await expect(dashboard.getByText('Not planned yet').first()).toBeVisible()
  await dashboard.getByRole('button', { name: /^Choose a time: 20-player Raid, week of Sep 29/ }).click()
  await expect(page.getByRole('heading', { name: '20-player Raid', level: 1 })).toBeVisible()
  await expect(page.locator('.title-row .subtitle')).toContainText(/Oct 2.*PM/)
  await expect(page.locator('.time-details > summary')).toContainText('Times in')
  await navigate(page, 'Raids')
  const calendar = page.getByRole('region', { name: 'Upcoming raids' })
  await calendar.getByRole('button', { name: 'Calendar', exact: false }).click()
  await expect(calendar.getByRole('button', { name: /Draft/ })).toHaveCount(0)
  await calendar.getByRole('button', { name: 'List', exact: true }).click()
  await expect(calendar.getByText('No announced raids in this time range.')).toBeVisible()
})

test('a weekly schedule creates drafts without publishing, and rules are saved per raid', async ({
  page,
}) => {
  await page.goto('./#/settings')
  await expand(page, 'Roster rules')
  await page.getByRole('spinbutton', { name: 'Mage' }).fill('1')
  await page.getByRole('button', { name: 'Save roster rules' }).click()
  await expect(page.getByText('Roster rules saved for 20-player Raid.')).toBeVisible()
  const rules = (await saved(page)).settings.raids.find((r) => r.id === 'raid-20').rules
  expect(rules.classLimits).toEqual({ Mage: 1 })

  await expand(page, 'Weekly schedule')
  await page.getByRole('combobox', { name: 'Day', exact: true }).selectOption({ label: 'Fri' })
  await page.getByLabel('Start time').first().fill('18:00')
  await page.getByRole('button', { name: 'Save schedule' }).click()
  await expect(page.getByText('Weekly schedule saved for 20-player Raid.')).toBeVisible()
  await page.getByRole('button', { name: 'Create drafts for upcoming dates' }).click()
  await expect(page.getByText(/draft raids created\. Nothing was published or sent\./)).toBeVisible()
  const state = await saved(page)
  const drafts = Object.values(state.weeks)
    .map((week) => week.plans['raid-20'])
    .filter(Boolean)
  expect(drafts.length).toBeGreaterThan(5)
  expect(drafts.every((plan) => plan.published === null && plan.team.length === 0)).toBe(true)

  await page.getByRole('button', { name: 'Cancel this week' }).first().click()
  await expect(page.getByText('This week is cancelled in the schedule.')).toBeVisible()

  // Changing the time previews each affected week before anything is saved.
  await page.getByRole('button', { name: 'Change time' }).nth(1).click()
  await page.getByRole('radio', { name: 'This and following weeks' }).check()
  await page.getByLabel('Start time').nth(1).fill('19:00')
  const impact = page.getByRole('heading', { name: 'Before you save' }).locator('..')
  await expect(impact.getByText('Draft moves').first()).toBeVisible()
  await expect(impact.getByText(/Nothing is published or sent\./)).toBeVisible()
  await page.getByRole('button', { name: 'Save change' }).click()
  await expect(page.getByText('Schedule changed.')).toBeVisible()

  await navigate(page, 'Raids')
  const calendar = page.getByRole('region', { name: 'Upcoming raids' })
  await calendar.getByRole('button', { name: 'Calendar', exact: false }).click()
  await expect(calendar.getByRole('button', { name: /20-player Raid/ }).first()).toBeVisible()
  await expect(calendar.getByRole('button', { name: /Draft/ })).toHaveCount(0)
})

test('players mark tentative times and away dates without losing their usual times', async ({
  page,
}, testInfo) => {
  await page.goto('./#/availability')
  await page.getByText('More time options', { exact: true }).click()
  await page.getByRole('button', { name: 'Paint grid', exact: true }).click()
  await page.getByRole('button', { name: 'Tentative', exact: true }).click()
  await page
    .getByRole('button', { name: /not tentative/ })
    .first()
    .click()
  let checkin = (await saved(page)).weeks[SEED_WEEK].checkins.m0
  expect(checkin.tentativeRanges).toHaveLength(1)

  const before = checkin.ranges
  await expand(page, 'Away dates')
  await page.getByLabel('Away from', { exact: true }).fill(SEED_WEEK)
  await page.getByLabel('To', { exact: true }).fill('2026-09-30')
  await page.getByRole('button', { name: 'Mark away' }).click()
  await expect(page.getByText('Away this week: Sep 29, Sep 30.')).toBeVisible()
  checkin = (await saved(page)).weeks[SEED_WEEK].checkins.m0
  expect(checkin.absentDates).toEqual([SEED_WEEK, '2026-09-30'])
  expect(checkin.ranges).toEqual(before)
  await page.screenshot({ path: testInfo.outputPath('advanced-schedule.png'), fullPage: true })

  await page.getByRole('button', { name: 'Remove', exact: true }).click()
  await expect(page.getByText(/Away this week/)).toBeHidden()
})

test('a published roster link opens the published view', async ({ page }) => {
  await page.goto(`./#/published/${SEED_WEEK}/raid-20`)
  await expect(page.getByText('PUBLISHED RAID')).toBeVisible()
  await expect(page.getByRole('heading', { name: 'No published roster yet' })).toBeVisible()
})

test('setup no longer offers a sample guild', async ({ page }) => {
  await page.addInitScript(() => localStorage.removeItem('whentoraid-v3'))
  await page.goto('./')
  await expect(page.getByRole('heading', { name: 'Set up your guild' })).toBeVisible()
  await expect(page.getByText('Explore a sample guild')).toHaveCount(0)
})
