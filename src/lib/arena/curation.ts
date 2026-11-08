export type ArenaCandidate = {
  imageId: string
  imageUrl: string
  captions: { id: string; content: string }[]
}
export type ArenaPlannedDay = { day: string; pairs: ArenaCandidate[]; captionIds: string[] }

function rank(seed: string) {
  let value = 2166136261
  for (const character of seed) value = Math.imul(value ^ character.charCodeAt(0), 16777619)
  return value >>> 0
}

export function planArenaDays(
  candidates: ArenaCandidate[],
  start: string,
  days = 7
): ArenaPlannedDay[] {
  const parsed = new Date(`${start}T12:00:00Z`)
  if (
    !/^\d{4}-\d{2}-\d{2}$/.test(start) ||
    !Number.isFinite(parsed.getTime()) ||
    parsed.toISOString().slice(0, 10) !== start ||
    !Number.isInteger(days) ||
    days < 1 ||
    days > 31
  )
    throw new Error('Choose a valid start day and between 1 and 31 days.')
  const eligible = candidates
    .map((image) => ({
      ...image,
      captions: image.captions.filter(
        (caption, i, all) =>
          caption.content.trim() &&
          all.findIndex((other) => other.content.trim() === caption.content.trim()) === i
      ),
    }))
    .filter((image) => image.captions.length >= 2)
  if (
    new Set(eligible.map((image) => image.imageId)).size !== eligible.length ||
    eligible.length < 4
  )
    throw new Error(
      'At least four distinct eligible photos with two distinct captions are required.'
    )
  const ordered = [...eligible].sort(
    (a, b) =>
      rank(start + a.imageId) - rank(start + b.imageId) || a.imageId.localeCompare(b.imageId)
  )
  return Array.from({ length: days }, (_, day) => {
    const date = new Date(parsed)
    date.setUTCDate(date.getUTCDate() + day)
    const label = date.toISOString().slice(0, 10)
    const pairs = Array.from({ length: 4 }, (_, i) => {
      const image = ordered[(day * 4 + i) % ordered.length]
      const captions = [...image.captions]
        .sort((a, b) => rank(label + a.id) - rank(label + b.id) || a.id.localeCompare(b.id))
        .slice(0, 2)
      return { ...image, captions }
    })
    return {
      day: label,
      pairs,
      captionIds: pairs.flatMap((image) => image.captions.map((caption) => caption.id)),
    }
  })
}

export function parseArenaCandidates(value: unknown): ArenaCandidate[] {
  if (
    !Array.isArray(value) ||
    value.some(
      (image) =>
        !image ||
        typeof image.imageId !== 'string' ||
        typeof image.imageUrl !== 'string' ||
        !image.imageUrl.startsWith('https://') ||
        !Array.isArray(image.captions) ||
        image.captions.some(
          (caption: { id?: unknown; content?: unknown }) =>
            !caption || typeof caption.id !== 'string' || typeof caption.content !== 'string'
        )
    )
  )
    throw new Error('The Arena content queue could not be read.')
  return value as ArenaCandidate[]
}
