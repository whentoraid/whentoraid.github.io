/**
 * What someone who has never logged in to WhenToRaid with this Discord account is told when they
 * press a raid button or run /raid. Logging in joins them to the guild automatically (discord-join),
 * so their next try works. Pure, so Vitest runs it too.
 *
 * @param {string} retry what to do again afterwards, e.g. "press **Sign up**"
 * @param {string} [guildName]
 * @returns {string}
 */
export function loginFirstText(retry, guildName) {
  const guild = guildName ? ` for ${guildName}` : ''
  return [
    '🔒 **Log in to WhenToRaid first. Nothing was saved.**',
    `This Discord account hasn’t logged in to WhenToRaid${guild} yet.`,
    '1. Open WhenToRaid and log in with Discord. It takes a few seconds.',
    '2. Add your character.',
    `3. Come back here and ${retry} again.`,
    'Still stuck after logging in? Ask an officer for an invite link.',
  ].join('\n')
}
