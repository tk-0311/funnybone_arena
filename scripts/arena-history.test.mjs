import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import ts from 'typescript'
import { arenaDay, UUID_PATTERN } from '../src/lib/arena/tournament.ts'

const { outputText } = ts.transpileModule(
  readFileSync(new URL('../src/lib/arena/history.ts', import.meta.url), 'utf8'),
  { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }
)
const exports = {}
new Function('require', 'exports', outputText)(() => ({ arenaDay, UUID_PATTERN }), exports)
const {
  isArenaDate,
  arenaMonth,
  shiftArenaDay,
  shiftArenaMonth,
  arenaCalendarDays,
  formatArenaDate,
  arenaMonthLabel,
  arenaWeekStart,
  arenaBadges,
  parseArenaHistory,
  parseArenaDayRecap,
} = exports

const id = (n) => `10000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const pick = (n, count, rank, tied = false) => ({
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
const history = () => ({
  serverNow: '2026-11-24T17:00:00Z',
  today: '2026-11-24',
  expiresAt: '2026-11-25T05:00:00Z',
  month: '2026-11-01',
  firstDay: '2026-11-07',
  completedDays: [
    '2026-11-07',
    '2026-11-08',
    '2026-11-09',
    '2026-11-20',
    '2026-11-21',
    '2026-11-22',
    '2026-11-23',
  ],
  progress: { currentStreak: 4, bestStreak: 4, totalCompleted: 7, weeklyCompleted: 1 },
  yesterday: { day: '2026-11-23', status: 'ready', total: 96, ownRank: 2, ownCompleted: true },
})
const recap = () => ({
  serverNow: '2026-11-24T17:00:00Z',
  today: '2026-11-24',
  expiresAt: '2026-11-25T05:00:00Z',
  day: '2026-11-23',
  roundId: id(100),
  status: 'ready',
  finalized: true,
  total: 96,
  entries: [pick(1, 42, 1), pick(2, 27, 2), pick(3, 12, 3)],
  ownChampion: pick(2, 27, 2),
  ownCompleted: true,
})

test('recap N/A metadata defaults off and preserves the historical ranks and champion', () => {
  assert.equal(parseArenaDayRecap(recap()).contentIsNA, false)
  const closed = { ...recap(), contentIsNA: true }
  const parsed = parseArenaDayRecap(closed)
  assert.equal(parsed.contentIsNA, true)
  assert.deepEqual(parsed.entries, closed.entries)
  assert.deepEqual(parsed.ownChampion, closed.ownChampion)
  assert.equal(parsed.total, closed.total)
  assert.equal(
    parseArenaDayRecap({
      ...closed,
      status: 'unavailable',
      entries: [],
      ownChampion: null,
      total: 0,
    }).contentIsNA,
    true
  )
  for (const contentIsNA of [null, 0, 1, 'true', {}, []])
    assert.throws(() => parseArenaDayRecap({ ...closed, contentIsNA }))
  assert.throws(() => parseArenaDayRecap({ ...closed, day: closed.today, finalized: false }))
  assert.throws(() =>
    parseArenaDayRecap({
      ...closed,
      status: 'not_published',
      roundId: null,
      entries: [],
      ownChampion: null,
      total: 0,
      ownCompleted: false,
      finalized: false,
    })
  )
})

test('calendar helpers preserve civil dates, real months and leap years', () => {
  for (const date of ['2026-11-24', '2024-02-29', '2000-02-29'])
    assert.equal(isArenaDate(date), true)
  for (const date of [
    null,
    '',
    '2026-2-01',
    '2026-02-29',
    '2100-02-29',
    '2026-04-31',
    '2026-00-01',
    '2026-11-24T00:00:00Z',
  ])
    assert.equal(isArenaDate(date), false, String(date))
  assert.equal(arenaMonth('2026-11-24'), '2026-11-01')
  assert.equal(shiftArenaMonth('2026-12-01', 1), '2027-01-01')
  assert.equal(shiftArenaMonth('2026-01-01', -1), '2025-12-01')
  assert.equal(shiftArenaDay('2024-03-01', -1), '2024-02-29')
  assert.equal(shiftArenaDay('2026-11-01', 1), '2026-11-02')
  assert.throws(() => shiftArenaMonth('2026-11-24', 1))
  assert.throws(() => shiftArenaMonth('2026-11-01', Infinity))
  assert.throws(() => shiftArenaDay('2026-02-31', 1))
  const november = arenaCalendarDays('2026-11-01')
  assert.equal(november.length, 35)
  assert.equal(november[0], '2026-11-01')
  assert.equal(november[29], '2026-11-30')
  assert.deepEqual(november.slice(30), [null, null, null, null, null])
  const february = arenaCalendarDays('2024-02-01')
  assert.deepEqual(february.slice(0, 4), [null, null, null, null])
  assert.equal(february.filter(Boolean).length, 29)
  assert.equal(arenaMonthLabel('2026-11-01'), 'November 2026')
  assert.equal(formatArenaDate('2026-11-01'), 'November 1')
})

test('weekly goals and calendar math cross DST, Sunday and year boundaries', () => {
  assert.equal(arenaWeekStart('2026-11-24'), '2026-11-23')
  assert.equal(arenaWeekStart('2026-11-29'), '2026-11-23')
  assert.equal(arenaWeekStart('2027-01-01'), '2026-12-28')
  assert.equal(arenaWeekStart('2026-03-08'), '2026-03-02')
  assert.equal(arenaWeekStart('2026-11-01'), '2026-10-26')
  assert.equal(shiftArenaDay('2026-03-08', 1), '2026-03-09')
  assert.equal(shiftArenaDay('2026-11-01', 1), '2026-11-02')
})

test('badges derive from verified lifetime totals and best streak, including after a gap', () => {
  const fresh = arenaBadges({
    currentStreak: 0,
    bestStreak: 0,
    totalCompleted: 0,
    weeklyCompleted: 0,
  })
  assert.equal(fresh.length, 4)
  assert.ok(fresh.every((badge) => !badge.earned && badge.progress === 0))
  const returning = arenaBadges({
    currentStreak: 0,
    bestStreak: 7,
    totalCompleted: 12,
    weeklyCompleted: 0,
  })
  assert.deepEqual(
    returning.map((badge) => badge.id),
    ['first_round', 'three_day_streak', 'seven_day_streak', 'ten_rounds_completed']
  )
  assert.ok(returning.every((badge) => badge.earned && badge.progress === badge.target))
  const partway = arenaBadges({
    currentStreak: 2,
    bestStreak: 2,
    totalCompleted: 5,
    weeklyCompleted: 2,
  })
  assert.deepEqual(
    partway.map((badge) => badge.earned),
    [true, false, false, false]
  )
  assert.equal(partway[3].progress, 5)
})

test('history retains the selected month, actual completion dates and private progress', () => {
  const parsed = parseArenaHistory(history())
  assert.equal(parsed.progress.currentStreak, 4)
  assert.equal(parsed.progress.weeklyCompleted, 1)
  assert.equal(parsed.completedDays.length, 7)
  const earlier = history()
  earlier.month = '2026-10-01'
  earlier.completedDays = []
  assert.equal(parseArenaHistory(earlier).month, '2026-10-01')
  const withdrawn = history()
  withdrawn.yesterday = {
    day: '2026-11-23',
    status: 'unavailable',
    total: 0,
    ownRank: null,
    ownCompleted: true,
  }
  assert.equal(parseArenaHistory(withdrawn).yesterday.ownCompleted, true)
})

test('history rejects inconsistent dates, progress, duplicates and leaked future days', () => {
  const mutations = [
    (data) => {
      data.month = '2026-11-02'
    },
    (data) => {
      data.month = '2026-12-01'
    },
    (data) => {
      data.firstDay = '2026-11-25'
    },
    (data) => {
      data.completedDays.push('2026-11-25')
    },
    (data) => {
      data.completedDays.push('2026-10-01')
    },
    (data) => {
      data.completedDays.push('2026-11-23')
    },
    (data) => {
      data.completedDays.reverse()
    },
    (data) => {
      data.progress.currentStreak = 5
    },
    (data) => {
      data.progress.bestStreak = 8
    },
    (data) => {
      data.progress.weeklyCompleted = 8
    },
    (data) => {
      data.progress.totalCompleted = 6
    },
    (data) => {
      data.progress.totalCompleted = 7.5
    },
    (data) => {
      data.yesterday.day = '2026-11-22'
    },
    (data) => {
      data.yesterday.ownCompleted = false
    },
    (data) => {
      data.yesterday.ownRank = null
    },
    (data) => {
      data.yesterday.status = 'empty'
    },
    (data) => {
      data.today = '2026-11-25'
    },
    (data) => {
      data.expiresAt = '2026-11-25T04:00:00Z'
    },
    (data) => {
      data.serverNow = '2026-11-24T17:00:00'
    },
  ]
  for (const mutate of mutations) {
    const data = history()
    mutate(data)
    assert.throws(() => parseArenaHistory(data))
  }
})

test('recaps preserve all ties at the podium cutoff and a champion outside Top 3', () => {
  assert.equal(parseArenaDayRecap(recap()).ownChampion.rank, 2)
  const tied = recap()
  tied.total = 23
  tied.entries = [pick(1, 8, 1), pick(2, 5, 2), pick(3, 3, 3, true), pick(4, 3, 3, true)]
  tied.ownChampion = pick(5, 2, 5)
  const parsed = parseArenaDayRecap(tied)
  assert.deepEqual(
    parsed.entries.map((entry) => entry.rank),
    [1, 2, 3, 3]
  )
  assert.equal(parsed.ownChampion.rank, 5)
  const shared = recap()
  shared.total = 48
  shared.entries = [pick(1, 18, 1, true), pick(2, 18, 1, true), pick(3, 6, 3)]
  shared.ownChampion = pick(2, 18, 1, true)
  assert.deepEqual(
    parseArenaDayRecap(shared).entries.map((entry) => entry.rank),
    [1, 1, 3]
  )
})

test('recap empty, locked, missing and withdrawn states expose no fabricated results', () => {
  const empty = {
    ...recap(),
    status: 'empty',
    total: 0,
    entries: [],
    ownChampion: null,
    ownCompleted: false,
  }
  assert.equal(parseArenaDayRecap(empty).finalized, true)
  const missing = { ...empty, status: 'not_published', roundId: null, finalized: false }
  assert.equal(parseArenaDayRecap(missing).roundId, null)
  const locked = { ...empty, status: 'locked', day: '2026-11-24', finalized: false }
  assert.equal(parseArenaDayRecap(locked).status, 'locked')
  const withdrawn = { ...empty, status: 'unavailable', ownCompleted: true }
  assert.equal(parseArenaDayRecap(withdrawn).ownChampion, null)
  const missed = { ...recap(), ownCompleted: false, ownChampion: null }
  assert.equal(parseArenaDayRecap(missed).entries.length, 3)
  const today = { ...recap(), day: '2026-11-24', finalized: false }
  assert.equal(parseArenaDayRecap(today).finalized, false)
})

test('recaps reject unsafe content, fabricated ranks, mismatched picks and result leaks', () => {
  const mutations = [
    (data) => {
      data.entries[0].imageUrl = 'javascript:alert(1)'
    },
    (data) => {
      data.entries[0].imageUrl = 'https://name:secret@example.test/photo.jpg'
    },
    (data) => {
      data.entries[0].count = 97
    },
    (data) => {
      data.entries[0].count = 0
    },
    (data) => {
      data.entries[0].caption = ' '
    },
    (data) => {
      data.entries[0].entryId = 'not-a-uuid'
    },
    (data) => {
      data.entries[2].entryId = data.entries[1].entryId
    },
    (data) => {
      data.entries[2].captionId = data.entries[1].captionId
    },
    (data) => {
      data.entries.reverse()
    },
    (data) => {
      data.entries[2].rank = 2
    },
    (data) => {
      data.entries[2].tied = true
    },
    (data) => {
      data.total = 80
    },
    (data) => {
      data.entries = data.entries.slice(0, 2)
    },
    (data) => {
      data.ownChampion.count = 20
    },
    (data) => {
      data.ownChampion.rank = 3
    },
    (data) => {
      data.ownChampion = null
    },
    (data) => {
      data.ownCompleted = false
    },
    (data) => {
      data.status = 'locked'
    },
    (data) => {
      data.status = 'unavailable'
    },
    (data) => {
      data.finalized = false
    },
    (data) => {
      data.day = '2026-11-25'
    },
    (data) => {
      data.roundId = null
    },
  ]
  for (const mutate of mutations) {
    const data = recap()
    mutate(data)
    assert.throws(() => parseArenaDayRecap(data))
  }
  const leaked = {
    ...recap(),
    day: '2026-11-24',
    finalized: false,
    ownCompleted: false,
    ownChampion: null,
  }
  assert.throws(() => parseArenaDayRecap(leaked))
  const finalizedToday = { ...recap(), day: '2026-11-24' }
  assert.throws(() => parseArenaDayRecap(finalizedToday))
})

test('history and recap clocks respect both New York DST midnight boundaries', () => {
  const spring = {
    ...recap(),
    serverNow: '2026-03-08T06:00:00Z',
    today: '2026-03-08',
    day: '2026-03-07',
    expiresAt: '2026-03-09T04:00:00Z',
  }
  assert.equal(parseArenaDayRecap(spring).day, '2026-03-07')
  assert.throws(() => parseArenaDayRecap({ ...spring, expiresAt: '2026-03-09T05:00:00Z' }))
  const fall = {
    ...recap(),
    serverNow: '2026-11-01T05:30:00Z',
    today: '2026-11-01',
    day: '2026-10-31',
    expiresAt: '2026-11-02T05:00:00Z',
  }
  assert.equal(parseArenaDayRecap(fall).day, '2026-10-31')
  assert.throws(() => parseArenaDayRecap({ ...fall, expiresAt: '2026-11-02T04:00:00Z' }))
  const springHistory = {
    ...history(),
    serverNow: spring.serverNow,
    today: spring.today,
    expiresAt: spring.expiresAt,
    month: '2026-03-01',
    firstDay: '2026-03-01',
    completedDays: [],
    yesterday: {
      day: '2026-03-07',
      status: 'not_published',
      total: 0,
      ownRank: null,
      ownCompleted: false,
    },
  }
  assert.equal(parseArenaHistory(springHistory).today, '2026-03-08')
})

test('recap visibility is per entry, includes the own champion, and is closed-only', () => {
  const closed = recap()
  delete closed.entries[0].visible
  assert.equal(parseArenaDayRecap(closed).entries[0].visible, true)
  closed.entries[1].visible = false
  closed.ownChampion.visible = false
  closed.entries[0].imageId = closed.entries[1].imageId
  const parsed = parseArenaDayRecap(closed)
  assert.equal(parsed.entries[0].visible, true)
  assert.equal(parsed.entries[1].visible, false)
  assert.equal(parsed.ownChampion.visible, false)
  assert.equal(parsed.total, closed.total)
  for (const visible of [null, 0, 1, 'false', {}, []]) {
    const malformed = structuredClone(closed)
    malformed.entries[1].visible = visible
    assert.throws(() => parseArenaDayRecap(malformed))
  }
  assert.throws(() => parseArenaDayRecap({ ...closed, day: closed.today, finalized: false }))
  const inconsistent = structuredClone(closed)
  inconsistent.ownChampion.visible = true
  assert.throws(() => parseArenaDayRecap(inconsistent))
})
