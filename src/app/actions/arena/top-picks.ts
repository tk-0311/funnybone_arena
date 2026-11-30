'use server'

import { createClient } from '@/utils/supabase/server'
import { parseArenaTopPicks, type ArenaTopPicksResult } from '@/lib/arena/top-picks'
import { UUID_PATTERN } from '@/lib/arena/tournament'

export async function fetchArenaTopPicks(): Promise<ArenaTopPicksResult> {
  try {
    const client = await createClient()
    const {
      data: { user },
      error: authError,
    } = await client.auth.getUser()
    if (authError || !user || user.is_anonymous) return { ok: false, reason: 'auth' }
    // The RPC checks auth.uid() again and chooses the day itself. No shared cache.
    const { data, error } = await client.rpc('arena_top_picks')
    if (error) {
      console.error('Arena top picks failed', { code: error.code })
      return { ok: false, reason: 'unavailable' }
    }
    return { ok: true, data: parseArenaTopPicks(data) }
  } catch {
    return { ok: false, reason: 'unavailable' }
  }
}

export async function fetchArenaTopPickSavedState(
  captionIds: string[]
): Promise<{ ok: true; savedCaptionIds: string[] } | { ok: false }> {
  if (
    !Array.isArray(captionIds) ||
    // A daily bracket has eight entries; cutoff ties can expose every one of them.
    captionIds.length > 8 ||
    captionIds.some((id) => typeof id !== 'string' || !UUID_PATTERN.test(id))
  ) {
    return { ok: false }
  }
  try {
    const client = await createClient()
    const {
      data: { user },
      error: authError,
    } = await client.auth.getUser()
    if (authError || !user || user.is_anonymous) return { ok: false }
    if (!captionIds.length) return { ok: true, savedCaptionIds: [] }
    const { data, error } = await client
      .from('caption_saves')
      .select('caption_id')
      .eq('profile_id', user.id)
      .in('caption_id', captionIds)
    if (error) return { ok: false }
    return { ok: true, savedCaptionIds: (data ?? []).map((row) => row.caption_id) }
  } catch {
    return { ok: false }
  }
}
