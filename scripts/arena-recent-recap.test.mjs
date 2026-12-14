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
const actionSource = transpile('../src/app/actions/arena/recent-recap.ts')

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
  return { run: exports.fetchRecentArenaRecap, requestedDays, historyCalls: () => historyCalls }
}

const historyFor = (today, completedDays = []) => ({ ok: true, data: { today, completedDays } })
const recapFor = (day, today, status = 'ready', ownCompleted = day === today) => ({
  ok: true,
  data: { day, today, status, ownCompleted },
})

test('today’s results replace yesterday’s after the current Arena is complete', async () => {
  const recap = recapFor('2026-11-24', '2026-11-24')
  const completedToday = historyFor('2026-11-24', ['2026-11-23', '2026-11-24'])
  const action = actionWith({ histories: [completedToday], recaps: [recap] })
  assert.equal(await action.run(), recap)
  assert.deepEqual(action.requestedDays, ['2026-11-24'])
  assert.equal(action.historyCalls(), 1)
})

test('an unfinished current Arena still shows yesterday’s results', async () => {
  const recap = recapFor('2026-11-23', '2026-11-24')
  const history = historyFor('2026-11-24', ['2026-11-23'])
  const action = actionWith({ histories: [history], recaps: [recap] })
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

test('a completed day can become yesterday between the history and recap reads', async () => {
  const beforeMidnight = historyFor('2026-11-24', ['2026-11-24'])
  const afterMidnight = historyFor('2026-11-25', ['2026-11-24'])
  const previousResponse = recapFor('2026-11-24', '2026-11-25')
  const freshResponse = recapFor('2026-11-24', '2026-11-25')
  const action = actionWith({
    histories: [beforeMidnight, afterMidnight],
    recaps: [previousResponse, freshResponse],
  })
  assert.equal(await action.run(), freshResponse)
  assert.deepEqual(action.requestedDays, ['2026-11-24', '2026-11-24'])
})

test('a conflicting completion read requires a new date selection', async () => {
  const today = '2026-11-24'
  const yesterday = '2026-11-23'
  const fallback = recapFor(yesterday, today)
  const action = actionWith({
    histories: [historyFor(today, [today]), historyFor(today)],
    recaps: [recapFor(today, today, 'locked', false), fallback],
  })
  assert.equal(await action.run(), fallback)
  assert.deepEqual(action.requestedDays, [today, yesterday])
})

test('today’s withdrawn result remains unavailable for a user who finished the bracket', async () => {
  const day = '2026-11-24'
  const withdrawn = recapFor(day, day, 'unavailable')
  const action = actionWith({ histories: [historyFor(day, [day])], recaps: [withdrawn] })
  assert.equal(await action.run(), withdrawn)
  assert.deepEqual(action.requestedDays, [day])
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
