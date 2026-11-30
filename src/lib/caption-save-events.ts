export type CaptionSaveChange = {
  captionId: string
  saved: boolean
}

const eventName = 'crackd:caption-save-changed'

/** Notify other mounted caption views after a favorite mutation has succeeded. */
export function notifyCaptionSaveChanged(change: CaptionSaveChange): void {
  if (typeof window === 'undefined') return
  window.dispatchEvent(new CustomEvent<CaptionSaveChange>(eventName, { detail: change }))
}

/** Subscribe to local state changes without making another server request. */
export function subscribeCaptionSaveChanges(
  callback: (change: CaptionSaveChange) => void
): () => void {
  if (typeof window === 'undefined') return () => {}
  const listener = (event: Event) => {
    const detail: unknown = (event as CustomEvent<unknown>).detail
    if (!detail || typeof detail !== 'object') return
    const change = detail as Partial<CaptionSaveChange>
    if (
      typeof change.captionId !== 'string' ||
      !change.captionId ||
      typeof change.saved !== 'boolean'
    )
      return
    callback({ captionId: change.captionId, saved: change.saved })
  }
  window.addEventListener(eventName, listener)
  return () => window.removeEventListener(eventName, listener)
}
