'use server'

import { createClient } from '@/utils/supabase/server'
import { UUID_PATTERN } from '@/lib/arena/tournament'

export async function publishArenaDay(day: string, captionIds: string[]) {
  const date = new Date(`${day}T12:00:00Z`)
  if (
    !/^\d{4}-\d{2}-\d{2}$/.test(day) ||
    !Number.isFinite(date.getTime()) ||
    date.toISOString().slice(0, 10) !== day ||
    !Array.isArray(captionIds) ||
    captionIds.length !== 8 ||
    new Set(captionIds).size !== 8 ||
    captionIds.some((id) => !UUID_PATTERN.test(id))
  )
    return { ok: false as const, message: 'Choose a valid day and eight distinct captions.' }
  try {
    const client = await createClient()
    const {
      data: { user },
    } = await client.auth.getUser()
    if (!user || user.is_anonymous) return { ok: false as const, message: 'Sign in to publish.' }
    // Authorization is enforced again inside this RPC using the verified caller.
    const { data, error } = await client.rpc('arena_publish_round', {
      p_day: day,
      p_caption_ids: captionIds,
    })
    if (error)
      return {
        ok: false as const,
        message:
          error.code === '23505'
            ? 'This day already has a bracket. Published brackets cannot be replaced.'
            : error.message.includes('ARENA_SUPERADMIN_REQUIRED')
              ? 'Arena management requires a superadmin account.'
              : 'Publication failed. Check that the content is still eligible, then retry.',
      }
    return { ok: true as const, roundId: String(data) }
  } catch {
    return {
      ok: false as const,
      message:
        'Publication is unconfirmed. Refresh before retrying; existing days cannot be replaced.',
    }
  }
}

export async function exportArenaPreferences() {
  try {
    const client = await createClient()
    const {
      data: { user },
    } = await client.auth.getUser()
    if (!user || user.is_anonymous) return { ok: false as const, message: 'Sign in to export.' }
    const { data, error } = await client.rpc('arena_export_preferences', { p_round_id: null })
    if (error) return { ok: false as const, message: 'Export requires a superadmin account.' }
    return {
      ok: true as const,
      json: JSON.stringify(
        {
          format: 'arena-direct-preferences-v1',
          exportedAt: new Date().toISOString(),
          comparisons: data,
        },
        null,
        2
      ),
    }
  } catch {
    return { ok: false as const, message: 'The export could not be downloaded. Please retry.' }
  }
}
