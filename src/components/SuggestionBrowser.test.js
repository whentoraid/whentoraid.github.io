import { fireEvent, render, screen, within } from '@testing-library/svelte'
import { expect, test, vi } from 'vitest'
import SuggestionBrowser from './SuggestionBrowser.svelte'

function fixture() {
  const suggestions = Array.from({ length: 60 }, (_, i) => ({
    start: Date.UTC(2026, 11, 15 + Math.floor(i / 12), 12, (i % 12) * 30),
    end: Date.UTC(2026, 11, 15 + Math.floor(i / 12), 15, (i % 12) * 30),
    day: Math.floor(i / 12),
    team: i % 2 ? [] : [{ role: 'DPS' }],
    backups: [0, 0, 2],
    tentative: 0,
  }))
  return {
    suggestions,
    checkedInCount: 5,
    totalSlots: 1,
    targets: [0, 0, 1],
    selectedStart: suggestions[0].start,
    zone: 'UTC',
    onchoose: vi.fn(),
  }
}

test('officers can browse dozens of starts and choose a time beyond the initial page', async () => {
  const props = fixture()
  render(SuggestionBrowser, props)
  const options = () =>
    within(screen.getByRole('region', { name: 'Raid time options' })).getAllByRole('button', {
      pressed: false,
    })
  expect(document.querySelectorAll('.time-option')).toHaveLength(24)
  await fireEvent.click(screen.getByRole('button', { name: 'Show 24 more times' }))
  expect(document.querySelectorAll('.time-option')).toHaveLength(48)
  await fireEvent.click(options()[38])
  expect(props.onchoose).toHaveBeenCalledWith(props.suggestions[39])
  await fireEvent.click(screen.getByRole('button', { name: 'Show 12 more times' }))
  expect(document.querySelectorAll('.time-option')).toHaveLength(60)
})

test('day and full-roster filters combine without changing the selected raid', async () => {
  const props = fixture()
  render(SuggestionBrowser, props)
  await fireEvent.change(screen.getByLabelText('Day'), { target: { value: '3' } })
  expect(document.querySelectorAll('.time-option')).toHaveLength(12)
  await fireEvent.click(screen.getByRole('checkbox', { name: 'Full rosters only' }))
  expect(document.querySelectorAll('.time-option')).toHaveLength(6)
  expect(props.onchoose).not.toHaveBeenCalled()
  await fireEvent.change(screen.getByLabelText('Sort by'), { target: { value: 'time' } })
  await fireEvent.click(document.querySelector('.time-option'))
  expect(props.onchoose).toHaveBeenCalledWith(props.suggestions[36])
})
