import { expect, test } from '@playwright/test'
import { RAIDER_TUTORIAL } from '../src/lib/features.js'
import { createSeedState, SEED_WEEK } from '../src/lib/seed.js'
import { navigate } from './helpers.js'

test.skip(!RAIDER_TUTORIAL, 'Raider tutorial is turned off in src/lib/features.js.')

async function seed(page, { now = '2026-09-29T12:00:00Z' } = {}) {
  const state = createSeedState()
  state.characters = state.characters.filter((character) => character.memberId !== state.currentMemberId)
  state.weeks = {}
  await page.clock.setFixedTime(new Date(now))
  await page.addInitScript((initial) => {
    if (!localStorage.getItem('whentoraid-v3')) localStorage.setItem('whentoraid-v3', JSON.stringify(initial))
  }, state)
  await page.goto('./#/home')
  await page.getByRole('button', { name: 'Start guided tutorial' }).click()
}

async function addCharacter(page) {
  const tutorial = page.getByRole('dialog', { name: 'Raider tutorial' })
  await tutorial.getByLabel('Character name', { exact: true }).fill('Firstblade')
  await tutorial.getByLabel('Realm', { exact: true }).fill('Whitemane')
  await tutorial.getByLabel('Specialization').selectOption('Arms')
  await tutorial.getByRole('button', { name: 'Save my character & continue' }).click()
  await expect(tutorial.getByRole('heading', { name: 'Set your availability' })).toBeFocused()
  return tutorial
}

test('a new member adds a character, resumes after reload, and lands on the paint grid', async ({
  page,
}, testInfo) => {
  await seed(page)
  const tutorial = await addCharacter(page)
  await expect(tutorial).toContainText('Now let’s set your availability for the week')
  await expect(tutorial).not.toContainText(/practice/i)
  await page.reload()
  await expect(tutorial.getByRole('heading', { name: 'Set your availability' })).toBeVisible()
  await page.screenshot({ path: testInfo.outputPath('tutorial-availability-step.png') })
  const widths = await tutorial.evaluate((element) => [element.scrollWidth, element.clientWidth])
  expect(widths[0]).toBeLessThanOrEqual(widths[1])
  await tutorial.getByRole('button', { name: 'Set my availability' }).click()
  await expect(tutorial).not.toBeVisible()
  await expect(page.getByRole('heading', { name: 'When can you raid?' })).toBeVisible()
  await expect(page.getByText(/is locked/)).toHaveCount(0)
  const saved = await page.evaluate(() => JSON.parse(localStorage.getItem('whentoraid-v3')))
  expect(saved.characters.find((c) => c.name === 'Firstblade').main).toBe(true)
  expect(saved.currentWeek).toBe(SEED_WEEK)
  await page.reload()
  await expect(tutorial).not.toBeVisible()
  await navigate(page, 'Raider tutorial')
  await expect(tutorial.getByRole('heading', { name: 'Add your raiding character' })).toBeVisible()
  await tutorial.getByRole('button', { name: 'Close', exact: true }).click()
})

test('a late join after the deadline can still paint this week', async ({ page }) => {
  // Sunday Oct 4: this week's Wednesday deadline has passed, but the week stays open.
  await seed(page, { now: '2026-10-04T12:00:00Z' })
  const tutorial = await addCharacter(page)
  await tutorial.getByRole('button', { name: 'Finish later' }).click()
  await page.reload()
  await expect(tutorial).not.toBeVisible()
  await navigate(page, 'Raider tutorial')
  await tutorial.getByRole('button', { name: 'Set my availability' }).click()
  await expect(page.getByRole('heading', { name: 'When can you raid?' })).toBeVisible()
  await expect(page.getByText(/is locked/)).toHaveCount(0)
  await expect(page.getByRole('button', { name: 'Paint grid', exact: true })).toHaveAttribute(
    'aria-pressed',
    'true',
  )
  await page
    .getByRole('button', { name: / unavailable$/ })
    .first()
    .click()
  await page.getByRole('button', { name: 'Save my schedule' }).click()
  const done = page.getByRole('dialog', { name: 'Quest complete' })
  await expect(done).toContainText('Your schedule is saved')
  await done.getByRole('button', { name: 'Keep editing' }).click()
  await expect(page.getByRole('button', { name: '✓ Schedule saved' })).toBeVisible()
  const saved = await page.evaluate(() => JSON.parse(localStorage.getItem('whentoraid-v3')))
  expect(saved.weeks[SEED_WEEK].checkins[saved.currentMemberId].ranges.length).toBeGreaterThan(0)
})
