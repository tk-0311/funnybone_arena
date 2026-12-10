import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import ts from 'typescript'
import { arenaDay, UUID_PATTERN } from '../src/lib/arena/tournament.ts'

const { outputText } = ts.transpileModule(
  readFileSync(new URL('../src/lib/arena/top-picks.ts', import.meta.url), 'utf8'),
  { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }
)
const exports = {}
new Function('require', 'exports', outputText)(() => ({ arenaDay, UUID_PATTERN }), exports)
const { parseArenaTopPicks, isArenaDockPath, arenaDockGeometry } = exports
const id = (n) => `10000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const row = (n, count, rank, tied = false) => ({
  visible: true,
  entryId: id(n),
  captionId: id(n + 10),
  imageId: id(n + 20),
  imageUrl: 'https://example.test/photo.jpg',
  imageDescription: 'Arena photo',
  caption: `Caption ${n}`,
  count,
  rank,
  tied,
})
const fixture = () => ({
  serverNow: '2026-11-17T17:00:00Z',
  expiresAt: '2026-11-18T05:00:00Z',
  day: '2026-11-16',
  period: 'yesterday',
  roundId: id(100),
  status: 'ready',
  total: 20,
  entries: [row(1, 8, 1), row(2, 4, 2, true), row(3, 4, 2, true)],
})

test('top picks preserve real counts, tied ranks and the complete denominator', () => {
  const result = parseArenaTopPicks(fixture())
  assert.equal(result.total, 20)
  assert.deepEqual(
    result.entries.map((entry) => entry.rank),
    [1, 2, 2]
  )
  assert.equal(
    result.entries.reduce((total, entry) => total + entry.count, 0),
    16
  )
  const early = fixture()
  early.total = 1
  early.entries = [row(1, 1, 1)]
  assert.equal(parseArenaTopPicks(early).entries.length, 1)
})

test('top-pick N/A metadata is backward compatible and restricted to closed periods', () => {
  assert.equal(parseArenaTopPicks(fixture()).contentIsNA, false)
  const closed = { ...fixture(), contentIsNA: true }
  const parsed = parseArenaTopPicks(closed)
  assert.equal(parsed.contentIsNA, true)
  assert.deepEqual(parsed.entries, closed.entries)
  assert.equal(parsed.total, closed.total)
  const unavailable = { ...closed, status: 'unavailable', entries: [], total: 0 }
  assert.equal(parseArenaTopPicks(unavailable).contentIsNA, true)
  for (const contentIsNA of [null, 0, 1, 'true', {}, []])
    assert.throws(() => parseArenaTopPicks({ ...closed, contentIsNA }))
  assert.throws(() => parseArenaTopPicks({ ...closed, period: 'today', day: '2026-11-17' }))
  assert.throws(() => parseArenaTopPicks({ ...unavailable, status: 'empty', roundId: null }))
})

test('top picks reject malformed, inconsistent or unsafe payloads', () => {
  for (const mutate of [
    (data) => {
      data.entries.push(row(4, 1, 4))
    },
    (data) => {
      data.entries[0].count = 0
    },
    (data) => {
      data.entries[0].count = 21
    },
    (data) => {
      data.total = 1.5
    },
    (data) => {
      data.entries[0].imageUrl = 'javascript:alert(1)'
    },
    (data) => {
      data.entries[0].imageUrl = 'https://name:secret@example.test/photo.jpg'
    },
    (data) => {
      data.entries[0].captionId = 'invalid'
    },
    (data) => {
      data.entries[1].entryId = data.entries[0].entryId
    },
    (data) => {
      data.entries[2].rank = 3
    },
    (data) => {
      data.entries[2].tied = false
    },
    (data) => {
      data.entries.reverse()
    },
    (data) => {
      data.total = 15
    },
    (data) => {
      data.day = '2026-11-17'
    },
    (data) => {
      data.expiresAt = '2026-11-17T18:00:00Z'
    },
  ]) {
    const data = fixture()
    mutate(data)
    assert.throws(() => parseArenaTopPicks(data))
  }
})

test('empty and unavailable states never invent ranked picks', () => {
  const empty = { ...fixture(), total: 0, entries: [], status: 'empty', roundId: null }
  assert.equal(parseArenaTopPicks(empty).status, 'empty')
  assert.equal(
    parseArenaTopPicks({ ...empty, status: 'unavailable', roundId: id(100) }).entries.length,
    0
  )
  assert.throws(() => parseArenaTopPicks({ ...empty, status: 'ready' }))
  assert.throws(() => parseArenaTopPicks({ ...fixture(), status: 'unavailable' }))
})

test('New York midnight and DST boundaries determine the selected day', () => {
  const spring = {
    ...fixture(),
    serverNow: '2026-03-08T06:00:00Z',
    expiresAt: '2026-03-09T04:00:00Z',
    day: '2026-03-07',
  }
  assert.equal(parseArenaTopPicks(spring).day, '2026-03-07')
  const fall = {
    ...fixture(),
    serverNow: '2026-11-01T05:30:00Z',
    expiresAt: '2026-11-02T05:00:00Z',
    day: '2026-11-01',
    period: 'today',
  }
  assert.equal(parseArenaTopPicks(fall).period, 'today')
  assert.throws(() => parseArenaTopPicks({ ...fall, expiresAt: '2026-11-02T04:00:00Z' }))
})

test('the dock stays off permanent recap pages, Arena, auth and creation flows', () => {
  for (const route of [
    '/favorites',
    '/my-images',
    `/caption/${id(1)}`,
    `/caption-job/${id(1)}`,
    `/image/${id(1)}/captions`,
  ])
    assert.equal(isArenaDockPath(route), true, route)
  for (const route of [
    '/',
    '/top-100',
    '/top-100/past-week',
    '/top-100/past-month',
    '/top-100/past-year',
    '/top-100/all-time',
    '/arena',
    '/arena/manage',
    `/arena/${id(1)}/results`,
    '/login',
    '/profile',
    '/new',
    '/privacy-policy',
  ])
    assert.equal(isArenaDockPath(route), false, route)
})

test('dock geometry fits the existing gutter without covering the feed', () => {
  const input = {
    viewportWidth: 1500,
    viewportHeight: 900,
    contentLeft: 174,
    contentTop: 220,
    headerBottom: 96,
  }
  for (const gutter of [96, 104, 174, 224, 300]) {
    const dock = arenaDockGeometry({ ...input, contentLeft: gutter })
    assert.equal(dock.mode, 'docked')
    assert.ok(dock.width >= 80 && dock.width <= 208)
    if (gutter >= 224) assert.equal(dock.width, 208)
    assert.ok(dock.left >= 8 && dock.left + dock.width <= gutter - 8)
    assert.ok(dock.top + dock.maxHeight <= input.viewportHeight - 20)
  }
  const edge = arenaDockGeometry({ ...input, contentLeft: 24 })
  assert.equal(edge.mode, 'edge')
  const mobile = arenaDockGeometry({ ...input, viewportWidth: 360, viewportHeight: 640 })
  assert.equal(mobile.mode, 'mobile')
  assert.ok(mobile.left + mobile.width <= 344)
  const scrolled = arenaDockGeometry({ ...input, contentTop: -200, headerBottom: -400 })
  assert.equal(scrolled.top, 16)
})

test('Top Picks keep per-card visibility and reject hidden current entries', () => {
  const closed = fixture()
  delete closed.entries[0].visible
  assert.equal(parseArenaTopPicks(closed).entries[0].visible, true)
  closed.entries[0].visible = false
  closed.entries[1].imageId = closed.entries[0].imageId
  const parsed = parseArenaTopPicks(closed)
  assert.equal(parsed.entries[0].visible, false)
  assert.equal(parsed.entries[1].visible, true)
  assert.equal(parsed.total, closed.total)
  for (const visible of [null, 0, 1, 'false', {}, []]) {
    const malformed = structuredClone(closed)
    malformed.entries[0].visible = visible
    assert.throws(() => parseArenaTopPicks(malformed))
  }
  assert.throws(() => parseArenaTopPicks({ ...closed, period: 'today', day: '2026-11-17' }))
})
