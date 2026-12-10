import { arenaDay, UUID_PATTERN } from './tournament'
import type { ArenaTopPick } from './top-picks'

export type ArenaRecapStatus = 'ready' | 'empty' | 'unavailable' | 'not_published' | 'locked'

export type ArenaProgress = {
  currentStreak: number
  bestStreak: number
  totalCompleted: number
  weeklyCompleted: number
}

export type ArenaHistory = {
  serverNow: string
  today: string
  expiresAt: string
  month: string
  firstDay: string
  completedDays: string[]
  progress: ArenaProgress
  yesterday: {
    day: string
    status: ArenaRecapStatus
    total: number
    ownRank: number | null
    ownCompleted: boolean
  }
}

export type ArenaDayRecap = {
  contentIsNA: boolean
  serverNow: string
  today: string
  expiresAt: string
  day: string
  roundId: string | null
  status: ArenaRecapStatus
  finalized: boolean
  total: number
  entries: ArenaTopPick[]
  ownChampion: ArenaTopPick | null
  ownCompleted: boolean
}

export type ArenaHistoryFailure = { ok: false; reason: 'auth' | 'unavailable' | 'invalid' }
export type ArenaHistoryResult = { ok: true; data: ArenaHistory } | ArenaHistoryFailure
export type ArenaDayRecapResult = { ok: true; data: ArenaDayRecap } | ArenaHistoryFailure

const object = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value)
const integer = (value: unknown): value is number =>
  Number.isSafeInteger(value) && Number(value) >= 0
const uuid = (value: unknown): value is string =>
  typeof value === 'string' && UUID_PATTERN.test(value)
const timestamp = (value: unknown): value is string =>
  typeof value === 'string' &&
  /^\d{4}-\d{2}-\d{2}T.*(?:Z|[+-]\d{2}:\d{2})$/.test(value) &&
  Number.isFinite(Date.parse(value))
const statuses: ArenaRecapStatus[] = ['ready', 'empty', 'unavailable', 'not_published', 'locked']
const invalid = (kind: 'history' | 'recap'): never => {
  throw new Error(`Invalid Arena ${kind} response.`)
}

export function isArenaDate(value: unknown): value is string {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false
  const date = new Date(`${value}T12:00:00Z`)
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value
}

export function arenaMonth(day: string): string {
  if (!isArenaDate(day)) throw new Error('Invalid Arena date.')
  return `${day.slice(0, 7)}-01`
}

export function shiftArenaDay(day: string, offset: number): string {
  if (!isArenaDate(day) || !Number.isSafeInteger(offset)) throw new Error('Invalid Arena date.')
  const date = new Date(`${day}T12:00:00Z`)
  date.setUTCDate(date.getUTCDate() + offset)
  const result = Number.isFinite(date.getTime()) ? date.toISOString().slice(0, 10) : ''
  if (!isArenaDate(result)) throw new Error('Invalid Arena date.')
  return result
}

export function shiftArenaMonth(month: string, offset: number): string {
  if (!isArenaDate(month) || month !== arenaMonth(month) || !Number.isSafeInteger(offset))
    throw new Error('Invalid Arena month.')
  const date = new Date(`${month}T12:00:00Z`)
  date.setUTCMonth(date.getUTCMonth() + offset)
  const result = Number.isFinite(date.getTime()) ? date.toISOString().slice(0, 10) : ''
  if (!isArenaDate(result)) throw new Error('Invalid Arena month.')
  return result
}

/** Date labels already belong to New York; UTC prevents the browser shifting them a day. */
export function formatArenaDate(
  day: string,
  options: Intl.DateTimeFormatOptions = { month: 'long', day: 'numeric' }
): string {
  if (!isArenaDate(day)) throw new Error('Invalid Arena date.')
  return new Intl.DateTimeFormat('en-US', { ...options, timeZone: 'UTC' }).format(
    new Date(`${day}T12:00:00Z`)
  )
}

export function arenaMonthLabel(month: string): string {
  return formatArenaDate(month, { month: 'long', year: 'numeric' })
}

/** Sunday-first month grid with padding cells; no elapsed-time arithmetic across DST. */
export function arenaCalendarDays(month: string): (string | null)[] {
  if (!isArenaDate(month) || month !== arenaMonth(month)) throw new Error('Invalid Arena month.')
  const start = new Date(`${month}T12:00:00Z`)
  const cells: (string | null)[] = Array.from({ length: start.getUTCDay() }, () => null)
  let day = month
  while (arenaMonth(day) === month) {
    cells.push(day)
    day = shiftArenaDay(day, 1)
  }
  while (cells.length % 7) cells.push(null)
  return cells
}

/** Weekly participation uses Monday through Sunday in the canonical New York calendar. */
export function arenaWeekStart(today: string): string {
  if (!isArenaDate(today)) throw new Error('Invalid Arena date.')
  const weekday = new Date(`${today}T12:00:00Z`).getUTCDay()
  return shiftArenaDay(today, -((weekday + 6) % 7))
}

export type ArenaBadge = {
  id: 'first_round' | 'three_day_streak' | 'seven_day_streak' | 'ten_rounds_completed'
  label: string
  description: string
  earned: boolean
  progress: number
  target: number
}

export function arenaBadges(progress: ArenaProgress): ArenaBadge[] {
  const definitions = [
    {
      id: 'first_round',
      label: 'First laugh',
      description: 'Complete your first Arena.',
      target: 1,
      value: progress.totalCompleted,
    },
    {
      id: 'three_day_streak',
      label: 'Finding a rhythm',
      description: 'Complete Arenas on 3 consecutive days.',
      target: 3,
      value: progress.bestStreak,
    },
    {
      id: 'seven_day_streak',
      label: 'A week of laughs',
      description: 'Complete Arenas on 7 consecutive days.',
      target: 7,
      value: progress.bestStreak,
    },
    {
      id: 'ten_rounds_completed',
      label: 'Regular',
      description: 'Complete 10 daily Arenas.',
      target: 10,
      value: progress.totalCompleted,
    },
  ] as const
  return definitions.map(({ value, ...badge }) => ({
    ...badge,
    earned: value >= badge.target,
    progress: Math.min(value, badge.target),
  }))
}

function validEnvelope(value: Record<string, unknown>): boolean {
  if (!timestamp(value.serverNow) || !timestamp(value.expiresAt) || !isArenaDate(value.today))
    return false
  return (
    arenaDay(new Date(value.serverNow)) === value.today &&
    Date.parse(value.expiresAt) > Date.parse(value.serverNow) &&
    arenaDay(new Date(Date.parse(value.expiresAt) - 1)) === value.today &&
    arenaDay(new Date(value.expiresAt)) === shiftArenaDay(value.today, 1)
  )
}

export function parseArenaHistory(value: unknown): ArenaHistory {
  if (
    !object(value) ||
    !validEnvelope(value) ||
    !isArenaDate(value.month) ||
    value.month !== arenaMonth(value.month) ||
    value.month > arenaMonth(String(value.today)) ||
    !isArenaDate(value.firstDay) ||
    value.firstDay > String(value.today) ||
    !Array.isArray(value.completedDays) ||
    value.completedDays.length > 31 ||
    !object(value.progress) ||
    !object(value.yesterday)
  )
    return invalid('history')

  const completedDays: string[] = []
  for (const day of value.completedDays) {
    if (
      !isArenaDate(day) ||
      arenaMonth(day) !== value.month ||
      day > String(value.today) ||
      day < value.firstDay ||
      (completedDays.length > 0 && day <= completedDays[completedDays.length - 1])
    )
      return invalid('history')
    completedDays.push(day)
  }
  const progress = value.progress
  if (
    !integer(progress.currentStreak) ||
    !integer(progress.bestStreak) ||
    !integer(progress.totalCompleted) ||
    !integer(progress.weeklyCompleted) ||
    progress.currentStreak > progress.bestStreak ||
    progress.bestStreak > progress.totalCompleted ||
    progress.weeklyCompleted > Math.min(7, progress.totalCompleted) ||
    completedDays.length > progress.totalCompleted ||
    (progress.totalCompleted > 0 && progress.bestStreak < 1)
  )
    return invalid('history')

  const yesterday = value.yesterday
  if (
    yesterday.day !== shiftArenaDay(String(value.today), -1) ||
    !statuses.includes(yesterday.status as ArenaRecapStatus) ||
    yesterday.status === 'locked' ||
    !integer(yesterday.total) ||
    typeof yesterday.ownCompleted !== 'boolean' ||
    !(
      yesterday.ownRank === null ||
      (integer(yesterday.ownRank) &&
        yesterday.ownRank >= 1 &&
        yesterday.ownRank <= Math.min(8, yesterday.total))
    ) ||
    (!yesterday.ownCompleted && yesterday.ownRank !== null) ||
    (yesterday.status === 'ready' &&
      (yesterday.total < 1 || (yesterday.ownCompleted && yesterday.ownRank === null))) ||
    (yesterday.status !== 'ready' && (yesterday.total !== 0 || yesterday.ownRank !== null)) ||
    (['empty', 'not_published'].includes(String(yesterday.status)) && yesterday.ownCompleted)
  )
    return invalid('history')
  return { ...value, completedDays } as ArenaHistory
}

function parsePick(value: unknown, total: number, maximumRank: number): ArenaTopPick | null {
  if (
    !object(value) ||
    !(value.visible === undefined || typeof value.visible === 'boolean') ||
    !uuid(value.entryId) ||
    !uuid(value.captionId) ||
    !uuid(value.imageId) ||
    typeof value.imageDescription !== 'string' ||
    typeof value.caption !== 'string' ||
    !value.caption.trim() ||
    typeof value.imageUrl !== 'string' ||
    !integer(value.count) ||
    value.count < 1 ||
    value.count > total ||
    !integer(value.rank) ||
    value.rank < 1 ||
    value.rank > Math.min(maximumRank, total) ||
    typeof value.tied !== 'boolean'
  )
    return null
  try {
    const url = new URL(value.imageUrl)
    if (url.protocol !== 'https:' || url.username || url.password) return null
  } catch {
    return null
  }
  return { ...value, visible: value.visible ?? true } as ArenaTopPick
}

export function parseArenaDayRecap(value: unknown): ArenaDayRecap {
  if (
    !object(value) ||
    !(value.contentIsNA === undefined || typeof value.contentIsNA === 'boolean') ||
    !validEnvelope(value) ||
    !isArenaDate(value.day) ||
    value.day > String(value.today) ||
    !(value.roundId === null || uuid(value.roundId)) ||
    !statuses.includes(value.status as ArenaRecapStatus) ||
    typeof value.finalized !== 'boolean' ||
    !integer(value.total) ||
    !Array.isArray(value.entries) ||
    value.entries.length > 8 ||
    typeof value.ownCompleted !== 'boolean'
  )
    return invalid('recap')
  const today = value.day === value.today
  const status = value.status as ArenaRecapStatus
  if (
    (value.contentIsNA === true &&
      (today || value.roundId === null || ['locked', 'not_published'].includes(status))) ||
    (today && value.finalized) ||
    (['ready', 'empty'].includes(status) && !today && !value.finalized) ||
    (['locked', 'not_published'].includes(status) && value.finalized) ||
    (status === 'not_published' ? value.roundId !== null : value.roundId === null) ||
    (status === 'locked' && (!today || value.ownCompleted)) ||
    (status === 'empty' && value.ownCompleted) ||
    (status === 'not_published' && value.ownCompleted) ||
    (status === 'ready' && today && !value.ownCompleted)
  )
    return invalid('recap')

  const entries: ArenaTopPick[] = []
  for (const raw of value.entries) {
    const pick = parsePick(raw, value.total, 3)
    if (!pick || (today && !pick.visible)) return invalid('recap')
    const previous = entries.at(-1)
    const expectedRank = previous?.count === pick.count ? previous.rank : entries.length + 1
    if (pick.rank !== expectedRank || (previous && previous.count < pick.count))
      return invalid('recap')
    entries.push(pick)
  }
  if (
    new Set(entries.map((entry) => entry.entryId)).size !== entries.length ||
    new Set(entries.map((entry) => entry.captionId)).size !== entries.length ||
    entries.reduce((sum, entry) => sum + entry.count, 0) > value.total ||
    entries.some(
      (entry) => entry.tied !== entries.filter((other) => other.count === entry.count).length > 1
    ) ||
    (entries.length < 3 && entries.reduce((sum, entry) => sum + entry.count, 0) !== value.total)
  )
    return invalid('recap')

  const ownChampion =
    value.ownChampion === null ? null : parsePick(value.ownChampion, value.total, 8)
  if (value.ownChampion !== null && ownChampion === null) return invalid('recap')
  if (today && ownChampion?.visible === false) return invalid('recap')
  if (status === 'ready') {
    if (!entries.length || value.total < 1 || value.ownCompleted !== (ownChampion !== null))
      return invalid('recap')
    if (ownChampion) {
      const listed = entries.find((entry) => entry.entryId === ownChampion.entryId)
      if (ownChampion.rank <= 3) {
        if (
          !listed ||
          Object.keys(ownChampion).some(
            (key) => ownChampion[key as keyof ArenaTopPick] !== listed[key as keyof ArenaTopPick]
          )
        )
          return invalid('recap')
      } else if (
        listed ||
        entries.some((entry) => entry.count <= ownChampion.count) ||
        ownChampion.rank < entries.length + 1 ||
        entries.reduce((sum, entry) => sum + entry.count, ownChampion.count) > value.total
      )
        return invalid('recap')
    }
  } else if (entries.length || value.total !== 0 || ownChampion !== null) return invalid('recap')
  return {
    ...value,
    entries,
    ownChampion,
    contentIsNA: value.contentIsNA ?? false,
  } as ArenaDayRecap
}
