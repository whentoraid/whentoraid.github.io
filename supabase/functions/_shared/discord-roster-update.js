// Officer controls are sent only in private replies. The database checks current signed Discord
// roles both when offering a control and when it is pressed.
export function rosterUpdateButton(control) {
  if (control?.outcome !== 'ok') return []
  return [
    {
      type: 1,
      components: [
        {
          type: 2,
          style: 2,
          label: 'Update Roster',
          custom_id: `wtu:${control.deliveryId}:${control.version}`,
        },
      ],
    },
  ]
}

export function handleRosterUpdate(interaction, args, { rpc, schedule, followup, refresh, log }) {
  schedule(
    (async () => {
      let message = 'The roster could not be updated. Try again in a moment.'
      try {
        const result = await rpc('update_roster_from_discord', args)
        const notices = {
          forbidden: 'Only members with a configured Discord officer role can update the roster.',
          stale: 'The roster changed. Run /raid roster again to get its latest Update Roster button.',
          closed: 'This raid has started, was cancelled, or no longer has a published roster.',
          unknown: 'This roster post is no longer connected. Run /raid roster again.',
          duplicate: 'This update was already processed. Run /raid roster to see the current roster.',
        }
        if (result?.outcome === 'updated') {
          let posted = false
          try {
            const deliveries = await refresh?.(result.guildId)
            posted = deliveries?.some((d) => d.id === args.p_delivery_id && d.status === 'sent') ?? false
          } catch (error) {
            log(`roster update ${interaction.id} post refresh failed: ${error.message}`)
          }
          const recovered = Number(result.recovered) || 0
          message = `Roster updated. ${result.confirmed} confirmed.`
          if (recovered)
            message += ` Recovered ${recovered} missed ${recovered === 1 ? 'confirmation' : 'confirmations'}.`
          if (!posted) message += ' The Discord post is queued to refresh.'
        } else message = notices[result?.outcome] ?? message
      } catch (error) {
        log(`roster update ${interaction.id} failed: ${error.message}`)
      }
      try {
        await followup(interaction, message)
      } catch (error) {
        log(`roster update ${interaction.id} reply failed: ${error.message}`)
      }
    })(),
  )
}
