export type ArenaEntry = {
  visible?: boolean
  id: string
  slot: number
  imageId: string
  imageUrl: string
  imageDescription: string
  caption: string
  captionId: string | null
}

export type ArenaChoice = {
  position: number
  entryA: string
  entryB: string
  selectedEntryId: string
  acceptedAt: string
  comparisonType: 'same_image' | 'different_images'
  neitherFunny?: boolean | null
}

export type ArenaRound = {
  id: string
  day: string
  opensAt: string
  closesAt: string
  status: 'open' | 'expired' | 'unavailable'
}

export type ArenaAttempt = {
  id: string
  flips: boolean[]
  choices: ArenaChoice[]
  completedAt: string | null
  championEntryId: string | null
}

export type ArenaCommunity = {
  total: number
  updatedAt: string
  entries: { entryId: string; count: number }[]
}

export type ArenaState = {
  contentIsNA: boolean
  serverNow: string
  nextOpensAt: string | null
  round: ArenaRound | null
  entries: ArenaEntry[]
  attempt: ArenaAttempt | null
  community: ArenaCommunity | null
}

export type ArenaActionResult =
  | { ok: true; state: ArenaState }
  | { ok: false; message: string; code: string }
