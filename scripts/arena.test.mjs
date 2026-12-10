import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import ts from 'typescript'
import { matchup, percentage, arenaDay } from '../src/lib/arena/tournament.ts'
import { planArenaDays } from '../src/lib/arena/curation.ts'

const entries = Array.from({ length: 8 }, (_, i) => ({
  visible: true,
  id: `20000000-0000-4000-8000-${String(i + 1).padStart(12, '0')}`,
  imageId: `10000000-0000-4000-8000-${String(Math.floor(i / 2) + 1).padStart(12, '0')}`,
  slot: i + 1,
  caption: `Caption ${i + 1}`,
  imageUrl: 'https://example.test/image.jpg',
  imageDescription: 'Fixture',
  captionId: null,
}))

test('curation makes seven stable days of distinct captions and same-image pairs', () => {
  const candidates = Array.from({ length: 28 }, (_, i) => ({
    imageId: `image-${i}`,
    imageUrl: 'https://example.test/photo.jpg',
    captions: [
      { id: `${i}-a`, content: 'First' },
      { id: `${i}-duplicate`, content: ' First ' },
      { id: `${i}-b`, content: 'Second' },
    ],
  }))
  const plan = planArenaDays(candidates, '2026-10-30')
  assert.equal(plan.length, 7)
  assert.deepEqual(plan, planArenaDays([...candidates].reverse(), '2026-10-30'))
  assert.equal(plan[6].day, '2026-11-05')
  assert.equal(new Set(plan.flatMap((day) => day.pairs.map((image) => image.imageId))).size, 28)
  for (const day of plan) {
    assert.equal(new Set(day.captionIds).size, 8)
    assert.equal(new Set(day.pairs.map((image) => image.imageId)).size, 4)
    for (const image of day.pairs)
      assert.notEqual(image.captions[0].content.trim(), image.captions[1].content.trim())
  }
  assert.throws(() => planArenaDays(candidates, '2026-02-30'))
  assert.throws(() => planArenaDays(candidates.slice(0, 3), '2026-11-07'))
})

test('all 128 paths advance surviving entries across both comparison types', () => {
  for (let mask = 0; mask < 128; mask++) {
    const choices = []
    const flips = Array.from({ length: 7 }, (_, i) => i % 2 === 0)
    for (let position = 1; position <= 7; position++) {
      const round = matchup([...entries].reverse(), choices, position, flips)
      assert.equal(round.sameImage, position <= 4)
      if (position <= 4) assert.equal(round.first.imageId, round.second.imageId)
      else {
        assert.notEqual(round.first.imageId, round.second.imageId)
        const parents = position === 5 ? [0, 1] : position === 6 ? [2, 3] : [4, 5]
        assert.deepEqual(
          [round.first.id, round.second.id].sort(),
          parents.map((i) => choices[i].selectedEntryId).sort()
        )
      }
      const winner = (mask >> (position - 1)) & 1 ? round.first : round.second
      choices.push({
        position,
        entryA: round.first.id,
        entryB: round.second.id,
        selectedEntryId: winner.id,
        acceptedAt: '2026-11-07T20:00:00Z',
        comparisonType: round.sameImage ? 'same_image' : 'different_images',
      })
    }
    assert.equal(choices.length, 7)
  }
})

test('display flips preserve canonical identities and reject missing parents', () => {
  const a = matchup(entries, [], 1, Array(7).fill(false))
  const b = matchup(entries, [], 1, Array(7).fill(true))
  assert.equal(a.first.id, b.second.id)
  assert.equal(a.second.id, b.first.id)
  assert.throws(() => matchup(entries, [], 5, []))
  for (const position of [0, 8, 1.5, NaN]) assert.throws(() => matchup(entries, [], position, []))
})

test('daily labels use New York time through DST and result percentages handle zero counts', () => {
  assert.equal(arenaDay(new Date('2026-11-01T03:59:59Z')), '2026-10-31')
  assert.equal(arenaDay(new Date('2026-11-01T04:00:00Z')), '2026-11-01')
  assert.equal(arenaDay(new Date('2026-11-02T04:59:59Z')), '2026-11-01')
  assert.equal(arenaDay(new Date('2026-11-02T05:00:00Z')), '2026-11-02')
  assert.equal(percentage(0, 0), 0)
  assert.equal(percentage(1, 1), 100)
  assert.equal(percentage(1, 3), 33)
})

const { outputText } = ts.transpileModule(
  readFileSync(new URL('../src/lib/arena/contract.ts', import.meta.url), 'utf8'),
  {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
  }
)
const exports = {}
new Function('require', 'exports', outputText)(
  () => ({ UUID_PATTERN: /^[0-9a-f-]{36}$/i, matchup }),
  exports
)
const { parseArenaState } = exports
const fixture = () => ({
  serverNow: '2026-11-07T20:00:00Z',
  nextOpensAt: null,
  round: {
    id: '30000000-0000-4000-8000-000000000001',
    day: '2026-11-07',
    opensAt: '2026-11-07T05:00:00Z',
    closesAt: '2026-11-08T05:00:00Z',
    status: 'open',
  },
  entries: structuredClone(entries),
  attempt: null,
  community: null,
})

test('the database response boundary rejects early results and invalid entry data', () => {
  assert.equal(parseArenaState(fixture()).entries.length, 8)
  const early = fixture()
  early.community = {
    total: 1,
    updatedAt: early.serverNow,
    entries: entries.map((e, i) => ({ entryId: e.id, count: i === 0 ? 1 : 0 })),
  }
  assert.throws(() => parseArenaState(early))
  const invalid = fixture()
  invalid.entries[0].imageUrl = 'javascript:alert(1)'
  assert.throws(() => parseArenaState(invalid))
  const duplicate = fixture()
  duplicate.entries[1] = duplicate.entries[0]
  assert.throws(() => parseArenaState(duplicate))
})

test('N/A metadata defaults off and applies only after closing', () => {
  assert.equal(parseArenaState(fixture()).contentIsNA, false)
  const closed = { ...fixture(), serverNow: '2026-11-08T05:00:00Z', contentIsNA: true }
  closed.round.status = 'expired'
  const originalEntries = structuredClone(closed.entries)
  assert.equal(parseArenaState(closed).contentIsNA, true)
  assert.deepEqual(parseArenaState(closed).entries, originalEntries)
  const unavailable = { ...closed, round: { ...closed.round, status: 'unavailable' }, entries: [] }
  assert.equal(parseArenaState(unavailable).contentIsNA, true)
  for (const contentIsNA of [null, 0, 1, 'true', {}, []])
    assert.throws(() => parseArenaState({ ...closed, contentIsNA }))
  assert.throws(() => parseArenaState({ ...fixture(), contentIsNA: true }))
  assert.throws(() => parseArenaState({ ...closed, serverNow: '2026-11-07T20:00:00Z' }))
  assert.throws(() => parseArenaState({ ...unavailable, serverNow: '2026-11-07T20:00:00Z' }))
  assert.throws(() => parseArenaState({ ...closed, round: null, entries: [] }))
})

test('choice feedback preserves legacy unknowns and accepts only explicit booleans or null', () => {
  const state = fixture()
  const match = matchup(entries, [], 1, [])
  state.attempt = {
    id: '40000000-0000-4000-8000-000000000001',
    flips: Array(7).fill(false),
    choices: [
      {
        position: 1,
        entryA: match.first.id,
        entryB: match.second.id,
        selectedEntryId: match.first.id,
        comparisonType: 'same_image',
        acceptedAt: state.serverNow,
      },
    ],
    completedAt: null,
    championEntryId: null,
  }
  assert.equal(parseArenaState(state).attempt.choices[0].neitherFunny, undefined)
  for (const neitherFunny of [null, false, true]) {
    const current = structuredClone(state)
    current.attempt.choices[0].neitherFunny = neitherFunny
    assert.equal(parseArenaState(current).attempt.choices[0].neitherFunny, neitherFunny)
  }
  for (const neitherFunny of [0, 1, 'false', 'true', {}, []]) {
    const invalid = structuredClone(state)
    invalid.attempt.choices[0].neitherFunny = neitherFunny
    assert.throws(() => parseArenaState(invalid))
  }
})

test('results require seven picks, a matching champion and an honest denominator', () => {
  const state = fixture()
  const choices = []
  for (let position = 1; position <= 7; position++) {
    const m = matchup(entries, choices, position, [])
    choices.push({
      position,
      entryA: m.first.id,
      entryB: m.second.id,
      selectedEntryId: m.first.id,
      comparisonType: m.sameImage ? 'same_image' : 'different_images',
      acceptedAt: state.serverNow,
    })
  }
  state.attempt = {
    id: '40000000-0000-4000-8000-000000000001',
    flips: Array(7).fill(false),
    choices,
    completedAt: state.serverNow,
    championEntryId: choices[6].selectedEntryId,
  }
  state.community = {
    total: 1,
    updatedAt: state.serverNow,
    entries: entries.map((e) => ({
      entryId: e.id,
      count: e.id === choices[6].selectedEntryId ? 1 : 0,
    })),
  }
  assert.equal(parseArenaState(state).community.total, 1)
  const wrongTotal = structuredClone(state)
  wrongTotal.community.total = 2
  assert.throws(() => parseArenaState(wrongTotal))
  const wrongChampion = structuredClone(state)
  wrongChampion.attempt.championEntryId = entries[7].id
  assert.throws(() => parseArenaState(wrongChampion))
  const wrongParent = structuredClone(state)
  wrongParent.attempt.choices[4].entryA = entries[1].id
  wrongParent.attempt.choices[4].selectedEntryId = entries[1].id
  assert.throws(() => parseArenaState(wrongParent))
  const wrongDisplay = structuredClone(state)
  wrongDisplay.attempt.flips[0] = true
  assert.throws(() => parseArenaState(wrongDisplay))
})

test('entry visibility defaults to visible and only hides individual closed entries', () => {
  const closed = fixture()
  closed.serverNow = '2026-11-08T20:00:00Z'
  closed.round.status = 'expired'
  delete closed.entries[0].visible
  assert.equal(parseArenaState(closed).entries[0].visible, true)
  closed.entries[0].visible = false
  const parsed = parseArenaState(closed)
  assert.equal(parsed.entries[0].visible, false)
  assert.equal(parsed.entries[1].visible, true)
  assert.equal(parsed.entries[0].imageId, parsed.entries[1].imageId)
  assert.equal(parsed.entries[0].caption, closed.entries[0].caption)
  for (const visible of [null, 0, 1, 'false', {}, []]) {
    const malformed = structuredClone(closed)
    malformed.entries[0].visible = visible
    assert.throws(() => parseArenaState(malformed))
  }
  const open = fixture()
  open.entries[0].visible = false
  assert.throws(() => parseArenaState(open))
})
