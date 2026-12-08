import test from 'node:test'
import assert from 'node:assert/strict'
import { chucklesomeArenaUrl } from '../src/lib/arena/management-url.ts'

test('legacy management links follow the explicitly configured Chucklesome origin', () => {
  assert.equal(
    chucklesomeArenaUrl({ chucklesomeUrl: ' https://chucklesome-preview.vercel.app/ ' }),
    'https://chucklesome-preview.vercel.app/arena'
  )
  assert.equal(
    chucklesomeArenaUrl({ chucklesomeUrl: 'http://localhost:4000/', host: 'crackd.ai' }),
    'http://localhost:4000/arena'
  )
  assert.throws(() => chucklesomeArenaUrl({ chucklesomeUrl: 'javascript:alert(1)' }))
})

test('known request domains select the corresponding admin app', () => {
  for (const host of ['localhost:3000', '127.0.0.1:3000', '[::1]:3000', 'arena.localhost:3000'])
    assert.equal(chucklesomeArenaUrl({ host }), 'http://localhost:3002/arena')
  for (const host of ['crackd.ai', 'www.crackd.ai'])
    assert.equal(chucklesomeArenaUrl({ host }), 'https://admin.crackd.ai/arena')
  for (const host of ['almostcrackd.ai', 'www.almostcrackd.ai', 'stats.slightlyhumorous.org'])
    assert.equal(chucklesomeArenaUrl({ host }), 'https://admin.almostcrackd.ai/arena')
})

test('preview requests use deployment settings without treating lookalike domains as trusted', () => {
  assert.equal(
    chucklesomeArenaUrl({ host: 'arena-preview.vercel.app', environment: 'staging', nodeEnv: 'production' }),
    'https://admin.almostcrackd.ai/arena'
  )
  assert.equal(
    chucklesomeArenaUrl({ host: 'crackd.ai.example.com', environment: 'staging' }),
    'https://admin.almostcrackd.ai/arena'
  )
  assert.equal(chucklesomeArenaUrl({ nodeEnv: 'development' }), 'http://localhost:3002/arena')
  assert.equal(chucklesomeArenaUrl({}), 'https://admin.crackd.ai/arena')
})
