import Link from 'next/link'
import { ArenaClient } from './arena-client'
import { createClient } from '@/utils/supabase/server'
import { arenaRequest } from '@/lib/arena/server'
import { UUID_PATTERN } from '@/lib/arena/tournament'
import { notFound } from 'next/navigation'

export async function ArenaPage({
  roundId,
  results = false,
}: {
  roundId?: string
  results?: boolean
}) {
  if (roundId && !UUID_PATTERN.test(roundId)) notFound()
  const supabase = await createClient()
  const {
    data: { user },
  } = await supabase.auth.getUser()
  if (!user || user.is_anonymous) {
    return (
      <section className="mx-auto w-full max-w-2xl py-14 text-center">
        <p className="mb-4 text-xs font-medium uppercase tracking-[0.18em] text-primary">
          Your daily Arena
        </p>
        <h1 className="font-serif text-4xl sm:text-5xl">
          A little laugh.
          <br />A daily favorite.
        </h1>
        <p className="mx-auto my-6 max-w-md text-muted-foreground">
          Four photos. Eight captions. Seven quick picks. Choose your favorites, then discover what
          made everyone else laugh.
        </p>
        <Link
          href="/login"
          className={`inline-flex min-h-11 items-center rounded-xl bg-primary
            px-6 py-3 font-medium text-primary-foreground`}
        >
          Sign in to play
        </Link>
        <p className="mt-5 text-sm text-muted-foreground">
          A fresh bracket every day. Resets at midnight New York time.
        </p>
      </section>
    )
  }
  const initial = await arenaRequest('arena_get_state', { p_round_id: roundId ?? null })
  if (!initial.ok && initial.code === 'ARENA_ROUND_NOT_FOUND') notFound()
  const { data: saves } = await supabase
    .from('caption_saves')
    .select('caption_id')
    .eq('profile_id', user.id)
  return (
    <ArenaClient
      key={roundId ?? 'daily'}
      initial={initial}
      resultsOnly={results}
      savedCaptionIds={(saves ?? []).map((row) => String(row.caption_id))}
    />
  )
}
