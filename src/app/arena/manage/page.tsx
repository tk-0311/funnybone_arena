import Link from 'next/link'
import { createClient } from '@/utils/supabase/server'
import { ArenaManager } from '@/components/arena/arena-manager'
import { parseArenaCandidates, type ArenaCandidate } from '@/lib/arena/curation'
import { arenaDay } from '@/lib/arena/tournament'

export const dynamic = 'force-dynamic'
export const metadata = { title: 'Manage Daily Arena' }

export default async function Page() {
  const client = await createClient()
  const {
    data: { user },
  } = await client.auth.getUser()
  let message = 'Sign in with your Arena maintainer account to review and publish daily brackets.'
  if (user && !user.is_anonymous) {
    const { data, error } = await client.rpc('arena_content_candidates')
    if (!error) {
      let candidates: ArenaCandidate[] | undefined
      try {
        candidates = parseArenaCandidates(data)
      } catch {
        message = 'The content queue could not be read. Please reload.'
      }
      if (candidates) return <ArenaManager candidates={candidates} today={arenaDay(new Date())} />
    } else
      message = error.message.includes('ARENA_MAINTAINER_REQUIRED')
        ? 'This account does not have Arena maintainer access yet.'
        : 'The content queue is unavailable. Please reload.'
  }
  return (
    <section className="mx-auto max-w-2xl py-12">
      <h1 className="font-serif text-3xl">Manage Daily Arena</h1>
      <p className="my-5 text-muted-foreground">{message}</p>
      <Link href={user ? '/arena' : '/login'} className="text-primary underline">
        {user ? 'Back to Arena' : 'Sign in'}
      </Link>
    </section>
  )
}
