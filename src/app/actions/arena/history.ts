'use server'

import { createClient } from '@/utils/supabase/server'
import {
  arenaMonth,
  isArenaDate,
  parseArenaDayRecap,
  parseArenaHistory,
  type ArenaDayRecapResult,
  type ArenaHistoryResult,
} from '@/lib/arena/history'

export async function fetchArenaHistory(month?: string): Promise<ArenaHistoryResult> {
  if (month !== undefined && (!isArenaDate(month) || month !== arenaMonth(month)))
    return { ok: false, reason: 'invalid' }
  try {
    const client = await createClient()
    const {
      data: { user },
      error: authError,
    } = await client.auth.getUser()
    if (authError || !user || user.is_anonymous) return { ok: false, reason: 'auth' }
    // No shared cache or caller-supplied participant. The database authorizes auth.uid().
    const { data, error } = await client.rpc('arena_history', { p_month: month ?? null })
    if (error) {
      console.error('Arena history failed', { code: error.code })
      return { ok: false, reason: error.code === '22023' ? 'invalid' : 'unavailable' }
    }
    const parsed = parseArenaHistory(data)
    if (month && parsed.month !== month) return { ok: false, reason: 'unavailable' }
    return { ok: true, data: parsed }
  } catch {
    return { ok: false, reason: 'unavailable' }
  }
}

export async function fetchArenaDayRecap(day: string): Promise<ArenaDayRecapResult> {
  if (!isArenaDate(day)) return { ok: false, reason: 'invalid' }
  try {
    const client = await createClient()
    const {
      data: { user },
      error: authError,
    } = await client.auth.getUser()
    if (authError || !user || user.is_anonymous) return { ok: false, reason: 'auth' }
    const { data, error } = await client.rpc('arena_day_recap', { p_day: day })
    if (error) {
      console.error('Arena recap failed', { code: error.code })
      return { ok: false, reason: error.code === '22023' ? 'invalid' : 'unavailable' }
    }
    const parsed = parseArenaDayRecap(data)
    if (parsed.day !== day) return { ok: false, reason: 'unavailable' }
    return { ok: true, data: parsed }
  } catch {
    return { ok: false, reason: 'unavailable' }
  }
}
