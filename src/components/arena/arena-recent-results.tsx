'use client'

import { useEffect, useRef, useState } from 'react'
import Image from 'next/image'
import Link from 'next/link'
import { CalendarDays, Crown, ImageOff, Medal, RefreshCw, Trophy } from 'lucide-react'
import { fetchRecentArenaRecap } from '@/app/actions/arena/recent-recap'
import { formatArenaDate, type ArenaDayRecapResult } from '@/lib/arena/history'
import type { ArenaTopPick } from '@/lib/arena/top-picks'
import { percentage } from '@/lib/arena/tournament'
import { ArenaTopPickPreview } from './arena-top-pick-preview'
import styles from './arena-recent-results.module.css'

export function ArenaRecentResults() {
  const [result, setResult] = useState<ArenaDayRecapResult | null>(null)
  const [revision, setRevision] = useState(0)
  const [selectedId, setSelectedId] = useState<string | null>(null)
  const [expanded, setExpanded] = useState(false)
  const trigger = useRef<HTMLButtonElement | null>(null)
  const heading = useRef<HTMLHeadingElement>(null)
  const requestSequence = useRef(0)
  const data = result?.ok ? result.data : null

  useEffect(() => {
    let cancelled = false
    const sequence = ++requestSequence.current
    void fetchRecentArenaRecap()
      .then((response) => {
        if (!cancelled && sequence === requestSequence.current) setResult(response)
      })
      .catch(() => {
        if (!cancelled && sequence === requestSequence.current)
          setResult({ ok: false, reason: 'unavailable' })
      })
    return () => {
      cancelled = true
    }
  }, [revision])

  useEffect(() => {
    let lastRefresh = 0
    const refresh = () => {
      if (document.visibilityState !== 'visible' || Date.now() - lastRefresh < 1000) return
      lastRefresh = Date.now()
      requestSequence.current += 1
      setResult(null)
      setSelectedId(null)
      setExpanded(false)
      setRevision((value) => value + 1)
    }
    window.addEventListener('focus', refresh)
    document.addEventListener('visibilitychange', refresh)
    return () => {
      window.removeEventListener('focus', refresh)
      document.removeEventListener('visibilitychange', refresh)
    }
  }, [])

  useEffect(() => {
    if (!data) return
    const timeout = window.setTimeout(
      () => {
        requestSequence.current += 1
        setResult(null)
        setSelectedId(null)
        setExpanded(false)
        setRevision((value) => value + 1)
      },
      Math.max(1000, Date.parse(data.expiresAt) - Date.parse(data.serverNow) + 150)
    )
    return () => window.clearTimeout(timeout)
  }, [data])

  const entries = data?.status === 'ready' ? data.entries : []
  const previewEntries =
    data?.ownChampion && !entries.some((entry) => entry.entryId === data.ownChampion?.entryId)
      ? [...entries, data.ownChampion]
      : entries
  const centered =
    entries.length === 3 && entries.every((entry, index) => entry.rank === index + 1 && !entry.tied)
  const authRequired = result && !result.ok && result.reason === 'auth'
  const failed = result && !result.ok && result.reason !== 'auth'
  const ready = data?.status === 'ready'
  const today = data !== null && data.day === data.today
  const period = today ? 'Today' : 'Yesterday'
  const headingText = data ? `${period}’s Arena` : 'Arena results'
  const resultLabel = data?.finalized ? 'Final results' : 'Results so far'
  const championRank = data?.ownChampion
    ? `${data.finalized ? 'finished' : 'is currently'} ${data.ownChampion.tied ? 'tied at ' : ''}#${data.ownChampion.rank}`
    : null
  const resultsLink = today && data.roundId ? `/arena/${data.roundId}/results` : '/arena'
  const date = data
    ? formatArenaDate(data.day, {
        month: 'long',
        day: 'numeric',
        year: 'numeric',
      })
    : undefined

  function openMeme(entry: ArenaTopPick, button: HTMLButtonElement) {
    trigger.current = button
    setSelectedId(entry.entryId)
  }

  return (
    <section className={styles.root} aria-labelledby="arena-recent-title" aria-busy={!result}>
      <header className={styles.header}>
        <div>
          <p className={styles.kicker}>
            <Trophy size={14} aria-hidden="true" />
            Community champions
          </p>
          <h2 id="arena-recent-title" ref={heading} tabIndex={-1} className={styles.title}>
            {headingText}
          </h2>
          {(date || ready) && (
            <p className={styles.context}>
              {date}
              {ready &&
                `${date ? ' · ' : ''}${resultLabel} · ${data.total.toLocaleString()} completed ` +
                  `${data.total === 1 ? 'Arena' : 'Arenas'}`}
            </p>
          )}
        </div>
        <Link href={resultsLink} className={styles.play}>
          {today ? 'View today’s results' : 'Play today’s Arena'}
        </Link>
      </header>

      {!result && (
        <div className={styles.message} role="status">
          <RefreshCw className="h-5 w-5 animate-spin" aria-hidden="true" />
          Loading Arena results…
        </div>
      )}
      {authRequired && (
        <div className={styles.message}>
          <CalendarDays size={24} aria-hidden="true" />
          <div>
            <p>Sign in to see Arena results.</p>
            <Link href="/login" className={styles.textLink}>
              Sign in
            </Link>
          </div>
        </div>
      )}
      {failed && (
        <div className={styles.message} role="status">
          <p>Arena results couldn’t load.</p>
          <button className={styles.textLink} onClick={() => setRevision((value) => value + 1)}>
            Try again
          </button>
        </div>
      )}
      {data && !ready && (
        <div className={styles.message}>
          <CalendarDays size={24} aria-hidden="true" />
          <div>
            <p>
              {data.contentIsNA
                ? 'Deleted'
                : data.status === 'not_published'
                  ? `${period}’s Arena wasn’t published.`
                  : data.status === 'empty'
                    ? `No one completed ${period.toLowerCase()}’s Arena.`
                    : `${period}’s memes are unavailable.`}
            </p>
            <p className={styles.secondary}>Visit Arena for today’s bracket.</p>
          </div>
        </div>
      )}
      {ready && data && (
        <>
          <ol
            className={`${styles.podium} ${centered ? styles.centered : ''}`}
            aria-label={`${period}’s top Arena memes`}
          >
            {entries.map((entry) => (
              <ArenaRecapPick
                key={entry.entryId}
                entry={entry}
                total={data.total}
                contentIsNA={data.contentIsNA}
                onOpen={openMeme}
              />
            ))}
          </ol>
          <footer className={styles.footer}>
            <p>
              {data.finalized ? 'Voting closed' : 'Voting open'} · Champion picks from completed
              Arenas
            </p>
            <button
              type="button"
              className={styles.textLink}
              aria-expanded={expanded}
              aria-controls="arena-recent-recap"
              onClick={() => setExpanded((value) => !value)}
            >
              {expanded ? 'Hide recap' : 'View recap'}
            </button>
          </footer>
          {expanded && (
            <div id="arena-recent-recap" className={styles.details}>
              <h3>{period}’s recap</h3>
              <p className={styles.secondary}>
                Percentages show the share of all {data.total.toLocaleString()} completed Arenas
                that crowned each meme. All memes tied within the top three places are shown.
              </p>
              {championRank && data.ownChampion && (
                <p className={styles.personal}>
                  Your champion {championRank}.{' '}
                  <button
                    type="button"
                    className={styles.textLink}
                    onClick={(event) => openMeme(data.ownChampion!, event.currentTarget)}
                  >
                    View your pick
                  </button>
                </p>
              )}
              <Link href="/favorites" className={styles.textLink}>
                Open My Activity
              </Link>
            </div>
          )}
        </>
      )}
      {data && (
        <ArenaTopPickPreview
          entries={previewEntries}
          selectedId={selectedId}
          onSelect={setSelectedId}
          onClose={() => setSelectedId(null)}
          returnFocus={() => {
            if (trigger.current?.isConnected) trigger.current.focus()
            else heading.current?.focus()
          }}
          period={`${period} · ${resultLabel}`}
          date={date}
          total={data.total}
          contentIsNA={data.contentIsNA}
        />
      )}
    </section>
  )
}

export function ArenaRecapPick({
  entry,
  total,
  contentIsNA = false,
  onOpen,
}: {
  entry: ArenaTopPick
  total: number
  contentIsNA?: boolean
  onOpen: (entry: ArenaTopPick, button: HTMLButtonElement) => void
}) {
  const deleted = contentIsNA || entry.visible === false
  return (
    <li className={styles.card} data-rank={entry.rank}>
      <div className={styles.place}>
        <span className={styles.rank}>{entry.tied ? `T${entry.rank}` : entry.rank}</span>
        {entry.rank === 1 ? (
          <Crown size={14} aria-hidden="true" />
        ) : (
          <Medal size={14} aria-hidden="true" />
        )}
        <span>
          {entry.rank === 1 ? (
            entry.tied ? (
              'Community Co-Champion'
            ) : (
              'Community Champion'
            )
          ) : (
            <>
              {entry.tied && 'Tied '}
              {entry.rank === 2 ? 'second' : 'third'} place
            </>
          )}
        </span>
      </div>
      <button
        type="button"
        className={styles.open}
        onClick={(event) => onOpen(entry, event.currentTarget)}
        aria-haspopup="dialog"
        aria-label={`Preview #${entry.rank}: ${deleted ? 'Deleted' : entry.caption}`}
      >
        <RecapPhoto key={`${entry.entryId}:${entry.imageUrl}`} entry={entry} deleted={deleted} />
        {!deleted && <span className={styles.caption}>{entry.caption}</span>}
      </button>
      <p className={styles.counts}>
        <span>
          {entry.count.toLocaleString()} champion {entry.count === 1 ? 'pick' : 'picks'}
        </span>
        <span>{percentage(entry.count, total)}%</span>
      </p>
    </li>
  )
}

function RecapPhoto({ entry, deleted = false }: { entry: ArenaTopPick; deleted?: boolean }) {
  const [failed, setFailed] = useState(false)
  if (deleted) return <span className={styles.photoFallback}>Deleted</span>
  return failed ? (
    <span className={styles.photoFallback} role="img" aria-label="Photo unavailable">
      <ImageOff size={24} aria-hidden="true" />
      <span>Photo unavailable</span>
    </span>
  ) : (
    <Image
      unoptimized
      src={entry.imageUrl}
      alt={entry.imageDescription}
      width={480}
      height={320}
      className={styles.photo}
      onError={() => setFailed(true)}
    />
  )
}
