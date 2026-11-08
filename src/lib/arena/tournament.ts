import type { ArenaChoice, ArenaEntry } from './types.ts'

export const ARENA_PICK_COUNT = 7
export const ARENA_TIMEZONE = 'America/New_York'
export const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

export function matchup(
  entries: ArenaEntry[],
  choices: ArenaChoice[],
  position: number,
  flips: boolean[]
) {
  if (!Number.isInteger(position) || position < 1 || position > ARENA_PICK_COUNT) {
    throw new Error('Invalid tournament position.')
  }
  const ordered = [...entries].sort((a, b) => a.slot - b.slot)
  const selected = (pick: number) => choices.find((c) => c.position === pick)?.selectedEntryId
  const ids =
    position <= 4
      ? [ordered[(position - 1) * 2]?.id, ordered[(position - 1) * 2 + 1]?.id]
      : position <= 6
        ? [selected((position - 5) * 2 + 1), selected((position - 5) * 2 + 2)]
        : [selected(5), selected(6)]
  const pair = ids.map((id) => entries.find((entry) => entry.id === id))
  if (!pair[0] || !pair[1] || pair[0].id === pair[1].id) {
    throw new Error('This matchup is not ready.')
  }
  if (position <= 4 && pair[0].imageId !== pair[1].imageId) {
    throw new Error('Caption comparisons must share a photo.')
  }
  if (position > 4 && pair[0].imageId === pair[1].imageId) {
    throw new Error('Surviving pairs must have different photos.')
  }
  const [first, second] = flips[position - 1] ? [pair[1], pair[0]] : pair
  return {
    first: first!,
    second: second!,
    sameImage: position <= 4,
    stage: position <= 4 ? 'Quarterfinals' : position <= 6 ? 'Semifinals' : 'Final',
    label:
      position <= 4
        ? `Quarterfinal ${position} of 4`
        : position <= 6
          ? `Semifinal ${position - 4} of 2`
          : 'The final',
  }
}

export function percentage(count: number, total: number) {
  return total > 0 ? Math.round((count / total) * 100) : 0
}

export function arenaDay(now: Date) {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: ARENA_TIMEZONE,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(now)
}
