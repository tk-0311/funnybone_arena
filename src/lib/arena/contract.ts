import type { ArenaChoice, ArenaEntry, ArenaState } from './types.ts'
import { matchup, UUID_PATTERN } from './tournament'

const object = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value)
const timestamp = (value: unknown): value is string =>
  typeof value === 'string' && Number.isFinite(Date.parse(value))
const id = (value: unknown): value is string =>
  typeof value === 'string' && UUID_PATTERN.test(value)

// Database JSON is checked at the boundary rather than asserted into a UI type.
export function parseArenaState(value: unknown): ArenaState {
  const invalid = () => {
    throw new Error('Invalid Arena response.')
  }
  if (
    !object(value) ||
    !(value.contentIsNA === undefined || typeof value.contentIsNA === 'boolean') ||
    !timestamp(value.serverNow) ||
    !(value.nextOpensAt === null || timestamp(value.nextOpensAt)) ||
    !Array.isArray(value.entries)
  ) {
    return invalid()
  }
  if (
    value.round !== null &&
    (!object(value.round) ||
      !id(value.round.id) ||
      typeof value.round.day !== 'string' ||
      !timestamp(value.round.opensAt) ||
      !timestamp(value.round.closesAt) ||
      !['open', 'expired', 'unavailable'].includes(String(value.round.status)))
  )
    return invalid()
  if (
    value.contentIsNA === true &&
    (!object(value.round) ||
      value.round.status === 'open' ||
      Date.parse(String(value.serverNow)) < Date.parse(String(value.round.closesAt)))
  )
    return invalid()
  if (value.round === null) {
    if (value.entries.length || value.attempt !== null || value.community !== null) return invalid()
  } else if (object(value.round) && value.round.status === 'unavailable') {
    if (value.entries.length || value.attempt !== null || value.community !== null) return invalid()
  } else {
    if (value.entries.length !== 8) return invalid()
    // Validate the canonical same-image groups even before an attempt starts.
    for (let position = 1; position <= 4; position++)
      matchup(value.entries as ArenaEntry[], [], position, [])
    if (new Set(value.entries.map((e) => e.imageId)).size !== 4) return invalid()
  }
  for (const entry of value.entries) {
    if (
      !object(entry) ||
      !(entry.visible === undefined || typeof entry.visible === 'boolean') ||
      (entry.visible === false &&
        (!object(value.round) ||
          value.round.status === 'open' ||
          Date.parse(String(value.serverNow)) < Date.parse(String(value.round.closesAt)))) ||
      !id(entry.id) ||
      !id(entry.imageId) ||
      !(entry.captionId === null || id(entry.captionId)) ||
      !Number.isInteger(entry.slot) ||
      Number(entry.slot) < 1 ||
      Number(entry.slot) > 8 ||
      typeof entry.caption !== 'string' ||
      !entry.caption.trim() ||
      typeof entry.imageDescription !== 'string' ||
      typeof entry.imageUrl !== 'string' ||
      !/^https:\/\//i.test(entry.imageUrl)
    )
      return invalid()
  }
  if (
    value.entries.length !== 0 &&
    (value.entries.length !== 8 ||
      new Set(value.entries.map((e) => e.id)).size !== 8 ||
      new Set(value.entries.map((e) => e.slot)).size !== 8)
  )
    return invalid()
  if (value.attempt !== null) {
    const attempt = value.attempt
    if (
      !object(attempt) ||
      !id(attempt.id) ||
      !Array.isArray(attempt.flips) ||
      attempt.flips.length !== 7 ||
      !attempt.flips.every((v) => typeof v === 'boolean') ||
      !Array.isArray(attempt.choices) ||
      attempt.choices.length > 7 ||
      !(attempt.completedAt === null || timestamp(attempt.completedAt)) ||
      !(attempt.championEntryId === null || id(attempt.championEntryId))
    )
      return invalid()
    for (const [index, choice] of attempt.choices.entries()) {
      if (
        !object(choice) ||
        choice.position !== index + 1 ||
        !id(choice.entryA) ||
        !id(choice.entryB) ||
        choice.entryA === choice.entryB ||
        !id(choice.selectedEntryId) ||
        ![choice.entryA, choice.entryB].includes(choice.selectedEntryId) ||
        !timestamp(choice.acceptedAt) ||
        !(
          choice.neitherFunny === undefined ||
          choice.neitherFunny === null ||
          typeof choice.neitherFunny === 'boolean'
        ) ||
        choice.comparisonType !== (index < 4 ? 'same_image' : 'different_images')
      )
        return invalid()
      const expected = matchup(
        value.entries as ArenaEntry[],
        attempt.choices.slice(0, index) as ArenaChoice[],
        index + 1,
        attempt.flips as boolean[]
      )
      if (choice.entryA !== expected.first.id || choice.entryB !== expected.second.id)
        return invalid()
    }
    if (
      (attempt.completedAt !== null) !== (attempt.choices.length === 7) ||
      (attempt.completedAt === null && attempt.championEntryId !== null) ||
      (attempt.completedAt !== null &&
        attempt.championEntryId !== attempt.choices[6]?.selectedEntryId)
    )
      return invalid()
    if (attempt.completedAt !== null && value.community === null) return invalid()
  }
  if (value.community !== null) {
    const community = value.community
    const entryIds = new Set(value.entries.map((entry) => entry.id))
    if (
      !object(value.attempt) ||
      !value.attempt.completedAt ||
      !object(community) ||
      !Number.isInteger(community.total) ||
      Number(community.total) < 1 ||
      !timestamp(community.updatedAt) ||
      !Array.isArray(community.entries) ||
      community.entries.length !== 8 ||
      new Set(community.entries.map((e) => (object(e) ? e.entryId : null))).size !== 8 ||
      community.entries.some(
        (e) =>
          !object(e) ||
          !id(e.entryId) ||
          !entryIds.has(e.entryId) ||
          !Number.isInteger(e.count) ||
          Number(e.count) < 0 ||
          Number(e.count) > Number(community.total)
      ) ||
      community.entries.reduce((sum: number, e) => sum + Number(e.count), 0) !== community.total
    )
      return invalid()
  }
  return {
    ...value,
    entries: value.entries.map((entry) => ({ ...entry, visible: entry.visible ?? true })),
    contentIsNA: value.contentIsNA ?? false,
  } as ArenaState
}
