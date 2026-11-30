# Caption Arena — implementation handoff

Updated: November 24, 2026 (America/New_York).

The home and Top 100 feeds now have a permanent Yesterday's Arena section, including the period
filters and legacy `/top-100` page. It remains visible through feed loading/filter changes and
always selects the previous New York day, even after today's completion. The new
`fetchYesterdayArenaRecap()` action reuses existing authenticated RPCs with a bounded midnight
retry; no database migration is needed. The section refreshes on focus/visibility and New York
midnight, has explicit auth/loading/empty/unpublished/unavailable states, and reuses the shared
eight-entry preview plus favorite-save events. The old floating dock is excluded on home/Top 100
and retained on other supported meme pages. All 69 application tests, types and targeted lint
passed, as did the production build. Signed-in local browser verification confirmed the permanent
section above the original filters and the honest November 23 unpublished-day state, with no home
floating dock. Further browser interactions were interrupted by Chrome activity. No deployment occurred.

The collapsible “Your seven picks” section now renders the participant's saved tournament as
four quarterfinals, two semifinals and a final, with selected contenders highlighted and connected
rounds on desktop. Mobile stacks the rounds. `arena-picks-bracket.tsx` uses saved entry identities
and choice positions; no new database writes. Build and all 63 application tests passed.

Arena results now keep the original large personal champion and show the community entries
underneath as centered three-column meme cards, with full photos, captions below, and the
existing counts/progress bars. Incomplete rows center; narrow screens use two or one column.
Implemented in `arena-client.tsx` and `arena-community-results.module.css`. Production build,
63 application tests and targeted lint passed. This UI change has not been deployed.

The approved combined Favorites/Arena page is now implemented on `/favorites`, with existing
saved-caption search/carousel/sharing preserved. The new hub adds verified progress, a calendar,
badges and Community Top 3 recaps with gold first centered, silver second left and bronze third
right. Approved reference: `work/favorites-arena-integrated.html`. Migration
`20261124094201_arena_favorites_history.sql` provides authenticated history/recap RPCs and private
closed-day aggregate snapshots. Initial verification passed all 63 app tests, all three isolated
database regressions and the production build. The migration is applied on the selected project,
matching history is recorded, and public types are regenerated through the connected `hp final project`
account. Signed-in desktop and 320px browser checks verified real completions, historical/live
recaps, shared favorite add/remove and preview focus restoration; see `docs/arena-history.md`.
No application deployment was performed. The separate older Supabase account remains unrelated;
always select the connection that can access `kqamlprouxiccpdlzhnv`. The applied follow-up migration
`20261124104402_arena_history_atomic_recap.sql` captures a fresh completion-verification cutoff
after lock waits and makes content eligibility/payload serialization atomic. All four isolated
database suites passed; the original implementation failed both targeted concurrency regressions.
The follow-up was applied through `hp final project` MCP with unchanged public RPC signatures,
function ACLs and snapshot RLS, and no new advisor warnings. Favorites refreshes now sequence
verified account-bound saved snapshots before history/recap reads and guard pending save state.
Final continuation verification also passed all 63 app tests, the production build and targeted
lint (only the existing Favorites image warning), and local `/favorites` returned HTTP 200.
Fresh interactive checks were unavailable because Chrome returned `cgWindowNotFound` and the
browser host was unavailable; the signed-in desktop/mobile checks above are the earlier rollout
verification. No application deployment occurred.

The Arena Top 3 popup work saved before VS Code closed has been resumed. Its
application implementation is in `src/components/arena/arena-top-picks-dock.tsx`
and `arena-top-pick-preview.tsx`, with the approved mockup preserved at
`work/arena-top-picks-popup.html`. The read-only, completion-gated ranking RPC is
now applied as `20261117174024_arena_top_picks.sql` on the selected project, and
public types are regenerated. Popup previews support favorites, copy link and
previous/next picks. All 54 application tests, targeted lint/type checks and both
isolated database regressions passed. See `docs/arena.md` for the contract and
verification details; hosted application deployment remains separate. The
production build passes and the local preview is running at
`http://localhost:3000`. The development command now permits 64 KiB request
headers to support localhost cookies shared with the other apps; an HTTP probe
with a 32 KiB cookie returned 200. Chrome accessibility inspection timed out, so
full visual/modal/mobile QA remains unverified.

Arena management authorization now follows `public.profiles.is_superadmin = true` for signed-in, non-anonymous users. Migration `20261117165537_arena_superadmin_management.sql` was applied to the selected hosted project: it removes the separate maintainer table, updates all three management RPCs and prevents direct application callers from changing their own superadmin flag. Isolated database regression, rolled-back hosted authorization checks, all 48 application tests and the production build passed. Earlier references below to maintainer membership describe the November 7 rollout.

## Authoritative product direction

The finalized goal is a relaxed daily humor game with playful community reveals, while collecting data to improve caption generation and learn individual preferences. Implement in the existing Next.js/TypeScript app.

**The tournament supersedes all earlier five-matchup, tie, and Neither proposals.** Each day has four images with two captions each. Four A/B quarterfinals choose the preferred caption for each image. Two A/B semifinals compare the surviving image-and-caption pairs. One A/B final produces the participant's champion: seven decisions total.

Everyone starts with the same canonical daily content and first-round groups. Each participant's choices determine later opponents. Randomized A/B display assignments remain stable on reload. Choices are canonical entry identities, not ambiguous screen positions.

Read `AGENTS.md` and [the iteration 1 contract and operating notes](docs/arena.md) before continuing. The latter records data-access boundaries, current code, curation, rollout dependencies, research limitations, and verification status. `work/arena-daily-concept.html` remains a planning sketch with sample data; the application is under `src/app/arena`.

## Current status

Iteration 1's core is implemented and verified on the development project. Application routes, tournament UI, authenticated server actions, domain/response validation, navigation, maintainer curation/export UI, and application tests have been added. The two versioned Arena migrations under `supabase/migrations` have been applied and regression-tested. The user published seven real rounds and completed today's tournament, confirming resume, results and favorites; database records corroborate completion and the saved champion. Mobile layout, interrupted-save UI and simultaneous-tab browser checks remain unverified because browser automation cannot access the signed-in profile.

The selected development project is `kqamlprouxiccpdlzhnv`. The project-scoped `mcp__supabase` connection now works and confirms PostgreSQL 17.11. The older connected-plugin tools are a separate account connection. Do not redirect the app to their other database. The user's specified verified account has the initial maintainer role. The app is running on localhost port 3000; `/arena/manage` provides a seven-day review/publish flow using its session JWT.

No service-role key. Runtime actions use the signed-in user's JWT. Existing votes, trigger-owned like counts, cascade-delete conventions and animation rules remain authoritative.

## Iteration 1 — daily tournament and useful preference data

- [x] Finalize the two-stage, seven-pick A/B format and build an interactive concept.
- [x] Add application routes and desktop/mobile navigation.
- [x] Implement canonical bracket progression, stable display mapping, results presentation and favorites integration in the application.
- [x] Add domain tests for all 128 paths, response boundaries, denominators and New York day calculations.
- [x] Verify the selected development schema and migration workflow.
- [x] Verify and apply the persistence/access-control migrations; regenerate database types.
- [x] Exercise database invariants, retries and RPC permissions with rolled-back temporary Auth identities under SQL role/claim contexts; verify signed-out rejection through the real HTTP API.
- [ ] Verify real user JWT sessions and concurrent tabs in the browser. SQL tests do not substitute for this.
- [x] Investigate caption lineage in the actual target: generation-response/model tables are absent; retain explicit `chain_reference_only` status and frozen content. Exact model attribution requires upstream provenance and is not available for this imported copy.
- [x] Publish at least seven eligible daily tournaments using maintainer JWTs. User published November 7–13 through `/arena/manage`; all seven checked in the database with eight entries, four images and current eligibility.
- [x] Verify a real signed-in seven-pick completion and correct persisted champion. User confirmed refresh/resume and the results reveal; database confirms four same-image picks, three different-image picks, completion/results-viewed events and a completed denominator of one.
- [x] Verify the champion favorite persists: after the user confirmed “Saved to favorites” following a refresh, the database confirmed exactly one saved row for the champion. An earlier read preceded the persisted save; no save-path defect was established. A separate rolled-back favorite insert/read/isolation/delete test also passed. The existing `caption_saves.id` is already a BY DEFAULT identity; no favorite schema migration was applied.
- [ ] Complete mobile, interrupted-save and concurrent-tab UI checks. Content withdrawal and expired rounds passed database tests.
- [ ] Complete browser QA and record final tests/build/advisors.

Completion requires a real published round, seven persisted validated picks, a database-verified champion, completion-gated aggregates, reliable revisit and inspectable preference records. Application unit tests or mocked data alone do not satisfy this.

## Iteration 2 — continuity and progress

- [ ] Reliable daily publication, finalization and failure recovery.
- [x] Yesterday's finalized recap and completed history, integrated into Favorites on November 24.
- [x] Current/best streaks and participation badges: first_round, three_day_streak, seven_day_streak, ten_rounds_completed.
- [x] Awards derive from verified daily completions, once per eligible day, using the canonical New York boundary. An unfinished current day keeps yesterday's streak alive until its deadline.
- [ ] Small-group usability checkpoint before adding the remaining return features.

## Iteration 3 — friends, reminders and evaluation

- [ ] Asynchronous challenges over the same daily content, with unguessable revocable tokens and no spoilers. Reveal comparisons after completion; compare champions and matchups actually encountered by both people.
- [ ] Reuse official daily responses. Expired friend attempts are explicitly comparison-only and never enter official aggregates or streaks.
- [ ] Optional email reminders, disabled by default, verified recipient, explicit consent, local time/IANA timezone, safe unsubscribe, deduplication, completion suppression and DST tests.
- [ ] Resolve trusted unattended scheduling without storing user JWTs as permanent worker credentials or adding a service-role key. Dry-run settings/adapters are not operational delivery.
- [ ] Run a two-week small-cohort pilot; use actual counts, feedback and observed failure patterns to choose refinements.

## Measurement

The product metric remains later-day repeat completion within seven days among first-time completers with a full seven-day observation window. Also measure starts/completions, stage drop-off, elapsed time, results viewing and distinct days played. Internal identifiers suffice; avoid duplicating email addresses, tokens or unnecessary personal context.

For research, retain individual direct judgments and disagreements. Same-image caption preferences are distinct from complete-pair preferences. Compare model/prompt configurations only where lineage and experimental conditions support that claim. Multiple votes on one example improve agreement estimates without increasing the number of distinct examples. Keep evaluation images separate when training is later introduced.

## 5. Repository orientation (observed, not proposed)

The checkout uses Next.js App Router, React, TypeScript, Tailwind, existing Radix-based UI primitives, Framer Motion, Supabase Auth/Postgres, and SST/AWS configuration. `package.json` specifies Node 24.x, Next 16.2.12, and React 19.2.3 at handoff time; inspect installed dependencies before implementation.

| Existing path | Relevance |
| --- | --- |
| `AGENTS.md` | Mandatory voting, database, animation, and build conventions. |
| `src/types/supabase.ts` | Generated database types; inspect before proposing migrations. |
| `src/utils/supabase/server.ts` | Cookie-based server client using the logged-in user's session. |
| `src/app/layout.tsx` | Shared layout, auth-aware navigation, themes, generation provider. |
| `src/middleware.ts` | Existing session handling; middleware alone is not action authorization. |
| `src/components/navigation-menu.tsx` | Desktop navigation integration. |
| `src/components/mobile-slide-menu.tsx` | Mobile navigation integration. |
| `src/components/popular-captions-page-client.tsx` | Existing popularity/voting UI to preserve. |
| `src/components/ui/caption-view-v2.tsx` | Existing caption presentation and actions. |
| `src/components/share-modal.tsx` | Existing copy-link sharing; a friend challenge needs a separate contract. |
| `src/app/actions/captions/insert-save-action.ts` | Existing favorites/save integration. |
| `src/app/actions/captions/toggle-caption-vote-action.ts` | Existing up/downvote behavior; not an Arena response writer. |
| `src/components/ui/` | Reusable buttons, dialogs, cards, inputs, loading states. |
| `src/app/profile/page.tsx` | Existing account/profile surface; evaluate settings integration. |
| `src/app/send/route.ts` | Resend demonstration with fixed test recipient; not a production reminder service. |
| `sst.config.ts` | Existing hosting and environment configuration; scheduling needs separate implementation. |
| `scripts/*.test.mjs`, `docs/caption-jobs.md` | Existing generation tests/contracts; preserve them. |

Generated types currently include `images`, `captions`, `caption_saves`, `caption_votes`, `profiles`, `humor_flavors`, and study-related entities. Both `images` and `captions` have visibility fields. No Arena-named entities were observed in the generated types, and no root `supabase/` migration directory was observed. This is not proof of the live database state: inspect the intended development environment and migration ownership before changing it. Existing study tables are not automatically suitable for Arena data; do not alter their meaning without investigating.

Repository constraints to carry forward:

- Do not introduce `SUPABASE_ROLE_KEY` or a Supabase service-role key. User-facing actions must use the logged-in user's JWT and normal authorization.
- Existing `caption_votes` use `1`/`-1` and toggle behavior defined in `AGENTS.md`. A trigger owns `captions.like_count`; the application must not write it.
- Existing data conventions use cascade deletes; do not add manual related-row deletion loops.
- Follow the repository's existing animation policy from `AGENTS.md`. Keep keyboard navigation, focus states, meaningful labels, and screen-reader announcements usable.
- Do not hand-edit generated database types to pretend a schema change has happened. Regenerate them after verified schema changes. The type-generation script now derives its project target from `.env.local` and can import project-marked MCP-generated output.
- Never print or copy `.env.local`, access tokens, API keys, or secrets into this document or commit history.


## Verification and continuation

November 7 final application verification: all 48 tests, targeted ESLint for new Arena files/scripts, and `npm run build` passed with `/arena`, the round/results routes, and `/arena/manage`. The regenerated types match the selected project; one existing caption domain field was corrected to allow a null author. Existing nonfatal build notices concern workspace lockfiles and middleware naming. Both Arena migrations are applied, the expanded database regression passed with all fixtures rolled back, and direct signed-out HTTP RPC access was rejected. Advisors reported no new Arena security warning; intentional private-table deny policies and unrelated pre-existing notices are documented in `docs/arena.md`.

Current handoff: the user published the seven-day preview at `http://localhost:3000/arena/manage`, and project-scoped MCP confirmed all seven eligible published rounds for November 7–13. The user completed today's round and confirmed refresh/resume, the results reveal and a favorite retained after refresh. Backend records corroborate all seven picks, four same-image and three different-image comparisons, the correct champion, results viewing, a completed denominator of one, and the saved champion. No favorite issue remains. The development server is running on port 3000. Do not publish using an impersonated user context or ask the user to share a JWT. The signed-in app is in a Chrome profile that the connected extension cannot access. The extension's own tab navigation also failed, while native screenshots did not expose the page content; do not claim automated browser/mobile QA passed. Concurrent tabs and responsive mobile layout remain unverified.

Run meaningful tests and `npm run build` before finishing. Follow the outstanding rollout steps in `docs/arena.md`. The development database migrations and seven-day queue are live. No Arena production application deployment or reminder delivery has occurred. Preserve all other repository work and do not build the feature in the sibling checkout.
