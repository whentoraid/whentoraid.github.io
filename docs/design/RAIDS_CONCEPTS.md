# Raids tab design exploration

This is an isolated, interactive concept using sample data. Open `raids-concepts.html` directly in a browser. It does not change the application or connect to a guild.

## Design contract

- **Surface and audience:** the member's Raids tab, used briefly to answer upcoming raids and check published assignments.
- **Primary actions:** answer an announced raid; confirm an actual published assignment. A signup must never look like a guaranteed roster spot.
- **Hierarchy:** raid date and time, personal status, character, then the action appropriate to that status. Each raid appears once in each layout.
- **Local evidence:** `src/views/Home.svelte`, `RaidAgenda.svelte`, `RaidQuickAnswer.svelte`, `RaidResponse.svelte`, and desktop/mobile `unanswered-raid.png` captures from the member-experience browser tests. The same raid currently appears in a signup panel and agenda; later answers occupy a separate section. Weekly availability and Profile add more large panels below.
- **Direction:** quiet, compact, familiar to the existing dark charcoal and gold application. Retain the existing color tokens. Use a serif title and system sans body in this standalone preview so it needs no external font request.
- **Target viewports:** 1440x900 and 390x844. Touch controls at least 44px high, visible keyboard focus, status text in addition to color, and no required animation or hover interaction.
- **Scope:** compare organization and interaction, not a new data model. Keep the tutorial shelved. Schedule and Profile remain separate destinations; calendar, history, preferences and officer work do not become extra large sections on this page.

## Three directions

| Concept                        | Layout                                                                            | Benefit                                                                                      | Tradeoff                                                               |
| ------------------------------ | --------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------- |
| **A — One list (recommended)** | Chronological rows grouped by week, with answers and assignment actions in place. | One place to read and act; least scrolling and simplest transition from the existing agenda. | Less visual emphasis on the nearest raid.                              |
| **B — Next raid**              | One prominent nearest-raid block, then compact rows for everything else.          | Clear date, character, and immediate action on arrival.                                      | The prominent block uses more vertical space, especially on phones.    |
| **C — Week board**             | Upcoming raids grouped into week columns; columns stack on phones.                | Easier to compare several weeks on desktop.                                                  | A longer mobile page and weaker chronological scanning across columns. |

All variants preserve the distinction between unanswered, signed up awaiting a roster, selected awaiting confirmation, confirmed, tentative, and unavailable. Sample dates and characters are illustrative. Preview interactions are memory-only and reset on reload.

## Content states

| State       | Trigger in preview                       | Feedback and next action                                                                          |
| ----------- | ---------------------------------------- | ------------------------------------------------------------------------------------------------- |
| Loading     | Choose Loading in the scenario selector. | Stable placeholders and loading status; Cancel returns to the example raids.                      |
| Empty       | Choose No announced raids.               | A short empty state and link to the sample Schedule dialog.                                       |
| Error       | Choose Load failed.                      | Explicit unavailable data with Retry; no invented saved status.                                   |
| Partial     | Choose Some answers unavailable.         | Known raids remain visible; the affected answer is unknown and offers Retry.                      |
| Success     | Answer or confirm any raid.              | The same row changes status; Change answer or Change response remains available.                  |
| Permission  | Choose Signed out.                       | Dates remain visible; personal status is not disclosed and Sign in explains the preview boundary. |
| First visit | Choose No character yet.                 | A compact setup prompt, contextual Add character action, and a sample character dialog.           |

## Implementation path after choosing a direction

For A, evolve `RaidAgenda` into the single display of each raid and extract the existing per-raid answer UI from `RaidQuickAnswer` for reuse in each row. Reuse `RaidResponse` for published assignments. Preserve save/retry/Undo handling, signup identity and spec, standby offers, assignment invalidation, deadline behavior, timezone labels and account scoping. Replace the separate next-raid/signup/future-signup displays rather than mounting a second copy of their controls.

Keep urgent schedule-review or standby work visible beside its relevant action; move routine schedule/profile links to compact navigation. A calendar can remain an alternate view after the list works. This preview does not validate server authorization, live saves, actual error recovery, calendar behavior or screen-reader output in the production app.

Rendered review artifacts and the evidence record belong in `test-results/raids-concepts/`.
