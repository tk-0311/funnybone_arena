'use server'

import { fetchArenaDayRecap, fetchArenaHistory } from '@/app/actions/arena/history'
import { shiftArenaDay, type ArenaDayRecapResult } from '@/lib/arena/history'

/** A permanent yesterday view, independent of whether today's Arena is completed. */
export async function fetchYesterdayArenaRecap(): Promise<ArenaDayRecapResult> {
  try {
    // Both existing actions verify the current user's session and validate their RPC payloads.
    // The first read supplies the database's New York day, never a browser/host clock.
    for (let attempt = 0; attempt < 2; attempt += 1) {
      const history = await fetchArenaHistory()
      if (!history.ok)
        return { ok: false, reason: history.reason === 'auth' ? 'auth' : 'unavailable' }

      const day = shiftArenaDay(history.data.today, -1)
      const recap = await fetchArenaDayRecap(day)
      if (!recap.ok) return { ok: false, reason: recap.reason === 'auth' ? 'auth' : 'unavailable' }

      if (recap.data.day === day && recap.data.day === shiftArenaDay(recap.data.today, -1))
        return recap

      // New York midnight may pass between reads or during a round-lock wait. Refresh the
      // server day once; never return a now-two-days-old recap under a yesterday heading.
    }
    return { ok: false, reason: 'unavailable' }
  } catch {
    return { ok: false, reason: 'unavailable' }
  }
}
