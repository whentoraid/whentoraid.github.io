# Combined Raids tab

The accepted direction combines the three concepts in `RAIDS_CONCEPTS.md`: one featured nearest raid, one chronological display of the remaining raids, and a Week board switch. Calendar remains available. The tutorial stays disabled.

## Product contract

- Member job: answer an announced raid, check the assigned character and respond to an actual published spot. Signup and confirmation remain distinct.
- Each raid has one set of controls. The nearest raid is removed from the remaining list/board. Calendar opens the same controls, preserving pending saves and error recovery while views switch.
- List/board/calendar choice is private browser state scoped to guild and member. Changing a view never modifies a signup or weekly availability.
- Existing character/spec/late-arrival choices, save/retry/Undo, published-response validation, standby and raid-day details remain available.
- Only announced times are displayed. Ongoing and farther-out published raids remain reachable; cancelled raids are omitted. Week grouping uses the viewer's timezone, while saves retain the original guild week.
- Urgent standby offers remain in the action inbox and reveal their target from Calendar. Schedule review stays visible when due. Routine weekly availability becomes an expandable summary; Profile and officer tools are compact links.
- Visual reference: the inspected original Home screenshots and the locally reviewed A/B/C concepts. Reuse the existing charcoal, gold, green and blue tokens, fonts and icons; keep date, status and action close together.
- Target viewports: **1440x900** and **390x844**, with a **320px** overflow check. Board columns stack on phones. Primary controls are at least 44px high and keyboard focus remains visible.

## States and validation scope

- Loading/partial answer data: each raid retains its own existing load indicator; a failed answer read displays Retry and disables new answers until the read succeeds. Other raids stay usable.
- Empty: announced dates are missing; offer availability without exposing unpublished drafts.
- Save error: preserve the attempted answer and retry arguments. Changing the view must not discard the pending operation or error.
- Success: update the raid's status in place; preserve Change answer, Undo, and published-response controls. Calendar reads the same component status rather than making an independent stale read.
- Permission: existing sign-in, guild membership and server authorization boundaries remain in force; another member's assignment must never appear as the current member's own spot.

No schema, RPC contract or notification behavior changes. Unit/component tests cover feed scoping and saved-answer behavior; browser checks cover the real compiled UI. Live hosted guild authentication and Discord interactions require a separate hosted smoke test and are not implied by local browser results.
