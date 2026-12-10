'use client'

import { useEffect, useRef, useState } from 'react'
import Image from 'next/image'
import Link from 'next/link'
import { ArrowLeft, ArrowRight, Bookmark, Check, Copy, Crown } from 'lucide-react'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import { fetchArenaTopPickSavedState } from '@/app/actions/arena/top-picks'
import { deleteSaveAction, insertSaveAction } from '@/app/actions/captions'
import { useToast } from '@/hooks/use-toast'
import type { ArenaTopPick } from '@/lib/arena/top-picks'
import { percentage } from '@/lib/arena/tournament'
import { notifyCaptionSaveChanged, subscribeCaptionSaveChanges } from '@/lib/caption-save-events'

export function ArenaTopPickPreview({
  entries,
  selectedId,
  onSelect,
  onClose,
  returnFocus,
  period,
  date,
  total,
  contentIsNA = false,
}: {
  entries: ArenaTopPick[]
  selectedId: string | null
  onSelect: (entryId: string) => void
  onClose: () => void
  returnFocus: () => void
  period: string
  date: string | undefined
  total: number
  contentIsNA?: boolean
}) {
  const index = entries.findIndex((entry) => entry.entryId === selectedId)
  const entry = entries[index]
  const deleted = contentIsNA || entry?.visible === false
  const open = Boolean(entry)
  const captionKey = entries
    .filter((row) => !contentIsNA && row.visible !== false)
    .map((row) => row.captionId)
    .sort()
    .join(',')
  const [saved, setSaved] = useState<Set<string> | null>(null)
  const [loadingSaves, setLoadingSaves] = useState(false)
  const [saving, setSaving] = useState(false)
  const [saveRevision, setSaveRevision] = useState(0)
  const savingRef = useRef(false)
  const { toast } = useToast()

  useEffect(() => {
    const relevantIds = new Set(captionKey.split(',').filter(Boolean))
    return subscribeCaptionSaveChanges(({ captionId, saved: nextSaved }) => {
      if (!relevantIds.has(captionId)) return
      setSaved((previous) => {
        if (!previous) return previous
        const next = new Set(previous)
        if (nextSaved) next.add(captionId)
        else next.delete(captionId)
        return next
      })
    })
  }, [captionKey])

  useEffect(() => {
    if (!open || deleted) return
    let cancelled = false
    setSaved(null)
    setLoadingSaves(true)
    void fetchArenaTopPickSavedState(captionKey.split(',').filter(Boolean))
      .then((result) => {
        if (!cancelled) setSaved(result.ok ? new Set(result.savedCaptionIds) : null)
      })
      .catch(() => {
        if (!cancelled) setSaved(null)
      })
      .finally(() => {
        if (!cancelled) setLoadingSaves(false)
      })
    return () => {
      cancelled = true
    }
  }, [open, captionKey, saveRevision, deleted])

  async function toggleSave() {
    if (deleted || !entry || !saved || savingRef.current) return
    const captionId = entry.captionId
    const wasSaved = saved.has(captionId)
    savingRef.current = true
    setSaving(true)
    try {
      if (wasSaved) await deleteSaveAction(captionId)
      else await insertSaveAction(captionId)
      setSaved((previous) => {
        if (!previous) return previous
        const next = new Set(previous)
        if (wasSaved) next.delete(captionId)
        else next.add(captionId)
        return next
      })
      notifyCaptionSaveChanged({ captionId, saved: !wasSaved })
      toast({ title: wasSaved ? 'Removed from favorites' : 'Saved to favorites' })
    } catch {
      toast({
        title: 'Couldn’t update favorites',
        description: 'Please try again.',
        variant: 'destructive',
      })
    } finally {
      savingRef.current = false
      setSaving(false)
    }
  }

  async function copyLink() {
    if (deleted || !entry) return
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

  return (
    <Dialog
      open={open}
      onOpenChange={(nextOpen) => {
        if (!nextOpen) onClose()
      }}
    >
      <DialogContent
        className={`max-h-[calc(100dvh-2rem)] w-[calc(100%-2rem)]
          max-w-2xl overflow-y-auto sm:rounded-xl`}
        onCloseAutoFocus={(event) => {
          event.preventDefault()
          returnFocus()
        }}
      >
        {entry && (
          <>
            <DialogHeader className="pr-6">
              <DialogTitle className="flex items-center gap-2 text-base">
                <Crown className="h-4 w-4 text-primary" aria-hidden="true" />
                Arena {entry.tied ? 'tied #' : '#'}
                {entry.rank}
              </DialogTitle>
              <DialogDescription>
                {period}
                {date ? `, ${date}` : ''} · {entry.count.toLocaleString()} champion{' '}
                {entry.count === 1 ? 'pick' : 'picks'} · {percentage(entry.count, total)}%
              </DialogDescription>
            </DialogHeader>
            <PreviewPhoto
              key={`${entry.entryId}:${entry.imageUrl}`}
              entry={entry}
              contentIsNA={deleted}
            />
            {!deleted && (
              <p className="text-center text-lg leading-relaxed sm:text-xl">{entry.caption}</p>
            )}
            {!deleted && (
              <div className="flex flex-wrap items-center justify-center gap-2">
                <Button
                  variant="outline"
                  disabled={saved === null || saving}
                  onClick={() => void toggleSave()}
                  aria-pressed={saved?.has(entry.captionId) ?? false}
                >
                  {saved?.has(entry.captionId) ? (
                    <Check className="mr-2 h-4 w-4" />
                  ) : (
                    <Bookmark className="mr-2 h-4 w-4" />
                  )}
                  {loadingSaves
                    ? 'Loading favorites…'
                    : saving
                      ? 'Saving…'
                      : saved?.has(entry.captionId)
                        ? 'Saved'
                        : 'Save to favorites'}
                </Button>
                <Button variant="outline" onClick={() => void copyLink()}>
                  <Copy className="mr-2 h-4 w-4" />
                  Copy link
                </Button>
                <Button variant="ghost" asChild>
                  <Link href={`/caption/${entry.captionId}`} prefetch={false}>
                    Open meme
                  </Link>
                </Button>
              </div>
            )}
            {!deleted && !loadingSaves && saved === null && (
              <p className="text-center text-sm text-muted-foreground" role="status">
                Favorites couldn’t load.{' '}
                <button
                  type="button"
                  className="underline"
                  onClick={() => setSaveRevision((value) => value + 1)}
                >
                  Try again
                </button>
              </p>
            )}
            {entries.length > 1 && (
              <nav
                className="flex items-center justify-between border-t pt-3"
                aria-label="Arena top picks"
              >
                <Button
                  variant="ghost"
                  size="sm"
                  disabled={index <= 0}
                  onClick={() => onSelect(entries[index - 1].entryId)}
                >
                  <ArrowLeft className="mr-2 h-4 w-4" />
                  Previous
                </Button>
                <span className="text-sm text-muted-foreground" aria-live="polite">
                  {index + 1} of {entries.length}
                </span>
                <Button
                  variant="ghost"
                  size="sm"
                  disabled={index >= entries.length - 1}
                  onClick={() => onSelect(entries[index + 1].entryId)}
                >
                  Next
                  <ArrowRight className="ml-2 h-4 w-4" />
                </Button>
              </nav>
            )}
          </>
        )}
      </DialogContent>
    </Dialog>
  )
}

function PreviewPhoto({
  entry,
  contentIsNA = false,
}: {
  entry: ArenaTopPick
  contentIsNA?: boolean
}) {
  const [failed, setFailed] = useState(false)
  return (
    <div
      className={`flex min-h-40 items-center justify-center
      overflow-hidden rounded-lg bg-muted/50`}
    >
      {contentIsNA ? (
        <p className="p-8 text-sm text-muted-foreground">Deleted</p>
      ) : failed ? (
        <p className="p-8 text-sm text-muted-foreground" role="status">
          This photo couldn’t be loaded.
        </p>
      ) : (
        <Image
          unoptimized
          src={entry.imageUrl}
          alt={entry.imageDescription}
          width={800}
          height={600}
          className="max-h-[45dvh] w-full object-contain"
          onError={() => setFailed(true)}
        />
      )}
    </div>
  )
}
