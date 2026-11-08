import 'dotenv/config'
import dotenv from 'dotenv'
import { spawnSync } from 'node:child_process'
import { readFileSync, renameSync, writeFileSync } from 'node:fs'

dotenv.config({ path: '.env.local', override: true })
const url = new URL(process.env.NEXT_PUBLIC_SUPABASE_URL || 'https://invalid.example')
const match = url.hostname.match(/^([a-z]{20})\.supabase\.co$/)
if (!match || url.protocol !== 'https:')
  throw new Error('Configure NEXT_PUBLIC_SUPABASE_URL for the intended hosted development project.')
const importIndex = process.argv.indexOf('--from-mcp')
let types
if (importIndex !== -1) {
  // Accept the output of the authenticated, project-scoped MCP generator when
  // the CLI has a separate login. The project marker prevents cross-project imports.
  const generated = JSON.parse(readFileSync(process.argv[importIndex + 1], 'utf8'))
  if (generated.projectRef !== match[1] || typeof generated.types !== 'string')
    throw new Error('MCP-generated types must match the configured development project.')
  types = generated.types
} else {
  const executable = process.env.SUPABASE_CLI || 'supabase'
  const help = spawnSync(executable, ['gen', 'types', 'typescript', '--help'], { encoding: 'utf8' })
  if (help.error || help.status !== 0 || !help.stdout.includes('--project-id')) {
    throw new Error(
      'Install a CLI supporting gen types typescript --project-id, or import MCP-generated types.'
    )
  }
  const generated = spawnSync(
    executable,
    ['gen', 'types', 'typescript', '--project-id', match[1], '--schema', 'public'],
    { encoding: 'utf8', maxBuffer: 20 * 1024 * 1024 }
  )
  if (generated.status !== 0) {
    throw new Error(
      'Type generation failed. Types were preserved. Check CLI authentication for this project.'
    )
  }
  types = generated.stdout
}
if (!types.includes('export type Database') || !types.includes('arena_get_state'))
  throw new Error('Expected generated public database types including the applied Arena schema.')
const target = 'src/types/supabase.ts'
writeFileSync(`${target}.tmp`, types)
renameSync(`${target}.tmp`, target)
console.log(`Regenerated database types for ${match[1]}.`)
