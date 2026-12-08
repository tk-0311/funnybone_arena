import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import ts from 'typescript'
import { matchup, percentage, ARENA_TIMEZONE, UUID_PATTERN } from '../src/lib/arena/tournament.ts'

const transpile = (file) => ts.transpileModule(
  readFileSync(new URL(file, import.meta.url), 'utf8'),
  { compilerOptions: {
    module: ts.ModuleKind.CommonJS,
    target: ts.ScriptTarget.ES2022,
    jsx: ts.JsxEmit.ReactJSX,
  } }
).outputText
const roundId = '30000000-0000-4000-8000-000000000001'
const entryId = '20000000-0000-4000-8000-000000000001'

test('choice action submits feedback atomically and rejects absent or malformed feedback', async () => {
  const calls = []
  const exports = {}
  new Function('require', 'exports', transpile('../src/app/actions/arena/index.ts'))((name) => {
    if (name === '@/lib/arena/server') return {
      arenaRequest: async (...args) => { calls.push(args); return { ok: true } },
    }
    if (name === '@/lib/arena/tournament') return { UUID_PATTERN }
    if (name === '@/utils/supabase/server') return {}
    throw new Error(`Unexpected import ${name}`)
  }, exports)
  for (const feedback of [true, false]) {
    assert.equal((await exports.submitArenaChoice(roundId, 1, entryId, feedback)).ok, true)
    assert.deepEqual(calls.at(-1), ['arena_submit_choice', {
      p_round_id: roundId,
      p_position: 1,
      p_selected_entry_id: entryId,
      p_neither_funny: feedback,
    }])
  }
  for (const feedback of [undefined, null, 0, 1, 'false', {}, []]) {
    assert.equal((await exports.submitArenaChoice(roundId, 1, entryId, feedback)).ok, false)
  }
  assert.equal(calls.length, 2)
})

const initialState = () => ({
  serverNow: '2026-12-08T15:00:00Z',
  nextOpensAt: null,
  round: {
    id: roundId, day: '2026-12-08', status: 'open',
    opensAt: '2026-12-08T05:00:00Z', closesAt: '2026-12-09T05:00:00Z',
  },
  entries: Array.from({ length: 8 }, (_, i) => ({
    id: `20000000-0000-4000-8000-${String(i + 1).padStart(12, '0')}`,
    imageId: `10000000-0000-4000-8000-${String(Math.floor(i / 2) + 1).padStart(12, '0')}`,
    captionId: null, caption: `Caption ${i + 1}`, slot: i + 1,
    imageUrl: 'https://example.test/photo.jpg', imageDescription: 'Fixture photo',
  })),
  attempt: {
    id: '40000000-0000-4000-8000-000000000001',
    choices: [], flips: Array(7).fill(false), completedAt: null, championEntryId: null,
  },
  community: null,
})

function clientWith(submitArenaChoice) {
  const hooks = []
  let cursor = 0
  const useState = (initial) => {
    const slot = cursor++
    if (!(slot in hooks)) hooks[slot] = typeof initial === 'function' ? initial() : initial
    return [hooks[slot], (value) => {
      hooks[slot] = typeof value === 'function' ? value(hooks[slot]) : value
    }]
  }
  const exports = {}
  const element = (type, props) => ({ type, props })
  const dependencies = {
    'react/jsx-runtime': { jsx: element, jsxs: element },
    react: {
      useState, useEffect: () => {}, useMemo: (compute) => compute(),
      useRef: (initial) => useState(() => ({ current: initial }))[0],
    },
    'next/link': { default: 'Link' }, 'next/image': { default: 'Image' },
    'framer-motion': {
      AnimatePresence: 'AnimatePresence', MotionConfig: 'MotionConfig',
      motion: new Proxy({}, { get: (_, name) => `motion.${name}` }),
    },
    'lucide-react': { Bookmark: 'Bookmark', Crown: 'Crown', RefreshCw: 'RefreshCw' },
    'next/navigation': { useRouter: () => ({ replace() {} }) },
    '@/app/actions/arena': { submitArenaChoice, recordArenaEvent() {} },
    '@/lib/arena/tournament': { matchup, percentage, ARENA_TIMEZONE },
    '@/utils/toggle-caption-save': {}, '@/hooks/use-toast': { useToast: () => ({ toast() {} }) },
    '@/components/ui/button': { Button: 'Button' },
    './arena-community-results.module.css': { default: {} },
    './arena-picks-bracket': { ArenaPicksBracket: 'ArenaPicksBracket' },
  }
  new Function('require', 'exports', transpile('../src/components/arena/arena-client.tsx'))((name) => {
    assert.ok(name in dependencies, `Unexpected import ${name}`)
    return dependencies[name]
  }, exports)
  const props = { initial: { ok: true, state: initialState() }, savedCaptionIds: [] }
  return () => {
    cursor = 0
    return exports.ArenaClient(props)
  }
}

function nodes(tree) {
  if (tree === null || typeof tree !== 'object') return []
  if (Array.isArray(tree)) return tree.flatMap(nodes)
  return [tree, ...nodes(tree.props?.children)]
}

test('neither-funny feedback stays with an uncertain pick on retry and resets after advancement', async () => {
  const calls = []
  const render = clientWith(async (...args) => {
    calls.push(args)
    if (calls.length === 1) return { ok: false, code: 'ARENA_NETWORK', message: 'Retry your pick.' }
    const state = initialState()
    const match = matchup(state.entries, [], 1, [])
    state.attempt.choices.push({
      position: 1, entryA: match.first.id, entryB: match.second.id,
      selectedEntryId: args[2], neitherFunny: args[3],
      acceptedAt: state.serverNow, comparisonType: 'same_image',
    })
    return { ok: true, state }
  })
  let tree = render()
  nodes(tree).find((node) => typeof node.props?.onLoaded === 'function').props.onLoaded()
  tree = render()
  const checkbox = nodes(tree).find((node) => node.type === 'input')
  assert.equal(checkbox.props.disabled, false)
  checkbox.props.onChange({ target: { checked: true } })
  tree = render()
  await nodes(tree).find((node) => node.type === 'motion.button').props.onClick()
  tree = render()
  assert.deepEqual(calls, [[roundId, 1, entryId, true]])
  const pendingCheckbox = nodes(tree).find((node) => node.type === 'input')
  assert.equal(pendingCheckbox.props.checked, true)
  assert.equal(pendingCheckbox.props.disabled, true)
  assert.ok(nodes(tree).filter((node) => node.type === 'motion.button')
    .every((node) => node.props.disabled))
  await nodes(tree).find((node) => node.type === 'Button' &&
    node.props.children === 'Retry this pick').props.onClick()
  assert.deepEqual(calls[1], calls[0])
  tree = render()
  assert.equal(nodes(tree).find((node) => node.type === 'input').props.checked, false)
  assert.equal(nodes(tree).find((node) => node.type === 'input').props.disabled, false)
})

test('an unchecked matchup records explicit false while preserving the preferred entry', async () => {
  const calls = []
  const render = clientWith(async (...args) => {
    calls.push(args)
    return { ok: false, code: 'ARENA_NETWORK', message: 'Retry your pick.' }
  })
  let tree = render()
  nodes(tree).find((node) => typeof node.props?.onLoaded === 'function').props.onLoaded()
  tree = render()
  const second = nodes(tree).filter((node) => node.type === 'motion.button')[1]
  await second.props.onClick()
  assert.deepEqual(calls, [[roundId, 1, initialState().entries[1].id, false]])
})
