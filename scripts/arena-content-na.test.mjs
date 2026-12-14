import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import React from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import ts from 'typescript'
import { matchup, percentage, ARENA_TIMEZONE } from '../src/lib/arena/tournament.ts'

const require = createRequire(import.meta.url)
const pass = ({ children }) => React.createElement(React.Fragment, null, children)
const omit = (props, keys) =>
  Object.fromEntries(Object.entries(props).filter(([key]) => !keys.includes(key)))
const image = (props) =>
  React.createElement('img', omit(props, ['unoptimized', 'onError', 'onLoad']))
const link = (props) => React.createElement('a', omit(props, ['prefetch']))
const button = (props) =>
  props.asChild
    ? props.children
    : React.createElement('button', omit(props, ['asChild', 'variant', 'size']))
const motion = new Proxy(
  {},
  {
    get: (_, tag) => (props) =>
      React.createElement(
        tag,
        omit(props, [
          'initial',
          'animate',
          'exit',
          'transition',
          'whileHover',
          'whileTap',
          'onAnimationComplete',
        ])
      ),
  }
)
const common = {
  'next/image': { default: image },
  'next/link': { default: link },
  'next/navigation': { useRouter: () => ({ replace() {} }), usePathname: () => '/favorites' },
  'framer-motion': { MotionConfig: pass, AnimatePresence: pass, motion },
  '@/components/ui/button': { Button: button },
  '@/hooks/use-toast': { useToast: () => ({ toast() {} }) },
  '@/lib/arena/tournament': { matchup, percentage, ARENA_TIMEZONE },
}

// Render actual JSX with local UI/network boundaries stubbed; no browser or database is used.
function component(file, dependencies = {}) {
  const source = ts.transpileModule(readFileSync(new URL(file, import.meta.url), 'utf8'), {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      jsx: ts.JsxEmit.ReactJSX,
    },
  }).outputText
  const exports = {}
  new Function('require', 'exports', source)((specifier) => {
    if (specifier in dependencies) return dependencies[specifier]
    if (specifier in common) return common[specifier]
    if (specifier.startsWith('react')) return require(specifier)
    if (specifier === 'lucide-react')
      return new Proxy({}, { get: () => () => React.createElement('svg', { 'aria-hidden': true }) })
    if (specifier.endsWith('.module.css'))
      return { default: new Proxy({}, { get: (_, key) => String(key) }) }
    throw new Error(`Unexpected component dependency: ${specifier}`)
  }, exports)
  return exports
}

const bracket = component('../src/components/arena/arena-picks-bracket.tsx')
const client = component('../src/components/arena/arena-client.tsx', {
  '@/app/actions/arena': {},
  '@/utils/toggle-caption-save': {},
  './arena-picks-bracket': bracket,
})
const preview = component('../src/components/arena/arena-top-pick-preview.tsx', {
  '@/components/ui/dialog': Object.fromEntries(
    ['Dialog', 'DialogContent', 'DialogDescription', 'DialogHeader', 'DialogTitle'].map((name) => [
      name,
      pass,
    ])
  ),
  '@/app/actions/arena/top-picks': {},
  '@/app/actions/captions': {},
  '@/lib/caption-save-events': {},
})
const dock = component('../src/components/arena/arena-top-picks-dock.tsx', {
  '@/app/actions/arena/top-picks': {},
  '@/lib/arena/top-picks': {},
  './arena-top-pick-preview': preview,
})
const recentResults = component('../src/components/arena/arena-recent-results.tsx', {
  '@/app/actions/arena/recent-recap': {},
  '@/lib/arena/history': {},
  './arena-top-pick-preview': preview,
})
const calendar = component('../src/components/favorites/favorites-arena-hub.tsx', {
  '@/app/actions/arena/history': {},
  '@/app/actions/captions': {},
  '@/lib/arena/history': {},
  '@/components/ui/dialog': Object.fromEntries(
    ['Dialog', 'DialogContent', 'DialogDescription', 'DialogHeader', 'DialogTitle'].map((name) => [
      name,
      pass,
    ])
  ),
})
const id = (n) => `10000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const entries = Array.from({ length: 8 }, (_, index) => ({
  id: id(index + 1),
  imageId: id(20 + Math.floor(index / 2)),
  slot: index + 1,
  captionId: id(index + 100),
  caption: `Original caption ${index}`,
  imageUrl: `https://example.test/original-${Math.floor(index / 2)}.jpg`,
  imageDescription: `Original image description ${index}`,
}))
function completedState(contentIsNA) {
  const choices = []
  for (let position = 1; position <= 7; position++) {
    const match = matchup(entries, choices, position, [])
    choices.push({
      position,
      entryA: match.first.id,
      entryB: match.second.id,
      selectedEntryId: match.first.id,
      acceptedAt: '2026-12-08T17:00:00Z',
      comparisonType: match.sameImage ? 'same_image' : 'different_images',
    })
  }
  return {
    contentIsNA,
    serverNow: '2026-12-09T17:00:00Z',
    nextOpensAt: null,
    round: {
      id: id(500),
      day: '2026-12-08',
      opensAt: '2026-12-08T05:00:00Z',
      closesAt: '2026-12-09T05:00:00Z',
      status: 'expired',
    },
    entries,
    attempt: {
      id: id(501),
      flips: Array(7).fill(false),
      choices,
      championEntryId: choices[6].selectedEntryId,
      completedAt: '2026-12-08T17:00:00Z',
    },
    community: {
      total: 2,
      updatedAt: '2026-12-09T17:00:00Z',
      entries: entries.map((entry) => ({
        entryId: entry.id,
        count: entry.id === choices[6].selectedEntryId ? 2 : 0,
      })),
    },
  }
}
const htmlFor = (Component, props) => renderToStaticMarkup(React.createElement(Component, props))

test('closed results mask all content while retaining counts and selections', () => {
  const state = completedState(true)
  const original = structuredClone(state)
  const html = htmlFor(client.ArenaClient, {
    initial: { ok: true, state },
    savedCaptionIds: [],
    resultsOnly: true,
  })
  for (const entry of entries) {
    assert.ok(!html.includes(entry.caption))
    assert.ok(!html.includes(entry.imageUrl))
    assert.ok(!html.includes(entry.imageDescription))
  }
  assert.ok(html.includes('Deleted'))
  assert.ok(html.includes('2 completed tournaments.'))
  assert.ok(html.includes('Your seven picks'))
  assert.ok(html.includes('Selected:'))
  assert.ok(!html.includes('Save favorite'))
  assert.deepEqual(state, original)
  const restored = htmlFor(client.ArenaClient, {
    initial: { ok: true, state: completedState(false) },
    savedCaptionIds: [],
    resultsOnly: true,
  })
  assert.ok(restored.includes(entries[0].caption))
  assert.ok(restored.includes(entries[0].imageUrl))
  assert.ok(restored.includes('Save favorite'))
})

test('closed unavailable Arena shows Deleted without invented results', () => {
  const state = completedState(true)
  state.round.status = 'unavailable'
  state.entries = []
  state.attempt = null
  state.community = null
  const html = htmlFor(client.ArenaClient, {
    initial: { ok: true, state },
    savedCaptionIds: [],
    resultsOnly: true,
  })
  assert.ok(html.includes('Arena content deleted'))
  assert.ok(!html.includes('Your champion'))
  assert.ok(!html.includes('completed tournaments.'))
})

const pick = {
  entryId: entries[0].id,
  captionId: entries[0].captionId,
  imageId: entries[0].imageId,
  imageUrl: entries[0].imageUrl,
  imageDescription: entries[0].imageDescription,
  caption: entries[0].caption,
  count: 2,
  rank: 1,
  tied: false,
}
test('Top Picks dock masks photo, text, tooltip and accessible caption', () => {
  const html = htmlFor(dock.ArenaTopPickDockItem, {
    entry: pick,
    total: 2,
    contentIsNA: true,
    onOpen() {},
  })
  assert.ok(!html.includes(pick.caption))
  assert.ok(!html.includes(pick.imageUrl))
  assert.ok(html.includes('Rank 1: Deleted.'))
  assert.ok(html.includes('2 champion picks'))
  assert.ok(html.includes('100%'))
})

test('Top Picks popup removes original content and source actions until restored', () => {
  const props = {
    entries: [pick],
    selectedId: pick.entryId,
    total: 2,
    period: 'Yesterday',
    date: 'Dec 8',
    onSelect() {},
    onClose() {},
    returnFocus() {},
  }
  const html = htmlFor(preview.ArenaTopPickPreview, { ...props, contentIsNA: true })
  assert.ok(!html.includes(pick.caption))
  assert.ok(!html.includes(pick.imageUrl))
  for (const action of [
    'Copy link',
    'Open meme',
    'Save to favorites',
    `/caption/${pick.captionId}`,
  ])
    assert.ok(!html.includes(action))
  assert.ok(html.includes('Deleted'))
  assert.ok(html.includes('champion'))
  const restored = htmlFor(preview.ArenaTopPickPreview, { ...props, contentIsNA: false })
  assert.ok(restored.includes(pick.caption))
  assert.ok(restored.includes(pick.imageUrl))
  assert.ok(restored.includes('Open meme'))
})

test('closed results hide one card while keeping its same-image neighbor and all picks', () => {
  const state = completedState(false)
  state.entries = state.entries.map((entry, index) => ({ ...entry, visible: index !== 0 }))
  const original = structuredClone(state)
  const html = htmlFor(client.ArenaClient, {
    initial: { ok: true, state },
    savedCaptionIds: [],
    resultsOnly: true,
  })
  assert.ok(!html.includes(state.entries[0].caption))
  assert.ok(!html.includes(state.entries[0].imageDescription))
  assert.ok(html.includes(state.entries[1].caption))
  assert.ok(html.includes(state.entries[1].imageUrl))
  assert.ok(html.includes('Deleted'))
  assert.ok(html.includes('2 completed tournaments.'))
  assert.ok(html.includes('Selected:'))
  assert.ok(!html.includes('Save favorite'))
  assert.deepEqual(state, original)
})

const hiddenPick = { ...pick, visible: false }
const visiblePick = {
  ...pick,
  entryId: id(2),
  captionId: id(101),
  caption: 'Visible neighbor caption',
  count: 1,
  rank: 2,
  visible: true,
}

test('dock and recent results hide one card while retaining its same-image neighbor', () => {
  for (const [Component, props] of [
    [dock.ArenaTopPickDockItem, { onOpen() {} }],
    [recentResults.ArenaRecapPick, { onOpen() {} }],
  ]) {
    const hidden = htmlFor(Component, { ...props, entry: hiddenPick, total: 3 })
    assert.ok(!hidden.includes(hiddenPick.caption))
    assert.ok(!hidden.includes(hiddenPick.imageUrl))
    assert.equal((hidden.match(/>Deleted</g) ?? []).length, 1)
    assert.ok(hidden.includes('2 champion picks'))
    const visible = htmlFor(Component, { ...props, entry: visiblePick, total: 3 })
    assert.ok(visible.includes(visiblePick.caption))
    assert.ok(visible.includes(visiblePick.imageUrl))
    assert.ok(!visible.includes('Deleted'))
  }
})

test('the featured recap labels today’s open results and yesterday’s final results correctly', () => {
  const roundId = id(50)
  function renderRecap(day, finalized) {
    const result = {
      ok: true,
      data: {
        day,
        today: '2026-12-09',
        roundId,
        status: 'ready',
        finalized,
        total: 2,
        entries: [pick],
        ownChampion: null,
      },
    }
    let firstState = true
    const view = component('../src/components/arena/arena-recent-results.tsx', {
      '@/app/actions/arena/recent-recap': {},
      '@/lib/arena/history': { formatArenaDate: (value) => value },
      './arena-top-pick-preview': preview,
      react: {
        ...React,
        useState(initial) {
          if (!firstState) return React.useState(initial)
          firstState = false
          return React.useState(result)
        },
      },
    })
    return htmlFor(view.ArenaRecentResults, {})
  }

  const today = renderRecap('2026-12-09', false)
  assert.match(today, /Today’s Arena/)
  assert.match(today, /Results so far/)
  assert.match(today, /Voting open/)
  assert.ok(today.includes(`href="/arena/${roundId}/results"`))
  assert.doesNotMatch(today, /Final results|Play today’s Arena/)

  const yesterday = renderRecap('2026-12-08', true)
  assert.match(yesterday, /Yesterday’s Arena/)
  assert.match(yesterday, /Final results/)
  assert.match(yesterday, /Voting closed/)
  assert.match(yesterday, /Play today’s Arena/)
})

test('preview suppresses only the deleted card’s content and source controls', () => {
  const props = {
    entries: [hiddenPick, visiblePick],
    total: 3,
    period: 'Yesterday',
    date: 'Dec 8',
    onSelect() {},
    onClose() {},
    returnFocus() {},
  }
  const hidden = htmlFor(preview.ArenaTopPickPreview, { ...props, selectedId: hiddenPick.entryId })
  assert.equal((hidden.match(/>Deleted</g) ?? []).length, 1)
  assert.ok(!hidden.includes(hiddenPick.caption))
  assert.ok(!hidden.includes(hiddenPick.imageUrl))
  for (const action of [
    'Copy link',
    'Open meme',
    'Save to favorites',
    `/caption/${hiddenPick.captionId}`,
  ])
    assert.ok(!hidden.includes(action))
  assert.ok(hidden.includes('2 champion'))
  const visible = htmlFor(preview.ArenaTopPickPreview, {
    ...props,
    selectedId: visiblePick.entryId,
  })
  assert.ok(visible.includes(visiblePick.caption))
  assert.ok(visible.includes(visiblePick.imageUrl))
  assert.ok(visible.includes(`/caption/${visiblePick.captionId}`))
  assert.ok(visible.includes('Save to favorites'))
  const legacy = htmlFor(preview.ArenaTopPickPreview, {
    ...props,
    selectedId: visiblePick.entryId,
    contentIsNA: true,
  })
  assert.ok(legacy.includes('Deleted'))
  assert.ok(!legacy.includes(visiblePick.caption))
})

test('calendar recap keeps ranks and counts when individual champions are deleted', () => {
  const props = {
    isSaved: () => false,
    savingIds: new Set(),
    savedReady: true,
    savedLoading: false,
    onLoadSaved() {},
    onSave() {},
    onPreview() {},
  }
  const recap = {
    contentIsNA: false,
    status: 'ready',
    finalized: true,
    total: 3,
    entries: [hiddenPick, visiblePick],
    ownChampion: hiddenPick,
    ownCompleted: true,
  }
  const html = htmlFor(calendar.ArenaDayRecapView, { ...props, recap })
  assert.ok(!html.includes(hiddenPick.caption))
  assert.ok(html.includes(visiblePick.caption))
  assert.ok(html.includes(visiblePick.imageUrl))
  assert.equal((html.match(/>Deleted</g) ?? []).length, 1)
  assert.ok(html.includes('2 of 3'))
  assert.ok(html.includes('Your Champion'))
  assert.equal((html.match(/Save meme/g) ?? []).length, 1)
  const ownOutside = htmlFor(calendar.ArenaDayRecapView, {
    ...props,
    recap: { ...recap, entries: [visiblePick], ownChampion: { ...hiddenPick, rank: 4 } },
  })
  assert.ok(ownOutside.includes('#4'))
  assert.ok(ownOutside.includes('Deleted'))
  assert.ok(!ownOutside.includes(hiddenPick.caption))
  const absent = htmlFor(calendar.ArenaDayRecapView, {
    ...props,
    recap: {
      ...recap,
      contentIsNA: true,
      status: 'unavailable',
      entries: [],
      ownChampion: null,
      total: 0,
    },
  })
  assert.ok(absent.includes('Deleted'))
  assert.ok(!absent.includes('champion rankings'))
})
