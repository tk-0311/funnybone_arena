import 'server-only'
import { createClient } from '@/utils/supabase/server'
import { parseArenaState } from './contract'
import type { ArenaActionResult } from './types'

const messages: Record<string, string> = {
  ARENA_AUTH_REQUIRED: 'Please sign in again to continue your Arena.',
  ARENA_ROUND_EXPIRED: 'This tournament has closed. Your accepted picks are saved.',
  ARENA_CONTENT_UNAVAILABLE:
    'A photo or caption in this tournament is unavailable. Please try another daily Arena.',
  ARENA_CONFLICT: 'This matchup already has a saved choice. Refresh to continue from it.',
  ARENA_OUT_OF_ORDER: 'Your progress changed in another tab. Refresh to continue.',
  ARENA_INVALID_SELECTION: 'That entry is not in your current matchup. Refresh to continue.',
  ARENA_NOT_STARTED: 'Start your daily tournament before making a pick.',
  ARENA_ROUND_NOT_FOUND: 'This tournament could not be found.',
}

export async function arenaRequest(
  operation: 'arena_get_state' | 'arena_start_round' | 'arena_submit_choice',
  args: Record<string, unknown>
): Promise<ArenaActionResult> {
  try {
    const supabase = await createClient()
    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser()
    if (authError || !user || user.is_anonymous) {
      return { ok: false, code: 'ARENA_AUTH_REQUIRED', message: messages.ARENA_AUTH_REQUIRED }
    }
    const { data, error } = await supabase.rpc(operation, args)
    if (error) {
      const code = Object.keys(messages).find((code) => error.message.includes(code))
      if (code) return { ok: false, code, message: messages[code] }
      if (['PGRST202', '42883', '3F000'].includes(error.code)) {
        return {
          ok: false,
          code: 'ARENA_NOT_READY',
          message: 'Today’s Arena is getting ready. Please check back soon.',
        }
      }
      console.error('Arena request failed', { operation, code: error.code })
      return {
        ok: false,
        code: 'ARENA_REQUEST_FAILED',
        message: 'Your Arena could not be updated. Please try again.',
      }
    }
    return { ok: true, state: parseArenaState(data) }
  } catch {
    return {
      ok: false,
      code: 'ARENA_REQUEST_FAILED',
      message: 'We couldn’t reach your Arena. Please try again.',
    }
  }
}
