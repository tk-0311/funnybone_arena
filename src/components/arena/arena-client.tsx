'use client'

import { useEffect, useMemo, useRef, useState } from 'react'
import Link from 'next/link'
import Image from 'next/image'
import { AnimatePresence, MotionConfig, motion } from 'framer-motion'
import { Bookmark, Crown, RefreshCw } from 'lucide-react'
import { useRouter } from 'next/navigation'
import {
  startArenaRound,
  submitArenaChoice,
  refreshArenaRound,
  recordArenaEvent,
} from '@/app/actions/arena'
import { matchup, percentage, ARENA_TIMEZONE } from '@/lib/arena/tournament'
import type { ArenaActionResult, ArenaEntry, ArenaState } from '@/lib/arena/types'
import { toggleCaptionSave } from '@/utils/toggle-caption-save'
import { useToast } from '@/hooks/use-toast'
import { Button } from '@/components/ui/button'
import styles from './arena-community-results.module.css'
import { ArenaPicksBracket } from './arena-picks-bracket'

function ArenaPhoto({
  entry,
  onUnavailable,
  onLoaded,
  compact = false,
}: {
  entry: ArenaEntry
  onUnavailable?: () => void
  onLoaded?: () => void
  compact?: boolean
}) {
  const [failed, setFailed] = useState(false)
  return (
    <div
      className={
        compact
          ? 'flex aspect-[4/3] w-full items-center justify-center overflow-hidden bg-muted/60'
          : `mb-4 flex aspect-[3/2] w-full items-center justify-center
          overflow-hidden rounded-2xl bg-muted/60`
      }
    >
      {failed ? (
        <span className="p-5 text-center text-sm text-muted-foreground">
          This photo couldn’t be loaded.
        </span>
      ) : (
        <Image
          unoptimized
          src={entry.imageUrl}
          alt={entry.imageDescription}
          width={720}
          height={480}
          className="h-full w-full object-contain"
          onLoad={onLoaded}
          onError={() => {
            setFailed(true)
            onUnavailable?.()
          }}
        />
      )}
    </div>
  )
}

function remainingTime(milliseconds: number) {
  const seconds = Math.max(0, Math.ceil(milliseconds / 1000))
  const hours = Math.floor(seconds / 3600)
  const minutes = Math.floor((seconds % 3600) / 60)
  return hours > 0 ? `${hours}h ${minutes}m` : `${minutes}m ${seconds % 60}s`
}

export function ArenaClient({
  initial,
  savedCaptionIds,
  resultsOnly = false,
}: {
  initial: ArenaActionResult
  savedCaptionIds: string[]
  resultsOnly?: boolean
}) {
  const [state, setState] = useState<ArenaState | null>(initial.ok ? initial.state : null)
  const [error, setError] = useState<{ message: string; code: string } | null>(
    initial.ok ? null : initial
  )
  const [busy, setBusy] = useState(false)
  const [pending, setPending] = useState<{
    position: number
    entryId: string
    neitherFunny: boolean
  } | null>(null)
  const [neitherFunny, setNeitherFunny] = useState(false)
  const busyRef = useRef(false)
  const [photoError, setPhotoError] = useState(false)
  const [loadedPhotos, setLoadedPhotos] = useState<Set<string>>(() => new Set())
  const [revision, setRevision] = useState(0)
  const [saved, setSaved] = useState(savedCaptionIds)
  const [savingCaption, setSavingCaption] = useState<string | null>(null)
  const [now, setNow] = useState(initial.ok ? Date.parse(initial.state.serverNow) : 0)
  const heading = useRef<HTMLHeadingElement>(null)
  const router = useRouter()
  const { toast } = useToast()
  const round = state?.round
  const contentIsNA = state?.contentIsNA ?? false
  const attempt = state?.attempt
  const complete = Boolean(attempt?.completedAt)
  const position = (attempt?.choices.length ?? 0) + 1
  const serverNow = state?.serverNow

  useEffect(() => {
    if (!serverNow) return
    const offset = Date.parse(serverNow) - Date.now()
    setNow(Date.parse(serverNow))
    const timer = setInterval(() => setNow(Date.now() + offset), 1000)
    return () => clearInterval(timer)
  }, [serverNow]) // Server time determines eligibility; this clock is display-only.

  useEffect(() => {
    if (round?.id) void recordArenaEvent(round.id, complete ? 'results_viewed' : 'arena_opened')
  }, [round?.id, complete])

  const currentMatch = useMemo(() => {
    if (!state || !attempt || complete || !state.entries.length) return null
    try {
      return matchup(state.entries, attempt.choices, position, attempt.flips)
    } catch {
      return null
    }
  }, [state, attempt, complete, position])
  const photosReady =
    !currentMatch ||
    [currentMatch.first, currentMatch.second].every((entry) => loadedPhotos.has(entry.imageUrl))
  const photoLoaded = (url: string) => setLoadedPhotos((previous) => new Set(previous).add(url))

  async function perform(action: () => Promise<ArenaActionResult>, clearPending = false) {
    if (busyRef.current) return
    busyRef.current = true
    setBusy(true)
    setError(null)
    try {
      const result = await action()
      if (result.ok) {
        setState(result.state)
        setPending(null)
        setNeitherFunny(false)
        if (clearPending) {
          setPhotoError(false)
          setLoadedPhotos(new Set())
          setRevision((v) => v + 1)
        }
        if (result.state.round && round && result.state.round.id !== round.id) {
          router.replace(`/arena/${result.state.round.id}`)
        } else if (result.state.attempt?.completedAt && !resultsOnly) {
          router.replace(`/arena/${result.state.round!.id}/results`)
        }
      } else setError(result)
    } catch {
      setError({
        code: 'ARENA_NETWORK',
        message: 'Your pick may have saved. Retry it or refresh before choosing again.',
      })
    } finally {
      busyRef.current = false
      setBusy(false)
    }
  }

  async function choose(entryId: string) {
    if (!round || busyRef.current || photoError || !photosReady || pending) return
    setPending({ position, entryId, neitherFunny })
    await perform(() => submitArenaChoice(round.id, position, entryId, neitherFunny))
  }

  const refresh = () => perform(() => refreshArenaRound(round?.id ?? null), true)
  const expired = round && (round.status === 'expired' || now >= Date.parse(round.closesAt))
  const blocked = busy || photoError || !photosReady || Boolean(pending)
  const panelClass = 'rounded-[1.75rem] border border-border/70 bg-card p-6 shadow-sm sm:p-9'
  const nextOpening =
    state?.nextOpensAt &&
    new Intl.DateTimeFormat('en-US', {
      timeZone: ARENA_TIMEZONE,
      dateStyle: 'medium',
      timeStyle: 'short',
    }).format(new Date(state.nextOpensAt))

  const errorPanel = error && (
    <div
      role="alert"
      className="mb-6 rounded-2xl border border-destructive/30 bg-destructive/5 p-4 text-sm"
    >
      <p>{error.message}</p>
      <div className="mt-3 flex flex-wrap gap-2">
        {pending && round && (
          <Button
            size="sm"
            variant="outline"
            disabled={busy}
            onClick={() =>
              perform(() =>
                submitArenaChoice(round.id, pending.position, pending.entryId, pending.neitherFunny)
              )
            }
          >
            Retry this pick
          </Button>
        )}
        <Button size="sm" variant="outline" disabled={busy} onClick={refresh}>
          <RefreshCw className="mr-2 h-3 w-3" />
          Refresh progress
        </Button>
        {error.code === 'ARENA_AUTH_REQUIRED' && (
          <Button size="sm" variant="outline" asChild>
            <Link href="/login">Sign in</Link>
          </Button>
        )}
      </div>
    </div>
  )

  let content
  if (!state || !round) {
    content = (
      <div className={`${panelClass} text-center`}>
        <h1 className="font-serif text-3xl">A little laugh is on its way.</h1>
        <p className="my-5 text-muted-foreground">
          {nextOpening
            ? `The next bracket opens ${nextOpening} New York time.`
            : 'There isn’t a daily bracket available yet. Check back soon.'}
        </p>
        {errorPanel}
        {!error && (
          <Button variant="outline" disabled={busy} onClick={refresh}>
            Check again
          </Button>
        )}
      </div>
    )
  } else if (round.status === 'unavailable') {
    content = (
      <div className={`${panelClass} text-center`}>
        <h1 className="font-serif text-3xl">
          {contentIsNA ? 'This daily bracket has closed.' : 'This bracket is taking a break.'}
        </h1>
        {contentIsNA && (
          <div aria-label="Arena content deleted" className="mt-5 rounded-xl bg-muted/60 p-8">
            Deleted
          </div>
        )}
        <p className="my-5 text-muted-foreground">
          {contentIsNA
            ? 'Content is marked Deleted. Recorded results are retained.'
            : 'A photo or caption is unavailable. Please check back or try another daily Arena.'}
        </p>
        {errorPanel}
        <Button variant="outline" onClick={refresh} disabled={busy}>
          Check again
        </Button>
      </div>
    )
  } else if (complete && attempt && state.community) {
    const champion = state.entries.find((entry) => entry.id === attempt.championEntryId)!
    const championDeleted = contentIsNA || champion.visible === false
    const community = state.community
    const ranked = [...community.entries].sort((a, b) => b.count - a.count)
    content = (
      <div className={panelClass}>
        <div className="mb-7 text-center">
          <p className="mb-3 text-xs uppercase tracking-[0.15em] text-primary">
            Seven picks. One daily favorite.
          </p>
          <h1 ref={heading} className="font-serif text-4xl">
            You found your funny.
          </h1>
          <p className="mt-3 text-muted-foreground">Here’s the pair you crowned.</p>
        </div>
        {errorPanel}
        <motion.section
          initial={{ scale: 0.97, y: 8 }}
          animate={{ scale: 1, y: 0 }}
          className="mb-8 rounded-2xl bg-primary/10 p-5"
          aria-label="Your champion"
        >
          <p
            className={`mb-4 flex items-center gap-2 text-xs font-medium
            uppercase tracking-widest text-primary`}
          >
            <Crown className="h-4 w-4" />
            Your champion
          </p>
          {championDeleted ? (
            <div className="grid min-h-40 place-items-center rounded-xl bg-muted/60 p-8">
              Deleted
            </div>
          ) : (
            <>
              <ArenaPhoto key={`${champion.imageId}-${revision}`} entry={champion} />
              <p className="text-lg">{champion.caption}</p>
            </>
          )}
          {champion.captionId && !championDeleted && (
            <Button
              className="mt-4"
              variant="outline"
              disabled={savingCaption !== null}
              aria-pressed={saved.includes(champion.captionId)}
              onClick={async () => {
                if (championDeleted) return
                setSavingCaption(champion.captionId)
                await toggleCaptionSave({
                  captionId: champion.captionId!,
                  savedCaptions: saved,
                  setSavedCaptions: setSaved,
                  toast,
                })
                setSavingCaption(null)
              }}
            >
              <Bookmark
                className="mr-2 h-4 w-4"
                fill={saved.includes(champion.captionId) ? 'currentColor' : 'none'}
              />
              {saved.includes(champion.captionId) ? 'Saved to favorites' : 'Save favorite'}
            </Button>
          )}
        </motion.section>
        <section aria-label="Community favorites">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <h2 className="font-serif text-2xl">The crowd’s daily favorites</h2>
            <Button variant="ghost" size="sm" disabled={busy} onClick={refresh}>
              <RefreshCw className={`mr-2 h-3 w-3 ${busy ? 'animate-spin' : ''}`} />
              Update
            </Button>
          </div>
          <p className="mt-2 text-sm text-muted-foreground">
            {community.total === 1
              ? 'You’re the first to finish.'
              : `${community.total} completed tournaments.`}{' '}
            {community.total < 10 ? 'Early results.' : ''}{' '}
            {expired ? 'Voting is closed.' : 'Today’s results are provisional.'}
          </p>
          <div className={styles.list}>
            {ranked.map((row) => {
              const entry = state.entries.find((entry) => entry.id === row.entryId)!
              const mine = row.entryId === champion.id
              const deleted = contentIsNA || entry.visible === false
              return (
                <article key={row.entryId} className={styles.item}>
                  <div className="overflow-hidden rounded-lg border bg-card">
                    {deleted ? (
                      <div className="grid aspect-[4/3] place-items-center bg-muted/60 p-5">
                        Deleted
                      </div>
                    ) : (
                      <>
                        <ArenaPhoto key={`${entry.id}-${revision}`} entry={entry} compact />
                        <p className="p-3 text-center text-sm font-medium leading-relaxed">
                          {entry.caption}
                        </p>
                      </>
                    )}
                  </div>
                  <div
                    className={`mb-2 mt-3 flex flex-wrap items-center
                    justify-between gap-2 text-xs`}
                  >
                    <span className="text-muted-foreground">Champion picks</span>
                    <span className="shrink-0 tabular-nums">
                      {percentage(row.count, community.total)}%{' '}
                      <span className="text-muted-foreground">· {row.count}</span>
                    </span>
                  </div>
                  <div className="h-2 overflow-hidden rounded-full bg-muted">
                    <motion.div
                      initial={{ width: 0 }}
                      animate={{ width: `${percentage(row.count, community.total)}%` }}
                      transition={{ duration: 0.6 }}
                      className={`h-full rounded-full
                        ${mine ? 'bg-primary' : 'bg-muted-foreground/40'}`}
                    />
                  </div>
                  {mine && (
                    <p className="mt-2 text-center text-xs font-medium text-primary">
                      Your champion
                    </p>
                  )}
                </article>
              )
            })}
          </div>
          <p className="text-xs text-muted-foreground">
            Share of completed tournaments that crowned each entry. Percentages are rounded.
            <br />
            Updated{' '}
            {new Intl.DateTimeFormat('en-US', {
              timeZone: ARENA_TIMEZONE,
              hour: 'numeric',
              minute: '2-digit',
              timeZoneName: 'short',
            }).format(new Date(community.updatedAt))}
            .
          </p>
        </section>
        <ArenaPicksBracket
          entries={state.entries}
          choices={attempt.choices}
          contentIsNA={contentIsNA}
        />
        <div className="mt-8 rounded-2xl bg-muted/60 p-5 text-center">
          <p>That’s your little laugh break.</p>
          <p className="mt-1 text-sm text-muted-foreground">
            A fresh bracket every day at midnight New York time.
          </p>
        </div>
        <div className="mt-5 text-center">
          <Link
            href={`/arena/${round.id}/results`}
            className="text-sm text-primary underline underline-offset-4"
          >
            Your saved results
          </Link>
        </div>
      </div>
    )
  } else if (expired) {
    content = (
      <div className={`${panelClass} text-center`}>
        <h1 className="font-serif text-3xl">This daily bracket has closed.</h1>
        {contentIsNA && (
          <div aria-label="Arena content deleted" className="mt-5 rounded-xl bg-muted/60 p-8">
            Deleted
          </div>
        )}
        <p className="my-5 text-muted-foreground">
          You saved {attempt?.choices.length ?? 0} of seven picks. A new daily Arena is a fresh
          start.
        </p>
        {errorPanel}
        <Button disabled={busy} onClick={() => perform(() => refreshArenaRound(null), true)}>
          Open today’s Arena
        </Button>
      </div>
    )
  } else if (resultsOnly && !complete) {
    content = (
      <div className={`${panelClass} text-center`}>
        <h1 className="font-serif text-3xl">A little suspense first.</h1>
        <p className="my-5 text-muted-foreground">
          Finish your tournament to reveal community favorites.
        </p>
        <Button asChild>
          <Link href={`/arena/${round.id}`}>Continue your bracket</Link>
        </Button>
      </div>
    )
  } else if (!attempt) {
    content = (
      <div className={`${panelClass} py-10 text-center sm:py-14`}>
        <div aria-hidden="true" className="mb-8 flex justify-center gap-3">
          {state.entries
            .filter((entry) => entry.slot % 2 === 1)
            .map((entry, index) => (
              <motion.div
                key={entry.id}
                initial={{ y: 8, rotate: 0 }}
                animate={{ y: index % 2 ? -6 : 0, rotate: index % 2 ? 6 : -6 }}
                transition={{ delay: index * 0.07 }}
                className="h-16 w-12 overflow-hidden rounded-xl bg-muted"
              >
                <Image
                  unoptimized
                  src={entry.imageUrl}
                  alt=""
                  width={96}
                  height={128}
                  className="h-full w-full object-cover"
                />
              </motion.div>
            ))}
        </div>
        <h1 className="font-serif text-4xl sm:text-5xl">
          A little laugh.
          <br />A daily favorite.
        </h1>
        <p className="mx-auto my-6 max-w-md text-muted-foreground">
          Four photos. Eight captions. One champion.
          <br />
          Pick a caption for each photo, then let your favorites face off.
        </p>
        {errorPanel}
        <Button
          size="lg"
          className="h-auto rounded-xl py-3"
          disabled={busy}
          onClick={() =>
            perform(async () => {
              const result = await startArenaRound(round.id)
              if (result.ok) router.replace(`/arena/${round.id}`)
              return result
            })
          }
        >
          {busy ? 'Getting your bracket…' : 'Start today’s bracket →'}
        </Button>
        <p className="mt-5 text-xs text-muted-foreground">
          7 quick picks · A fresh bracket every day
        </p>
      </div>
    )
  } else if (currentMatch) {
    const stage = position <= 4 ? 0 : position <= 6 ? 1 : 2
    content = (
      <div className={panelClass}>
        <div
          className={`mb-3 flex flex-wrap items-center justify-end
          gap-3 text-xs text-muted-foreground`}
        >
          <div className="flex gap-1" role="img" aria-label={`${position - 1} of 7 picks saved`}>
            {Array.from({ length: 7 }, (_, i) => (
              <span
                key={i}
                className={`h-1.5 w-4 rounded-full ${i < position - 1 ? 'bg-primary' : 'bg-muted'}`}
              />
            ))}
          </div>
        </div>
        <div className="mb-7 grid grid-cols-3 gap-2 text-center text-xs">
          {['Quarterfinals', 'Semifinals', 'Final'].map((label, i) => (
            <span
              key={label}
              aria-current={i === stage ? 'step' : undefined}
              className={`border-b-2 py-2 ${
                stage === i
                  ? 'border-primary font-medium text-primary'
                  : 'border-border text-muted-foreground'
              }`}
            >
              {label}
            </span>
          ))}
        </div>
        {errorPanel}
        <AnimatePresence mode="wait" initial={false}>
          <motion.div
            key={position}
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -6 }}
            transition={{ duration: 0.2 }}
            onAnimationComplete={() => heading.current?.focus()}
          >
            <p className="mb-3 text-xs uppercase tracking-[0.15em] text-primary">
              {currentMatch.label}
            </p>
            <h1 ref={heading} tabIndex={-1} className="mb-3 font-serif text-3xl focus:outline-none">
              {currentMatch.sameImage
                ? 'Which caption makes you laugh more?'
                : position === 7
                  ? 'Which one takes the crown?'
                  : 'Which pair makes you laugh more?'}
            </h1>
            {!currentMatch.sameImage && (
              <p className="mb-5 text-sm text-muted-foreground">
                Your caption winners are back. Pick a pair to advance.
              </p>
            )}
            {currentMatch.sameImage && (
              <ArenaPhoto
                key={`${currentMatch.first.imageId}-${revision}`}
                entry={currentMatch.first}
                onLoaded={() => photoLoaded(currentMatch.first.imageUrl)}
                onUnavailable={() => setPhotoError(true)}
              />
            )}
            <div className="mb-4 rounded-xl bg-muted/50 p-3">
              <label className="flex cursor-pointer items-center gap-3 text-sm font-medium">
                <input
                  type="checkbox"
                  checked={neitherFunny}
                  disabled={blocked}
                  onChange={(event) => setNeitherFunny(event.target.checked)}
                  aria-describedby="arena-neither-funny-help"
                  className="h-4 w-4 accent-primary"
                />
                Neither is funny
              </label>
              <p id="arena-neither-funny-help" className="mt-1 pl-7 text-xs text-muted-foreground">
                Check this if neither made you laugh, then pick one to advance.
              </p>
            </div>
            <div className="grid gap-3 sm:grid-cols-2">
              {[currentMatch.first, currentMatch.second].map((entry, i) => (
                <motion.button
                  key={entry.id}
                  type="button"
                  disabled={blocked}
                  whileHover={blocked ? {} : { y: -3 }}
                  whileTap={blocked ? {} : { scale: 0.98 }}
                  onClick={() => choose(entry.id)}
                  className={`rounded-2xl border p-4 text-left transition-colors
                    focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring
                    focus-visible:ring-offset-2 disabled:cursor-wait ${
                      pending?.entryId === entry.id
                        ? 'border-primary bg-primary/10'
                        : 'border-border hover:border-primary hover:bg-primary/5'
                    }`}
                  aria-label={`${i === 0 ? 'A' : 'B'}: ${entry.caption}`}
                >
                  <span className="mb-3 block text-xs font-medium text-primary">
                    {i === 0 ? 'A' : 'B'}
                  </span>
                  {!currentMatch.sameImage && (
                    <ArenaPhoto
                      key={`${entry.imageId}-${revision}`}
                      entry={entry}
                      onLoaded={() => photoLoaded(entry.imageUrl)}
                      onUnavailable={() => setPhotoError(true)}
                    />
                  )}
                  <span>{entry.caption}</span>
                </motion.button>
              ))}
            </div>
            {photoError && (
              <div role="alert" className="mt-4 text-sm">
                <p>A photo is unavailable. Reload it before making a pick.</p>
                <Button className="mt-2" variant="outline" disabled={busy} onClick={refresh}>
                  Reload photos
                </Button>
              </div>
            )}
          </motion.div>
        </AnimatePresence>
        {(busy || (!photosReady && !photoError)) && (
          <p
            role="status"
            aria-live="polite"
            className="mt-5 text-center text-xs text-muted-foreground"
          >
            {busy ? 'Saving your pick…' : 'Loading your photos…'}
          </p>
        )}
      </div>
    )
  } else {
    content = (
      <div className={panelClass}>
        <p>Your bracket needs to be refreshed.</p>
        <Button variant="outline" className="mt-4" disabled={busy} onClick={refresh}>
          Refresh progress
        </Button>
      </div>
    )
  }

  return (
    <MotionConfig reducedMotion="never">
      <section className="mx-auto w-full max-w-2xl py-7 sm:py-10" aria-label="Daily Arena">
        <div
          className={`mb-5 flex flex-wrap items-center justify-between
          gap-3 px-1 text-xs text-muted-foreground`}
        >
          <Link href="/arena" className="font-medium uppercase tracking-[0.15em] text-primary">
            Your daily Arena
          </Link>
          {round && (
            <span>
              {round.day} ·{' '}
              {expired
                ? 'Voting closed'
                : `Resets in ${remainingTime(Date.parse(round.closesAt) - now)}`}
            </span>
          )}
        </div>
        {content}
      </section>
    </MotionConfig>
  )
}
