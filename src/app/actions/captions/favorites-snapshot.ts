'use server'

import { createClient } from '@/utils/supabase/server'
import { fetchSavedCaptionsAction } from './fetch-saved-captions-action'

type FavoritesSnapshot =
  | {
      ok: true
      userId: string
      captions: Awaited<ReturnType<typeof fetchSavedCaptionsAction>>
    }
  | { ok: false; reason: 'auth' | 'unavailable' }

/** Keep the verified viewer and saved captions in the same request cookie context. */
export async function fetchFavoritesSnapshotAction(): Promise<FavoritesSnapshot> {
  try {
    const client = await createClient()
    const {
      data: { user },
      error,
    } = await client.auth.getUser()
    if (error || !user || user.is_anonymous || user.app_metadata?.provider === 'anonymous')
      return { ok: false, reason: 'auth' }
    const captions = await fetchSavedCaptionsAction()
    return { ok: true, userId: user.id, captions }
  } catch {
    return { ok: false, reason: 'unavailable' }
  }
}
