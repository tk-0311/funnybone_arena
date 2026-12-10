'use client'

import { useEffect, useMemo, useRef, useState, type KeyboardEvent } from 'react'
import Image from 'next/image'
import Link from 'next/link'
import {
  ArrowLeft,
  ArrowRight,
  Award,
  Bookmark,
  CalendarDays,
  Check,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Copy,
  Crown,
  Flame,
  ImageOff,
  Loader2,
  LockKeyhole,
  Medal,
  RefreshCw,
  Sparkles,
  Trophy,
} from 'lucide-react'
import { fetchArenaDayRecap, fetchArenaHistory } from '@/app/actions/arena/history'
import { deleteSaveAction, insertSaveAction } from '@/app/actions/captions'
import { Button } from '@/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { useToast } from '@/hooks/use-toast'
import {
  arenaBadges,
  arenaCalendarDays,
  arenaMonth,
  arenaMonthLabel,
  arenaWeekStart,
  formatArenaDate,
  shiftArenaDay,
  shiftArenaMonth,
  type ArenaDayRecap,
  type ArenaHistory,
  type ArenaHistoryFailure,
} from '@/lib/arena/history'
import type { ArenaTopPick } from '@/lib/arena/top-picks'
import { percentage } from '@/lib/arena/tournament'
import styles from './favorites-arena-hub.module.css'

type FavoritesTab = 'saved' | 'history'
type FailureReason = ArenaHistoryFailure['reason']

export type FavoritesArenaHubProps = {
  activeTab: FavoritesTab
  onTabChange: (tab: FavoritesTab) => void
  savedCaptionIds: string[]
  onSavedChange: () => Promise<void>
  savedCount: number
  savedReady: boolean
  savedLoading: boolean
  activityRevision: number
}

export function FavoritesArenaHub({
  activeTab,
  onTabChange,
  savedCaptionIds,
  onSavedChange,
  savedCount,
  savedReady,
  savedLoading,
  activityRevision,
}: FavoritesArenaHubProps) {
  const [history, setHistory] = useState<ArenaHistory | null>(null)
  const [month, setMonth] = useState<string | null>(null)
  const [selectedDay, setSelectedDay] = useState<string | null>(null)
  const [recap, setRecap] = useState<ArenaDayRecap | null>(null)
  const [historyLoading, setHistoryLoading] = useState(false)
  const [recapLoading, setRecapLoading] = useState(false)
  const [historyError, setHistoryError] = useState<FailureReason | null>(null)
  const [recapError, setRecapError] = useState<FailureReason | null>(null)
  const [selectedEntryId, setSelectedEntryId] = useState<string | null>(null)
  const [savedOverrides, setSavedOverrides] = useState<Record<string, boolean>>({})
  const [savingIds, setSavingIds] = useState<Set<string>>(new Set())
  const saving = useRef(new Set<string>())
  const previewTrigger = useRef<HTMLButtonElement | null>(null)
  const savedTab = useRef<HTMLButtonElement>(null)
  const historyTab = useRef<HTMLButtonElement>(null)
  const historySequence = useRef(0)
  const recapSequence = useRef(0)
  const { toast } = useToast()

  useEffect(() => {
    if (!savedReady || savedLoading) return
    let cancelled = false
    const sequence = ++historySequence.current
    const clearHistory = (reason: FailureReason) => {
      setHistoryError(reason)
      setHistory(null)
      setRecap(null)
      setSelectedDay(null)
      setSelectedEntryId(null)
      setRecapLoading(false)
      recapSequence.current += 1
    }
    setHistoryLoading(true)
    setHistoryError(null)
    void fetchArenaHistory(month ?? undefined)
      .then((result) => {
        if (cancelled || sequence !== historySequence.current) return
        if (!result.ok) {
          clearHistory(result.reason)
          return
        }
        setHistory(result.data)
        setSelectedDay((previous) => {
          if (previous) return previous
          if (
            result.data.yesterday.status === 'ready' &&
            arenaMonth(result.data.yesterday.day) === result.data.month
          )
            return result.data.yesterday.day
          return (
            result.data.completedDays.at(-1) ??
            (result.data.month === arenaMonth(result.data.today)
              ? result.data.today
              : result.data.month < result.data.firstDay
                ? result.data.firstDay
                : result.data.month)
          )
        })
      })
      .catch(() => {
        if (!cancelled && sequence === historySequence.current) clearHistory('unavailable')
      })
      .finally(() => {
        if (!cancelled && sequence === historySequence.current) setHistoryLoading(false)
      })
    return () => {
      cancelled = true
    }
  }, [month, activityRevision, savedReady, savedLoading])

  useEffect(() => {
    if (activeTab !== 'history' || !selectedDay || !savedReady || savedLoading) return
    let cancelled = false
    const sequence = ++recapSequence.current
    const clearRecap = (reason: FailureReason) => {
      setRecapError(reason)
      setRecap(null)
      setSelectedEntryId(null)
      setRecapLoading(false)
      if (reason === 'auth') {
        historySequence.current += 1
        setHistory(null)
        setHistoryError('auth')
        setHistoryLoading(false)
        setSelectedDay(null)
      }
    }
    setRecapLoading(true)
    setRecapError(null)
    void fetchArenaDayRecap(selectedDay)
      .then((result) => {
        if (cancelled || sequence !== recapSequence.current) return
        if (result.ok) setRecap(result.data)
        else clearRecap(result.reason)
      })
      .catch(() => {
        if (!cancelled && sequence === recapSequence.current) clearRecap('unavailable')
      })
      .finally(() => {
        if (!cancelled && sequence === recapSequence.current) setRecapLoading(false)
      })
    return () => {
      cancelled = true
    }
  }, [activeTab, selectedDay, activityRevision, savedReady, savedLoading])

  useEffect(() => {
    if (!history || !savedReady || savedLoading) return
    const delay = Math.max(
      1000,
      Date.parse(history.expiresAt) - Date.parse(history.serverNow) + 150
    )
    const timeout = window.setTimeout(() => void onSavedChange(), delay)
    return () => window.clearTimeout(timeout)
  }, [history, savedReady, savedLoading, onSavedChange])

  useEffect(() => {
    const saved = new Set(savedCaptionIds)
    setSavedOverrides((previous) => {
      const next = { ...previous }
      let changed = false
      for (const [id, expected] of Object.entries(previous)) {
        if (saved.has(id) === expected) {
          delete next[id]
          changed = true
        }
      }
      return changed ? next : previous
    })
  }, [savedCaptionIds])

  const savedIds = useMemo(() => new Set(savedCaptionIds), [savedCaptionIds])
  const isSaved = (id: string) => savedOverrides[id] ?? savedIds.has(id)
  const visibleMonth = month ?? history?.month
  const completedDays = new Set(
    history && history.month === visibleMonth ? history.completedDays : []
  )
  const currentRecap = recap?.day === selectedDay ? recap : null
  const previewEntries = currentRecap
    ? [
        ...currentRecap.entries,
        ...(currentRecap.ownChampion &&
        !currentRecap.entries.some((entry) => entry.entryId === currentRecap.ownChampion?.entryId)
          ? [currentRecap.ownChampion]
          : []),
      ]
    : []
  const previewEntry = previewEntries.find((entry) => entry.entryId === selectedEntryId)
  const previewCount =
    previewEntry && currentRecap
      ? `${previewEntry.count.toLocaleString()} of ${currentRecap.total.toLocaleString()}`
      : ''
  const previewPeriod = currentRecap?.finalized ? 'Final results' : 'Results so far'
  const previewDescription =
    previewEntry && currentRecap
      ? [
          formatArenaDate(currentRecap.day),
          previewPeriod,
          `${previewCount} players`,
          `${percentage(previewEntry.count, currentRecap.total)}%`,
        ].join(' · ')
      : ''
  const badges = history ? arenaBadges(history.progress) : []
  const weekStart = history ? arenaWeekStart(history.today) : null
  const weekLabel = weekStart
    ? `${formatArenaDate(weekStart, { month: 'short', day: 'numeric' })}–${formatArenaDate(
        shiftArenaDay(weekStart, 6),
        { month: 'short', day: 'numeric' }
      )}`
    : 'Monday–Sunday'

  function openDay(day: string) {
    setSelectedEntryId(null)
    setSelectedDay(day)
    if (visibleMonth !== arenaMonth(day)) setMonth(arenaMonth(day))
    onTabChange('history')
  }

  function navigateMonth(offset: number) {
    if (!visibleMonth) return
    setSelectedEntryId(null)
    setSelectedDay(null)
    setRecap(null)
    setMonth(shiftArenaMonth(visibleMonth, offset))
  }

  function tabKeyDown(event: KeyboardEvent<HTMLButtonElement>) {
    if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) return
    event.preventDefault()
    const next =
      event.key === 'Home'
        ? 'saved'
        : event.key === 'End'
          ? 'history'
          : activeTab === 'saved'
            ? 'history'
            : 'saved'
    onTabChange(next)
    ;(next === 'saved' ? savedTab : historyTab).current?.focus()
  }

  async function toggleSave(entry: ArenaTopPick) {
    if (savedLoading || currentRecap?.contentIsNA || entry.visible === false) return
    if (!savedReady) {
      await onSavedChange()
      return
    }
    const id = entry.captionId
    if (saving.current.has(id)) return
    const wasSaved = isSaved(id)
    saving.current.add(id)
    setSavingIds(new Set(saving.current))
    try {
      if (wasSaved) await deleteSaveAction(id)
      else await insertSaveAction(id)
      setSavedOverrides((previous) => ({ ...previous, [id]: !wasSaved }))
      toast({ title: wasSaved ? 'Removed from favorites' : 'Saved to favorites' })
      await onSavedChange()
    } catch {
      toast({
        title: 'Couldn’t update favorites',
        description: 'Please try again.',
        variant: 'destructive',
      })
    } finally {
      saving.current.delete(id)
      setSavingIds(new Set(saving.current))
    }
  }

  async function copyLink(entry: ArenaTopPick) {
    if (currentRecap?.contentIsNA || entry.visible === false) return
    try {
      await navigator.clipboard.writeText(
        new URL(`/caption/${entry.captionId}`, window.location.origin).href
      )
      toast({ title: 'Meme link copied' })
    } catch {
      toast({
        title: 'Couldn’t copy the link',
        description: 'Open the meme page to copy its address.',
        variant: 'destructive',
      })
    }
  }

  function openPreview(entry: ArenaTopPick, trigger: HTMLButtonElement) {
    previewTrigger.current = trigger
    setSelectedEntryId(entry.entryId)
  }

  const retry = () => void onSavedChange()
  const showYesterday = history?.yesterday.status === 'ready'
  const yesterdayCopy = history?.yesterday.ownCompleted
    ? history.yesterday.ownRank === 1
      ? 'Your Champion reached #1. See the community’s favorites.'
      : `Your Champion finished #${history.yesterday.ownRank}. See the community’s Top 3.`
    : 'See what made the community laugh yesterday.'

  return (
    <div className={styles.hub}>
      <header>
        <div className={styles.heading}>
          <Bookmark className="h-6 w-6 text-primary" aria-hidden="true" />
          <h1 className={styles.title}>My Activity</h1>
        </div>
        <p className={styles.subtitle}>The memes you kept. The days you played.</p>
      </header>
      <section
        className={styles.progress}
        aria-label="Your Arena progress"
        aria-busy={historyLoading || savedLoading}
      >
        <ProgressStat
          icon={<Flame size={13} />}
          label="Current streak"
          value={history ? countLabel(history.progress.currentStreak, 'day') : '—'}
          context={
            history &&
            history.progress.currentStreak > 0 &&
            history.month === arenaMonth(history.today) &&
            !history.completedDays.includes(history.today)
              ? 'Active until today closes'
              : undefined
          }
        />
        <ProgressStat
          icon={<Trophy size={13} />}
          label="Best streak"
          value={history ? countLabel(history.progress.bestStreak, 'day') : '—'}
        />
        <ProgressStat
          icon={<CheckCircle2 size={13} />}
          label="Arenas completed"
          value={history ? countLabel(history.progress.totalCompleted, 'round') : '—'}
        />
        <div className={styles.week}>
          <span className={styles.statLabel}>Weekly target · 3 days</span>
          <div
            className={styles.weekMarks}
            role="img"
            aria-label={
              history
                ? `${history.progress.weeklyCompleted} of 3 target days completed this week`
                : historyLoading || savedLoading
                  ? 'Weekly participation loading'
                  : 'Weekly participation unavailable'
            }
          >
            {[1, 2, 3].map((day) => (
              <span
                key={day}
                data-complete={history ? history.progress.weeklyCompleted >= day : false}
              />
            ))}
          </div>
          <span className={styles.muted}>
            {history
              ? countLabel(history.progress.weeklyCompleted, 'day')
              : historyLoading || savedLoading
                ? 'Loading…'
                : 'Unavailable'}
            {history && ' played'} · {weekLabel}
          </span>
        </div>
      </section>
      {historyError && (
        <div className={styles.notice} role="status">
          <span>
            {historyError === 'auth'
              ? 'Sign in again to see your Arena activity.'
              : 'Arena activity couldn’t load. Your saved memes are still available.'}
          </span>
          {historyError === 'auth' ? (
            <Link href="/login" className="underline">
              Sign in
            </Link>
          ) : (
            <Button
              variant="ghost"
              size="sm"
              onClick={retry}
              disabled={historyLoading || savedLoading}
            >
              <RefreshCw className="mr-2 h-3 w-3" />
              Retry
            </Button>
          )}
        </div>
      )}
      {showYesterday && history && (
        <aside className={styles.teaser}>
          <div className={styles.teaserCopy}>
            <Crown size={21} aria-hidden="true" />
            <div>
              <p className={styles.teaserTitle}>Yesterday’s community results are in.</p>
              <p className={styles.muted}>{yesterdayCopy}</p>
            </div>
          </div>
          <Button
            variant="outline"
            size="sm"
            disabled={savedLoading}
            onClick={() => {
              openDay(history.yesterday.day)
              historyTab.current?.focus()
            }}
          >
            View recap
            <ArrowRight className="ml-2 h-3 w-3" />
          </Button>
        </aside>
      )}
      <div className={styles.tabs} role="tablist" aria-label="My Activity sections">
        <button
          ref={savedTab}
          type="button"
          id="favorites-saved-tab"
          role="tab"
          aria-selected={activeTab === 'saved'}
          aria-controls="favorites-saved-panel"
          tabIndex={activeTab === 'saved' ? 0 : -1}
          className={styles.tab}
          onClick={() => onTabChange('saved')}
          onKeyDown={tabKeyDown}
        >
          <Bookmark size={15} aria-hidden="true" />
          Saved memes
          <span className={styles.count}>{savedReady ? savedCount.toLocaleString() : '—'}</span>
        </button>
        <button
          ref={historyTab}
          type="button"
          id="favorites-history-tab"
          role="tab"
          aria-selected={activeTab === 'history'}
          aria-controls="favorites-history-panel"
          tabIndex={activeTab === 'history' ? 0 : -1}
          className={styles.tab}
          onClick={() => onTabChange('history')}
          onKeyDown={tabKeyDown}
        >
          <CalendarDays size={15} aria-hidden="true" />
          Arena history
          {history && (
            <span className={styles.count}>{history.progress.totalCompleted.toLocaleString()}</span>
          )}
        </button>
      </div>
      <section
        id="favorites-history-panel"
        role="tabpanel"
        aria-labelledby="favorites-history-tab"
        hidden={activeTab !== 'history'}
      >
        {!history && (historyLoading || savedLoading) ? (
          <Loading label="Loading your Arena activity…" />
        ) : !history ? (
          <Empty
            title="Your Arena activity is unavailable"
            description="You can still browse and save your favorite memes."
            action={
              <Button variant="outline" onClick={retry}>
                Try again
              </Button>
            }
          />
        ) : (
          <div className={styles.history}>
            <aside className={styles.sidebar}>
              <section
                className={styles.calendar}
                aria-label="Arena completion calendar"
                aria-busy={historyLoading || savedLoading}
              >
                <div className={styles.monthHeader}>
                  <span>{visibleMonth ? arenaMonthLabel(visibleMonth) : ''}</span>
                  <div className={styles.monthButtons}>
                    <button
                      type="button"
                      className={styles.monthButton}
                      aria-label="Previous month"
                      disabled={
                        !visibleMonth ||
                        visibleMonth <= arenaMonth(history.firstDay) ||
                        historyLoading ||
                        savedLoading
                      }
                      onClick={() => navigateMonth(-1)}
                    >
                      <ChevronLeft size={16} aria-hidden="true" />
                    </button>
                    <button
                      type="button"
                      className={styles.monthButton}
                      aria-label="Next month"
                      disabled={
                        !visibleMonth ||
                        visibleMonth >= arenaMonth(history.today) ||
                        historyLoading ||
                        savedLoading
                      }
                      onClick={() => navigateMonth(1)}
                    >
                      <ChevronRight size={16} aria-hidden="true" />
                    </button>
                  </div>
                </div>
                <div className={styles.weekdays} aria-hidden="true">
                  {['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'].map((day) => (
                    <span key={day}>{day}</span>
                  ))}
                </div>
                <div className={styles.days}>
                  {visibleMonth &&
                    arenaCalendarDays(visibleMonth).map((day, index) =>
                      day ? (
                        <button
                          type="button"
                          key={day}
                          className={styles.day}
                          disabled={
                            day > history.today ||
                            day < history.firstDay ||
                            historyLoading ||
                            savedLoading
                          }
                          data-completed={completedDays.has(day)}
                          data-today={day === history.today}
                          aria-pressed={selectedDay === day}
                          aria-label={calendarDayLabel(day, history, completedDays.has(day))}
                          onClick={() => openDay(day)}
                        >
                          <span>{Number(day.slice(-2))}</span>
                          <span className={styles.dayMark} aria-hidden="true">
                            {completedDays.has(day) && <Check size={9} />}
                          </span>
                        </button>
                      ) : (
                        <span key={`padding-${index}`} aria-hidden="true" />
                      )
                    )}
                </div>
                <div className={styles.legend}>
                  <span>
                    <Check size={11} aria-hidden="true" />
                    Completed
                  </span>
                  <span>Outlined: today</span>
                </div>
                <p className={styles.monthTotal}>
                  {historyLoading
                    ? 'Updating…'
                    : `${countLabel(completedDays.size, 'completed day')} this month.`}
                </p>
              </section>
              <details className={styles.badges}>
                <summary>
                  Your badges · {badges.filter((badge) => badge.earned).length} earned
                </summary>
                <div className={styles.badgeList}>
                  {badges.map((badge) => (
                    <div className={styles.badge} data-earned={badge.earned} key={badge.id}>
                      <Award size={17} aria-hidden="true" />
                      <div>
                        <strong>{badge.label}</strong>
                        <p>
                          {badge.description}{' '}
                          {badge.earned ? 'Earned.' : `${badge.progress} of ${badge.target}.`}
                        </p>
                      </div>
                    </div>
                  ))}
                </div>
              </details>
            </aside>
            <div className={styles.recap} aria-busy={recapLoading}>
              {selectedDay && (
                <p className={styles.recapKicker}>
                  {selectedDay === history.yesterday.day
                    ? 'Yesterday · '
                    : selectedDay === history.today
                      ? 'Today · '
                      : ''}
                  {formatArenaDate(selectedDay, { month: 'long', day: 'numeric', year: 'numeric' })}
                </p>
              )}
              {!selectedDay && historyError ? (
                <Empty
                  title="This month couldn’t load"
                  description="Please retry to browse its Arena calendar and recaps."
                  action={
                    <Button variant="outline" onClick={retry}>
                      Try again
                    </Button>
                  }
                />
              ) : recapLoading || !selectedDay ? (
                <Loading label="Loading this day’s recap…" />
              ) : recapError ? (
                <Empty
                  title={
                    recapError === 'auth' ? 'Sign in to see this recap' : 'This recap couldn’t load'
                  }
                  description="Your accepted Arena picks are saved. Please try again."
                  action={
                    recapError === 'auth' ? (
                      <Button asChild>
                        <Link href="/login">Sign in</Link>
                      </Button>
                    ) : (
                      <Button variant="outline" onClick={retry}>
                        Try again
                      </Button>
                    )
                  }
                />
              ) : currentRecap ? (
                <ArenaDayRecapView
                  recap={currentRecap}
                  isSaved={isSaved}
                  savingIds={savingIds}
                  savedReady={savedReady}
                  savedLoading={savedLoading}
                  onLoadSaved={() => void onSavedChange()}
                  onSave={(entry) => void toggleSave(entry)}
                  onPreview={openPreview}
                />
              ) : (
                <Loading label="Loading this day’s recap…" />
              )}
            </div>
          </div>
        )}
        <p className={styles.footer}>
          Arena days reset at midnight New York time. Streaks and badges count completed daily
          Arenas.
        </p>
      </section>
      <Dialog
        open={Boolean(previewEntry)}
        onOpenChange={(open) => {
          if (!open) setSelectedEntryId(null)
        }}
      >
        <DialogContent
          className={`max-h-[calc(100dvh-2rem)] w-[calc(100%-2rem)]
            max-w-2xl overflow-y-auto sm:rounded-xl`}
          onCloseAutoFocus={(event) => {
            event.preventDefault()
            if (previewTrigger.current?.isConnected) previewTrigger.current.focus()
            else historyTab.current?.focus()
          }}
        >
          {previewEntry && currentRecap && (
            <>
              <DialogHeader className="pr-6">
                <DialogTitle className="flex items-center gap-2">
                  <Crown size={17} className="text-primary" aria-hidden="true" />
                  {rankLabel(previewEntry, currentRecap.finalized)}
                </DialogTitle>
                <DialogDescription>{previewDescription}</DialogDescription>
              </DialogHeader>
              <MemePhoto
                key={`${previewEntry.entryId}:${previewEntry.imageUrl}`}
                entry={previewEntry}
                large
                contentIsNA={currentRecap.contentIsNA}
              />
              {!currentRecap.contentIsNA && previewEntry.visible !== false && (
                <p className={styles.previewCaption}>{previewEntry.caption}</p>
              )}
              {!currentRecap.contentIsNA && previewEntry.visible !== false && (
                <div className={styles.previewActions}>
                  <SaveButton
                    entry={previewEntry}
                    saved={isSaved(previewEntry.captionId)}
                    saving={savingIds.has(previewEntry.captionId)}
                    ready={savedReady}
                    loading={savedLoading}
                    onLoad={() => void onSavedChange()}
                    onSave={() => void toggleSave(previewEntry)}
                  />
                  <Button variant="outline" onClick={() => void copyLink(previewEntry)}>
                    <Copy size={15} className="mr-2" />
                    Copy link
                  </Button>
                  <Button variant="ghost" asChild>
                    <Link href={`/caption/${previewEntry.captionId}`} prefetch={false}>
                      Open meme
                    </Link>
                  </Button>
                </div>
              )}
              {previewEntries.length > 1 && (
                <nav className={styles.previewNav} aria-label="Community results previews">
                  <Button
                    variant="ghost"
                    size="sm"
                    disabled={previewEntries[0].entryId === previewEntry.entryId}
                    onClick={() =>
                      setSelectedEntryId(
                        previewEntries[previewEntries.indexOf(previewEntry) - 1].entryId
                      )
                    }
                  >
                    <ArrowLeft size={14} className="mr-1" />
                    Previous
                  </Button>
                  <span aria-live="polite">
                    {previewEntries.indexOf(previewEntry) + 1} of {previewEntries.length}
                  </span>
                  <Button
                    variant="ghost"
                    size="sm"
                    disabled={previewEntries.at(-1)?.entryId === previewEntry.entryId}
                    onClick={() =>
                      setSelectedEntryId(
                        previewEntries[previewEntries.indexOf(previewEntry) + 1].entryId
                      )
                    }
                  >
                    Next
                    <ArrowRight size={14} className="ml-1" />
                  </Button>
                </nav>
              )}
            </>
          )}
        </DialogContent>
      </Dialog>
    </div>
  )
}

function ProgressStat({
  icon,
  label,
  value,
  context,
}: {
  icon: React.ReactNode
  label: string
  value: string
  context?: string
}) {
  return (
    <div className={styles.stat}>
      <span className={styles.statLabel}>
        <span aria-hidden="true">{icon}</span>
        {label}
      </span>
      <strong className={styles.statValue}>{value}</strong>
      {context && <span className={styles.statContext}>{context}</span>}
    </div>
  )
}

function Loading({ label }: { label: string }) {
  return (
    <div className={styles.loading} role="status">
      <Loader2 size={17} className={styles.spin} aria-hidden="true" />
      {label}
    </div>
  )
}

function Empty({
  title,
  description,
  action,
  icon,
}: {
  title: string
  description: string
  action?: React.ReactNode
  icon?: React.ReactNode
}) {
  return (
    <section className={styles.empty} role="status">
      {icon}
      <h3>{title}</h3>
      <p>{description}</p>
      {action && <div className={styles.emptyActions}>{action}</div>}
    </section>
  )
}

function rankLabel(entry: ArenaTopPick, finalized: boolean) {
  if (entry.rank === 1)
    return finalized
      ? entry.tied
        ? 'Community Co-Champion'
        : 'Community Champion'
      : entry.tied
        ? 'Joint community leader'
        : 'Community leader'
  const ordinal = entry.rank === 2 ? '2nd' : entry.rank === 3 ? '3rd' : `${entry.rank}th`
  return `${entry.tied ? 'Joint ' : ''}${ordinal} place`
}

function countLabel(count: number, singular: string) {
  return `${count.toLocaleString()} ${singular}${count === 1 ? '' : 's'}`
}

function calendarDayLabel(day: string, history: ArenaHistory, completed: boolean) {
  const status = completed
    ? 'completed, view recap'
    : day === history.today
      ? 'today, view Arena'
      : day > history.today
        ? 'upcoming'
        : day < history.firstDay
          ? 'before Arena history'
          : 'not completed, view community recap'
  return `${formatArenaDate(day)}: ${status}`
}

export function ArenaDayRecapView({
  recap,
  isSaved,
  savingIds,
  savedReady,
  savedLoading,
  onLoadSaved,
  onSave,
  onPreview,
}: {
  recap: ArenaDayRecap
  isSaved: (id: string) => boolean
  savingIds: Set<string>
  savedReady: boolean
  savedLoading: boolean
  onLoadSaved: () => void
  onSave: (entry: ArenaTopPick) => void
  onPreview: (entry: ArenaTopPick, trigger: HTMLButtonElement) => void
}) {
  const todayLink = (
    <Button asChild>
      <Link href="/arena" prefetch={false}>
        Today’s Arena
        <ArrowRight size={14} className="ml-2" />
      </Link>
    </Button>
  )
  if (recap.contentIsNA && !recap.entries.length && !recap.ownChampion)
    return (
      <Empty
        title="Deleted"
        description="This closed Arena’s content is marked Deleted. Recorded picks are retained."
        action={todayLink}
      />
    )
  if (recap.status === 'locked')
    return (
      <Empty
        title="Your next little laugh."
        description="Complete today’s seven picks to reveal the community leaders."
        icon={<LockKeyhole size={24} aria-hidden="true" />}
        action={todayLink}
      />
    )
  if (recap.status === 'not_published')
    return (
      <Empty
        title="No Arena was published for this day"
        description="There’s no bracket or community result to show for this date."
        icon={<CalendarDays size={24} aria-hidden="true" />}
        action={todayLink}
      />
    )
  if (recap.status === 'unavailable')
    return (
      <Empty
        title={recap.contentIsNA ? 'Deleted' : 'This day’s content is unavailable'}
        description={
          recap.contentIsNA
            ? 'This closed Arena’s content is marked Deleted. Recorded picks are retained.'
            : recap.ownCompleted
              ? 'Your completed Arena is still recorded. ' +
                'The memes can’t be shown because their content or visibility changed.'
              : 'The memes can’t be shown because their content or visibility changed.'
        }
        icon={<ImageOff size={24} aria-hidden="true" />}
        action={todayLink}
      />
    )
  if (recap.status === 'empty')
    return (
      <Empty
        title="No Community Champion for this day"
        description="No players completed this Arena."
        icon={<Crown size={24} aria-hidden="true" />}
        action={todayLink}
      />
    )
  const own = recap.ownChampion
  const ownOutside = own && !recap.entries.some((entry) => entry.entryId === own.entryId)
  const centered =
    recap.entries.length <= 3 && !recap.entries.some((entry) => entry.rank === 1 && entry.tied)
  const ownMessage = !own
    ? 'You didn’t complete this Arena. Browse the community’s favorites.'
    : own.rank === 1
      ? recap.finalized
        ? own.tied
          ? 'Your pick shares the Community Champion crown!'
          : 'Your pick became the Community Champion!'
        : 'Your Champion is currently leading the community.'
      : `Your Champion ${recap.finalized ? 'finished' : 'is currently'} #${own.rank}. ` +
        `${own.count.toLocaleString()} of ${recap.total.toLocaleString()} ` +
        'players shared your favorite.'
  return (
    <>
      <h2 className={styles.recapHeading}>
        {recap.finalized ? 'Community Top 3' : 'Community leaders'}
      </h2>
      <p className={styles.recapContext}>
        <CheckCircle2 size={13} aria-hidden="true" />
        {recap.finalized ? 'Final results' : 'Results so far'} · {recap.total.toLocaleString()}{' '}
        completed {recap.total === 1 ? 'Arena' : 'Arenas'}
      </p>
      <ol
        className={`${styles.podium} ${centered ? styles.centered : ''}`}
        aria-label={`${recap.finalized ? 'Final' : 'Current'} community champion rankings`}
      >
        {recap.entries.map((entry) => (
          <li className={styles.pick} data-rank={entry.rank} key={entry.entryId}>
            <div className={styles.place}>
              <span className={styles.placeNumber}>{entry.rank}</span>
              {entry.rank === 1 ? (
                <Crown size={15} aria-hidden="true" />
              ) : (
                <Medal size={15} aria-hidden="true" />
              )}
              <span className={styles.placeLabel}>{rankLabel(entry, recap.finalized)}</span>
            </div>
            <button
              type="button"
              className={styles.photoButton}
              onClick={(event) => onPreview(entry, event.currentTarget)}
              aria-haspopup="dialog"
              aria-label={
                `View ${entry.tied ? 'tied ' : ''}rank ${entry.rank}: ` +
                (recap.contentIsNA || entry.visible === false ? 'Deleted' : entry.caption)
              }
            >
              <MemePhoto entry={entry} contentIsNA={recap.contentIsNA} />
            </button>
            <div className={styles.pickContent}>
              {entry.entryId === own?.entryId && (
                <span className={styles.yourChampion}>
                  <Check size={10} aria-hidden="true" />
                  Your Champion
                </span>
              )}
              {!recap.contentIsNA && entry.visible !== false && (
                <p className={styles.caption}>{entry.caption}</p>
              )}
              <p className={styles.votes}>
                <strong>
                  {entry.count.toLocaleString()} of {recap.total.toLocaleString()}
                </strong>{' '}
                players · {percentage(entry.count, recap.total)}%
              </p>
              {!recap.contentIsNA && entry.visible !== false && (
                <div className={styles.pickActions}>
                  <SaveButton
                    entry={entry}
                    saved={isSaved(entry.captionId)}
                    saving={savingIds.has(entry.captionId)}
                    ready={savedReady}
                    loading={savedLoading}
                    onLoad={onLoadSaved}
                    onSave={() => onSave(entry)}
                  />
                </div>
              )}
            </div>
          </li>
        ))}
      </ol>
      {recap.entries.some((entry) => entry.tied) && (
        <p className={styles.tieNote}>
          Equal counts share a place. All memes tied within the top three ranks are shown.
        </p>
      )}
      <div className={styles.resultNote}>
        <Sparkles size={17} aria-hidden="true" />
        <div>
          <p>{ownMessage}</p>
          {ownOutside && own && (
            <div className={styles.personalPick}>
              <p className="mb-2">
                {recap.contentIsNA || own.visible === false ? 'Deleted' : own.caption}
              </p>
              <Button
                variant="outline"
                size="sm"
                aria-haspopup="dialog"
                onClick={(event) => onPreview(own, event.currentTarget)}
              >
                View Your Champion
              </Button>
            </div>
          )}
        </div>
      </div>
      <footer className={styles.recapFooter}>
        <span className={styles.muted}>Find your saved memes in My Activity → Saved memes.</span>
        {todayLink}
      </footer>
    </>
  )
}

function SaveButton({
  entry,
  saved,
  saving,
  ready,
  loading,
  onLoad,
  onSave,
}: {
  entry: ArenaTopPick
  saved: boolean
  saving: boolean
  ready: boolean
  loading: boolean
  onLoad: () => void
  onSave: () => void
}) {
  return (
    <Button
      variant="outline"
      size="sm"
      disabled={saving || loading}
      aria-pressed={ready && !loading ? saved : undefined}
      aria-label={
        ready
          ? `${saved ? 'Remove from' : 'Save to'} favorites: ${entry.caption}`
          : 'Load your favorites before saving this meme'
      }
      onClick={ready ? onSave : onLoad}
    >
      {saving || loading ? (
        <Loader2 size={13} className={`mr-1.5 ${styles.spin}`} aria-hidden="true" />
      ) : saved ? (
        <Check size={13} className="mr-1.5" aria-hidden="true" />
      ) : (
        <Bookmark size={13} className="mr-1.5" aria-hidden="true" />
      )}
      {loading && ready
        ? 'Updating…'
        : !ready
          ? loading
            ? 'Loading…'
            : 'Load favorites'
          : saving
            ? 'Saving…'
            : saved
              ? 'Saved'
              : 'Save meme'}
    </Button>
  )
}

function MemePhoto({
  entry,
  large = false,
  contentIsNA = false,
}: {
  entry: ArenaTopPick
  large?: boolean
  contentIsNA?: boolean
}) {
  const [failed, setFailed] = useState(false)
  if (contentIsNA || entry.visible === false)
    return <span className={styles.photoUnavailable}>Deleted</span>
  if (failed)
    return (
      <span className={styles.photoUnavailable}>
        <ImageOff size={22} aria-hidden="true" />
        Photo couldn’t load
      </span>
    )
  return (
    <Image
      unoptimized
      src={entry.imageUrl}
      alt={entry.imageDescription || 'Arena photo'}
      width={large ? 900 : 480}
      height={large ? 675 : 360}
      className={large ? styles.previewImage : styles.photo}
      onError={() => setFailed(true)}
    />
  )
}
