import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import ts from 'typescript'

import { parseArenaCandidates } from '../src/lib/arena/curation.ts'
import { createArenaSavedLibrary } from '../src/lib/arena/saved-library.ts'

const capturedAt = '2026-12-08T17:00:00.000Z'
const imageId = '10000000-0000-4000-8000-000000000001'
const id = (n) => `20000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const candidate = (count = 3) => ({
  imageId,
  imageUrl: 'https://example.test/saved-photo.jpg',
  captions: Array.from({ length: count }, (_, i) => ({ id: id(i), content: `Saved caption ${i}` })),
})
const records = (image) =>
  image.captions.map((caption, i) => ({
    ...caption,
    image_id: image.imageId,
    is_public: true,
    llm_prompt_chain_id: i ? 204 : null,
    humor_flavor_id: 17,
  }))

test('database snapshots retain actual caption/image references without inventing provenance', () => {
  const image = candidate()
  const library = createArenaSavedLibrary([image], records(image), capturedAt)
  assert.equal(library.source, 'supabase')
  assert.equal(library.capturedAt, capturedAt)
  assert.equal(library.coverage.imageLimit, 100)
  assert.equal(library.images[0].url, image.imageUrl)
  assert.deepEqual(
    library.memes.map((m) => m.content),
    image.captions.map((c) => c.content)
  )
  assert.equal(library.memes[0].chainRunId, null)
  assert.equal(library.memes[1].chainRunId, '204')
  assert.equal(library.memes[0].flavorId, '17')
  assert.equal(library.memes[0].provenanceStatus, 'chain_reference_only')
  assert.deepEqual(library.prompts, [
    { id: 'all', name: 'All saved captions', kind: 'all', reference: null },
    { id: 'chain:204', name: 'Chain run 204', kind: 'chain', reference: '204' },
    { id: 'flavor:17', name: 'Flavor 17', kind: 'flavor', reference: '17' },
  ])
  for (const meme of library.memes)
    for (const absent of ['model', 'promptText', 'promptRevision'])
      assert.equal(absent in meme, false)
})

test('changed, withdrawn, missing and reassigned captions cannot enter the saved library', () => {
  const image = candidate(6)
  const metadata = records(image)
  metadata[0].is_public = false
  metadata[1].content = 'Changed since queue read'
  metadata[2].image_id = 'another-image'
  metadata.splice(3, 1)
  metadata.push({ ...metadata[0], id: id(999), is_public: true })
  const library = createArenaSavedLibrary([image], metadata, capturedAt)
  assert.deepEqual(
    library.memes.map((caption) => caption.id),
    [id(4), id(5)]
  )
  assert.equal(createArenaSavedLibrary([candidate(2)], metadata, capturedAt).images.length, 0)
})

test('snapshot conversion rejects unsafe image URLs and imprecise chain references', () => {
  const image = candidate()
  for (const imageUrl of [
    'http://example.test/photo.jpg',
    'https://user:secret@example.test/photo',
  ])
    assert.throws(() =>
      createArenaSavedLibrary([{ ...image, imageUrl }], records(image), capturedAt)
    )
  const metadata = records(image)
  metadata[0].llm_prompt_chain_id = Number.MAX_SAFE_INTEGER + 1
  assert.throws(() => createArenaSavedLibrary([image], metadata, capturedAt))
})

function route(supabase) {
  const { outputText } = ts.transpileModule(
    readFileSync(new URL('../src/app/api/arena/library/route.ts', import.meta.url), 'utf8'),
    { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }
  )
  const exports = {}
  const dependencies = {
    'next/server': {
      NextResponse: { json: (body, options = {}) => ({ body, status: 200, ...options }) },
    },
    '@/utils/supabase/server': { createClient: async () => supabase },
    '@/lib/arena/curation': { parseArenaCandidates },
    '@/lib/arena/saved-library': { createArenaSavedLibrary },
  }
  new Function('require', 'exports', outputText)((name) => {
    assert.ok(name in dependencies, name)
    return dependencies[name]
  }, exports)
  return exports.GET
}

test('library endpoint denies unsigned users and nonsuperadmins before reading content', async () => {
  const unsigned = route({ auth: { getUser: async () => ({ data: { user: null }, error: null }) } })
  assert.equal((await unsigned()).status, 401)
  const signed = route({
    auth: { getUser: async () => ({ data: { user: { id: 'viewer' } }, error: null }) },
    from: (name) => {
      assert.equal(name, 'profiles')
      return {
        select: () => ({
          eq: () => ({ maybeSingle: async () => ({ data: { is_superadmin: false } }) }),
        }),
      }
    },
  })
  const response = await signed()
  assert.equal(response.status, 403)
  assert.equal(response.headers['Cache-Control'], 'private, no-store')
})

test('library endpoint reads over 1,000 candidate captions without truncating enrichment', async () => {
  const image = candidate(1103)
  const metadata = records(image)
  const batches = []
  const get = route({
    auth: { getUser: async () => ({ data: { user: { id: 'admin' } }, error: null }) },
    rpc: async (name) => {
      assert.equal(name, 'arena_content_candidates')
      return { data: [image], error: null }
    },
    from: (name) => {
      if (name === 'profiles')
        return {
          select: () => ({
            eq: () => ({ maybeSingle: async () => ({ data: { is_superadmin: true } }) }),
          }),
        }
      assert.equal(name, 'captions')
      return {
        select: () => ({
          in: (column, ids) => {
            assert.equal(column, 'id')
            batches.push(ids)
            return {
              eq: () => ({
                order: () => ({
                  range: async (from, to) => ({
                    data: metadata
                      .filter((row) => ids.includes(row.id))
                      .slice(from, to + 1)
                      .slice(0, 1000),
                    error: null,
                  }),
                }),
              }),
            }
          },
        }),
      }
    },
  })
  const response = await get()
  assert.equal(response.status, 200)
  assert.equal(response.body.memes.length, 1103)
  assert.equal(new Set(batches.flat()).size, 1103)
  assert.ok(batches.every((batch) => batch.length <= 100))
  assert.equal(response.headers['Cache-Control'], 'private, no-store')
})
