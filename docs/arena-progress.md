# Arena development progress and decisions

Updated: December 1, 2026, America/New_York.

Arena's tournament, curation, results discovery and personal history are
implemented. Nonchalant's standalone prompt-chain builder is implemented and
deployed. Connecting those chains to new Arena caption records, review and
publication remains a proposal under discussion.

This is the development record requested on December 1. Historical verification
below belongs to the corresponding milestone; it is not a claim that those
checks were repeated when this record was written.

## Completed Arena milestones

| Milestone | Progress and verification recorded at the time |
| --- | --- |
| November 7: daily tournament | Implemented eight entries from four images, seven decisions, persisted randomized placement, refresh/resume, idempotent picks, New York deadlines, completion-gated results, curation and preference export. Two database migrations applied. All 48 application tests, database regressions and the production build passed. The user published November 7–13 and confirmed a real play-through and retained favorite. |
| November 17: superadmin management | Replaced the private maintainer list with the protected `profiles.is_superadmin` flag. Curation, publication and export check it in the database on every call. Self-promotion is blocked. Migration applied; isolated and hosted rollback-only authorization checks, 48 application tests and the build passed. |
| November 17: Top 3 discovery | Added the Top Picks dock, caption preview and favorites actions. The read-only RPC selects yesterday until the caller completes today, then today; positive champion counts use the full completion denominator. Migration applied; 54 application tests, database regressions, type checks, lint and build passed. Full interactive/mobile verification was incomplete. |
| November 24: Favorites and Arena history | Added history calendar, current/best streaks, weekly participation, badges, selected-day recaps and finalized aggregate snapshots. Applied the history migration and atomic-recap follow-up. All 63 application tests and database regressions passed. Earlier signed-in desktop/320-pixel checks verified real history and favorite actions. |
| November 24 continuation: home recap | Added the permanent Yesterday's Arena section above home/Top 100 feeds, with midnight/focus refresh and shared previews. All 69 application tests, type checks, lint and build passed. The real unpublished-day state was inspected locally; a live podium was unavailable for that day. No application deployment was performed for this addition. |
| November 30: generation research | Recorded Chucklesome's recipe/history interfaces, the existing generation client, a mock four-step chain and possible Arena review flow. These examples were discussion material, not an implemented Arena generation contract. |

Detailed rollout records: [daily Arena](arena.md),
[Favorites and Arena history](arena-history.md), and
[generation discussion](meme-generation-pipeline-context.md).
Applied database migrations and local application work are recorded separately
from hosted application deployment; later Arena UI deployment is not established
by the Nonchalant deployment below.

## Completed Nonchalant foundation

The current standalone implementation is in the sibling `nonchalant` project.
Its latest deployed source is
[`4b30876`](https://github.com/tk-0311/Nonchalant/commit/4b30876fabdbf97c5252fd8b38de8058f1382dab),
at [Nonchalant](https://nonchalant-columbia-under.vercel.app/).
The deployment was confirmed ready during the preceding implementation work.

| Change | Result | Source commit |
| --- | --- | --- |
| Next.js and TypeScript migration | Replaced the Vite/custom-server setup with a Next.js application serving dashboard and API. Vercel uses Next.js output instead of `dist/client`. | `4920b5f` |
| Durable job storage | Added private Supabase job state for production; SQLite remains the local default and Redis is optional. | `ff4687d` |
| Provider and model registry | Added provider/model management, exact provider model IDs and temperature support settings. Provider API keys are encrypted in Supabase. | `c750126` |
| Provider API configuration | Clarified API format and recognized defaults, then moved adapter/base URL editing into Model Registry. Connections only add or replace keys; changing routing requires an appropriate key re-save. | `aada7b7`, `2ca6c5f` |
| Initial Prompt Chains tab | Replaced Playground with a flavor-based browser/runner and documented missing recipe data. This was superseded by the standalone editor below. | `4f6e33a`, `5567c3d` |
| Standalone prompt chains | Added revisioned definitions, editor/clone/reordering, preview, ordered execution, private history, image-description policies and explicit recovery. | `4b30876` |

The standalone rollout passed 118 tests, strict TypeScript checks, the production
build and rollback-only chain database checks. A local production smoke check
confirmed protected API routes. No paid model calls were made for verification.
Fresh interactive browser verification was stopped because Chrome was in active
use; it is not recorded as passed.

Sources: [Nonchalant README](../../nonchalant/README.md),
[chain contracts](../../nonchalant/shared/chains.ts),
[runtime](../../nonchalant/src/chain-runtime.ts), and
[chain migration](../../nonchalant/supabase/migrations/20261201132443_nonchalant_standalone_chains.sql).

## Decisions carried forward

- Use the existing Funnybone Supabase project,
  `https://kqamlprouxiccpdlzhnv.supabase.co`, for this work, including Nonchalant
  job storage. The separate Chucklesome staging link is not the selected target.
- Store provider keys encrypted in Supabase. Keep credentials separate from
  provider routing/model configuration. Registry and caption operations use the
  signed-in caller's JWT and database permissions. Nonchalant's private job
  storage has a separate backend-only storage credential; Arena does not gain a
  service-role key.
- Use protected `profiles.is_superadmin = true` authorization for management.
- Disregard humor flavors for the new chain builder. The selected teaching
  database had 684 flavor labels but lacked the original recipe step/type/mix
  tables. Labels are not executable recipes. Build independent chain definitions
  rather than inventing missing upstream configuration.
- Keep model instructions and task content separate: each step has a system
  prompt, user prompt and registered model, plus text/image input and text/JSON
  output settings.
- Keep generation separate from Arena publication. The existing tournament and
  current content-eligibility rules remain authoritative.
- Discuss the Arena caption adapter before implementation. The latest request
  authorizes saving this development record, not implementing that adapter.

## Current standalone chain behavior

Definitions contain 1–20 ordered steps. Saves are atomic and revision-checked;
stale edits retain the browser draft. Accepted runs snapshot the recipe revision,
prompts, model identities and provider routing. Preview checks inputs and
readiness without calling a model. Run history retains rendered prompts,
outputs, status/errors, duration and provider-supplied token usage.

Available prompt inputs are:

| Placeholder | Value |
| --- | --- |
| `{{input}}` | Text supplied for the run. |
| `{{previous}}` | The preceding step's output. |
| `{{step:1}}` | An earlier step's output, using its one-based execution position. |
| `{{image_description}}` | The available saved/cached description, or one generated by an earlier description step. |
| `{{additional_context}}` | Additional context from the selected image record. |
| `{{var:tone}}` | One named string variable supplied for the run. |

An all-variables `{{variables}}` placeholder was discussed but is **not
implemented**. Current alternatives are individual `{{var:name}}` references or
putting the desired JSON into the run's text input and using `{{input}}`.

Image-description steps explicitly choose always generate, generate if missing,
or reuse only. A reused description skips the model call and image download.
New descriptions are cached privately per user/image/URL; original image rows
are not rewritten. Runs currently select an existing image UUID. Description
generation and optional category classification are different operations;
inspection of Chucklesome's upload classifier did not establish automatic
description generation for every image.

Paid responses are checkpointed before JSON validation or description-cache
saving. Explicit retry retains earlier successful steps; an uncertain interrupted
provider request is not silently repeated. Generic JSON validation currently
checks JSON syntax, not an Arena-specific caption schema.

## Arena caption requirements verified during discussion

Arena publication accepts eight distinct **saved caption UUIDs**, grouped into
four different images with two nonempty, distinct trimmed caption texts per
image. Captions must be public, and images must satisfy public/common-use and
HTTPS eligibility. Publication snapshots the selected content and rejects
replacement of an already published day. Raw model output cannot be published
directly.

The selected project's `public.captions` schema was inspected during the
preceding discussion. Relevant findings were:

| Field | Meaning for a future adapter |
| --- | --- |
| `image_id` | Required image UUID, supplied by the backend from the selected image. |
| `content` | Nullable in the database, but Arena requires nonempty text. The model supplies this content. |
| `id` | UUID with a database default. A future adapter can use stable run-derived UUIDs for retry-safe saving. |
| `profile_id`, audit user fields | Associate records with the verified caller; ownership RLS applies. Defaults do not replace caller verification. |
| `is_public` | Defaults to `false`; review/publication visibility must be an explicit application step. |
| `metadata` | Nullable JSONB; proposed place for new Nonchalant chain UUID, revision, job and output-position provenance. |
| `llm_prompt_chain_id` | Nullable legacy **bigint**. A standalone Nonchalant chain UUID cannot be stored here. |
| `caption_request_id`, `humor_flavor_id` | Nullable legacy references; not required for the standalone proposal. |
| Alignment score/reasoning | Optional; Arena does not require them. No score scale was established for the proposal. |

Caption inserts require caller ownership and an accessible image; updates and
deletes are owner-scoped. Timestamp/audit defaults apply on insert; inspection
did not find a caption update trigger that would maintain them automatically.
Like counts remain controlled by the existing vote mechanism.

Sources: [curation contract](../src/lib/arena/curation.ts),
[publication CLI](../scripts/arena-curate.mjs),
[publication authorization migration](../supabase/migrations/20261117165537_arena_superadmin_management.sql),
and the preceding live schema inspection. Generated types may lag the inspected
schema; no type regeneration or database change was made for this record.

## Proposed Arena generation implementation

The latest recommendation is an optional **Arena captions** output mode on a
standalone chain. This remains a proposal, not an approved final contract.

For one image, the proposed final model output is:

```json
{
  "captions": [
    { "content": "First caption" },
    { "content": "Second caption" }
  ]
}
```

This object-array example supersedes the older mock string-array example for
the current discussion. Neither shape is enforced by standalone chains today.
The model would return caption content only. The backend would supply image,
caller, caption IDs and provenance.

The proposed flow is:

1. Select an eligible saved image and an Arena-enabled chain; validate image
   eligibility before a paid call.
2. Run the saved chain revision, retaining its existing trace and checkpoints.
3. Validate exactly two nonempty, different captions. The older mock's 15-word
   guideline is not an existing Arena database requirement or an approved hard
   validation limit.
4. Save two private caption drafts with stable run-derived IDs and provenance.
   A database-save retry should reuse the retained response, without another
   generation call or duplicate caption rows.
5. Return the real saved caption IDs with run status and results, then allow
   review and an explicit visibility change.
6. Gather four reviewed image pairs and use the existing eight-caption Arena
   publication action for a chosen day.

Outstanding implementation work: chain output-mode settings, caption-schema
validation, caller-authorized caption persistence, retry-safe completion/result
IDs, and review/visibility/publication UI. Standalone runs currently return
generic outputs/traces and do not perform these Arena operations. The separate
legacy flavor-based caption pipeline is not evidence that this bridge exists.

Open choices include the final output contract, whether the first version saves
exactly two drafts or offers a larger candidate pool, the review location,
caption-edit provenance, and whether to compare separate prompt versions per
image. Scoring and automatic publication have not been selected for the MVP.

## Next discussion and longer term work

Confirm the proposed first version before changing runtime or schema: two
captions per image, automatic private draft saving and manual review/publication.
Then design the output contract and recovery behavior together with the review
interface.

Continue existing operational work separately: reliable daily publication,
recovery procedures, the small-group usability checkpoint, and later friend
comparison/reminders. Prompt-quality analysis should use actual comparisons;
same-image first-round picks and later cross-image picks answer different
questions. A champion is not evidence of direct wins against every other entry.

December 1 logging change: saved this progress/decision record and linked it from
the existing Arena documents. No generation run, caption write, migration,
publication or deployment was performed for this documentation request.
Relative documentation links and code fences were checked, the factual review
passed, and the repository-required `npm run build` passed with TypeScript and
all 30 static pages generated. The successful build used network access for the
app's existing font downloads after the sandboxed attempt stalled.
