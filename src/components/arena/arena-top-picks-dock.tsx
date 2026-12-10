'use client'

import { useCallback, useEffect, useId, useRef, useState, type MouseEvent } from 'react'
import Link from 'next/link'
import Image from 'next/image'
import { usePathname } from 'next/navigation'
import { ArrowRight, Crown, RefreshCw, Trophy, X } from 'lucide-react'
import { fetchArenaTopPicks } from '@/app/actions/arena/top-picks'
import {
  arenaDockGeometry,
  isArenaDockPath,
  type ArenaDockGeometry,
  type ArenaTopPick,
  type ArenaTopPicksResult,
} from '@/lib/arena/top-picks'
import { percentage } from '@/lib/arena/tournament'
import { ArenaTopPickPreview } from './arena-top-pick-preview'
import styles from './arena-top-picks-dock.module.css'

function PickPhoto({ entry, contentIsNA = false }: { entry: ArenaTopPick; contentIsNA?: boolean }) {
  const [failed, setFailed] = useState(false)
  return (
    <span className={styles.thumbnail}>
      {contentIsNA || entry.visible === false ? (
        <span className={styles.photoFallback}>Deleted</span>
      ) : failed ? (
        <span className={styles.photoFallback} aria-label="Photo unavailable">
          <Crown aria-hidden="true" size={18} />
        </span>
      ) : (
        <Image
          unoptimized
          src={entry.imageUrl}
          alt={entry.imageDescription}
          width={80}
          height={60}
          className={styles.photo}
          onError={() => setFailed(true)}
        />
      )}
      <span className={`${styles.rank} ${entry.rank === 1 ? styles.first : ''}`} aria-hidden="true">
        {entry.tied ? `T${entry.rank}` : entry.rank}
      </span>
    </span>
  )
}

export function ArenaTopPickDockItem({
  entry,
  total,
  contentIsNA = false,
  onOpen,
}: {
  entry: ArenaTopPick
  total: number
  contentIsNA?: boolean
  onOpen: (event: MouseEvent<HTMLButtonElement>) => void
}) {
  const deleted = contentIsNA || entry.visible === false
  const caption = deleted ? 'Deleted' : entry.caption
  return (
    <button
      type="button"
      className={styles.pickLink}
      onClick={onOpen}
      aria-haspopup="dialog"
      title={[caption, `${entry.count} champion picks`, `${percentage(entry.count, total)}%`].join(
        ' · '
      )}
      aria-label={[
        `${entry.tied ? 'Tied for rank' : 'Rank'} ${entry.rank}: ${caption}.`,
        `Crowned ${entry.count} times;`,
        `${percentage(entry.count, total)} percent.`,
      ].join(' ')}
    >
      <PickPhoto entry={entry} contentIsNA={contentIsNA} />
      <span className={styles.pickCopy}>
        {!deleted && <span className={styles.caption}>{caption}</span>}
        <span className={styles.counts}>
          <Crown size={11} aria-hidden="true" />
          <span>{entry.count.toLocaleString()}</span>
          <span className={styles.share}>{percentage(entry.count, total)}%</span>
        </span>
      </span>
    </button>
  )
}

function Dock({
  pathname,
  viewerKey,
  signedIn,
}: {
  pathname: string
  viewerKey: string
  signedIn: boolean
}) {
  const id = useId()
  const [geometry, setGeometry] = useState<ArenaDockGeometry | null>(null)
  const [open, setOpen] = useState(false)
  const [result, setResult] = useState<ArenaTopPicksResult | null>(
    signedIn ? null : { ok: false, reason: 'auth' }
  )
  const [refreshing, setRefreshing] = useState(false)
  const [selectedId, setSelectedId] = useState<string | null>(null)
  const root = useRef<HTMLElement>(null)
  const launcher = useRef<HTMLButtonElement>(null)
  const close = useRef<HTMLButtonElement>(null)
  const selectedButton = useRef<HTMLButtonElement | null>(null)
  const openRef = useRef(open)
  const dismissed = useRef(false)
  const lastMode = useRef<ArenaDockGeometry['mode'] | null>(null)
  const reload = useRef<(() => void) | null>(null)
  const preferenceKey = `arena-top-picks:${viewerKey}:collapsed`
  const data = result?.ok ? result.data : null

  useEffect(() => {
    if (selectedId && !data?.entries.some((entry) => entry.entryId === selectedId))
      setSelectedId(null)
  }, [data, selectedId])

  useEffect(() => {
    openRef.current = open
  }, [open])

  useEffect(() => {
    try {
      dismissed.current = sessionStorage.getItem(preferenceKey) === 'true'
    } catch {
      /* Storage may be disabled. */
    }
    let frame = 0
    const measure = () => {
      const content = document.querySelector<HTMLElement>('[data-arena-feed-shell]')
      if (!content) return
      const box = content.getBoundingClientRect()
      const grid = content.querySelector<HTMLElement>('[data-arena-grid]')
      const header = document.querySelector<HTMLElement>('[data-site-header]')
      const next = arenaDockGeometry({
        viewportWidth: window.innerWidth,
        viewportHeight: window.innerHeight,
        contentLeft: box.left,
        contentTop: grid?.getBoundingClientRect().top ?? box.top,
        headerBottom: header?.getBoundingClientRect().bottom ?? 0,
      })
      setGeometry((previous) =>
        previous &&
        Object.keys(next).every(
          (key) => previous[key as keyof ArenaDockGeometry] === next[key as keyof ArenaDockGeometry]
        )
          ? previous
          : next
      )
      if (lastMode.current !== next.mode) {
        lastMode.current = next.mode
        setOpen(next.mode === 'docked' && !dismissed.current)
      }
    }
    const schedule = () => {
      cancelAnimationFrame(frame)
      frame = requestAnimationFrame(measure)
    }
    const observer = new ResizeObserver(schedule)
    const content = document.querySelector('[data-arena-feed-shell]')
    if (content) observer.observe(content)
    observer.observe(document.documentElement)
    window.addEventListener('resize', schedule)
    window.addEventListener('scroll', schedule, { passive: true })
    measure()
    return () => {
      cancelAnimationFrame(frame)
      observer.disconnect()
      window.removeEventListener('resize', schedule)
      window.removeEventListener('scroll', schedule)
    }
  }, [pathname, preferenceKey])

  useEffect(() => {
    if (!signedIn) return
    let cancelled = false
    let busy = false
    const load = async () => {
      if (busy || document.visibilityState === 'hidden') return
      busy = true
      setRefreshing(true)
      try {
        const response = await fetchArenaTopPicks()
        if (!cancelled) setResult(response)
      } catch {
        if (!cancelled) setResult({ ok: false, reason: 'unavailable' })
      } finally {
        busy = false
        if (!cancelled) setRefreshing(false)
      }
    }
    const refresh = () => {
      void load()
    }
    reload.current = refresh
    refresh()
    const interval = window.setInterval(() => {
      if (openRef.current) refresh()
    }, 60_000)
    window.addEventListener('focus', refresh)
    document.addEventListener('visibilitychange', refresh)
    return () => {
      cancelled = true
      clearInterval(interval)
      window.removeEventListener('focus', refresh)
      document.removeEventListener('visibilitychange', refresh)
      if (reload.current === refresh) reload.current = null
    }
  }, [pathname, signedIn])

  useEffect(() => {
    if (!data) return
    // A New York midnight invalidates the period even in a long-lived feed tab.
    const wait = Math.max(1000, Date.parse(data.expiresAt) - Date.parse(data.serverNow))
    const timeout = window.setTimeout(() => {
      setResult(null)
      reload.current?.()
    }, wait)
    return () => clearTimeout(timeout)
  }, [data])

  const hide = useCallback(
    (returnFocus = false) => {
      dismissed.current = true
      try {
        sessionStorage.setItem(preferenceKey, 'true')
      } catch {
        /* Optional UI preference. */
      }
      setOpen(false)
      if (returnFocus) requestAnimationFrame(() => launcher.current?.focus())
    },
    [preferenceKey]
  )

  useEffect(() => {
    if (!open) return
    const onKey = (event: KeyboardEvent) => {
      if (
        event.key === 'Escape' &&
        !event.defaultPrevented &&
        !document.querySelector('dialog[open], [role="dialog"][aria-modal="true"]')
      )
        hide(true)
    }
    const outside = (event: PointerEvent) => {
      if (
        geometry?.mode !== 'docked' &&
        event.target instanceof Node &&
        !root.current?.contains(event.target)
      )
        hide()
    }
    document.addEventListener('keydown', onKey)
    document.addEventListener('pointerdown', outside)
    return () => {
      document.removeEventListener('keydown', onKey)
      document.removeEventListener('pointerdown', outside)
    }
  }, [open, geometry?.mode, hide])

  if (!geometry) return null
  const compact = geometry.mode === 'docked'
  const ready = data?.status === 'ready'
  const authRequired = result && !result.ok && result.reason === 'auth'
  const unavailable = result && !result.ok && result.reason === 'unavailable'
  const label = data?.period === 'today' ? 'Today' : 'Yesterday'
  const date =
    data &&
    new Intl.DateTimeFormat('en-US', { timeZone: 'UTC', month: 'short', day: 'numeric' }).format(
      new Date(`${data.day}T12:00:00Z`)
    )
  const ctaHref = authRequired
    ? '/login'
    : data?.period === 'today' && data.roundId
      ? `/arena/${data.roundId}/results`
      : '/arena'
  const ctaText = authRequired ? 'Sign in' : data?.period === 'today' ? 'Results' : 'Play Arena'

  return (
    <aside
      ref={root}
      className={styles.root}
      data-mode={geometry.mode}
      aria-label="Arena top picks"
      style={{
        left: geometry.left,
        width: geometry.width,
        ...(geometry.mode === 'mobile' ? { bottom: open ? 128 : 16 } : { top: geometry.top }),
      }}
    >
      <section
        hidden={!open}
        id={id}
        className={styles.panel}
        aria-labelledby={`${id}-title`}
        style={{
          maxHeight:
            geometry.mode === 'mobile'
              ? Math.max(80, geometry.maxHeight - 128)
              : geometry.maxHeight,
        }}
      >
        <header className={styles.header}>
          <p className={styles.kicker}>
            <Trophy size={13} aria-hidden="true" />
            Arena
          </p>
          <h2 id={`${id}-title`} className={styles.title}>
            Top 3
          </h2>
          <button
            ref={close}
            type="button"
            className={styles.close}
            onClick={() => hide(true)}
            aria-label="Minimize Arena top picks"
          >
            <X size={14} />
          </button>
        </header>
        {data && (
          <div className={styles.period}>
            <span>
              {label}
              <span className={styles.date}>{date}</span>
            </span>
            {data.period === 'today' && (
              <span className={styles.live}>
                <span aria-hidden="true" />
                Live
              </span>
            )}
          </div>
        )}
        {!result && (
          <div className={styles.message} role="status">
            Loading Arena picks…
            <div className={styles.loading} aria-hidden="true" />
          </div>
        )}
        {authRequired && (
          <p className={styles.message}>Sign in to discover the Arena’s top picks.</p>
        )}
        {unavailable && (
          <div className={styles.message}>
            <p>Arena picks are unavailable.</p>
            <button
              className={styles.retry}
              type="button"
              disabled={refreshing}
              onClick={() => reload.current?.()}
            >
              <RefreshCw size={12} className={refreshing ? styles.spin : ''} />
              Retry
            </button>
          </div>
        )}
        {data?.status === 'empty' && (
          <p className={styles.message}>
            {data.contentIsNA
              ? 'Deleted'
              : data.roundId
                ? 'No completed Arenas yet. Be one of the first to crown a favorite.'
                : `${label}’s Arena isn’t available. Try a fresh bracket today.`}
          </p>
        )}
        {data?.status === 'unavailable' && (
          <p className={styles.message}>
            {data.contentIsNA
              ? 'Deleted'
              : 'These picks are unavailable because some content has changed.'}
          </p>
        )}
        {ready && data && (
          <>
            <ol className={styles.picks} aria-label={`${label}’s top Arena memes`}>
              {data.entries.map((entry) => (
                <li key={entry.entryId} className={styles.pick}>
                  <ArenaTopPickDockItem
                    entry={entry}
                    total={data.total}
                    contentIsNA={data.contentIsNA}
                    onOpen={(event) => {
                      selectedButton.current = event.currentTarget
                      setSelectedId(entry.entryId)
                    }}
                  />
                </li>
              ))}
            </ol>
            <p className={styles.total} title="Share of completed Arenas that crowned each meme.">
              {data.total.toLocaleString()} {data.total === 1 ? 'Arena' : 'Arenas'}
              {data.total < 10 && <span className={styles.early}>Early results</span>}
            </p>
          </>
        )}
        <footer className={styles.footer}>
          {!compact && data?.period === 'yesterday' && (
            <p className={styles.nudge}>Finish today’s Arena to reveal today’s top three.</p>
          )}
          <Link href={ctaHref} className={styles.cta} prefetch={false}>
            {ctaText}
            <ArrowRight size={12} aria-hidden="true" />
          </Link>
          {data && (
            <p className={styles.disclosure}>
              {data.period === 'today' ? 'Live champion picks.' : 'Today unlocks after you play.'}
              {data.entries.some((entry) => entry.tied) && (
                <span>T = tied rank. Up to 3 shown.</span>
              )}
            </p>
          )}
        </footer>
      </section>
      <button
        ref={launcher}
        type="button"
        hidden={open}
        className={styles.launcher}
        aria-controls={id}
        aria-expanded={open}
        aria-label="Open Arena top three"
        onClick={() => {
          dismissed.current = false
          try {
            sessionStorage.removeItem(preferenceKey)
          } catch {
            /* Optional UI preference. */
          }
          setOpen(true)
          reload.current?.()
          requestAnimationFrame(() => close.current?.focus())
        }}
      >
        <Trophy size={16} aria-hidden="true" />
        <span>Arena</span>
        <span className={styles.launcherRanks}>1 · 2 · 3</span>
      </button>
      <span className="sr-only" role="status" aria-live="polite">
        {data ? `${label}’s Arena top picks, ${date}.` : ''}
      </span>
      <ArenaTopPickPreview
        entries={data?.entries ?? []}
        selectedId={selectedId}
        onSelect={setSelectedId}
        onClose={() => setSelectedId(null)}
        returnFocus={() => {
          if (selectedButton.current?.isConnected) selectedButton.current.focus()
          else if (openRef.current) close.current?.focus()
          else launcher.current?.focus()
        }}
        period={label}
        date={date ?? undefined}
        total={data?.total ?? 0}
        contentIsNA={data?.contentIsNA ?? false}
      />
    </aside>
  )
}

export function ArenaTopPicksDock({
  viewerKey,
  signedIn,
}: {
  viewerKey: string
  signedIn: boolean
}) {
  const pathname = usePathname()
  if (!isArenaDockPath(pathname)) return null
  return (
    <Dock
      key={`${viewerKey}:${pathname}`}
      pathname={pathname}
      viewerKey={viewerKey}
      signedIn={signedIn}
    />
  )
}
