# Member simplification: validation and rollout

Checkpoint: **2026-11-28**

This report records the completed implementation's **pre-release checkpoint** on **feat/finish-member-simplification**, based on **90e2a836ced622446165cbdde50429a58bf99d2c**. At that checkpoint the changes were uncommitted and the migration had been applied only to local Supabase. The user subsequently authorized pushing, merging, and deploying this release. Follow [GitHub Actions](https://github.com/whentoraid/whentoraid.github.io/actions/workflows/deploy.yml) for the release outcome.

## Completed behavior

- Raids uses **I'm in / Maybe / Can't make it** with optional late arrival. Saved answers collapse, retain their character/spec, and restore keyboard focus to Change answer. Inferred availability no longer masquerades as an explicit offline signup.
- Schedule keeps **Enter times / Paint grid** visible. **Away dates** groups specific-date absence with whole-week pause, including **Until I return**. Date absence, saved weekly answers, pause, recurrence end, and published roster commitments retain their separate effects.
- Review, recurrence end, and removal live under **More schedule options**. The character/participation matrix is a collapsed **Raid preferences** section, including raid types without an announced date.
- Editing a paused or ended usual schedule starts with its stored times. Future recurring changes remain possible after the current week's deadline. Preferred/tentative ranges stay weekly-only; saving a usual schedule explicitly starts an unpaused schedule with no last week.
- Profile adds account/guild access, tutorial replay, and help beside existing characters, history, reminders, and private calendar.
- The tutorial's two essential steps are a character and a real first answer. An announced raid requires a saved signup, including a loaded Discord answer; weekly availability is the fallback when no raid is announced. Members can finish immediately or choose isolated confirmation practice. Backup enrollment is also optional.

## Checks

| Command                         | Result                                                                             | Evidence                            |
| ------------------------------- | ---------------------------------------------------------------------------------- | ----------------------------------- |
| npm run check                   | Passed: ESLint, Prettier, 99 unit/component files, **843 tests**, production build | test-results/member-check.log       |
| npm run test:e2e -- --workers=2 | Passed: **91 tests**, 3 intentional skips                                          | test-results/member-e2e.log         |
| npm run test:db                 | Passed: **583 assertions in 28 SQL files**                                         | test-results/member-db.log          |
| npm run test:integration        | Passed: **17 tests**, 3 skipped                                                    | test-results/member-integration.log |
| supabase migration up --local   | Applied 20261127120000 successfully                                                | test-results/member-migration.log   |

After the full suites passed, the final keyboard-focus adjustment also covered **Save character & spec** and stopped moving focus on failed saves. The following focused checks then passed:

- **npm test -- --run src/components/RaidQuickAnswer.test.js src/components/RaiderTutorial.test.js**: 14/14 tests; test-results/member-final-focus.log.
- **npm run test:e2e -- e2e/member-experience.spec.js --workers=2 --output=test-results/member-focus-e2e**: 8/8 desktop/mobile tests, including a fresh production build; test-results/member-final-focus-e2e.log.

Logs and browser captures are local ignored artifacts. The production build retains its existing advisory about a JavaScript chunk exceeding 500 kB. No dependency was added.

The three integration skips are in **integration/delivery.test.js** because local Edge Functions were not served: calendar HTTP/revocation, officer dispatch with no configured channel, and rejected outsider dispatch. They are not failed assertions. No Discord message was sent. The browser suite's three intentional project skips cover desktop-only keyboard navigation and two phone-only navigation/touch checks.

### What the evidence proves

- Unit/component and browser fixtures cover saved answer/error/retry/Undo behavior, weekly versus recurring scope, both time editors, paused-template retention, future changes after deadline, tutorial save/reload/practice isolation, legacy routes, Profile dialogs, and keyboard focus.
- Browser checks use browser-only seeded data. They cover 1440×1000 desktop, 390×844 phone, and 320 px stress layouts, plus officer dashboard/settings regressions, selected states, reduced motion, and page errors. These fixtures are not proof of server authorization.
- The local integration suite uses real signed-in officer, player, and outsider sessions against local Supabase. It verifies member-owned writes, rejected cross-member/guild changes, deadlines, invite joining, private Discord configuration, signup access, forbidden direct writes, and atomic rollback.
- SQL tests exercise RLS and RPC boundaries, member-visible data, signup/undo, roster response changes, standby, recurring pause, reminders, calendar tokens, delivery checkpoints, and history. The history test now scopes reads to its own fixture guild so it remains repeatable after integration tests leave other local guilds behind.

### Browser captures

Under **test-results/e2e/**:

- **member-experience-an-unass-ad03e-ekly-deadline-and-reload-it-{desktop,mobile}/unanswered-raid.png** and **answered-raid.png**: established member before signup and after a saved Late answer/reload.
- **coordination-players-mark--59ac2-ut-losing-their-usual-times-{desktop,mobile}/advanced-schedule.png**: weekly tentative data and specific away dates while underlying firm times remain intact.
- **polish-all-four-workspaces-c7d9a--and-show-a-clear-selection-{desktop,mobile}/**: Raids, Schedule, officer dashboard, and planner at desktop/phone dimensions.
- **polish-all-four-workspaces-handle-long-names-at-320-pixels-{desktop,mobile}/**: corresponding 320 px captures.
- **raider-tutorial-.../**: first-answer fallback and isolated confirmation practice.

## Application-conflict migration

Authenticated verification found that stale edits and stale signup undo requests could wait indefinitely. The local PostgREST 14 runtime retries SQLSTATE **40001**, even when the function raises it deliberately for a non-retryable application conflict. Supabase documents this behavior and its planned version-16 correction in [the PostgREST custom-error troubleshooting note](https://supabase.com/kb/troubleshooting/high-cpu-and-infinite-transaction-retries-when-using-custom-error-codes-in-rpc-functions-77326b).

Migration **20261127120000_application_conflicts.sql** changes only the error code in these existing function definitions:

- public.claim_guild_revision(uuid,bigint)
- public.save_raid_response(uuid,date,text,text,text,text)
- public.checkpoint_discord_delivery(uuid,uuid,jsonb)
- public.undo_raid_answer(uuid)

The functions now raise **PT409**, which returns HTTP 409 promptly. The migration verifies that each expected old code exists before replacing it and bumps app_schema_version. It preserves signatures, grants, security modes, search paths, locks, and validation. It adds no table, column, or data backfill and does not change local/offline storage.

**Compatibility:** the updated remote API normalizes PT409 and legacy 40001 to the existing sync conflict code, preserving bounded retry/merge and recovery drafts. The authenticated regression asserts raw HTTP 409/PT409 and the normalized client conflict. Older app sessions do not normalize PT409: a conflict follows their ordinary failure/recovery path instead of automatic merge/retry, so users should refresh after release. Discord signup statuses and request/idempotency contracts are unchanged. Existing Edge Functions handle RPC failures without depending on 40001; no function code/deployment changed here.

**Rollout:** apply the new database migration, then deploy the updated app promptly. The existing deploy workflow requires the hosted app_schema_version to match the newest migration before publishing. Review the actual hosted migration state and normal backup procedure before that separate release action. The local migration and successful tests do not mean the hosted project was changed.

**Rollback:** keep the migration history intact and use a new forward migration if database behavior must change. Do not restore 40001 while the serving PostgREST version retries it indefinitely. A UI rollback should retain PT409 normalization in the client to preserve the existing conflict recovery behavior; otherwise conflicts remain safe but require the ordinary recovery path. There is no data transformation to undo.

## Remaining validation

**MS-6 remains open for a standalone screen-reader pass.** The computer-use native helper could not connect to its desktop pipe after retry/reset, so no real NVDA/Narrator session ran. Accessible names, semantic controls, keyboard behavior, focus, mobile layouts, and reduced motion have automated evidence; they are not a substitute for assistive-technology testing.

When desktop access works, verify signup collapse/change-answer announcements, tutorial step changes and completion, both schedule editors, Away dates/pause state, and Profile dialog focus with a screen reader. No hosted OAuth/Discord smoke test or observed-user usability study was performed. Local authenticated access tests are recorded separately above.
