'use server'

import { arenaRequest } from '@/lib/arena/server'
import { UUID_PATTERN } from '@/lib/arena/tournament'
import { createClient } from '@/utils/supabase/server'
import type { ArenaActionResult } from '@/lib/arena/types'

const invalid = (): ArenaActionResult => ({
  ok: false,
  code: 'ARENA_INVALID_REQUEST',
  message: 'That Arena request is invalid. Please refresh.',
})

export async function startArenaRound(roundId: string): Promise<ArenaActionResult> {
  if (!UUID_PATTERN.test(roundId)) return invalid()
  return arenaRequest('arena_start_round', { p_round_id: roundId })
}

export async function submitArenaChoice(
  roundId: string,
  position: number,
  entryId: string,
  neitherFunny: boolean
): Promise<ArenaActionResult> {
  if (
    !UUID_PATTERN.test(roundId) ||
    !UUID_PATTERN.test(entryId) ||
    typeof neitherFunny !== 'boolean' ||
    !Number.isInteger(position) ||
    position < 1 ||
    position > 7
  )
    return invalid()
  return arenaRequest('arena_submit_choice', {
    p_round_id: roundId,
    p_position: position,
    p_selected_entry_id: entryId,
    p_neither_funny: neitherFunny,
  })
}

export async function refreshArenaRound(roundId: string | null): Promise<ArenaActionResult> {
  if (roundId !== null && !UUID_PATTERN.test(roundId)) return invalid()
  return arenaRequest('arena_get_state', { p_round_id: roundId })
}

export async function recordArenaEvent(roundId: string, name: 'arena_opened' | 'results_viewed') {
  if (!UUID_PATTERN.test(roundId) || !['arena_opened', 'results_viewed'].includes(name)) return
  try {
    const supabase = await createClient()
    const {
      data: { user },
    } = await supabase.auth.getUser()
    if (!user || user.is_anonymous) return
    // Counts for starts, accepted choices and completion are recorded by the database.
    await supabase.rpc('arena_record_event', { p_round_id: roundId, p_name: name })
  } catch {
    /* Telemetry cannot prevent participation. */
  }
}
