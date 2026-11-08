# Daily Arena — iteration 1

The approved interaction is in `work/arena-daily-concept.html`. The application implementation is under `src/app/arena`, `src/components/arena`, and `src/lib/arena`.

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

The primary workflow is `/arena/manage`: sign in as a maintainer, review seven days of image/caption pairs, then publish. The page also downloads actual preference comparisons as JSON. Server actions use the existing cookie session and verify Auth; every management RPC checks the private maintainer allowlist. Future brackets are hidden from participants until opening time. A partial publication failure preserves successful days, and a duplicate day is rejected rather than replaced.

`npm run arena:curate -- --start YYYY-MM-DD --days 7` prints a dry-run plan. `--publish` explicitly publishes the proposed rounds. The tool reads a logged-in maintainer JWT from stdin and never stores or prints it. Use a secret manager/stdin; never put a JWT in command-line arguments or commit it.

The candidate RPC returns only eligible public/common-use images with at least two distinct public caption texts. The shared UI/CLI planner rotates images across the available pool, using four distinct images per day, with deterministic caption sampling. Small pools can repeat images on later days. Publication validates all eight captions and their same-image pairings, rejecting identical pair text. Caption text, image URL and image description are captured at publication. Cleared or changed captions/URLs make the bracket unavailable. Review content before publishing.

If a queue is empty, prepare another week. If published content becomes unavailable, record the affected round and repair the content/privacy issue or mark the round unavailable; do not swap entries after participants have answered.

## Research data

`arena_export_preferences` is maintainer-only and contains actual direct comparisons, accepted timestamps, display order, internal participant IDs, completion state, chosen/rejected content and stored source references. It never manufactures a champion-versus-everyone ranking.

Same-image comparisons and different-image comparisons remain separate. Accepted first-round choices can be useful even if the participant does not finish. The export honors current content visibility.

The live development copy has request, prompt-chain and humor-flavor IDs, but no generation-response/model/prompt-chain tables. Caption metadata only supplies flavor/image/user references. The schema records references as `chain_reference_only`; it does **not** claim an exact final model response or immutable model/prompt version. Exports include the actual compared caption text and frozen image references. This supports direct preference analysis; model-version attribution requires upstream generation provenance that is unavailable in this project. Model fine-tuning is outside iteration 1.

## Verification

`npm test` includes all 128 tournament paths, display order, impossible advancement, New York day labels around DST, response parsing, result gating, completion and aggregate denominators. These are application/domain tests; they do not prove database permissions or transaction behavior. Database and browser validation remain required before marking iteration 1 operational.

November 7 verification: all 48 tests, targeted ESLint for new Arena files/scripts, and `npm run build` passed. Application/domain tests include all 128 paths, impossible advancement/display order, honest aggregate denominators, and deterministic seven-day curation across DST. Database regression and direct anonymous API checks passed. Seven actual daily rounds were published by the user and verified in the database. The user completed a real round and confirmed refresh/resume, the results reveal and a favorite retained after refresh; persisted choices, champion, events and the favorite row corroborate the real flow. A separate rolled-back save insert/read/isolation/delete test passed. No favorites schema change was needed. Concurrent-tab and mobile UI checks remain pending.

Advisors: all six Arena tables have RLS and no raw application table grants. The three private tables without policies intentionally deny all direct access; their informational notices are expected. Other informational notices identify unused new indexes before real traffic. Pre-existing warnings concern the unrelated `public.rls_auto_enable()` executable grants and disabled leaked-password protection; existing public-table index/policy performance notices also predate Arena. No new Arena security warning was reported. See the [RLS policy notice](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy), [existing public definer warning](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable), and [password protection setting](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection).

## Later iterations

Iteration 2: finalized yesterday recap, daily operation/recovery, history, streaks and badges.

Iteration 3: asynchronous friend comparison, optional reminders, pilot and refinement. Friend comparisons must account for different semifinal/final encounters; compare champions and actual overlapping matchups.
