# Favorites and Arena history

The approved reference is `work/favorites-arena-integrated.html`. The implementation lives on
`/favorites`: saved memes remain the default tab, with Arena history in the same page.

## Experience

- The existing saved-caption search, page-size control, image carousel, sharing and removal remain.
- Current/best streaks, total completions and a three-day weekly participation target come from
  verified official completions. Weeks run Monday–Sunday in New York time. The target is a display
  goal, not an editable or persisted user preference.
- Arena history offers month navigation, a completion calendar, four participation badges and a
  selected-day recap. Completing today extends a streak; an unfinished today keeps yesterday's
  streak alive until the New York deadline.
- Closed recaps show Community Top 3 places: gold first in the center, silver second left, bronze
  third right. Mobile uses rank order. Ties share ranks and styling; all entries tied within ranks
  1–3 appear. Only positive champion counts appear, so small cohorts can produce fewer cards.
- Your Champion is marked on its card, or remains available separately when outside the podium.
  Meme previews support saving to the same Favorites collection, copy link and navigation.
- Missing rounds, zero completions, withdrawn content and failures have explicit states. Today's
  community figures are provisional and hidden until the caller completes that day's Arena.

## Data contract

`20261124094201_arena_favorites_history.sql` adds `arena_history(date)` and
`arena_day_recap(date)`. Public wrappers are invokers; private functions require a verified,
non-anonymous caller. Client arguments never select a participant. Runtime actions use the
existing signed-in user's JWT, with no service-role key and no shared response cache.

Completions require a matching final champion, all seven saved choices and accepted timestamps
within the official round window. Personal progress is derived from those retained records.
Content becoming private does not erase progress. Existing physical-deletion cascades still apply.

Closed-day results finalize on first authorized read into private, insert-once aggregate snapshots.
Snapshots contain entry counts and a denominator, without participant IDs or copied content.
Every display rechecks current content eligibility. The round lock coordinates finalization with
in-flight picks; new picks recheck the deadline after acquiring their lock. This does not install
an unattended scheduler or change the daily publication workflow.

The new snapshot table has RLS and no direct application grants. Existing caption votes,
trigger-owned like counts and cascade conventions are preserved.

`20261124104402_arena_history_atomic_recap.sql` hardens the same history/recap contract.
Completion verification captures a fresh, single cutoff when it executes, including after a
round-lock wait, so a valid completion committed during that wait can enter the final snapshot.
Current content eligibility and the serialized recap payload now use one SQL/MVCC snapshot;
a concurrent withdrawal cannot mix an earlier eligibility decision with newly changed content.
The public RPC signatures, snapshot access controls and existing RLS settings are unchanged.

Favorites refreshes use a verified, account-bound saved-caption snapshot. Sequence guards discard
older overlapping loads, account changes reset the history hub, and pending/unknown saved state
keeps save actions disabled until the collection is confirmed. History and recap reads wait for
that parent refresh, so returning to the tab refreshes the collection before its Arena data.

## Permanent Yesterday's Arena on the home feed

`ArenaYesterdayResults` adds an always-present recap section above the home and Top 100 feeds,
including the period-filter routes and legacy `/top-100` page. It is separate from the feed's
client loading/filter branches. The older floating dock is excluded on these routes and remains
available on the other supported meme pages.

`fetchYesterdayArenaRecap()` reuses the existing authenticated history/recap RPCs without a new
database migration. It derives yesterday from the validated database New York day and checks
it remains yesterday relative to the recap's returned server day, retrying once across midnight.
Completing today's Arena never switches this section to today's results. Focus/visibility and
the server-provided New York midnight boundary refresh the section and close stale previews.

The section has explicit loading, sign-in, failed/retry, unpublished-day, zero-completion and
unavailable-content states. Ready results show all positive entries within ranks 1–3, including
ties, with the personal champion available from the expanded recap. The shared preview accepts
up to eight entries, supports favorites/copy link/navigation, and notifies other mounted caption
views after successful saves through `src/lib/caption-save-events.ts`.
Confirmed per-caption save changes are merged over pending feed snapshots, so an older saved-state
read cannot undo an acknowledged save. Focus and midnight refreshes invalidate older recap requests.

## Verification and rollout

November 24, 2026: all 63 application tests passed, including nine history/date/validation tests.
The isolated tournament, top-picks and history database regressions passed, with all fixtures
rolled back. Targeted lint has no errors; the existing Favorites `<img>` warning remains.
The production build passed after permitting the app's existing Google Fonts downloads.

The migration was applied on the selected project `kqamlprouxiccpdlzhnv` through its signed-in
dashboard, with the matching version/name/source registered atomically in migration history.
The hosted permission check confirmed authenticated execution, rejected anonymous execution,
no raw snapshot grants, and enabled snapshot RLS. Public types were regenerated from this
project through the newly connected `hp final project` account. Hosted application deployment
remains separate from this database migration and local implementation.

Signed-in browser verification confirmed four real completed days (November 7, 10, 17 and 24),
the current/best streak and weekly count, a finalized November 7 recap and provisional November
24 results. Saving today's champion added it to the same saved grid; removing that temporary
verification save restored the original single favorite. Meme preview opening and Escape focus
restoration passed. The calendar/recap/actions were visually checked at desktop and 320 CSS-pixel
width. Real observed rounds had one positively counted champion; multi-entry/tied rankings are
covered by SQL/domain tests rather than fabricated hosted votes.

November 24 continuation: the atomic-recap follow-up migration was created with the installed
CLI and its version aligned to the hosted record as `20261124104402`. It was applied to
`kqamlprouxiccpdlzhnv` through the `hp final project` MCP connection. All four isolated database
suites passed, including the completion-cutoff and eligibility/payload concurrency regressions.
Running those two regressions against the original implementation demonstrated both failures
before the fix. Hosted verification confirmed unchanged function ACLs and snapshot RLS, with
no new advisor warnings. No public type signature change or application deployment occurred.
Final continuation verification passed all 63 application tests, the production build, and
targeted lint with zero errors and only the existing Favorites `<img>` warning. The local
`/favorites` HTTP probe returned 200. Fresh interactive browser verification was unavailable:
Chrome returned `cgWindowNotFound` and the browser host was unavailable. The signed-in desktop
and mobile checks above remain the earlier rollout verification.

The permanent home Yesterday's Arena addition passed all 69 application tests, type checks,
targeted lint and the production build. Signed-in local browser inspection confirmed the section
above the original filters, no duplicate floating dock, and the real November 23 unpublished-day
state. Further filter/preview browser interactions were interrupted by Chrome activity. Live podium
and preview checks for this addition are not claimed because yesterday has no published round;
rank/tie contracts remain covered by existing domain/database tests. No deployment occurred.

Security advisors report no new warning. The snapshot table intentionally denies direct access,
so its [RLS-without-policy information notice](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy)
is expected. Pre-existing findings remain for `public.rls_auto_enable()` execution grants
([anonymous](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable),
[authenticated](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable))
and [leaked-password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection).

Run `npm test`, `bash scripts/test-arena-db.sh`, targeted lint and `npm run build` after material
changes. The database test runner creates a disposable local cluster and never targets Supabase.
Do not run its bootstrap against the hosted project.
