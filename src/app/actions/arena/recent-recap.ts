'use server'

import { fetchArenaDayRecap, fetchArenaHistory } from '@/app/actions/arena/history'
import { shiftArenaDay, type ArenaDayRecapResult } from '@/lib/arena/history'

export async function fetchRecentArenaRecap(): Promise<ArenaDayRecapResult> {
  try {
    // Both existing actions verify the current user's session and validate their RPC payloads.
    // The first read supplies the database's New York day, never a browser/host clock.
    for (let attempt = 0; attempt < 2; attempt += 1) {
      const history = await fetchArenaHistory()
      if (!history.ok)
        return { ok: false, reason: history.reason === 'auth' ? 'auth' : 'unavailable' }

      const { today, completedDays } = history.data
      const showToday = completedDays.includes(today)
      const day = showToday ? today : shiftArenaDay(today, -1)
      const recap = await fetchArenaDayRecap(day)
      if (!recap.ok) return { ok: false, reason: recap.reason === 'auth' ? 'auth' : 'unavailable' }

      if (
        recap.data.day === day &&
        recap.data.today === today &&
        (!showToday || recap.data.ownCompleted)
      )
        return recap

      // A rollover or a completion change between the two reads calls for a fresh selection.
    }
    return { ok: false, reason: 'unavailable' }
  } catch {
    return { ok: false, reason: 'unavailable' }
  }
}
