# Arena meme generation pipeline — discussion context

Original discussion: November 30, 2026 (America/New_York).
Status updated: December 1, 2026.

This preserves the original research and mock examples. The standalone
Nonchalant chain builder has since been implemented and deployed; the Arena
caption-saving/review/publication bridge remains proposed. The current decisions,
live caption-schema findings and implementation boundary are recorded in
[Arena progress and decisions](arena-progress.md).

The November 30 findings below came from local source and repository
documentation. Its mock chain was not produced by a real generation run.

## User objective

Let an Arena administrator create new sets of image-and-caption memes using
prompts, review the generated candidates, and publish the selected set to Arena.
Preserve enough generation history to identify which prompts produced each
caption and eventually compare preferences across prompt versions.

The discussion has covered:

- What `humorFlavorId`, `captionRequestId`, and `promptChainId` mean.
- The current caption generation and Arena publication flows.
- Chucklesome's more detailed configuration and generation-history interfaces.
- A mock four-step prompt chain, reproduced below.

At the time of the original discussion, the user requested analysis, examples
and this context file. The user later approved standalone chain implementation
independent of humor flavors. The latest Arena-specific integration remains
under discussion before changes.

## What a meme means here

A meme is an image paired with caption text. The existing generation client
creates captions for an uploaded or existing image. Arena displays the pair;
this does not require flattening text and image into a new image file.

Generating the underlying image from a text prompt would be an additional
capability. It is outside the proposed first version and has not been verified
in Arena's current backend.

## Identifiers and their relationships

| Identifier | Meaning | Attribution limit |
| --- | --- | --- |
| `imageId` / `image_id` | The source image record. | Does not identify its caption-generation prompt. |
| `humorFlavorId` / `humor_flavor_id` | A reusable generation recipe with ordered steps. | An editable flavor ID alone is not an immutable prompt version. |
| `captionRequestId` / `caption_request_id` | An underlying request to generate captions for an image, associated with a requester and timestamps. | A request can have multiple related model responses; use the chain reference to narrow attribution when available. |
| `promptChainId` / `llm_prompt_chain_id` | A particular execution grouping associated with a caption request. | Identifies a run, not the reusable prompt text itself. |
| `jobId` | The asynchronous batch/job handle used for progress and results. | It is distinct from a caption request ID; do not assume a one-to-one mapping. |
| Task ID | Work for an image/flavor combination within a generation job. | The task links the job to its request, chain, progress, and resulting captions. |
| Model response ID | A recorded step response, with prompt and model fields. | Completeness depends on which responses were actually saved. |
| Caption ID | One saved caption associated with an image and available generation references. | Historical/imported captions can have null generation references. |

One reusable flavor can be executed many times. One execution can produce
multiple captions. The caption rows can share request, flavor, and chain
references while having different caption IDs.

## Original generation architecture under investigation

```mermaid
flowchart TD
    A[Chucklesome: configure flavor and ordered steps] --> B[Generation API]
    C[Arena: choose or upload image] --> B
    D[Chucklesome: choose study, image set, and flavor] --> B
    B --> E[Configured pipeline backend: asynchronous job and tasks]
    E --> F[Execute configured steps and save progress]
    F --> G[Saved model responses and captions]
    G --> H[Chucklesome: inspect prompts, responses, and results]
    I[Eligible captions in Arena database] --> J[Arena: review and publish daily set]
    G -. Proposed integration; database compatibility unverified .-> I
```

Chucklesome is an administration and inspection interface that calls a
configured generation API. This local checkout alone does not prove which
deployed backend serves that API, its exact prompt-variable substitution rules,
provider requests, or final caption parsing. The new standalone Nonchalant
implementation is documented separately in the progress record above.

### Arena's existing generation client

1. Choose an existing image, upload a file, or register an image URL.
2. Obtain its `imageId`.
3. Submit `POST /pipeline/generate-captions` with `{ imageId }`, the signed-in
   user's JWT, and an `Idempotency-Key`.
4. Receive a `jobId` and poll `GET /pipeline/caption-job/<jobId>` approximately
   every three seconds.
5. Load only the returned caption IDs through the same user's Supabase access.
6. Display completed captions, including successful results from a partially
   completed job.

The current Arena client does not submit a custom prompt or explicit flavor
selection. Retry/resume behavior already exists. Extending generation inputs
would also require extending the pending-operation identity so that requests
for different prompts on the same image are not accidentally treated as the
same pending job.

See [caption jobs](caption-jobs.md) and
[the Arena job client](../src/utils/caption-job-client.ts).

### Arena's existing publication flow

The `/arena/manage` page currently curates existing eligible captions; it does
not generate them as part of publication.

- Each daily set contains four distinct images and two distinct public caption
  texts per image: eight entries.
- Images must satisfy Arena's public/common-use eligibility checks.
- Players make four same-image quarterfinal picks, two semifinal picks, and one
  final pick: seven decisions total.
- Publication captures the caption text, image URL, image description, and
  available request/chain/flavor references.
- Source snapshots are marked `chain_reference_only`. They do not contain an
  exact model response or immutable model/prompt version.
- Changed or withdrawn published content can make the round unavailable;
  published contenders must not be silently replaced.
- Arena choices are separate from ordinary caption upvotes/downvotes.

The documented Arena development target is `kqamlprouxiccpdlzhnv`. Chucklesome's
upstream environment is separate and has not been verified for this proposed
integration. Do not assume its API will save into Arena's teaching database.

See [the Arena contract](arena.md) and
[publication/source snapshots](../supabase/migrations/20261107221924_arena_daily_tournament.sql).

## What Chucklesome adds

The inspected checkout is
`The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef`,
a sibling of `funnybone-arena` in this workspace.

### 1. Editable generation recipes

The `humor_flavor_steps` configuration and editors support:

| Setting | Role |
| --- | --- |
| System prompt | Instructions governing the step's behavior. |
| User prompt | Task-specific prompt content for the step. |
| Model | Registered model selected for this step. |
| Input and output types | Backend input/output classifications. |
| Step type | Classification of the operation. |
| Temperature | Optional model setting, enabled when the model supports it. |
| Order (`order_by`) | Position in the recipe's sequence. |

Steps may select different models. Chucklesome can duplicate a flavor and copy
its steps, providing a useful starting point for a new prompt experiment.
Duplication is available functionality, not formal immutable versioning.

Sources:
[step editor](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/src/components/dialog/AddHumorFlavorStepDialog.tsx),
[step service](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/src/services/humor-flavor-steps.service.ts),
[flavor duplication](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/src/components/dialog/DuplicateHumorFlavorDialog.tsx).

### 2. Explicit flavor selection and batch generation

Chucklesome's study generation screen submits either a single image or a study
image set, plus a study ID. Selecting a particular flavor adds
`humorFlavorSlug`. Selecting the default mix omits that explicit flavor field.
The separate Humor Mix editor stores flavor entries with a `caption_count`.

Illustrative existing request shape; values are examples:

```json
{
  "studyId": 123,
  "studyImageSetId": 456,
  "humorFlavorSlug": "arena-finals-week-v1"
}
```

A single-image request supplies `imageId` instead of `studyImageSetId`.
This existing interface selects a saved recipe; it does not submit arbitrary
replacement prompt text in the request.

The generation screen polls the accepted job and loads saved captions as they
become available. The study wizard also loads the resulting study mappings.

Sources:
[generation screen](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/src/app/(admin)/(menu)/study/generate-captions/page.tsx),
[request/job client](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/src/utils/study-caption-job.ts),
[mix service](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/src/services/humor-flavor-mix.service.ts).

### 3. Job and task inspection

Jobs contain image/flavor tasks. Task records include their request and chain
IDs, saved steps and intermediate outputs, caption IDs, status, error, and
worker dispatch/lease information.

The admin observability RPCs expose restricted, read-only projections. They
show progress and step/model/provider metadata but do not expose the raw prompt
snapshots, intermediate outputs, or lease tokens. Recorded model responses are
inspected through the separate caption/request/chain interfaces.

Retries and recovery are represented, but the dashboard is not a complete
event history. Attempt counts apply to the current step, and elapsed time can
include waiting and retries. An expired lease is not proof of permanent failure.

Source:
[job observability documentation](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/docs/caption-job-observability.md).

### 4. Historical prompt and response inspection

The prompt-chain detail page queries `llm_model_responses` by chain ID and
loads its resulting captions. Recorded response fields include:

- `llm_system_prompt`, `llm_user_prompt`, and `llm_model_response`.
- `llm_model_id` and `llm_temperature`.
- `humor_flavor_id` and `humor_flavor_step_id`.
- Request/chain references, creation time, and processing duration.

| Chucklesome route | Use |
| --- | --- |
| `/caption/<captionId>` | Inspect a caption and its associated responses. |
| `/caption-request/<requestId>` | Inspect request-level generation responses. |
| `/llm-prompt-chain/<chainId>` | Inspect one execution and its resulting captions. |
| `/humor-flavor/<flavorId>/steps` | Inspect or edit the current recipe. |
| `/caption-jobs` | Search and monitor generation jobs. |
| `/caption-job/<jobId>` | Inspect task progress and links to related records. |

An Arena caption may be traceable upstream if its original IDs and the
corresponding records still exist. This has not been verified for individual
Arena captions during this discussion.

Historical attribution has several limits:

- The flavor editor and some step metadata use current editable step rows.
  Prefer recorded response prompt fields when investigating an old run.
- The caption detail service scopes responses by chain ID when present;
  otherwise, it falls back to all responses on the caption request.
- The caption detail display keeps the latest recorded response per step. It
  is not a full retry history.
- A recorded model ID does not by itself prove an immutable provider/model
  version or that every provider request detail was captured.

Sources:
[chain history](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/src/components/llm-prompt-chains/LlmPromptChainDetailsPage.tsx),
[caption history lookup](../../The-Humor-Project-chucklesome-068d6e0adf2b3dd61d1450f1acf20df91954a9ef/src/services/captions.service.ts).

## Original proposed Arena workflow

This records the original direction, not a finalized specification. The latest
proposal uses standalone chains rather than humor flavors; see the progress
record for the current output and persistence discussion.

1. Select four source images or upload new ones.
2. Choose a saved flavor, duplicate a recipe, or enter custom instructions in a
   new configuration interface.
3. Save the exact recipe/version to be used for the batch.
4. Generate candidates asynchronously and retain generation references.
5. Review candidates per image; select two distinct captions for each image.
6. Check existing public/common-use eligibility and preview the eight entries.
7. Publish through Arena's existing tournament publication rules.
8. Associate actual preference comparisons with the recorded prompt versions.

The generation and publication steps remain separate so a completed generation
job does not immediately publish a round.

Two candidate strategies were discussed:

- Generate several captions per image and let the administrator choose two.
- Use a final chain step to propose two captions, then retain administrator
  review before publication.

For prompt comparisons, generate contenders from different prompt versions on
the same images. First-round choices directly compare same-image captions;
later rounds also compare different images. Do not treat the champion as if it
had directly beaten every other entry or as an isolated measure of prompt quality.

## Mock four-step prompt chain

This is an illustrative recipe, not an extracted production flavor. Prompts,
outputs, and variable names are examples; no model was called to produce them.
The `{{variables}}` syntax must be adapted to the backend's supported input
and template mechanisms before implementation.

**Example flavor slug:** `arena-finals-week-v1`.

**Example image:** a tired-looking cat beside an open laptop and several coffee cups.

**Creator instructions:**

```text
Create short memes about Columbia finals week using dry humor.
```

```mermaid
flowchart LR
    A[Source image and creator instructions] --> B[1. Describe image]
    B --> C[2. Develop joke premises]
    C --> D[3. Write candidates]
    D --> E[4. Select two captions]
```

### Step 1 — Describe the image

Requires access to the source image through an appropriate image-capable input.
Output variable: `image_description`.

System prompt:

```text
Describe images literally and concisely.
Identify visible subjects, expressions, actions, and objects.
Do not invent locations, identities, or background stories.
```

User prompt:

```text
Describe the attached image.
Identify visual details that could support a relatable joke.
```

Mock output:

```text
A cat with partly closed eyes sits beside an open laptop.
Several coffee cups surround it. Its posture looks slumped.
```

### Step 2 — Develop joke premises

Inputs: `image_description` and `creator_instructions`.
Output variable: `premises`.

System prompt:

```text
Develop specific, relatable joke premises.
Connect each premise to a visible detail in the image.
Avoid repeating the same underlying joke.
```

User prompt:

```text
Image:
{{image_description}}

Creative instructions:
{{creator_instructions}}

Suggest three different premises.
For each, identify its connection to the image.
```

Mock output:

```text
1. Coffee replacing sleep during finals.
   Visual connection: several coffee cups and tired eyes.
2. Opening a laptop without making progress.
   Visual connection: slumped posture beside the laptop.
3. Taking a break immediately after starting work.
   Visual connection: the cat appears inactive.
```

### Step 3 — Write caption candidates

Inputs: `image_description`, `premises`, and `creator_instructions`.
Output variable: `candidates`.

System prompt:

```text
Write dry, conversational meme captions.
Keep each caption under 15 words.
Use the image to complete the joke.
Avoid explanations, hashtags, and duplicate punchlines.
```

User prompt:

```text
Image:
{{image_description}}

Premises:
{{premises}}

Creative instructions:
{{creator_instructions}}

Write four distinct caption candidates.
Return a JSON array of strings.
```

Mock output:

```json
[
  "My finals study plan is mostly beverage management.",
  "Opened CourseWorks. Taking a recovery break.",
  "The laptop is open, so technically I'm studying.",
  "At this point, coffee is my academic advisor."
]
```

### Step 4 — Check and select the final pair

Inputs: `image_description` and `candidates`.
Output: proposed final caption pair for this image.

System prompt:

```text
Select captions that are concise, understandable,
connected to the image, and different from each other.

Reject duplicates, unsupported visual claims,
and captions longer than 15 words.
Preserve selected captions exactly as written.
```

User prompt:

```text
Image:
{{image_description}}

Candidates:
{{candidates}}

Select the strongest two captions with different premises.
Return JSON containing a captions array.
```

Mock final output:

```json
{
  "captions": [
    "My finals study plan is mostly beverage management.",
    "Opened CourseWorks. Taking a recovery break."
  ]
}
```

This output shape is proposed; it is not a verified contract for nonchalant's
existing final step. Application/backend validation must check the structure,
caption count, nonempty text, length rule, and distinctness. A model instruction
alone does not enforce those requirements. Too few valid results should return
to generation/review, not silently fill or publish an incomplete set.

Models and temperatures have not been selected. The first step needs image
understanding; later steps may operate on text if the backend supports the
required input/output handoff. Four successful image runs would supply eight
proposed entries for administrator review.

## Generation history to preserve in the proposed feature

For new captions, preserve the source image reference, original generated text,
request/job/task/chain references, recipe identity and version, prompt templates,
submitted prompts, model identity/settings, and recorded step outputs/statuses.
If an administrator edits a caption, record that separately from the original
model output.

These are proposed recordkeeping requirements, not an approved database design.
Use `chain_reference_only` for existing imported captions unless actual upstream
generation records have been retrieved and their relationship verified. A new
label or fabricated chain ID must not imply recovered historical provenance.

## Open implementation decisions and next investigation

1. Verify which API/database environment can generate captions for the selected
   Arena development project. Confirm where returned caption IDs are saved.
2. Inspect nonchalant's supported flavor selection, step types, input/output
   types, template variables, final-output format, and caption-count behavior.
3. Decide whether the first version uses saved flavors only or also accepts
   custom instructions, and how those instructions become a saved recipe.
4. Choose how prompt versions and generation history will be stored or linked
   across the upstream service and Arena's reduced database.
5. Decide whether to generate one shared recipe or compare two recipes per
   image, and whether the model or administrator proposes the final pair.
6. Design the generation/review interface before connecting it to publication.

Continue within the existing app conventions: application requests use the
signed-in user's JWT, generation configuration/publication requires the
appropriate administrator access, and the existing tournament and content
eligibility rules remain authoritative.
