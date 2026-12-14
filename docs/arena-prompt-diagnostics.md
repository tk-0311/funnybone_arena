# Arena joke prompt diagnostics

These diagnostics show same-image caption preferences by image category and primary
joke technique, along with historical “Neither is funny” feedback.

## Player feedback

Players choose one entry to advance in each matchup. The participant screen uses the
three-argument choice endpoint, which records the preference with `NULL` feedback.
Earlier picks with the checkbox can carry `true` or `false` feedback. A failed
request can be retried with its original selection.

## Reports and labels

In Chucklesome’s **Arena → Results & metrics** tab, **Joke prompt diagnostics** uses the same
date range as the existing activity report. The category and technique tables use
only accepted same-image comparisons, including unfinished attempts. Later stages
remain excluded because they compare different images.

- **Wins / encounters** is the number of times captions in a label/prompt group won,
  divided by the number of actual encounters involving those captions. If both
  captions belong to the same group, that matchup contributes one win and two
  encounters. This is relative preference, even when both were marked unfunny.
- **Neither rate** is flagged comparisons divided by comparisons with recorded feedback.
  The summary includes all tournament stages. Each breakdown row includes only
  same-image comparisons involving that category/technique and prompt group, with
  each matchup counted once within a row even if both captions share its labels.
- **Feedback coverage** is comparisons with non-null feedback divided by all accepted
  comparisons. A zero denominator displays an em dash.

The selected round’s entries have editable image-category, primary-technique and
optional prompt-version labels. Suggested categories are `people`, `animals`,
`objects`, `scenes`, `text_heavy`, and `other`. Suggested techniques are `wordplay`,
`absurdity`, `misdirection`, `observational`, `sarcasm`, `callback`, and `other`.
Other labels are allowed, with an 80-character limit; blank fields clear a label.
An image-category edit updates both captions for that image in the selected round.
Technique and prompt labels apply to the individual caption entry.

Labeling is manual and may be done for past rounds. These labels are current
analytical annotations: editing them reclassifies historical comparisons. They are
not frozen generation provenance. No categories, techniques or prompt versions
are guessed, and unknown dimensions appear as **Unlabeled**.

Prompt grouping uses the manual prompt label, then the stored prompt-chain ID,
then **Unattributed**. Source chain IDs do not prove an immutable prompt/model
version. Labels should only identify prompt versions when their origin is known.

Both sides of a same-image matchup share an image category. Pooling both sides
therefore always yields 50%; the report keeps prompt groups separate. Same-group
comparisons cannot establish prompt improvement. Different opponents, image mixes
and repeated voters also limit cross-group comparisons. The tables show observed
counts and rates, not causal claims or significance estimates.

## Database and rollout

Migration: `supabase/migrations/20261209073114_arena_prompt_diagnostics.sql`.
Applied to the selected development project `kqamlprouxiccpdlzhnv` on December 9,
2026, before deployed Arena management. Existing choice rows retain unknown
feedback (`NULL`); the rollout did not change existing rounds or votes.

- `arena_submit_choice` gains a four-argument overload with `p_neither_funny`.
  The original three-argument endpoint remains compatible and records unknown
  feedback. `arena_get_state` includes nullable `neitherFunny` on accepted choices.
- `arena_prompt_metrics` returns aggregate breakdowns and, when requested, labels
  for the selected round. `arena_label_entry` edits labels. Both require a current
  signed-in superadmin, enforced in the database.
- Private tables remain private with existing RLS and no direct app grants.
  Application calls use the signed-in user’s JWT, never a service-role key.
- Unavailable/withdrawn content hides its labels and breakdown contribution. Overall
  feedback activity counts remain available, matching the existing admin report.
- Preference exports include nullable feedback and current entry labels alongside
  their existing source snapshots and actual chosen/rejected content.

The diagnostics migration supplies the reporting and labeling RPCs for Chucklesome.
Chucklesome uses scoped application RPC types for those endpoints until a full schema
regeneration. Do not use Chucklesome’s old hardcoded type-generation project to
target Arena.

`bash scripts/test-arena-db.sh` applies the full migration sequence to disposable
local PostgreSQL and exercises legacy compatibility, feedback transactions,
denominators, labels, authorization and content withdrawal. It never changes the
hosted database.
