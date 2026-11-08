'use client'

import { useMemo, useRef, useState } from 'react'
import Link from 'next/link'
import Image from 'next/image'
import { Button } from '@/components/ui/button'
import { publishArenaDay, exportArenaPreferences } from '@/app/actions/arena/manage'
import { planArenaDays, type ArenaCandidate } from '@/lib/arena/curation'

export function ArenaManager({
  candidates,
  today,
}: {
  candidates: ArenaCandidate[]
  today: string
}) {
  const [start, setStart] = useState(today)
  const [published, setPublished] = useState<Record<string, string>>({})
  const [busy, setBusy] = useState(false)
  const guard = useRef(false)
  const [message, setMessage] = useState('Review the seven daily brackets before publishing.')
  const { plan, error } = useMemo(() => {
    try {
      return { plan: planArenaDays(candidates, start), error: null }
    } catch (error) {
      return {
        plan: [],
        error: error instanceof Error ? error.message : 'The queue could not be planned.',
      }
    }
  }, [candidates, start])
  const pending = plan.filter((day) => !published[day.day])

  async function publish() {
    if (guard.current || !pending.length) return
    guard.current = true
    setBusy(true)
    try {
      for (const day of pending) {
        setMessage(`Publishing ${day.day}…`)
        const result = await publishArenaDay(day.day, day.captionIds)
        if (!result.ok) {
          setMessage(`${day.day}: ${result.message}`)
          return
        }
        setPublished((previous) => ({ ...previous, [day.day]: result.roundId }))
      }
      setMessage('Your daily brackets are published. Each opens at midnight New York time.')
    } catch {
      setMessage(
        'Publication is unconfirmed. Refresh before retrying; published days cannot be replaced.'
      )
    } finally {
      guard.current = false
      setBusy(false)
    }
  }

  return (
    <section className="mx-auto max-w-4xl py-8">
      <Link href="/arena" className="text-sm text-primary">
        ← Daily Arena
      </Link>
      <h1 className="mt-5 font-serif text-4xl">A week of little laughs.</h1>
      <p className="my-4 text-muted-foreground">
        Review four photos and eight captions for each day. Published brackets stay fixed; existing
        days cannot be replaced.
      </p>
      <div className="flex flex-wrap items-end gap-4 rounded-2xl border bg-card p-5">
        <label className="grid gap-2 text-sm">
          First day (New York time)
          <input
            type="date"
            value={start}
            disabled={busy}
            onChange={(event) => setStart(event.target.value)}
            className="rounded-lg border bg-background px-3 py-2"
          />
        </label>
        <Button onClick={publish} disabled={busy || !pending.length || Boolean(error)}>
          {busy
            ? 'Publishing…'
            : pending.length
              ? `Publish ${pending.length} daily brackets`
              : 'Published'}
        </Button>
        <Button
          variant="outline"
          disabled={busy}
          onClick={async () => {
            if (guard.current) return
            guard.current = true
            setBusy(true)
            try {
              const result = await exportArenaPreferences()
              if (!result.ok) {
                setMessage(result.message)
                return
              }
              const url = URL.createObjectURL(new Blob([result.json], { type: 'application/json' }))
              const link = document.createElement('a')
              link.href = url
              link.download = `arena-preferences-${today}.json`
              link.click()
              URL.revokeObjectURL(url)
              setMessage(
                'Preference comparisons downloaded. Existing caption model lineage is unverified.'
              )
            } catch {
              setMessage('The export could not be downloaded. Please retry.')
            } finally {
              guard.current = false
              setBusy(false)
            }
          }}
        >
          Download preference data
        </Button>
      </div>
      <p role="status" className="my-5 text-sm text-muted-foreground">
        {error ?? message}
      </p>
      <div className="space-y-6">
        {plan.map((day) => (
          <article key={day.day} className="rounded-2xl border bg-card p-5">
            <div className="mb-5 flex items-center justify-between gap-4">
              <h2 className="font-serif text-2xl">{day.day}</h2>
              {published[day.day] &&
                (day.day <= today ? (
                  <Link href={`/arena/${published[day.day]}`} className="text-sm text-primary">
                    Published · open bracket
                  </Link>
                ) : (
                  <span className="text-sm text-primary">Published · opens at midnight</span>
                ))}
            </div>
            <div className="grid gap-5 sm:grid-cols-2">
              {day.pairs.map((pair) => (
                <div key={pair.imageId} className="rounded-xl bg-muted/50 p-4">
                  <Image
                    unoptimized
                    src={pair.imageUrl}
                    alt="Daily bracket candidate"
                    width={480}
                    height={320}
                    className="mb-4 aspect-[3/2] w-full rounded-lg object-contain"
                  />
                  <ol className="space-y-3 text-sm">
                    {pair.captions.map((caption, i) => (
                      <li key={caption.id}>
                        <span className="mr-2 font-medium text-primary">{i ? 'B' : 'A'}</span>
                        {caption.content}
                      </li>
                    ))}
                  </ol>
                </div>
              ))}
            </div>
          </article>
        ))}
      </div>
    </section>
  )
}
