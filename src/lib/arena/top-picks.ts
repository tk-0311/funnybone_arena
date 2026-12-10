import { arenaDay, UUID_PATTERN } from './tournament'

export type ArenaTopPick = {
  visible?: boolean
  entryId: string
  captionId: string
  imageId: string
  imageUrl: string
  imageDescription: string
  caption: string
  count: number
  rank: number
  tied: boolean
}

export type ArenaTopPicks = {
  contentIsNA: boolean
  serverNow: string
  expiresAt: string
  period: 'today' | 'yesterday'
  day: string
  roundId: string | null
  status: 'ready' | 'empty' | 'unavailable'
  total: number
  entries: ArenaTopPick[]
}

export type ArenaTopPicksResult =
  | { ok: true; data: ArenaTopPicks }
  | { ok: false; reason: 'auth' | 'unavailable' }

const object = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value)
const uuid = (value: unknown): value is string =>
  typeof value === 'string' && UUID_PATTERN.test(value)
const timestamp = (value: unknown): value is string =>
  typeof value === 'string' && Number.isFinite(Date.parse(value))

export function parseArenaTopPicks(value: unknown): ArenaTopPicks {
  const invalid = (): never => {
    throw new Error('Invalid Arena top picks response.')
  }
  if (
    !object(value) ||
    !(value.contentIsNA === undefined || typeof value.contentIsNA === 'boolean') ||
    !timestamp(value.serverNow) ||
    !timestamp(value.expiresAt) ||
    !['today', 'yesterday'].includes(String(value.period)) ||
    !['ready', 'empty', 'unavailable'].includes(String(value.status)) ||
    typeof value.day !== 'string' ||
    !/^\d{4}-\d{2}-\d{2}$/.test(value.day) ||
    !(value.roundId === null || uuid(value.roundId)) ||
    !Number.isSafeInteger(value.total) ||
    Number(value.total) < 0 ||
    !Array.isArray(value.entries) ||
    value.entries.length > 3
  )
    return invalid()

  const today = arenaDay(new Date(value.serverNow))
  const yesterday = new Date(`${today}T12:00:00Z`)
  yesterday.setUTCDate(yesterday.getUTCDate() - 1)
  const expectedDay = value.period === 'today' ? today : yesterday.toISOString().slice(0, 10)
  if (
    (value.contentIsNA === true && (value.period !== 'yesterday' || value.roundId === null)) ||
    value.day !== expectedDay ||
    Date.parse(value.expiresAt) <= Date.parse(value.serverNow) ||
    arenaDay(new Date(Date.parse(value.expiresAt) - 1)) !== today ||
    arenaDay(new Date(value.expiresAt)) === today
  )
    return invalid()

  const entries: ArenaTopPick[] = []
  for (const raw of value.entries) {
    if (
      !object(raw) ||
      !(raw.visible === undefined || typeof raw.visible === 'boolean') ||
      (raw.visible === false && value.period !== 'yesterday') ||
      !uuid(raw.entryId) ||
      !uuid(raw.captionId) ||
      !uuid(raw.imageId) ||
      typeof raw.imageUrl !== 'string' ||
      typeof raw.imageDescription !== 'string' ||
      typeof raw.caption !== 'string' ||
      !raw.caption.trim() ||
      !Number.isSafeInteger(raw.count) ||
      Number(raw.count) < 1 ||
      Number(raw.count) > Number(value.total) ||
      !Number.isSafeInteger(raw.rank) ||
      Number(raw.rank) < 1 ||
      Number(raw.rank) > 3 ||
      typeof raw.tied !== 'boolean'
    )
      return invalid()
    try {
      const url = new URL(raw.imageUrl)
      if (url.protocol !== 'https:' || url.username || url.password) return invalid()
    } catch {
      return invalid()
    }
    const previous = entries.at(-1)
    const rank = previous && previous.count === raw.count ? previous.rank : entries.length + 1
    if (
      raw.rank !== rank ||
      (previous && previous.count < Number(raw.count)) ||
      (previous && previous.count === raw.count && (!previous.tied || !raw.tied))
    )
      return invalid()
    entries.push({ ...raw, visible: raw.visible ?? true } as ArenaTopPick)
  }
  if (
    new Set(entries.map((row) => row.entryId)).size !== entries.length ||
    new Set(entries.map((row) => row.captionId)).size !== entries.length ||
    entries.reduce((sum, row) => sum + row.count, 0) > Number(value.total)
  )
    return invalid()
  if (value.status === 'ready') {
    if (value.roundId === null || !entries.length || Number(value.total) < 1) return invalid()
  } else if (entries.length || value.total !== 0) return invalid()
  if (value.roundId === null && value.status !== 'empty') return invalid()
  return { ...value, entries, contentIsNA: value.contentIsNA ?? false } as ArenaTopPicks
}

export function isArenaDockPath(pathname: string) {
  return (
    ['/favorites', '/my-images'].includes(pathname) ||
    /^\/(caption|caption-job)\/[^/]+\/?$/.test(pathname) ||
    /^\/image\/[^/]+\/captions\/?$/.test(pathname)
  )
}

export type ArenaDockGeometry = {
  mode: 'docked' | 'edge' | 'mobile'
  left: number
  top: number
  width: number
  maxHeight: number
}

export function arenaDockGeometry({
  viewportWidth,
  viewportHeight,
  contentLeft,
  contentTop,
  headerBottom,
}: {
  viewportWidth: number
  viewportHeight: number
  contentLeft: number
  contentTop: number
  headerBottom: number
}): ArenaDockGeometry {
  if (viewportWidth < 900)
    return {
      mode: 'mobile',
      left: 16,
      top: 0,
      width: Math.max(0, Math.min(304, viewportWidth - 32)),
      maxHeight: Math.max(80, viewportHeight - 128),
    }
  const top = Math.min(
    Math.max(16, headerBottom + 12, Math.min(contentTop, 176)),
    Math.max(16, viewportHeight - 220)
  )
  const maxHeight = Math.max(80, viewportHeight - top - 20)
  if (contentLeft >= 96) {
    const width = Math.min(208, Math.floor(contentLeft - 16))
    return { mode: 'docked', left: Math.floor((contentLeft - width) / 2), top, width, maxHeight }
  }
  return {
    mode: 'edge',
    left: Math.max(0, Math.min(8, contentLeft - 36)),
    top,
    width: Math.min(252, viewportWidth - 32),
    maxHeight,
  }
}
