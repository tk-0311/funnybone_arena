# Daily Arena — iteration 1

The approved interaction is in `work/arena-daily-concept.html`. The application implementation is under `src/app/arena`, `src/components/arena`, and `src/lib/arena`.

For the consolidated development record, current Nonchalant work and proposed
generation integration, see [Arena progress and decisions](arena-progress.md).

## Rules

- Each canonical New York day has four eligible images and two distinct public captions per image: eight entries.
- Picks 1–4 compare captions for the same image. Picks 5–6 compare winners of picks 1/2 and 3/4. Pick 7 compares the two semifinal winners.
- Every decision chooses one canonical entry. A/B placement is randomized once per participant and matchup, persisted, and restored.
- Accepted choices are final. Repeating the same submission returns the saved result; conflicting submissions fail. Completion and the champion are assigned by the database after all seven picks.
- Only signed-in, non-anonymous participants can play. Requests use the existing user's JWT. No service-role key is used.
- Daily boundaries use `America/New_York` with UTC opening/closing timestamps. DST days may have 23 or 25 hours. The database clock accepts or rejects picks.
- Participants see aggregate champion shares after completing. The denominator is completed official tournaments. Today's results are provisional; finalized historical snapshots belong to iteration 2.
- Content must remain public/common-use and captions must remain public. Missing, withdrawn, or edited content makes the round unavailable; it is not silently replaced. Cascades perform related-record deletion.
- Arena choices are separate from caption up/downvotes and do not write `captions.like_count`.

## Database status and rollout

**Target explicitly selected by the user:** `kqamlprouxiccpdlzhnv`, matching `.env.local`. Do not use the other connector-visible project or the previous hardcoded type-generation target.

The applied schema is recorded in `supabase/migrations/20261107221924_arena_daily_tournament.sql` and `20261107223436_arena_reject_missing_content.sql`. These create six private Arena tables and seven authenticated RPCs. Private schema functions with elevated database permissions have fixed search paths, explicit caller checks and restricted execute grants. Public RPC wrappers are invokers. Do not expose `arena_private` through the Data API.

The project-scoped `supabase` MCP connection now verifies access to the correct target (PostgreSQL 17.11). Both Arena migrations were applied on November 7, 2026. The older connected-app Supabase plugin is a separate connection; do not use its other project. The pre-existing migration `20261020175057_funnybone_course_access` remains owned by the project's original setup and is not recreated here.

### Superadmin management authorization — November 17, 2026

`20261117165537_arena_superadmin_management.sql` replaces the private maintainer allowlist with the existing `public.profiles.is_superadmin` flag. It was applied to `kqamlprouxiccpdlzhnv` on November 17, 2026; its filename matches the hosted migration history. Deploy the updated application to show the new superadmin access messages.

Management requires a signed-in, non-anonymous user whose own profile has `is_superadmin = true`. The content queue, publication and preference export RPCs enforce this in the database on every call. Changes to the profile flag take effect without refreshing the user's JWT. The migration drops `arena_private.maintainers` and its old authorization helper, leaving five private Arena tables. It does not promote any accounts or change the public RPC signatures.

The existing own-profile policies allow authenticated profile updates, so the migration also adds a trigger preventing `anon` and `authenticated` callers from setting `is_superadmin` on insert or changing it on update. Ordinary profile fields remain editable. Trusted database administration can still manage the flag. The trigger function is an invoker in the private schema, with direct execution revoked.

Verification: the migration upgrade and full Arena database regression passed on isolated PostgreSQL 14.22, including removal of the old allowlist without promoting former members, superadmin publication/curation/export, rejection of ordinary/anonymous/missing users, metadata spoofing, profile self-promotion attempts, normal profile edits, and immediate privilege revocation. Rollback-only authorization checks also passed on the selected hosted PostgreSQL 17.11 project without changing today's published round; no fixture accounts or profile changes remain. All 48 application tests and `npm run build` passed. Public RPC signatures are unchanged, so generated public database types did not change. Security advisors reported no new warnings; existing findings for `public.rls_auto_enable()` and leaked-password protection remain as documented below.

`scripts/arena-db.test.sql` passed against the selected development database using random temporary Auth identities and SQL `authenticated` role/JWT-claim contexts. Every fixture change was rolled back; no test accounts, rounds or picks remain. This is a database permission/transaction test, not proof of real browser JWT sessions or concurrent-tab behavior. Run it before publishing today's bracket, or in isolation; it refuses to alter an existing daily round.

Rollout status:

1. Target schema, PostgreSQL version, policies and migration ownership verified; migrations created with the installed CLI and applied with project-scoped MCP. Filenames match hosted migration history.
2. Database checks passed: real bracket progression, idempotent start/picks, conflicting and out-of-order picks, participant isolation, completion-gated aggregates, export authorization, anonymous/missing identities, content withdrawal/replacement/nulls, expiry, DST boundaries, unchanged caption votes and like counts. New completion totals and individual champion counts use one database snapshot.
3. Direct HTTP API calls using the public key rejected signed-out state, curation and export requests with 401 / `42501`.
4. Generated public types refreshed from this project's MCP generator through `npm run supabase:types -- --from-mcp <project-marked-output.json>`. The default script still supports a separately authenticated compatible CLI. Regenerated types revealed nullable caption authors; the application domain type now preserves null.
5. The user's specified verified Auth account was assigned the initial maintainer role after sign-in. No other profile was granted this role. Participants cannot self-assign it. Publishing and export use the maintainer's actual session JWT.
6. The user reviewed and published November 7–13 through `/arena/manage` using the real signed-in maintainer session. All seven rounds were verified to contain eight entries, four images and current eligibility. A real play-through, refresh/resume, completion/results reveal and retained champion favorite were confirmed by the user and corroborated in database records. The browser extension connects to a different Chrome profile than the active signed-in app; automation also failed creating/navigating a tab. Do not claim automated browser/mobile checks passed.

The earlier isolated Postgres 14 cluster remains stopped. Its bootstrap fixture at `scripts/arena-db-bootstrap.sql` is only for an empty database named `arena_isolated_test`; never run that bootstrap against the hosted project.

## Curation

The primary workflow is the standalone **Arena** tab at Chucklesome's `/arena`: sign in as a superadmin, review seven days of image/caption pairs, then publish. The tab also downloads actual preference comparisons as JSON. Funnybone's old `/arena/manage` URL redirects there; set `CHUCKLESOME_URL` to the Chucklesome app origin for a custom or Vercel preview deployment. Without an override, local requests use `http://localhost:3002`, known production/staging domains use their matching admin domain, and other deployments use `NEXT_PUBLIC_ENVIRONMENT` (`production` or unset → production; other values → staging). Chucklesome's server actions use its existing cookie session and verify Auth; every management RPC checks the caller's `profiles.is_superadmin` flag. Future brackets are hidden from participants until opening time. A partial publication failure preserves successful days, and a duplicate day is rejected rather than replaced.

`npm run arena:curate -- --start YYYY-MM-DD --days 7` prints a dry-run plan. `--publish` explicitly publishes the proposed rounds. The tool reads a logged-in superadmin JWT from stdin and never stores or prints it. Use a secret manager/stdin; never put a JWT in command-line arguments or commit it.

The candidate RPC returns only eligible public/common-use images with at least two distinct public caption texts. The shared UI/CLI planner rotates images across the available pool, using four distinct images per day, with deterministic caption sampling. Small pools can repeat images on later days. Publication validates all eight captions and their same-image pairings, rejecting identical pair text. Caption text, image URL and image description are captured at publication. Cleared or changed captions/URLs make the bracket unavailable. Review content before publishing.

If a queue is empty, prepare another week. If published content becomes unavailable, record the affected round and repair the content/privacy issue or mark the round unavailable; do not swap entries after participants have answered.

### Deployed Arena management — December 9, 2026

Chucklesome's `/arena` opens **Deployed Arenas**, showing only the current
Monday–Sunday week populated from the database. **Previous Arena** browses the
nearest earlier deployment; **Next Arena** and **Back to current Arena** return
toward the current week. Older history loads on demand in bounded date windows.
An empty current week never falls back automatically to another deployment.
Click the displayed week to open the calendar. Clicking the month heading shows
months; clicking the year heading shows years. Only periods containing actual
deployed Arenas are selectable, and arrows skip gaps. A dates-only index covers
the full history while lineups load for the selected week. Hidden and unavailable
deployments remain navigable for admins; future weeks stay disabled.
Superadmins can edit a published day's date and four image/caption pairs before
its first attempt and before closing. Edits retain the round ID, verify the
reviewed content under database locks, and increment a revision. A stale revision
is rejected, and starting a round shares the same lock so a first attempt cannot
race with a lineup change. Used and closed lineups remain immutable.

**Show closed Arena** controls each day's participant visibility after closing.
The setting can also be chosen for a scheduled day. Existing rounds default to
visible. Hidden closed rounds return no participant bracket or recap and are
omitted from discovery and the completion calendar. Accepted picks, personal
completion totals/streaks and admin reporting remain intact. Toggling visibility
back on restores results without modifying the votes or finalized counts.

The database change is
`supabase/migrations/20261209073122_arena_deployed_management.sql`. It was applied
to the selected development project `kqamlprouxiccpdlzhnv` on December 9, 2026,
after the prerequisite prompt diagnostics migration. It adds revision and closed-visibility
columns to the private rounds table and three authenticated management RPCs:
`arena_admin_rounds`, `arena_update_round` and `arena_set_round_visibility`.
Every management request checks the current caller's superadmin profile.
Private tables remain inaccessible to application roles. Builder previews keep
their original publication snapshots; the deployed view reads the current lineup.

`supabase/migrations/20261209222653_arena_admin_calendar.sql` adds the
superadmin-only `arena_admin_calendar()` dates index. It was applied to the same
selected development project on December 9, 2026; its filename matches hosted
migration history. The index returns only canonical dates through the current
New York Sunday, with no lineups or participant data. Disposable database tests
and rollback-only hosted checks passed for exact deployed dates, ordinary-user
and signed-out denial, grants and private-table isolation. The hosted check left
35 rounds, 280 entries, 15 attempts and 99 choices unchanged, with no test users
remaining. Security advisors reported no new findings from this change.

Run `bash scripts/test-arena-db.sh` for the disposable database regression,
including the new management and visibility cases. Hosted verification passed
in a rollback-only authenticated-role context: today's deployed listing, admin
metrics, participant state, closed visibility and ordinary-user denial. The
rollout preserved all 35 rounds, 280 entries, 15 attempts and 99 accepted choices.
Security advisors reported no new warnings. Local filenames match hosted
migration versions.

Closed rounds support **Edit Arena** with independent **Show meme** switches for
each of the eight entries. A hidden meme's image and caption display **Deleted**
in player recaps, Top Picks and bracket history. Admins retain the original image
and caption with a **Hidden from players** label in the editor and result tables.
Same-image captions remain independently visible. The
`arena_update_closed_cards` RPC atomically saves the exact stored entry IDs,
their visibility flags and whole-arena closed visibility. It checks current
superadmin authorization, the closed boundary and the expected revision under
round/entry locks. Cancel discards the local draft; Save and Cancel remove all
per-card controls until Edit is opened again.

Only visibility metadata and the round revision change. Original entry IDs,
content/source snapshots, accepted choices, champions, ranks and finalized
results remain intact. Player source/save/copy actions are suppressed for hidden
cards. Research exports retain original comparison snapshots. Closed unavailable
rounds expose their remaining stored cards for visibility editing as well.

The earlier arena-wide N/A migrations were applied to `kqamlprouxiccpdlzhnv` on December 9:
`20261209184845_arena_closed_content_na.sql`,
`20261209185331_arena_closed_content_na_player_views.sql`, and
`20261209185502_arena_top_picks_content_na_atomic.sql`. The final follow-up keeps
the Top Picks flag and results in one database snapshot. These remain as a
compatibility path; the admin UI now uses individual card visibility. Saving
individual cards clears the legacy arena-wide flag while retaining the chosen
effective visibility of every card. Older participant responses without a
per-entry `visible` field default to visible. No existing cards are hidden by
default.

The approved per-card design is recorded in
`supabase/migrations/20261209205036_arena_closed_cards_visibility.sql`, applied
to the selected development project on December 9. Existing entries default to
visible. Full isolated regressions and rollback-only hosted verification passed
for independent same-image visibility, exact batch membership, authorization,
restore and preservation of original records. Application tests cover player
Deleted placeholders and the Edit/Save/Cancel control lifecycle.

## Saved-content HTML prototype — December 8, 2026

`public/previews/arena-experiment-builder.html` (also delivered as
`../work/arena-experiment-builder.html`) prepares seven local drafts from existing
images and captions. The HTML includes a read-only sample captured from
`kqamlprouxiccpdlzhnv`: 32 eligible images and 229 saved public captions, limited
to eight captions per image. It contains no API credentials. When served by the
Funnybone app, it refreshes through `GET /api/arena/library`; that endpoint uses
the signed-in superadmin's JWT and the existing 100-image candidate queue.

The prototype supports all saved captions, stored chain-run IDs and humor-flavor
IDs. `llm_prompt_chain_id` is a generation reference, not proof of immutable
prompt text or version. Pairing requires two distinct saved captions for the
same image. Refreshing revalidates selections and clears affected reviews when
saved content changes. Scheduling freezes local snapshots only; the prototype
does not generate captions, write database records, publish rounds or collect
experiment votes.

## Weekly A/B experiments

In Chucklesome, open **Arena → Experiments**. Set a planned duration and a
minimum unique-voter target. Each pool can use saved captions, a Humor Flavor,
or a saved Nonchalant prompt chain and output step. The Humor Flavor option
uses an accessible study and its caption job worker. The Nonchalant option
generates the 28 images in one job per chain revision. If both pools use the
same chain revision, select different output steps to get both variants from
one job.
One plan prepares 28 shared images across seven days. Review each day and publish
the entire week in a single transaction. Each experiment day occupies the usual
New York daily Arena slot, so an existing lineup on any of the seven dates
blocks the full publication.

Build another week under the same revision to continue collecting results.
When a source or the image reuse policy changes, save a new revision with a
change note. Existing weeks keep their pinned image and caption IDs. **Download
experiment data** exports the lineup and revision manifest plus accepted
same-image picks with experiment-scoped participant pseudonyms. The week, day,
and revision views show A/B counts and unique voters at the selected level.

Apply the three `20261213*_arena_experiment*.sql` migrations in order on the
database shared by Chucklesome and Funnybone. For generated tests, configure
Chucklesome's caption API to use the same project's legacy caption job worker.
The worker's saved task configuration and caption IDs must match the selected
revision before publication can promote those captions. The saved-caption flow
uses the existing Arena image and caption schema.

For the Nonchalant source, apply
[the Arena prompt generation migration](../supabase/migrations/20261213233036_arena_prompt_generation.sql)
and run Chucklesome and Nonchalant against the same Supabase project. The
Nonchalant server saves completed output as private Arena captions under the
signed-in superadmin. Publication validates the selected output against the
saved image, chain revision, step, and generation job, then promotes the
reviewed captions with the week in one transaction.

## Research data

`arena_export_preferences` requires superadmin access and contains actual direct comparisons, accepted timestamps, display order, internal participant IDs, completion state, chosen/rejected content and stored source references. It never manufactures a champion-versus-everyone ranking.

Same-image comparisons and different-image comparisons remain separate. Accepted first-round choices can be useful even if the participant does not finish. The export honors current content visibility.


## Internal result metrics

For category/technique breakdowns and independent “Neither is funny” feedback,
see [Joke prompt diagnostics](arena-prompt-diagnostics.md).

Chucklesome's **Arena** tab shows read-only metrics from
`arena_admin_metrics(p_start_day, p_end_day, p_round_id)`. The date range includes
at most 366 canonical New York round days; activity is attributed to a bracket's
day, not the timestamp of an individual event. Draft rounds are excluded.
The RPC uses the signed-in superadmin's JWT and returns aggregate counts,
never participant or attempt identities. It adds no direct table access.

- **Opened** and **results viewed** count each recorded player once per round;
  they are deduplicated events, not page views. A player can count on multiple days.
- **Unique players** counts distinct players with an attempt in the range.
  **Started** counts attempts, including players who made no choices.
- **Completed** counts completed attempts. Completion rate uses completed divided
  by started; a zero denominator should display no rate.
- **Comparisons** counts actual accepted choices, including unfinished attempts.
  Same-image and different-image comparisons remain separate.
- **Average completion time** measures elapsed time from start to completion for
  completed attempts with valid timestamps; it includes pauses and returns null
  when there is no duration to average.
- **Champion count** counts completed attempts that chose an entry as champion.
  **Shown** and **wins** count only actual encounters in each comparison type;
  champion totals must not be treated as a win rate against every other caption.

Daily rows include published, scheduled, closed and unavailable brackets. The
default selected result is the latest opened bracket in the date range, falling
back to the latest scheduled bracket when none has opened. An explicit round
must belong to the date range. Withdrawn, changed or unavailable content hides
all entry text and images for that bracket; historical activity totals remain.
The metrics query computes counts, result denominators and content visibility
within one database snapshot. Disposable regression tests cover authorization,
immediate privilege revocation, range validation, empty/future/draft cases,
partial attempts, content withdrawal, and actual comparison exposure.

The live development copy has request, prompt-chain and humor-flavor IDs, but no generation-response/model/prompt-chain tables. Caption metadata only supplies flavor/image/user references. The schema records references as `chain_reference_only`; it does **not** claim an exact final model response or immutable model/prompt version. Exports include the actual compared caption text and frozen image references. This supports direct preference analysis; model-version attribution requires upstream generation provenance that is unavailable in this project. Model fine-tuning is outside iteration 1.

## Verification

`npm test` includes all 128 tournament paths, display order, impossible advancement, New York day labels around DST, response parsing, result gating, completion and aggregate denominators. These are application/domain tests; they do not prove database permissions or transaction behavior. Database and browser validation remain required before marking iteration 1 operational.

November 7 verification: all 48 tests, targeted ESLint for new Arena files/scripts, and `npm run build` passed. Application/domain tests include all 128 paths, impossible advancement/display order, honest aggregate denominators, and deterministic seven-day curation across DST. Database regression and direct anonymous API checks passed. Seven actual daily rounds were published by the user and verified in the database. The user completed a real round and confirmed refresh/resume, the results reveal and a favorite retained after refresh; persisted choices, champion, events and the favorite row corroborate the real flow. A separate rolled-back save insert/read/isolation/delete test passed. No favorites schema change was needed. Concurrent-tab and mobile UI checks remain pending.

Advisors: all five remaining Arena tables have RLS and no raw application table grants. The two private tables without policies intentionally deny all direct access; their informational notices are expected. Other informational notices identify unused new indexes before real traffic. Pre-existing warnings concern the unrelated `public.rls_auto_enable()` executable grants and disabled leaked-password protection; existing public-table index/policy performance notices also predate Arena. No new Arena security warning was reported. See the [RLS policy notice](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy), existing definer warnings for [anonymous](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable) and [authenticated](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable) callers, and the [password protection setting](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection).

## Arena Top 3 discovery popup — November 17, 2026

`ArenaTopPicksDock` is mounted once in the shared layout on meme/feed routes.
It measures the existing feed's left gutter, uses a narrow dock where it fits,
and collapses to an edge tab or mobile launcher elsewhere. The feed keeps its
existing width and grid. Minimize state is stored per user for the browser
session. Escape closes the panel; modal previews restore focus to the opened
pick and support keyboard navigation through the existing dialog primitive.

The read-only `arena_top_picks()` RPC was applied to `kqamlprouxiccpdlzhnv` as
`20261117174024_arena_top_picks.sql`. It selects yesterday until the authenticated
caller has completed today's official Arena, then selects today. Neither the
day nor participant can be supplied by the client. The RPC returns up to three
positive champion counts, tied ranks, and the full completed-Arena denominator.
Draft/future rounds, raw attempts and other participants' identities are not
exposed. Changed or withdrawn content produces an unavailable state. Signed-out
and anonymous users cannot invoke the RPC.

The popup refreshes when focused, while open, and at the server-provided New York
midnight boundary. Loading, sign-in, no-results, unavailable and early-results
states are explicit. Opening a pick shows its full photo/caption, rank, count,
and share of completed Arenas. Favorites use the existing signed-in save/delete
actions; their initial state is loaded only for the displayed caption IDs and
current user. Copy link uses the app's current origin. No caption votes or like
counts are changed by this discovery flow.

This discovery popup's yesterday figures remain aggregates from a closed round
with current content eligibility checks. Immutable historical snapshots are now
provided separately by the integrated Favorites history described in
[Favorites and Arena history](arena-history.md).
No model-generated/sample votes, new rounds, or completion records are created
by the popup migration.

Verification: all 54 application/domain tests, targeted popup ESLint and
TypeScript checks passed. `bash scripts/test-arena-db.sh` creates a disposable
PostgreSQL 14.22 cluster and runs the complete tournament and top-picks regression
with all fixtures rolled back. It covers caller-specific completion gating,
superadmin non-bypass, forged metadata, anonymity, raw-table isolation, ties,
denominators, deterministic cutoff, zero-count/empty states, content withdrawal,
and expiry timezone. Hosted PostgreSQL 17.11 confirms the RPC and authenticated
execute grant, revoked anonymous execute, fixed private search path, and no raw
attempt access. Security advisors show no new warnings. Public types were
regenerated from the selected project's MCP output. Application deployment is
separate from the applied database migration.

The production build passes. The local development server is running on port
3000. Its Node header limit is 64 KiB so cookies shared by the other localhost
apps do not cause HTTP 431; a request with a synthetic 32 KiB cookie header
returned HTTP 200. The real Chrome session also reached the ranking server
action successfully. Chrome accessibility inspection timed out, so full visual,
modal-interaction and mobile browser QA are not claimed as completed.

## Later iterations

Iteration 2: Favorites now includes finalized recaps, history, streaks and badges;
see [Favorites and Arena history](arena-history.md). Reliable daily publication,
operation/recovery and the small-group usability checkpoint remain outstanding.

Iteration 3: asynchronous friend comparison, optional reminders, pilot and refinement. Friend comparisons must account for different semifinal/final encounters; compare champions and actual overlapping matchups.
