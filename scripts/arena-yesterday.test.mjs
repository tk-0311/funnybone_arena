import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import ts from 'typescript'
import { arenaDay, UUID_PATTERN } from '../src/lib/arena/tournament.ts'

const transpile = (file) =>
  ts.transpileModule(readFileSync(new URL(file, import.meta.url), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
  }).outputText
const domain = {}
new Function('require', 'exports', transpile('../src/lib/arena/history.ts'))(
  () => ({ arenaDay, UUID_PATTERN }),
  domain
)
const actionSource = transpile('../src/app/actions/arena/yesterday.ts')

function actionWith({ histories, recaps }) {
  const requestedDays = []
  let historyCalls = 0
  const dependencies = {
    async fetchArenaHistory() {
      const value = histories[historyCalls++]
      if (value instanceof Error) throw value
      assert.ok(value, 'Unexpected extra history request')
      return value
    },
    async fetchArenaDayRecap(day) {
      const value = recaps[requestedDays.length]
      requestedDays.push(day)
      if (value instanceof Error) throw value
      assert.ok(value, 'Unexpected extra recap request')
      return value
    },
  }
  const exports = {}
  new Function('require', 'exports', actionSource)((name) => {
    if (name === '@/app/actions/arena/history') return dependencies
    if (name === '@/lib/arena/history') return domain
    throw new Error(`Unexpected import ${name}`)
  }, exports)
  return { run: exports.fetchYesterdayArenaRecap, requestedDays, historyCalls: () => historyCalls }
}

const historyFor = (today) => ({ ok: true, data: { today } })
const recapFor = (day, today, status = 'ready') => ({ ok: true, data: { day, today, status } })

test('yesterday selection uses the trusted server day even after completing today', async () => {
  const recap = recapFor('2026-11-23', '2026-11-24')
  const completedToday = historyFor('2026-11-24')
  completedToday.data.completedDays = ['2026-11-23', '2026-11-24']
  const action = actionWith({ histories: [completedToday], recaps: [recap] })
  assert.equal(await action.run(), recap)
  assert.deepEqual(action.requestedDays, ['2026-11-23'])
  assert.equal(action.historyCalls(), 1)
})

test('yesterday selection respects New York civil dates across DST and year changes', async () => {
  for (const [today, yesterday] of [
    ['2026-03-08', '2026-03-07'],
    ['2026-11-01', '2026-10-31'],
    ['2027-01-01', '2026-12-31'],
  ]) {
    const action = actionWith({
      histories: [historyFor(today)],
      recaps: [recapFor(yesterday, today)],
    })
    assert.equal((await action.run()).ok, true)
    assert.deepEqual(action.requestedDays, [yesterday])
  }
})

test('midnight rollover retries once and returns the new yesterday', async () => {
  const fresh = recapFor('2026-11-24', '2026-11-25')
  const action = actionWith({
    histories: [historyFor('2026-11-24'), historyFor('2026-11-25')],
    recaps: [recapFor('2026-11-23', '2026-11-25'), fresh],
  })
  assert.equal(await action.run(), fresh)
  assert.deepEqual(action.requestedDays, ['2026-11-23', '2026-11-24'])
  assert.equal(action.historyCalls(), 2)
})

test('repeated rollover or a mismatched result fails closed after two reads', async () => {
  const action = actionWith({
    histories: [historyFor('2026-11-24'), historyFor('2026-11-25')],
    recaps: [recapFor('2026-11-23', '2026-11-25'), recapFor('2026-11-24', '2026-11-26')],
  })
  assert.deepEqual(await action.run(), { ok: false, reason: 'unavailable' })
  assert.equal(action.historyCalls(), 2)
  assert.equal(action.requestedDays.length, 2)
})

test('auth and unavailable failures propagate without additional reads or stale data', async () => {
  for (const reason of ['auth', 'unavailable', 'invalid']) {
    const historyFailure = actionWith({ histories: [{ ok: false, reason }], recaps: [] })
    assert.deepEqual(await historyFailure.run(), {
      ok: false,
      reason: reason === 'auth' ? 'auth' : 'unavailable',
    })
    assert.deepEqual(historyFailure.requestedDays, [])
    const recapFailure = actionWith({
      histories: [historyFor('2026-11-24')],
      recaps: [{ ok: false, reason }],
    })
    assert.deepEqual(await recapFailure.run(), {
      ok: false,
      reason: reason === 'auth' ? 'auth' : 'unavailable',
    })
    assert.equal(recapFailure.historyCalls(), 1)
  }
  const thrown = actionWith({ histories: [new Error('Failed read')], recaps: [] })
  assert.deepEqual(await thrown.run(), { ok: false, reason: 'unavailable' })
})

test('honest empty or withdrawn yesterday states remain available to the home view', async () => {
  for (const status of ['empty', 'unavailable', 'not_published']) {
    const result = recapFor('2026-11-23', '2026-11-24', status)
    const action = actionWith({ histories: [historyFor('2026-11-24')], recaps: [result] })
    assert.equal(await action.run(), result)
  }
})
