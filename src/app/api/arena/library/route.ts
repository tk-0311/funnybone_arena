import { NextResponse } from 'next/server'

import { parseArenaCandidates } from '@/lib/arena/curation'
import { createArenaSavedLibrary, type SavedCaptionMetadata } from '@/lib/arena/saved-library'
import { createClient } from '@/utils/supabase/server'

export const dynamic = 'force-dynamic'

const headers = { 'Cache-Control': 'private, no-store', Vary: 'Cookie' }
const unavailable = () =>
  NextResponse.json(
    { error: 'The saved Arena library could not be loaded.' },
    { status: 503, headers }
  )

/** Read-only library for the local Arena planner, using the signed-in user's access. */
export async function GET() {
  try {
    const supabase = await createClient()
    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser()
    if (authError || !user || user.is_anonymous)
      return NextResponse.json(
        { error: 'Sign in to load the Arena library.' },
        { status: 401, headers }
      )

    const { data: profile, error: profileError } = await supabase
      .from('profiles')
      .select('is_superadmin')
      .eq('id', user.id)
      .maybeSingle()
    if (profileError) {
      console.error('Arena library profile lookup failed', { code: profileError.code })
      return unavailable()
    }
    if (profile?.is_superadmin !== true)
      return NextResponse.json(
        { error: 'Superadmin access is required.' },
        { status: 403, headers }
      )

    const { data, error } = await supabase.rpc('arena_content_candidates')
    if (error) {
      console.error('Arena library queue lookup failed', { code: error.code })
      return unavailable()
    }
    const candidates = parseArenaCandidates(data)
    const ids = [
      ...new Set(candidates.flatMap((image) => image.captions.map((caption) => caption.id))),
    ]
    const metadata: SavedCaptionMetadata[] = []
    // Limit each IN query to 100 IDs: small URLs and well below PostgREST's 1,000-row default.
    for (let offset = 0; offset < ids.length; offset += 100) {
      const batch = ids.slice(offset, offset + 100)
      const { data: captions, error: captionsError } = await supabase
        .from('captions')
        .select('id,image_id,content,is_public,llm_prompt_chain_id,humor_flavor_id')
        .in('id', batch)
        .eq('is_public', true)
        .order('id')
        .range(0, batch.length - 1)
      if (captionsError) {
        console.error('Arena library caption lookup failed', { code: captionsError.code })
        return unavailable()
      }
      metadata.push(...(captions ?? []))
    }
    return NextResponse.json(
      createArenaSavedLibrary(candidates, metadata, new Date().toISOString()),
      {
        headers,
      }
    )
  } catch (error) {
    // Log the failure category without returning database details or session information.
    console.error('Arena library read failed', {
      category: error instanceof Error ? error.name : 'UnknownError',
    })
    return unavailable()
  }
}
