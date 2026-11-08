import dotenv from 'dotenv'
import { readFileSync } from 'node:fs'
import { planArenaDays, parseArenaCandidates } from '../src/lib/arena/curation.ts'

dotenv.config({ path: '.env.local' })
const args = process.argv.slice(2)
const value = (name) => args[args.indexOf(name) + 1]
const start = args.includes('--start') ? value('--start') : null
const days = args.includes('--days') ? Number(value('--days')) : 7
if (
  !start ||
  !/^\d{4}-\d{2}-\d{2}$/.test(start) ||
  !Number.isInteger(days) ||
  days < 1 ||
  days > 31
) {
  throw new Error(
    'Usage: arena:curate --start YYYY-MM-DD [--days 7] [--publish]. Maintainer JWT on stdin.'
  )
}
const parsedStart = new Date(`${start}T12:00:00Z`)
if (!Number.isFinite(parsedStart.getTime()) || parsedStart.toISOString().slice(0, 10) !== start)
  throw new Error('The start day must be a valid calendar date.')
const jwt = readFileSync(0, 'utf8').trim()
if (!jwt || jwt.split('.').length !== 3)
  throw new Error('A logged-in maintainer user JWT is required on stdin.')
const base = process.env.NEXT_PUBLIC_SUPABASE_URL
const key = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY
if (!base || !key) throw new Error('Configure the project URL and public key in .env.local.')
async function rpc(name, body) {
  const response = await fetch(`${base.replace(/\/$/, '')}/rest/v1/rpc/${name}`, {
    method: 'POST',
    headers: { apikey: key, Authorization: `Bearer ${jwt}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(30000),
  })
  if (!response.ok)
    throw new Error(
      `Arena operation failed (${response.status}). Check maintainer access and existing days.`
    )
  return response.json()
}
const candidates = parseArenaCandidates(await rpc('arena_content_candidates', {}))
const plan = planArenaDays(candidates, start, days)
if (!args.includes('--publish')) {
  console.log(
    JSON.stringify({ project: new URL(base).hostname, mode: 'dry-run', rounds: plan }, null, 2)
  )
} else {
  for (const round of plan) {
    const id = await rpc('arena_publish_round', {
      p_day: round.day,
      p_caption_ids: round.captionIds,
    })
    console.log(`${round.day}: ${id}`)
  }
}
