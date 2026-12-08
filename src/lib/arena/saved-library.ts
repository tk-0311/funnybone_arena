import type { ArenaCandidate } from './curation'

export type SavedCaptionMetadata = {
  id: string
  image_id: string
  content: string | null
  is_public: boolean
  llm_prompt_chain_id: number | string | null
  humor_flavor_id: number | string | null
}

export type SavedCaptionGroup = {
  id: string
  name: string
  kind: 'all' | 'chain' | 'flavor'
  reference: string | null
}

export type ArenaSavedLibrary = {
  schemaVersion: 1
  source: 'supabase'
  capturedAt: string
  coverage: { imageLimit: 100; description: string }
  prompts: SavedCaptionGroup[]
  images: { id: string; name: string; description: string; url: string }[]
  memes: {
    id: string
    imageId: string
    content: string
    chainRunId: string | null
    flavorId: string | null
    eligible: true
    origin: 'database'
    provenanceStatus: 'chain_reference_only'
  }[]
}

function reference(value: number | string | null): string | null {
  if (value === null) return null
  if (typeof value === 'number') {
    if (!Number.isSafeInteger(value) || value < 0)
      throw new Error('Invalid saved caption reference.')
    return String(value)
  }
  if (!/^\d+$/.test(value)) throw new Error('Invalid saved caption reference.')
  return value
}

/** Convert only still-public, unchanged candidate captions into a read-only snapshot. */
export function createArenaSavedLibrary(
  candidates: ArenaCandidate[],
  metadata: SavedCaptionMetadata[],
  capturedAt: string
): ArenaSavedLibrary {
  const byId = new Map(metadata.map((caption) => [caption.id, caption]))
  const library: ArenaSavedLibrary = {
    schemaVersion: 1,
    source: 'supabase',
    capturedAt,
    coverage: {
      imageLimit: 100,
      description: 'First 100 eligible images from Arena content queue',
    },
    prompts: [{ id: 'all', name: 'All saved captions', kind: 'all', reference: null }],
    images: [],
    memes: [],
  }
  const seenImages = new Set<string>()
  const seenCaptions = new Set<string>()
  const chainIds = new Set<string>()
  const flavorIds = new Set<string>()

  for (const image of candidates) {
    if (seenImages.has(image.imageId)) throw new Error('Duplicate saved image.')
    seenImages.add(image.imageId)
    const url = new URL(image.imageUrl)
    if (url.protocol !== 'https:' || url.username || url.password)
      throw new Error('Invalid saved image URL.')

    const texts = new Set<string>()
    const captions = image.captions.filter((caption) => {
      const current = byId.get(caption.id)
      if (
        !current ||
        !current.is_public ||
        current.image_id !== image.imageId ||
        current.content !== caption.content ||
        !caption.content.trim() ||
        texts.has(caption.content.trim())
      )
        return false
      texts.add(caption.content.trim())
      return true
    })
    if (captions.length < 2) continue

    library.images.push({
      id: image.imageId,
      name: `Image ${image.imageId.slice(0, 8)}`,
      description: 'Saved Arena image',
      url: image.imageUrl,
    })
    for (const caption of captions) {
      if (seenCaptions.has(caption.id)) throw new Error('Duplicate saved caption.')
      seenCaptions.add(caption.id)
      const current = byId.get(caption.id)!
      const chainRunId = reference(current.llm_prompt_chain_id)
      const flavorId = reference(current.humor_flavor_id)
      if (chainRunId !== null) chainIds.add(chainRunId)
      if (flavorId !== null) flavorIds.add(flavorId)
      library.memes.push({
        id: caption.id,
        imageId: image.imageId,
        content: caption.content,
        chainRunId,
        flavorId,
        eligible: true,
        origin: 'database',
        provenanceStatus: 'chain_reference_only',
      })
    }
  }

  for (const id of [...chainIds].sort((a, b) => a.localeCompare(b, 'en', { numeric: true })))
    library.prompts.push({
      id: `chain:${id}`,
      name: `Chain run ${id}`,
      kind: 'chain',
      reference: id,
    })
  for (const id of [...flavorIds].sort((a, b) => a.localeCompare(b, 'en', { numeric: true })))
    library.prompts.push({
      id: `flavor:${id}`,
      name: `Flavor ${id}`,
      kind: 'flavor',
      reference: id,
    })
  return library
}
