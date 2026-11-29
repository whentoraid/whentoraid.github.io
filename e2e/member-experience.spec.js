import { expect, test } from '@playwright/test'
import { createSeedState } from '../src/lib/seed.js'
import { navigate } from './helpers.js'

test.use({ timezoneId: 'America/New_York' })
test.beforeEach(async ({ page }) => {
  const state = createSeedState()
  state.settings.raids = [state.settings.raids.find((raid) => raid.id === 'raid-20')]
  state.settings.raids[0].series = {
    day: 4,
    minutes: 19 * 60,
    timezone: state.guild.timezone,
    startDate: '2026-09-28',
    endDate: '2026-10-25',
  }
  await page.clock.setFixedTime(new Date('2026-10-01T12:00:00Z'))
  await page.addInitScript((initial) => {
    if (!localStorage.getItem('whentoraid-v3')) localStorage.setItem('whentoraid-v3', JSON.stringify(initial))
  }, state)
})

test('an unassigned member can answer Late with a raid spec after the weekly deadline and reload it', async ({
  page,
}, testInfo) => {
  await page.goto('./#/home')
  const quick = page.locator('.raid-card').first()
  await expect(quick.getByRole('button', { name: 'I’m in', exact: true })).toBeInViewport()
  await expect(quick.getByLabel('Spec for this raid')).toBeHidden()
  await page.screenshot({ path: testInfo.outputPath('unanswered-raid.png'), fullPage: true })
  await quick.locator('summary').filter({ hasText: 'More signup options' }).click()
  await quick.getByLabel('Spec for this raid').selectOption('Arms|DPS')
  await quick.getByLabel('Arrival').selectOption('late')
  await quick.getByRole('button', { name: 'I’m in', exact: true }).click()
  await expect(quick.getByRole('button', { name: 'Change answer', exact: true })).toBeVisible()
  await expect(quick.getByRole('status').filter({ hasText: /arriving late/ })).toBeVisible()
  await page.reload()
  await expect(quick.getByRole('button', { name: 'Change answer', exact: true })).toBeVisible()
  await expect(quick.getByRole('status').filter({ hasText: /arriving late/ })).toBeVisible()
  await expect(quick.getByText(/Signed up as Stoneguard/)).toBeVisible()
  await page.screenshot({ path: testInfo.outputPath('answered-raid.png'), fullPage: true })
  const data = await page.evaluate(() => JSON.parse(localStorage.getItem('whentoraid-v3')))
  expect(data.characters.find((character) => character.id === 'c0a').spec).toBe('Protection')
})

test('timezone choice controls day dates and the Home raid label, and feedback is reachable', async ({
  page,
}) => {
  await page.goto('./#/availability')
  const times = page.locator('.time-details > summary')
  await expect(times).toHaveText('Times in America/New York')
  await times.click()
  await page.getByRole('checkbox', { name: /Use my timezone/ }).uncheck()
  await expect(times).toHaveText('Times in America/Los Angeles')
  await navigate(page, 'Raids')
  const quick = page.locator('.raid-card').first()
  await expect(quick.locator('.raid-time')).toContainText('PDT')
  const feedback = page.getByRole('button', { name: 'Something confusing? Send feedback' })
  if (!(await feedback.isVisible())) await page.getByRole('button', { name: 'More', exact: true }).click()
  await feedback.click()
  const dialog = page.getByRole('dialog', { name: 'Something confusing?' })
  await expect(dialog).toBeVisible()
  await dialog.getByRole('textbox').fill('The raid time was unclear.')
  await expect(dialog.getByRole('button', { name: 'Download feedback' })).toBeEnabled()
  await dialog.getByRole('button', { name: 'Cancel', exact: true }).click()
  await expect(dialog).not.toBeVisible()
  const size = await page.evaluate(() => [document.documentElement.scrollWidth, innerWidth])
  expect(size[0]).toBeLessThanOrEqual(size[1])
})

test('keyboard signup keeps focus when answer controls collapse and reopen', async ({ page }) => {
  await page.goto('./#/home')
  const quick = page.locator('.raid-card').first()
  const maybe = quick.getByRole('button', { name: 'Maybe', exact: true })
  await maybe.focus()
  await page.keyboard.press('Enter')
  const change = quick.getByRole('button', { name: 'Change answer', exact: true })
  await expect(change).toBeFocused()
  await expect(quick.getByRole('status').filter({ hasText: 'Your answer: Maybe' })).toBeVisible()
  await page.keyboard.press('Enter')
  await expect(quick.getByRole('button', { name: 'I’m in', exact: true })).toBeFocused()
  await quick.locator('summary').filter({ hasText: 'More signup options' }).click()
  await quick.getByLabel('Spec for this raid').selectOption('Arms|DPS')
  await quick.getByRole('button', { name: 'Save character & spec' }).focus()
  await page.keyboard.press('Enter')
  await expect(change).toBeFocused()
  await expect(quick.getByText(/Signed up as Stoneguard · Arms · DPS/)).toBeVisible()
})

test('schedule preferences are optional and Profile exposes help and account access', async ({ page }) => {
  await page.goto('./#/availability')
  const preferences = page.locator('.raid-preferences > summary')
  await expect(page.getByRole('checkbox', { name: /Participate in/ })).toBeHidden()
  await preferences.focus()
  await page.keyboard.press('Enter')
  await expect(page.getByRole('checkbox', { name: /Participate in/ })).toBeVisible()
  await navigate(page, 'Profile')
  const help = page.getByRole('region', { name: 'Account and help' })
  const account = help.getByRole('button', { name: 'Manage account & guilds' })
  await account.click()
  const dialog = page.getByRole('dialog', { name: 'Account & guilds' })
  await expect(dialog).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(account).toBeFocused()
  await help.getByRole('button', { name: 'Raider tutorial' }).click()
  await expect(page.getByRole('dialog', { name: 'Raider tutorial' })).toBeVisible()
  await page.keyboard.press('Escape')
  await help.getByRole('button', { name: 'Get help / send feedback' }).click()
  await expect(page.getByRole('dialog', { name: 'Something confusing?' })).toBeVisible()
})
