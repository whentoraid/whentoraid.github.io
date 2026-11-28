# Raider onboarding

The first useful outcome for a member is a saved character and a real raid answer their officers can use. When no raid is announced, saved weekly availability is the fallback. Confirmation comes later, when an officer publishes a roster with that member on it.

## Friction addressed

- The old checklist linked to separate screens without teaching the workflow. The tutorial now has two essential steps: character and first answer. Members can finish immediately or choose an optional practice confirmation. New guild joins open it automatically; members can pause, resume, or replay it from Profile → Raider tutorial.
- The checklist was below the weekly panels on My raids. Setup now appears first for members who still need it.
- Character and spec selectors competed with the answer buttons on every raid. Those options now sit behind “Change character or spec,” with the chosen character, spec, and role visible in the summary. The first character automatically becomes the main.
- A member could mistake weekly availability for an additional requirement after signing up. Raid cards now explain that one direct answer is enough for that raid.

## Behavior

The tutorial saves characters and answers through the existing app paths. It waits for pending saves before advancing. With an announced raid, it requires an explicit saved signup; inferred overlap or a weekly check-in alone does not complete that step. An existing signup, including one made in Discord, counts after it loads. A decline counts as an answer. If no raid time is announced, the tutorial offers actual weekly time ranges or an unavailable answer. After the weekly deadline it uses next week, unless a direct raid answer is still open.

The confirmation example never writes a raid response. Tutorial progress is private browser storage scoped to guild and member; actual characters and answers remain guild data. Closing with Escape or Finish later preserves saved work. Existing completed and paused progress is retained. The tutorial does not require new storage fields. The accompanying application-conflict migration is documented separately in [the member validation report](MEMBER_SIMPLIFICATION_VALIDATION.md).

## Validation

Component coverage checks save failure and retry, required actions, practice isolation, pause/resume, and guild scoping. Desktop and phone browser coverage follows real signup and weekly-availability paths, reloads progress, checks layout, and verifies that practice does not change guild data.

Future usability observation: time a new member from joining to a saved first answer, and watch whether they can explain the difference between signing up and confirming a published spot. No analytics are added by this change.
